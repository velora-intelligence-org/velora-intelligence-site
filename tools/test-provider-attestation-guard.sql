\set ON_ERROR_STOP on
BEGIN;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;

CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
GRANT USAGE ON SCHEMA auth TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated, service_role;
GRANT USAGE ON SCHEMA public TO authenticated, service_role;

CREATE TABLE public.job_applications(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  created_by uuid NOT NULL,
  role_title text NOT NULL,
  portal_provider text,
  verified_submission_url text,
  submission_route_verified boolean NOT NULL DEFAULT false,
  adapter_verified boolean NOT NULL DEFAULT false,
  adapter_verified_at timestamptz,
  adapter_verification_evidence jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE public.velora_submission_cases(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  created_by uuid NOT NULL,
  title text NOT NULL,
  portal_provider text,
  verified_submission_url text,
  submission_route_verified boolean NOT NULL DEFAULT false,
  adapter_verified boolean NOT NULL DEFAULT false,
  adapter_verified_at timestamptz,
  adapter_verification_evidence jsonb NOT NULL DEFAULT '{}'::jsonb
);

ALTER TABLE public.job_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.velora_submission_cases ENABLE ROW LEVEL SECURITY;
CREATE POLICY job_applications_owner_insert ON public.job_applications
  FOR INSERT TO authenticated WITH CHECK (created_by=auth.uid());
CREATE POLICY job_applications_owner_select ON public.job_applications
  FOR SELECT TO authenticated USING (created_by=auth.uid());
CREATE POLICY job_applications_owner_update ON public.job_applications
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY submission_cases_owner_insert ON public.velora_submission_cases
  FOR INSERT TO authenticated WITH CHECK (created_by=auth.uid());
CREATE POLICY submission_cases_owner_select ON public.velora_submission_cases
  FOR SELECT TO authenticated USING (created_by=auth.uid());
CREATE POLICY submission_cases_owner_update ON public.velora_submission_cases
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);

GRANT SELECT,INSERT,UPDATE ON public.job_applications TO authenticated;
GRANT SELECT,UPDATE ON public.job_applications TO service_role;
GRANT SELECT,INSERT,UPDATE ON public.velora_submission_cases TO authenticated;
GRANT SELECT,UPDATE ON public.velora_submission_cases TO service_role;

\ir ../supabase/migrations/20270102030000_guard_client_provider_attestation.sql

INSERT INTO public.job_applications(id,organization_id,created_by,role_title)
VALUES ('11111111-1111-4111-8111-111111111111','22222222-2222-4222-8222-222222222222',
        '33333333-3333-4333-8333-333333333333','Owner-created application');
INSERT INTO public.velora_submission_cases(id,organization_id,created_by,title)
VALUES ('55555555-5555-4555-8555-555555555555','22222222-2222-4222-8222-222222222222',
        '33333333-3333-4333-8333-333333333333','Owner-created submission case');

SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
SET ROLE authenticated;

DO $client_insert$
BEGIN
  BEGIN
    INSERT INTO public.job_applications(
      id,organization_id,created_by,role_title,adapter_verified,adapter_verified_at,adapter_verification_evidence
    ) VALUES (
      '44444444-4444-4444-8444-444444444444','22222222-2222-4222-8222-222222222222',
      '33333333-3333-4333-8333-333333333333','Forged adapter',true,now(),
      '{"adapter_test_result":"passed","automation_permission":{"status":"permitted"}}'::jsonb
    );
    RAISE EXCEPTION 'Authenticated client inserted provider adapter attestation';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$client_insert$;

DO $case_client_insert$
BEGIN
  BEGIN
    INSERT INTO public.velora_submission_cases(
      id,organization_id,created_by,title,adapter_verified,adapter_verified_at,adapter_verification_evidence
    ) VALUES (
      '66666666-6666-4666-8666-666666666666','22222222-2222-4222-8222-222222222222',
      '33333333-3333-4333-8333-333333333333','Forged submission adapter',true,now(),
      '{"adapter_test_result":"passed"}'::jsonb
    );
    RAISE EXCEPTION 'Authenticated client inserted submission-case adapter attestation';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$case_client_insert$;

