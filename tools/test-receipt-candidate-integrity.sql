-- Isolated PostgreSQL 17 integration test for receipt-candidate integrity.
\set ON_ERROR_STOP on
DO $$ BEGIN CREATE ROLE anon NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE service_role NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth,private,public TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;

CREATE TABLE public.organization_members(organization_id uuid NOT NULL,user_id uuid NOT NULL);
CREATE TABLE public.automation_jobs(
 id uuid PRIMARY KEY,task_family text NOT NULL,status text NOT NULL,locked_by text,created_by uuid,
 organization_id uuid NOT NULL,input_refs jsonb NOT NULL DEFAULT '[]',locked_at timestamptz,
 completed_at timestamptz,output jsonb,updated_at timestamptz
);
CREATE TABLE public.job_applications(
 id uuid PRIMARY KEY,organization_id uuid NOT NULL,created_by uuid NOT NULL,status text NOT NULL,
 submitted_at timestamptz,submission_reference text,submission_evidence_url text,
 execution_state text,execution_last_report jsonb,execution_last_error text,next_action text,updated_at timestamptz
);
CREATE TABLE public.velora_application_portal_handoffs(
 id uuid PRIMARY KEY,application_id uuid NOT NULL,organization_id uuid NOT NULL,
 initiated_by uuid NOT NULL,state text NOT NULL,completed_at timestamptz,evidence jsonb,updated_at timestamptz
);
CREATE TABLE public.velora_action_audit(
 organization_id uuid,action_request_id uuid,actor_id uuid,event_type text,details jsonb
);
CREATE TABLE public.velora_submission_cases(
 id uuid PRIMARY KEY,organization_id uuid NOT NULL,created_by uuid NOT NULL,status text NOT NULL,
 application_type text NOT NULL,source_table text NOT NULL,source_record_id uuid NOT NULL,title text NOT NULL,
 execution_job_id uuid,execution_report jsonb,execution_error text,
 submission_reference text,submission_evidence_url text,submitted_at timestamptz,updated_at timestamptz,
 CONSTRAINT velora_submission_cases_source_key UNIQUE(organization_id,application_type,source_table,source_record_id),
 CONSTRAINT velora_submission_cases_status_check CHECK(status IN
 ('draft','ready_for_review','queued','claimed','filled_waiting_review','human_checkpoint',
  'submission_unknown','receipt_detected','submitted','withdrawn'))
);
ALTER TABLE public.velora_submission_cases ALTER COLUMN id SET DEFAULT gen_random_uuid();
CREATE TABLE public.automation_job_events(
 organization_id uuid,job_id uuid,actor_id uuid,event_type text,message text,details jsonb
);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.organization_members,public.automation_jobs,
 public.job_applications,public.velora_submission_cases,public.automation_job_events,
 public.velora_application_portal_handoffs,public.velora_action_audit TO authenticated;


-- Minimal source-table contract fixtures so the real SECURITY DEFINER sync RPC
-- can execute against all five source families in this isolated PostgreSQL test.
ALTER TABLE public.job_applications
  ADD COLUMN opportunity_id uuid, ADD COLUMN role_title text, ADD COLUMN organisation text,
  ADD COLUMN country text, ADD COLUMN source_url text, ADD COLUMN deadline text,
  ADD COLUMN application_draft text, ADD COLUMN cover_letter_draft text,
  ADD COLUMN tailored_cv_draft text, ADD COLUMN supporting_document_ids uuid[];
ALTER TABLE public.velora_submission_cases
  ADD COLUMN opportunity_id uuid, ADD COLUMN counterparty text, ADD COLUMN country text, ADD COLUMN source_url text,
  ADD COLUMN deadline_at timestamptz, ADD COLUMN narrative text, ADD COLUMN cover_letter text,
  ADD COLUMN requested_amount numeric, ADD COLUMN currency_code text, ADD COLUMN source_status text,
  ADD COLUMN supporting_document_ids uuid[];
