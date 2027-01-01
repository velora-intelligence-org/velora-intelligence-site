-- Candidate URLs are user-provided evidence, never independently verified routes.
-- No route-verifier service or automatic submission capability is enabled here.
ALTER TABLE public.job_applications
  ADD COLUMN IF NOT EXISTS candidate_submission_url text;
ALTER TABLE public.velora_submission_cases
  ADD COLUMN IF NOT EXISTS candidate_submission_url text;

DO $constraints$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.job_applications'::regclass
      AND conname='job_applications_candidate_submission_url_https'
  ) THEN
    ALTER TABLE public.job_applications
      ADD CONSTRAINT job_applications_candidate_submission_url_https
      CHECK (candidate_submission_url IS NULL OR candidate_submission_url ~* '^https://') NOT VALID;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid='public.velora_submission_cases'::regclass
      AND conname='velora_submission_cases_candidate_submission_url_https'
  ) THEN
    ALTER TABLE public.velora_submission_cases
      ADD CONSTRAINT velora_submission_cases_candidate_submission_url_https
      CHECK (candidate_submission_url IS NULL OR candidate_submission_url ~* '^https://') NOT VALID;
  END IF;
END
$constraints$;
ALTER TABLE public.job_applications VALIDATE CONSTRAINT job_applications_candidate_submission_url_https;
ALTER TABLE public.velora_submission_cases VALIDATE CONSTRAINT velora_submission_cases_candidate_submission_url_https;

-- Existing owner-entered "verified" values have no independent verifier evidence.
-- Preserve the entered URL as a candidate and revoke its trusted status.
UPDATE public.job_applications
SET candidate_submission_url=COALESCE(candidate_submission_url,verified_submission_url),
    verified_submission_url=NULL,
    submission_route_verified=false,
    submission_route_verified_at=NULL,
    updated_at=now()
WHERE verified_submission_url IS NOT NULL OR submission_route_verified IS TRUE;

UPDATE public.velora_submission_cases
SET candidate_submission_url=COALESCE(candidate_submission_url,verified_submission_url),
    verified_submission_url=NULL,
    submission_route_verified=false,
    route_verified_at=NULL
WHERE verified_submission_url IS NOT NULL OR submission_route_verified IS TRUE;

DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_route_verifier') THEN
    CREATE ROLE velora_route_verifier NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
  END IF;
END
$role$;
ALTER ROLE velora_route_verifier NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
REVOKE velora_route_verifier FROM service_role,authenticated,anon;
REVOKE service_role,authenticated,anon FROM velora_route_verifier;

GRANT USAGE ON SCHEMA public TO velora_route_verifier;
GRANT SELECT(id,candidate_submission_url) ON public.job_applications,public.velora_submission_cases TO velora_route_verifier;
GRANT UPDATE(verified_submission_url,submission_route_verified,submission_route_verified_at)
  ON public.job_applications TO velora_route_verifier;
GRANT UPDATE(verified_submission_url,submission_route_verified,route_verified_at)
  ON public.velora_submission_cases TO velora_route_verifier;

-- RLS is already enabled on both application tables. These policies are
-- available only to the isolated NOLOGIN role; API roles cannot assume it.
DROP POLICY IF EXISTS job_applications_route_verifier_select ON public.job_applications;
CREATE POLICY job_applications_route_verifier_select
  ON public.job_applications FOR SELECT TO velora_route_verifier USING (true);
DROP POLICY IF EXISTS job_applications_route_verifier_update ON public.job_applications;
CREATE POLICY job_applications_route_verifier_update
  ON public.job_applications FOR UPDATE TO velora_route_verifier
  USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS velora_submission_cases_route_verifier_select ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_route_verifier_select
  ON public.velora_submission_cases FOR SELECT TO velora_route_verifier USING (true);
DROP POLICY IF EXISTS velora_submission_cases_route_verifier_update ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_route_verifier_update
  ON public.velora_submission_cases FOR UPDATE TO velora_route_verifier
  USING (true) WITH CHECK (true);

CREATE OR REPLACE FUNCTION public.guard_independent_submission_route_verification()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $function$
DECLARE
  v_new jsonb:=to_jsonb(NEW);
  v_old jsonb:=CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
  v_new_verified boolean:=COALESCE((v_new->>'submission_route_verified')::boolean,false);
  v_old_verified boolean:=COALESCE((v_old->>'submission_route_verified')::boolean,false);
  v_new_url text:=NULLIF(v_new->>'verified_submission_url','');
  v_old_url text:=NULLIF(v_old->>'verified_submission_url','');
  v_new_at text:=NULLIF(v_new->>TG_ARGV[0],'');
  v_old_at text:=NULLIF(v_old->>TG_ARGV[0],'');
BEGIN
  IF current_user<>'velora_route_verifier'
     AND (
       (v_new_url IS DISTINCT FROM v_old_url AND v_new_url IS NOT NULL)
       OR (v_new_at IS DISTINCT FROM v_old_at AND v_new_at IS NOT NULL)
       OR (v_new_verified IS DISTINCT FROM v_old_verified AND v_new_verified)
     ) THEN
    RAISE EXCEPTION 'Only an independently authenticated route verifier can set or change a verified application route.'
      USING ERRCODE='42501';
  END IF;

  IF v_new_verified AND (
    v_new_url IS NULL OR v_new_url !~* '^https://'
    OR v_new_at IS NULL
  ) THEN
    RAISE EXCEPTION 'A verified route requires an HTTPS URL and verifier timestamp.'
      USING ERRCODE='22023';
  END IF;

  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.guard_independent_submission_route_verification()
  FROM PUBLIC,anon,authenticated,service_role;

DROP TRIGGER IF EXISTS guard_job_application_submission_route_verification ON public.job_applications;
CREATE TRIGGER guard_job_application_submission_route_verification
BEFORE INSERT OR UPDATE ON public.job_applications
FOR EACH ROW EXECUTE FUNCTION public.guard_independent_submission_route_verification('submission_route_verified_at');

DROP TRIGGER IF EXISTS guard_submission_case_route_verification ON public.velora_submission_cases;
CREATE TRIGGER guard_submission_case_route_verification
BEFORE INSERT OR UPDATE ON public.velora_submission_cases
FOR EACH ROW EXECUTE FUNCTION public.guard_independent_submission_route_verification('route_verified_at');

COMMENT ON ROLE velora_route_verifier IS
  'NOLOGIN isolated route-verification identity. API roles cannot assume it; no verifier service is enabled by this migration.';
COMMENT ON FUNCTION public.guard_independent_submission_route_verification() IS
  'Blocks client/service-role self-certification of application routes; only an isolated verifier principal may set verified route fields.';