-- Ordinary applicant-owned records with default unverified fields remain insertable.
INSERT INTO public.job_applications(organization_id,created_by,role_title)
VALUES ('22222222-2222-4222-8222-222222222222',
        '33333333-3333-4333-8333-333333333333','Ordinary unverified application');

DO $client_update$
BEGIN
  BEGIN
    UPDATE public.job_applications
    SET adapter_verified=true,
        adapter_verified_at=now(),
        adapter_verification_evidence='{"adapter_test_result":"passed"}'::jsonb
    WHERE id='11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'Authenticated client self-attested an adapter';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  BEGIN
    UPDATE public.job_applications
    SET created_by='44444444-4444-4444-8444-444444444444'
    WHERE id='11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'Authenticated client changed application creator';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  UPDATE public.job_applications
  SET role_title='Ordinary user edit remains permitted'
  WHERE id='11111111-1111-4111-8111-111111111111';

  BEGIN
    UPDATE public.velora_submission_cases
    SET adapter_verified=true,
        adapter_verified_at=now(),
        adapter_verification_evidence='{"adapter_test_result":"passed"}'::jsonb
    WHERE id='55555555-5555-4555-8555-555555555555';
    RAISE EXCEPTION 'Authenticated client self-attested a submission-case adapter';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  INSERT INTO public.velora_submission_cases(organization_id,created_by,title)
  VALUES ('22222222-2222-4222-8222-222222222222',
          '33333333-3333-4333-8333-333333333333','Ordinary unverified submission case');
END
$client_update$;
RESET ROLE;

-- The generic service role is not the provider-attestor identity either.
SET ROLE service_role;
DO $service_role$
BEGIN
  BEGIN
    UPDATE public.job_applications
    SET adapter_verified=true,
        adapter_verified_at=now(),
        adapter_verification_evidence='{"adapter_test_result":"passed"}'::jsonb
    WHERE id='11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'Generic service_role self-attested an adapter';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$service_role$;
DO $service_role_case$
BEGIN
  BEGIN
    UPDATE public.velora_submission_cases
    SET adapter_verified=true,
        adapter_verified_at=now(),
        adapter_verification_evidence='{"adapter_test_result":"passed"}'::jsonb
    WHERE id='55555555-5555-4555-8555-555555555555';
    RAISE EXCEPTION 'Generic service_role self-attested a submission case';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$service_role_case$;
RESET ROLE;

DO $role_boundary$
BEGIN
  IF (SELECT rolcanlogin FROM pg_roles WHERE rolname='velora_provider_attestor') IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'Provider attestor role must remain NOLOGIN';
  END IF;
  IF pg_has_role('authenticated','velora_provider_attestor','MEMBER')
     OR pg_has_role('service_role','velora_provider_attestor','MEMBER')
     OR pg_has_role('anon','velora_provider_attestor','MEMBER') THEN
    RAISE EXCEPTION 'An API role can assume the provider attestor role';
  END IF;
  IF has_table_privilege('velora_provider_attestor','public.job_applications','INSERT')
     OR has_table_privilege('velora_provider_attestor','public.velora_submission_cases','INSERT') THEN
    RAISE EXCEPTION 'Provider attestor must not be able to create application or submission-case rows';
  END IF;
  IF NOT has_column_privilege('velora_provider_attestor','public.job_applications','adapter_verified','UPDATE')
     OR NOT has_column_privilege('velora_provider_attestor','public.job_applications','adapter_verification_evidence','UPDATE')
     OR has_column_privilege('velora_provider_attestor','public.job_applications','role_title','UPDATE')
     OR NOT has_column_privilege('velora_provider_attestor','public.velora_submission_cases','adapter_verified','UPDATE')
     OR NOT has_column_privilege('velora_provider_attestor','public.velora_submission_cases','adapter_verification_evidence','UPDATE')
     OR has_column_privilege('velora_provider_attestor','public.velora_submission_cases','title','UPDATE') THEN
    RAISE EXCEPTION 'Provider attestor column grants are not narrow';
  END IF;
