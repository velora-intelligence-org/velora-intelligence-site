-- PostgreSQL integration test for the authenticated source-run recorder boundary.
\set ON_ERROR_STOP on
DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE OR REPLACE FUNCTION private.is_org_member(p_organization_id uuid) RETURNS boolean
LANGUAGE sql STABLE
AS $$ SELECT auth.uid() IS NOT NULL $$;
GRANT USAGE ON SCHEMA auth,private,public TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;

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
 result_summary jsonb NOT NULL DEFAULT '{}'::jsonb,
 started_at timestamptz,
 completed_at timestamptz,
 created_by uuid,
 UNIQUE(organization_id,idempotency_key)
);
GRANT SELECT ON public.sector_source_runs TO authenticated;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.sector_source_runs TO service_role;

-- Recreate the exact historical recorder from the restored migration, then
-- apply the forward permission correction under test.
\ir ../migrations/20261224232900_add_secure_sector_source_run_recorder.sql
\ir ../migrations/20261229100000_revoke_authenticated_source_run_recorder.sql

DO $privileges$
DECLARE fn regprocedure := 'public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)'::regprocedure;
BEGIN
 IF has_function_privilege('anon',fn,'EXECUTE') THEN RAISE EXCEPTION 'anon can execute the source-run recorder'; END IF;
 IF has_function_privilege('authenticated',fn,'EXECUTE') THEN RAISE EXCEPTION 'authenticated can execute the source-run recorder'; END IF;
 IF has_function_privilege('service_role',fn,'EXECUTE') THEN RAISE EXCEPTION 'shared service_role must not use the user-assertion RPC'; END IF;
END
$privileges$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $authenticated_denial$
BEGIN
 BEGIN
  PERFORM public.record_sector_source_run(
   '10000000-0000-0000-0000-000000000001','Forged source','forged-importer','scheduled','succeeded',
   'forged-idempotency',99,99,99,0,0,0,NULL,'{"fabricated":true}'::jsonb,now(),now()
  );
  RAISE EXCEPTION 'authenticated caller unexpectedly recorded importer execution';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END
$authenticated_denial$;
RESET ROLE;

-- Preserve the current server-side importer write path. This proves only that
-- service_role can continue inserting; it does not establish importer identity
-- or make the shared service-role credential an independent attestor.
SET ROLE service_role;
INSERT INTO public.sector_source_runs(
 organization_id,source_name,importer_key,trigger_type,status,idempotency_key,
 fetched_count,candidate_count,inserted_count,duplicate_count,rejected_count,error_count,
 result_summary,started_at,completed_at
) VALUES(
 '10000000-0000-0000-0000-000000000001','Approved source','server-importer','scheduled','succeeded','server-run-1',
 1,1,1,0,0,0,'{"test":"service-role-compatibility"}'::jsonb,now(),now()
);
RESET ROLE;

DO $server_writer$
BEGIN
 IF (SELECT count(*) FROM public.sector_source_runs WHERE idempotency_key='server-run-1')<>1 THEN
  RAISE EXCEPTION 'service-role importer compatibility insert did not persist';
 END IF;
END
$server_writer$;

DO $telemetry_boundary$
BEGIN
 IF coalesce(obj_description('public.sector_source_runs'::regclass,'pg_class'),'') NOT LIKE '%Operational importer telemetry only%' THEN
  RAISE EXCEPTION 'source-run table must be labelled as non-attested telemetry';
 END IF;
 IF to_regclass('public.global_discovery_run_history') IS NOT NULL
    AND coalesce(obj_description(to_regclass('public.global_discovery_run_history'),'pg_class'),'') NOT LIKE '%Mirrored operational discovery telemetry only%' THEN
  RAISE EXCEPTION 'global discovery history must be labelled as non-attested telemetry';
 END IF;
END
$telemetry_boundary$;

SELECT 'source-run recorder auth-boundary integration tests passed' AS result;