CREATE TABLE public.global_funding_applications(
 id uuid,organization_id uuid,user_id uuid,opportunity_id uuid,application_title text,project_title text,
 applicant_legal_name text,deadline_at timestamptz,project_summary text,application_narrative text,
 budget_notes text,co_funding_plan text,risk_and_exclusion_notes text,cover_letter_draft text,
 requested_amount numeric,currency_code text,application_status text
);
CREATE TABLE public.commercial_applications(
 id uuid,organization_id uuid,created_by uuid,opportunity_id uuid,opportunity_title text,buyer_name text,
 country text,source_url text,deadline_at timestamptz,application_draft text,status text,opportunity_type text
);
CREATE TABLE public.sector_opportunities(
 id uuid,organization_id uuid,created_by uuid,title text,buyer_or_counterparty text,country text,
 source_url text,deadline_at timestamptz,description text,status text,opportunity_category text,
 engagement_type text,work_arrangement text,opportunity_type text
);
CREATE TABLE public.supplier_sourcing_leads(
 id uuid,organization_id uuid,created_by uuid,supplier_name text,country text,website_url text,
 source_url text,evidence_summary text,match_reason text,outreach_status text
);

\ir ../supabase/migrations/20261228030000_submission_case_creator_scoped_identity.sql


-- Execute the actual SECURITY DEFINER source-sync RPC for two members who have
-- same source UUID in their own rows. This catches wrong ON CONFLICT targets.
INSERT INTO public.global_funding_applications(
 id,organization_id,user_id,application_title,project_title,application_status
) VALUES
 ('91000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','Member A source title','A project','draft'),
 ('91000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','Member B source title','B project','draft');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
SELECT public.velora_sync_submission_cases();
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
SELECT public.velora_sync_submission_cases();
RESET ROLE;
DO $real_sync_owner_scope$
BEGIN
 IF (SELECT count(*) FROM public.velora_submission_cases
     WHERE source_table='global_funding_applications'
       AND source_record_id='91000000-0000-0000-0000-000000000001') <> 2 THEN
   RAISE EXCEPTION 'real source-sync RPC did not preserve one case per creator';
 END IF;
 IF (SELECT title FROM public.velora_submission_cases WHERE created_by='20000000-0000-0000-0000-000000000001'
     AND source_record_id='91000000-0000-0000-0000-000000000001') <> 'Member A source title' THEN
   RAISE EXCEPTION 'real member B source-sync RPC overwrote member A case';
 END IF;
 IF (SELECT title FROM public.velora_submission_cases WHERE created_by='20000000-0000-0000-0000-000000000002'
     AND source_record_id='91000000-0000-0000-0000-000000000001') <> 'Member B source title' THEN
   RAISE EXCEPTION 'real member B source-sync RPC did not create its own case';
 END IF;
END
$real_sync_owner_scope$;

-- Same source record may have one private case per creator, not one shared case.
INSERT INTO public.velora_submission_cases(id,organization_id,created_by,application_type,source_table,source_record_id,title,status)
VALUES
 ('40000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','grant','global_funding_applications','90000000-0000-0000-0000-000000000001','Member A private title','draft'),
 ('40000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','grant','global_funding_applications','90000000-0000-0000-0000-000000000001','Member B private title','claimed');
-- Mirror the source sync's untargeted ON CONFLICT behavior for member B.
INSERT INTO public.velora_submission_cases(id,organization_id,created_by,application_type,source_table,source_record_id,title,status)
VALUES ('40000000-0000-0000-0000-000000000004','10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','grant','global_funding_applications','90000000-0000-0000-0000-000000000001','Member B refreshed title','claimed')
ON CONFLICT (organization_id,created_by,application_type,source_table,source_record_id) DO UPDATE SET title=EXCLUDED.title;
DO $owner_scope$
BEGIN
 IF (SELECT count(*) FROM public.velora_submission_cases WHERE source_record_id='90000000-0000-0000-0000-000000000001') <> 2 THEN
   RAISE EXCEPTION 'creator-scoped source identity did not retain one row per member';
 END IF;
 IF (SELECT title FROM public.velora_submission_cases WHERE created_by='20000000-0000-0000-0000-000000000001' AND source_record_id='90000000-0000-0000-0000-000000000001') <> 'Member A private title' THEN
   RAISE EXCEPTION 'member B source sync overwrote member A case';
 END IF;
 IF (SELECT title FROM public.velora_submission_cases WHERE created_by='20000000-0000-0000-0000-000000000002' AND source_record_id='90000000-0000-0000-0000-000000000001') <> 'Member B refreshed title' THEN
   RAISE EXCEPTION 'member B source sync did not update its own case';
 END IF;
