-- PostgreSQL 17 integration test for lease ownership, compare-and-set finalization,
-- stale-run reconciliation, and immutable reconciled outcomes.
\set ON_ERROR_STOP on
DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.role() RETURNS text
LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.role',true),'') $$;

CREATE TABLE public.sector_source_runs(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 source_name text NOT NULL,
 importer_key text NOT NULL,
 trigger_type text NOT NULL,
 status text NOT NULL,
 idempotency_key text NOT NULL,
 fetched_count integer NOT NULL DEFAULT 0,
 candidate_count integer NOT NULL DEFAULT 0,
 inserted_count integer NOT NULL DEFAULT 0,
 duplicate_count integer NOT NULL DEFAULT 0,
 rejected_count integer NOT NULL DEFAULT 0,
 error_count integer NOT NULL DEFAULT 0,
 error_summary text,
 next_retry_at timestamptz,
 result_summary jsonb NOT NULL DEFAULT '{}'::jsonb,
 started_at timestamptz,
 completed_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),
 lease_token uuid,
 heartbeat_at timestamptz,
 UNIQUE(organization_id,idempotency_key)
);

\ir ../migrations/20261231010000_add_source_run_lease_heartbeats.sql
\ir ../migrations/20261230230000_prevent_reconciled_source_run_overwrite.sql

SET request.jwt.claim.role = 'service_role';

-- Exact lease holder can heartbeat; a different token cannot.
INSERT INTO public.sector_source_runs(
 id,organization_id,source_name,importer_key,trigger_type,status,idempotency_key,
 started_at,lease_token
) VALUES (
 '10000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000001',
 'test-source','test-importer','scheduled','running','active-run',
 now(), '30000000-0000-0000-0000-000000000001'
);
DO $heartbeat$
BEGIN
 IF public.velora_heartbeat_source_run(
  '10000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000002'
 ) THEN RAISE EXCEPTION 'wrong lease token unexpectedly heartbeated run'; END IF;
 IF NOT public.velora_heartbeat_source_run(
  '10000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000001'
 ) THEN RAISE EXCEPTION 'valid lease token failed to heartbeat run'; END IF;
END
$heartbeat$;

-- Only the exact lease holder can finalize; a second finalization is rejected.
DO $finalize$
BEGIN
 IF public.velora_finalize_source_run(
  '10000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000002',
  'succeeded',1,1,1,0,0,0,NULL,NULL,'{}'::jsonb
 ) THEN RAISE EXCEPTION 'wrong lease token unexpectedly finalized run'; END IF;
 IF NOT public.velora_finalize_source_run(
  '10000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000001',
  'succeeded',1,1,1,0,0,0,NULL,NULL,'{"integration_test":true}'::jsonb
 ) THEN RAISE EXCEPTION 'valid lease token failed to finalize run'; END IF;
 IF public.velora_finalize_source_run(
  '10000000-0000-0000-0000-000000000001',
  '30000000-0000-0000-0000-000000000001',
  'succeeded',2,2,2,0,0,0,NULL,NULL,'{}'::jsonb
 ) THEN RAISE EXCEPTION 'terminal run was finalized twice'; END IF;
END
$finalize$;

DO $finalized_state$
BEGIN
 IF NOT EXISTS (
  SELECT 1 FROM public.sector_source_runs
  WHERE id='10000000-0000-0000-0000-000000000001'
    AND status='succeeded' AND inserted_count=1
 ) THEN RAISE EXCEPTION 'finalized run state/counters are incorrect'; END IF;
END
$finalized_state$;

-- Reconciliation is based on the heartbeat/start time, not updated_at.
INSERT INTO public.sector_source_runs(
 id,organization_id,source_name,importer_key,trigger_type,status,idempotency_key,
 started_at,heartbeat_at,updated_at,lease_token
) VALUES (
 '10000000-0000-0000-0000-000000000002',
 '20000000-0000-0000-0000-000000000001',
 'test-source','test-importer','scheduled','running','stale-run',
 now()-interval '3 days',now()-interval '3 days',now(),
 '30000000-0000-0000-0000-000000000003'
);
DO $reconcile$
DECLARE changed integer;
BEGIN
 changed := public.velora_reconcile_stale_source_runs(1440,50);
 IF changed <> 1 THEN RAISE EXCEPTION 'expected one stale run reconciled, got %',changed; END IF;
 IF EXISTS (
  SELECT 1 FROM public.sector_source_runs
  WHERE id='10000000-0000-0000-0000-000000000002'
    AND (status <> 'failed' OR NOT (result_summary ? 'stale_run_reconciliation'))
 ) THEN RAISE EXCEPTION 'stale run was not marked failed with immutable reconciliation marker'; END IF;
END
$reconcile$;

-- A resumed worker cannot overwrite a reconciled terminal row, even with a direct update.
DO $immutable$
BEGIN
 BEGIN
  UPDATE public.sector_source_runs
  SET status='succeeded',completed_at=now()
  WHERE id='10000000-0000-0000-0000-000000000002';
  RAISE EXCEPTION 'reconciled run unexpectedly accepted a former-worker update';
 EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
 END;
END
$immutable$;

SELECT 'source-run lease and reconciliation PostgreSQL 17 integration tests passed' AS result;
