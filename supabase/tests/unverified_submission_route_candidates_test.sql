\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;
ALTER ROLE service_role BYPASSRLS;

CREATE TABLE public.job_applications (
  id uuid PRIMARY KEY,
  verified_submission_url text,
  submission_route_verified boolean NOT NULL DEFAULT false,
  submission_route_verified_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.velora_submission_cases (
  id uuid PRIMARY KEY,
  verified_submission_url text,
  submission_route_verified boolean NOT NULL DEFAULT false,
  route_verified_at timestamptz
);
ALTER TABLE public.job_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.velora_submission_cases ENABLE ROW LEVEL SECURITY;

CREATE POLICY job_applications_authenticated_select ON public.job_applications
  FOR SELECT TO authenticated USING (true);
CREATE POLICY job_applications_authenticated_update ON public.job_applications
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);
CREATE POLICY submission_cases_authenticated_select ON public.velora_submission_cases
  FOR SELECT TO authenticated USING (true);
CREATE POLICY submission_cases_authenticated_update ON public.velora_submission_cases
  FOR UPDATE TO authenticated USING (true) WITH CHECK (true);

INSERT INTO public.job_applications(id,verified_submission_url,submission_route_verified,submission_route_verified_at)
VALUES ('11111111-1111-4111-8111-111111111111','https://employer.example/apply',true,now());
INSERT INTO public.velora_submission_cases(id,verified_submission_url,submission_route_verified,route_verified_at)
VALUES ('22222222-2222-4222-8222-222222222222','https://supplier.example/bid',true,now());

GRANT SELECT,UPDATE ON public.job_applications,public.velora_submission_cases TO authenticated,service_role;
\i supabase/migrations/20270101140000_independent_submission_route_verification.sql

SELECT 1 / ((SELECT candidate_submission_url='https://employer.example/apply'
  AND verified_submission_url IS NULL AND submission_route_verified=false
  AND submission_route_verified_at IS NULL FROM public.job_applications
  WHERE id='11111111-1111-4111-8111-111111111111')::int);
SELECT 1 / ((SELECT candidate_submission_url='https://supplier.example/bid'
  AND verified_submission_url IS NULL AND submission_route_verified=false
  AND route_verified_at IS NULL FROM public.velora_submission_cases
  WHERE id='22222222-2222-4222-8222-222222222222')::int);

SELECT 1 / (NOT pg_has_role('authenticated','velora_route_verifier','MEMBER'))::int;
SELECT 1 / (NOT pg_has_role('service_role','velora_route_verifier','MEMBER'))::int;
SELECT 1 / has_column_privilege('velora_route_verifier','public.job_applications','verified_submission_url','UPDATE')::int;
SELECT 1 / has_column_privilege('velora_route_verifier','public.velora_submission_cases','route_verified_at','UPDATE')::int;

SET ROLE authenticated;
UPDATE public.job_applications
  SET candidate_submission_url='https://new-employer.example/apply'
  WHERE id='11111111-1111-4111-8111-111111111111';
DO $authenticated_denied$
BEGIN
  BEGIN
    UPDATE public.job_applications
      SET verified_submission_url='https://forged.example/apply',
          submission_route_verified=true,
          submission_route_verified_at=now()
    WHERE id='11111111-1111-4111-8111-111111111111';
    RAISE EXCEPTION 'authenticated user unexpectedly self-verified a route';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$authenticated_denied$;
RESET ROLE;

SET ROLE service_role;
DO $service_denied$
BEGIN
  BEGIN
    UPDATE public.velora_submission_cases
      SET verified_submission_url='https://forged.example/bid',
          submission_route_verified=true,
          route_verified_at=now()
    WHERE id='22222222-2222-4222-8222-222222222222';
    RAISE EXCEPTION 'service_role unexpectedly self-verified a route';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$service_denied$;
RESET ROLE;

SET ROLE velora_route_verifier;
UPDATE public.job_applications
SET verified_submission_url='https://employer.example/apply',
    submission_route_verified=true,submission_route_verified_at=now()
WHERE id='11111111-1111-4111-8111-111111111111';
UPDATE public.velora_submission_cases
SET verified_submission_url='https://supplier.example/bid',
    submission_route_verified=true,route_verified_at=now()
WHERE id='22222222-2222-4222-8222-222222222222';
RESET ROLE;

SELECT 1 / ((SELECT submission_route_verified AND verified_submission_url='https://employer.example/apply'
  AND submission_route_verified_at IS NOT NULL FROM public.job_applications
  WHERE id='11111111-1111-4111-8111-111111111111')::int);
SELECT 1 / ((SELECT submission_route_verified AND verified_submission_url='https://supplier.example/bid'
  AND route_verified_at IS NOT NULL FROM public.velora_submission_cases
  WHERE id='22222222-2222-4222-8222-222222222222')::int);