END
$owner_scope$;

INSERT INTO public.organization_members VALUES
('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001');
INSERT INTO public.job_applications(id,organization_id,created_by,status,execution_state)
VALUES('30000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',
'20000000-0000-0000-0000-000000000001','Ready for review','ready');

INSERT INTO public.velora_application_portal_handoffs
(id,application_id,organization_id,initiated_by,state,evidence)
VALUES
('90000000-0000-0000-0000-000000000001','30000000-0000-0000-0000-000000000001',
 '10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','opened','{}'),
('90000000-0000-0000-0000-000000000002','30000000-0000-0000-0000-000000000001',
 '10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001','cancelled','{}');
INSERT INTO public.velora_submission_cases(id,organization_id,created_by,status,application_type,source_table,source_record_id,title,execution_job_id)
VALUES('40000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001',
'20000000-0000-0000-0000-000000000001','human_checkpoint','job','job_applications','90000000-0000-0000-0000-000000000002','Existing test case',
'60000000-0000-0000-0000-000000000001');
INSERT INTO public.automation_jobs(id,task_family,status,locked_by,organization_id,input_refs)
VALUES
('50000000-0000-0000-0000-000000000001','application_submission','running','worker-a',
'10000000-0000-0000-0000-000000000001',
'[{"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000001"}]'),
('60000000-0000-0000-0000-000000000001','submission_execution','running','worker-b',
'10000000-0000-0000-0000-000000000001',
'[{"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000001"}]');


-- A second member of the workspace must not be able to heartbeat another owner's job.
INSERT INTO public.organization_members VALUES
('10000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002');
INSERT INTO public.automation_jobs(id,task_family,status,locked_by,organization_id,input_refs)
VALUES
('70000000-0000-0000-0000-000000000001','application_submission','running','worker-c',
 '10000000-0000-0000-0000-000000000001',
 '[{"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000001"}]'),
('80000000-0000-0000-0000-000000000001','submission_execution','running','worker-d',
 '10000000-0000-0000-0000-000000000001',
 '[{"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000001"}]');

-- Existing jobs belong to member A. The report tests below deliberately link
-- member-A tasks to member-B-owned records to verify both identity dimensions.
UPDATE public.automation_jobs SET created_by='20000000-0000-0000-0000-000000000001';
INSERT INTO public.job_applications(id,organization_id,created_by,status,execution_state)
VALUES('30000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000002','Ready for review','ready');
INSERT INTO public.velora_submission_cases(id,organization_id,created_by,status,application_type,source_table,source_record_id,title)
VALUES('40000000-0000-0000-0000-000000000005','10000000-0000-0000-0000-000000000001',
 '20000000-0000-0000-0000-000000000002','draft','job','job_applications',
 '90000000-0000-0000-0000-000000000003','Member B own case');
INSERT INTO public.automation_jobs(id,task_family,status,locked_by,created_by,organization_id,input_refs)
VALUES
 ('90000000-0000-0000-0000-000000000001','application_submission','running','worker-e','20000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001','[{"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000002"}]'),
 ('a0000000-0000-0000-0000-000000000001','submission_execution','running','worker-f','20000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001','[{"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000005"}]');

\ir ../supabase/migrations/20261227230000_receipt_candidate_integrity_hardening.sql
\ir ../supabase/migrations/20261228040000_bind_submission_report_to_task_creator.sql


SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
DO $test$
BEGIN
  BEGIN PERFORM public.velora_heartbeat_browser_application_task('70000000-0000-0000-0000-000000000001','worker-c'); RAISE EXCEPTION 'non-owner refreshed browser task lease'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.velora_heartbeat_submission_task('80000000-0000-0000-0000-000000000001','worker-d'); RAISE EXCEPTION 'non-owner refreshed submission task lease'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.velora_report_browser_application_task('90000000-0000-0000-0000-000000000001','worker-e','{}'::jsonb,'filled'); RAISE EXCEPTION 'non-creator reported against a task linked to their own application'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.velora_report_submission_task('a0000000-0000-0000-0000-000000000001','worker-f','filled','{}'::jsonb); RAISE EXCEPTION 'non-creator reported against a task linked to their own case'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $test$;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $test$
BEGIN
  PERFORM public.velora_heartbeat_browser_application_task('70000000-0000-0000-0000-000000000001','worker-c');
  PERFORM public.velora_heartbeat_submission_task('80000000-0000-0000-0000-000000000001','worker-d');
END $test$;
DO $test$
BEGIN
  UPDATE public.automation_jobs SET input_refs='[
    {"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000002"},
    {"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000002"}
  ]'::jsonb WHERE id='90000000-0000-0000-0000-000000000001';
  BEGIN
    PERFORM public.velora_report_browser_application_task('90000000-0000-0000-0000-000000000001','worker-e','{}'::jsonb,'filled');
    RAISE EXCEPTION 'browser report accepted multiple linked applications';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  UPDATE public.automation_jobs SET input_refs='[
    {"entity_type":"job_application","entity_id":"30000000-0000-0000-0000-000000000002"}
  ]'::jsonb WHERE id='90000000-0000-0000-0000-000000000001';

  UPDATE public.automation_jobs SET input_refs='[
    {"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000005"},
    {"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000005"}
  ]'::jsonb WHERE id='a0000000-0000-0000-0000-000000000001';
  BEGIN
    PERFORM public.velora_report_submission_task('a0000000-0000-0000-0000-000000000001','worker-f','filled','{}'::jsonb);
    RAISE EXCEPTION 'submission report accepted multiple linked cases';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  UPDATE public.automation_jobs SET input_refs='[
    {"entity_type":"submission_case","entity_id":"40000000-0000-0000-0000-000000000005"}
  ]'::jsonb WHERE id='a0000000-0000-0000-0000-000000000001';
END $test$;
RESET ROLE;



SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $$
BEGIN
  BEGIN UPDATE public.job_applications SET execution_state='receipt_detected' WHERE id='30000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged application receipt state unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.job_applications SET execution_state='receipt_candidate' WHERE id='30000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged application receipt candidate unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.job_applications SET execution_last_report='{"forged":true}'::jsonb WHERE id='30000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged application report unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.job_applications SET submission_reference='forged-reference' WHERE id='30000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged application receipt unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.velora_submission_cases SET status='submitted' WHERE id='40000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged case status unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.velora_submission_cases SET status='receipt_candidate' WHERE id='40000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged case receipt candidate unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN UPDATE public.velora_submission_cases SET submission_reference='forged-reference' WHERE id='40000000-0000-0000-0000-000000000001'; RAISE EXCEPTION 'forged case receipt unexpectedly succeeded'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.velora_report_browser_application_task('50000000-0000-0000-0000-000000000001','worker-a','{}'::jsonb,'receipt_detected'); RAISE EXCEPTION 'browser RPC accepted receipt_detected'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM public.velora_report_submission_task('60000000-0000-0000-0000-000000000001','worker-b','receipt_detected','{}'::jsonb); RAISE EXCEPTION 'submission RPC accepted receipt_detected'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;