END
$role_boundary$;

-- The isolated dedicated role can write only the adapter-attestation columns.
SET ROLE velora_provider_attestor;
UPDATE public.job_applications
SET adapter_verified=true,
    adapter_verified_at=now(),
    adapter_verification_evidence='{"adapter_test_result":"passed","provider_key":"greenhouse"}'::jsonb
WHERE id='11111111-1111-4111-8111-111111111111';
UPDATE public.velora_submission_cases
SET adapter_verified=true,
    adapter_verified_at=now(),
    adapter_verification_evidence='{"adapter_test_result":"passed","provider_key":"greenhouse"}'::jsonb
WHERE id='55555555-5555-4555-8555-555555555555';
RESET ROLE;

DO $attestor_content_guard$
BEGIN
  IF (SELECT adapter_verified FROM public.job_applications WHERE id='11111111-1111-4111-8111-111111111111') IS NOT TRUE
     OR (SELECT adapter_verified FROM public.velora_submission_cases WHERE id='55555555-5555-4555-8555-555555555555') IS NOT TRUE THEN
    RAISE EXCEPTION 'Dedicated provider attestor could not set adapter evidence on both application record types';
  END IF;
END
$attestor_content_guard$;

-- Even if an unrelated column grant is accidentally broadened, the trigger
-- still prevents the attestor from changing applicant content.
GRANT UPDATE(role_title) ON public.job_applications TO velora_provider_attestor;
GRANT UPDATE(title) ON public.velora_submission_cases TO velora_provider_attestor;
SET ROLE velora_provider_attestor;
DO $attestor_scope$
BEGIN
  BEGIN
    UPDATE public.job_applications
    SET adapter_verified=false, role_title='Attestor must not edit applicant content'
    WHERE id='11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'Provider attestor changed applicant content';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    UPDATE public.velora_submission_cases
    SET adapter_verified=false, title='Attestor must not edit submission case content'
    WHERE id='55555555-5555-4555-8555-555555555555';
    RAISE EXCEPTION 'Provider attestor changed submission case content';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$attestor_scope$;
RESET ROLE;
REVOKE UPDATE(role_title) ON public.job_applications FROM velora_provider_attestor;
REVOKE UPDATE(title) ON public.velora_submission_cases FROM velora_provider_attestor;

-- Authenticated users may safely revoke/clear a stale adapter attestation.
SET ROLE authenticated;
UPDATE public.job_applications
SET adapter_verified=false,
    adapter_verified_at=NULL,
    adapter_verification_evidence='{}'::jsonb
WHERE id='11111111-1111-4111-8111-111111111111';
UPDATE public.velora_submission_cases
SET adapter_verified=false,
    adapter_verified_at=NULL,
    adapter_verification_evidence='{}'::jsonb
WHERE id='55555555-5555-4555-8555-555555555555';
RESET ROLE;

DO $revocation$
BEGIN
  IF (SELECT adapter_verified FROM public.job_applications WHERE id='11111111-1111-4111-8111-111111111111') IS NOT FALSE
     OR (SELECT adapter_verification_evidence FROM public.job_applications WHERE id='11111111-1111-4111-8111-111111111111') <> '{}'::jsonb
     OR (SELECT adapter_verified FROM public.velora_submission_cases WHERE id='55555555-5555-4555-8555-555555555555') IS NOT FALSE
     OR (SELECT adapter_verification_evidence FROM public.velora_submission_cases WHERE id='55555555-5555-4555-8555-555555555555') <> '{}'::jsonb THEN
    RAISE EXCEPTION 'Safe user-side adapter attestation revocation did not succeed';
  END IF;
END
$revocation$;

ROLLBACK;
SELECT 'PROVIDER_ATTESTATION_GUARD_TESTS_PASSED' AS result;