DO $$
DECLARE result jsonb;
BEGIN
  result:=public.velora_report_browser_application_task('50000000-0000-0000-0000-000000000001','worker-a',
    '{"confirmation_reference":"candidate-123"}'::jsonb,'receipt_candidate');
  IF result->>'receipt_verified'<>'false' THEN RAISE EXCEPTION 'browser receipt candidate was not marked unverified'; END IF;
  IF (SELECT execution_state FROM public.job_applications WHERE id='30000000-0000-0000-0000-000000000001')<>'receipt_candidate' THEN RAISE EXCEPTION 'browser candidate state not persisted'; END IF;
  IF (SELECT status FROM public.job_applications WHERE id='30000000-0000-0000-0000-000000000001')<>'Ready for review' THEN RAISE EXCEPTION 'browser report marked application submitted'; END IF;
END $$;
DO $submission_candidate$
DECLARE result jsonb;
BEGIN
  result:=public.velora_report_submission_task('60000000-0000-0000-0000-000000000001','worker-b','receipt_candidate',
    '{"confirmation_reference":"candidate-456"}'::jsonb);
  IF result->>'receipt_verified'<>'false' THEN RAISE EXCEPTION 'submission receipt candidate was not marked unverified'; END IF;
  IF (SELECT status FROM public.velora_submission_cases WHERE id='40000000-0000-0000-0000-000000000001')<>'receipt_candidate' THEN RAISE EXCEPTION 'submission candidate status not persisted'; END IF;
END $submission_candidate$;

-- Simulate a later SECURITY DEFINER source-sync upsert (function owner postgres).
RESET ROLE;
UPDATE public.velora_submission_cases SET status='ready_for_review'
  WHERE id='40000000-0000-0000-0000-000000000001';
DO $sync_preservation$
BEGIN
  IF (SELECT status FROM public.velora_submission_cases WHERE id='40000000-0000-0000-0000-000000000001')<>'receipt_candidate' THEN
    RAISE EXCEPTION 'repeat sync downgraded receipt_candidate';
  END IF;
END
$sync_preservation$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);

-- A second workspace member cannot attest submission for another user's case.
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
DO $handoff_denial$
BEGIN
  BEGIN
    PERFORM public.velora_confirm_submission_case_handoff(
      '40000000-0000-0000-0000-000000000001',true,'candidate-456',
      'https://portal.example/confirmation',
      'I personally confirmed the official portal accepted this submission.'
    );
    RAISE EXCEPTION 'non-owner confirmed a submission case they do not own';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$handoff_denial$;

-- The case creator can explicitly confirm a real portal handoff, but the
-- resulting receipt remains user-attested rather than provider-verified.
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $handoff_success$
DECLARE result jsonb;
BEGIN
  result:=public.velora_confirm_submission_case_handoff(
    '40000000-0000-0000-0000-000000000001',true,'candidate-456',
    'https://portal.example/confirmation',
    'I personally confirmed the official portal accepted this submission.'
  );
  IF result->>'status'<>'submitted' OR result->>'human_confirmed_submission'<>'true'
     OR result->>'receipt_verified'<>'false' THEN
    RAISE EXCEPTION 'human handoff did not preserve unverified receipt semantics: %',result;
  END IF;
  IF (SELECT status FROM public.velora_submission_cases WHERE id='40000000-0000-0000-0000-000000000001')<>'submitted' THEN
    RAISE EXCEPTION 'human-confirmed submission status was not persisted';
  END IF;
  IF (SELECT execution_report->>'receipt_independently_verified' FROM public.velora_submission_cases WHERE id='40000000-0000-0000-0000-000000000001')<>'false' THEN
    RAISE EXCEPTION 'human attestation was incorrectly represented as provider verification';
  END IF;
  IF (SELECT status FROM public.automation_jobs WHERE id='60000000-0000-0000-0000-000000000001')<>'completed' THEN
    RAISE EXCEPTION 'submission queue job was not completed after explicit handoff';
  END IF;
  IF (SELECT details ? 'confirmation_url' FROM public.automation_job_events WHERE event_type='human_confirmed_submission') THEN
    RAISE EXCEPTION 'full confirmation URL was duplicated into audit event details';
  END IF;
  IF (SELECT details->>'confirmation_url_present' FROM public.automation_job_events WHERE event_type='human_confirmed_submission')<>'true' THEN
    RAISE EXCEPTION 'audit event did not preserve the confirmation URL presence flag';
  END IF;
END
$handoff_success$;

-- Legacy portal-confirmation RPC remains functional through a narrowly scoped
-- SECURITY DEFINER path, while direct authenticated evidence writes stay blocked.
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000002',false);
DO $legacy_handoff_denial$
BEGIN
  BEGIN
    PERFORM public.velora_confirm_portal_submission(
      '30000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001',
      'not-owner','https://portal.example/not-owner'
    );
    RAISE EXCEPTION 'non-owner confirmed another user application';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  -- Switch to the application creator so the next assertion reaches the
  -- inactive-handoff guard instead of failing the earlier creator check.
  PERFORM set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
  BEGIN
    PERFORM public.velora_confirm_portal_submission(
      '30000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000002',
      'inactive-handoff','https://portal.example/inactive'
    );
    RAISE EXCEPTION 'inactive portal handoff was accepted';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END
$legacy_handoff_denial$;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $legacy_handoff_success$
DECLARE result jsonb; handoff_state text; app_status text; provider_verified text;
BEGIN
  result:=public.velora_confirm_portal_submission(
    '30000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001',
    'portal-ref-789','https://portal.example/receipt'
  );
  IF result->>'status'<>'Submitted' OR result->>'idempotent'<>'false' THEN
    RAISE EXCEPTION 'creator portal confirmation failed: %',result;
  END IF;
  SELECT state,evidence->>'provider_delivery_independently_verified'
    INTO handoff_state,provider_verified
    FROM public.velora_application_portal_handoffs
    WHERE id='90000000-0000-0000-0000-000000000001';
  SELECT status INTO app_status FROM public.job_applications
    WHERE id='30000000-0000-0000-0000-000000000001';
  IF handoff_state<>'completed' OR app_status<>'Submitted' OR provider_verified<>'false' THEN
    RAISE EXCEPTION 'portal handoff did not preserve human-attested, unverified state';
  END IF;
  result:=public.velora_confirm_portal_submission(
    '30000000-0000-0000-0000-000000000001','90000000-0000-0000-0000-000000000001',
    'portal-ref-789','https://portal.example/receipt'
  );
  IF result->>'idempotent'<>'true' THEN RAISE EXCEPTION 'identical portal confirmation was not idempotent'; END IF;
END
$legacy_handoff_success$;
DO $legacy_direct_write_denial$
BEGIN
  BEGIN
    UPDATE public.job_applications SET submission_reference='direct-forgery'
    WHERE id='30000000-0000-0000-0000-000000000001';
    RAISE EXCEPTION 'direct authenticated evidence update unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT submission_reference FROM public.job_applications
      WHERE id='30000000-0000-0000-0000-000000000001')<>'portal-ref-789' THEN
    RAISE EXCEPTION 'direct authenticated update changed portal evidence';
  END IF;
END
$legacy_direct_write_denial$;


-- Seed a legitimately submitted job-application row as the database owner,
-- then prove authenticated callers cannot replace its receipt evidence.
RESET ROLE;
UPDATE public.job_applications
SET status='Submitted',submitted_at=now(),submission_reference='trusted-reference'
WHERE id='30000000-0000-0000-0000-000000000001';
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',false);
DO $immutable_submitted_evidence$
BEGIN
  BEGIN
    UPDATE public.job_applications SET submission_reference='tampered-after-submit'
    WHERE id='30000000-0000-0000-0000-000000000001';
    RAISE EXCEPTION 'submitted application evidence mutation unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT submission_reference FROM public.job_applications WHERE id='30000000-0000-0000-0000-000000000001')<>'trusted-reference' THEN
    RAISE EXCEPTION 'submitted application evidence changed';
  END IF;
END
$immutable_submitted_evidence$;

RESET ROLE;
SELECT 'receipt candidate integrity integration tests passed' AS result;
