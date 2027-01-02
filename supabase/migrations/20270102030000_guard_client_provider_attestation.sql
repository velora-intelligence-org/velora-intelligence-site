-- Mutable application JSON is not provider permission.
-- Only a dedicated, unprovisioned NOLOGIN attestor may set adapter verification on job applications and submission cases.
-- API roles may revoke/clear stale adapter evidence, but cannot create or rewrite it.

BEGIN;

DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_provider_attestor') THEN
    CREATE ROLE velora_provider_attestor NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
  END IF;
END
$role$;

ALTER ROLE velora_provider_attestor
  NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
REVOKE velora_provider_attestor FROM anon, authenticated, service_role;
REVOKE anon, authenticated, service_role FROM velora_provider_attestor;

GRANT USAGE ON SCHEMA public TO velora_provider_attestor;
GRANT SELECT(id,organization_id,created_by,verified_submission_url,submission_route_verified,portal_provider)
  ON public.job_applications TO velora_provider_attestor;
GRANT UPDATE(adapter_verified,adapter_verified_at,adapter_verification_evidence)
  ON public.job_applications TO velora_provider_attestor;
GRANT SELECT(id,organization_id,created_by,verified_submission_url,submission_route_verified,portal_provider)
  ON public.velora_submission_cases TO velora_provider_attestor;
GRANT UPDATE(adapter_verified,adapter_verified_at,adapter_verification_evidence)
  ON public.velora_submission_cases TO velora_provider_attestor;

DROP POLICY IF EXISTS job_applications_provider_attestor_select ON public.job_applications;
CREATE POLICY job_applications_provider_attestor_select
  ON public.job_applications FOR SELECT TO velora_provider_attestor USING (true);
DROP POLICY IF EXISTS job_applications_provider_attestor_update ON public.job_applications;
CREATE POLICY job_applications_provider_attestor_update
  ON public.job_applications FOR UPDATE TO velora_provider_attestor
  USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS velora_submission_cases_provider_attestor_select ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_provider_attestor_select
  ON public.velora_submission_cases FOR SELECT TO velora_provider_attestor USING (true);
DROP POLICY IF EXISTS velora_submission_cases_provider_attestor_update ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_provider_attestor_update
  ON public.velora_submission_cases FOR UPDATE TO velora_provider_attestor
  USING (true) WITH CHECK (true);

CREATE OR REPLACE FUNCTION private.guard_application_provider_attestation_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $function$
DECLARE
  v_adapter_columns text[] := ARRAY[
    'adapter_verified',
    'adapter_verified_at',
    'adapter_verification_evidence'
  ];
  v_new jsonb := to_jsonb(NEW);
  v_old jsonb := CASE WHEN TG_OP='UPDATE' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
  v_new_verified boolean := coalesce((v_new->>'adapter_verified')::boolean,false);
  v_old_verified boolean := coalesce((v_old->>'adapter_verified')::boolean,false);
  v_new_verified_at text := nullif(v_new->>'adapter_verified_at','');
  v_old_verified_at text := nullif(v_old->>'adapter_verified_at','');
  v_new_evidence jsonb := coalesce(v_new->'adapter_verification_evidence','{}'::jsonb);
  v_old_evidence jsonb := coalesce(v_old->'adapter_verification_evidence','{}'::jsonb);
BEGIN
  IF current_user='velora_provider_attestor' THEN
    IF TG_OP <> 'UPDATE' THEN
      RAISE insufficient_privilege
        USING MESSAGE='The provider attestor may update attestation fields only; it cannot insert application records';
    END IF;

    IF (v_new - v_adapter_columns) IS DISTINCT FROM (v_old - v_adapter_columns) THEN
      RAISE insufficient_privilege
        USING MESSAGE='The provider attestor cannot change applicant content, ownership, workspace, route or other application fields';
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP='INSERT' THEN
    IF v_new_verified
       OR v_new_verified_at IS NOT NULL
       OR v_new_evidence <> '{}'::jsonb THEN
      RAISE insufficient_privilege
        USING MESSAGE='Only the dedicated provider-attestor principal may create adapter verification evidence';
    END IF;
  ELSE
    IF NEW.organization_id IS DISTINCT FROM OLD.organization_id
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
      RAISE insufficient_privilege
        USING MESSAGE='Application ownership and workspace identity cannot be changed by API roles';
    END IF;

    IF (v_new_verified AND NOT v_old_verified)
       OR (v_new_verified_at IS NOT NULL AND v_new_verified_at IS DISTINCT FROM v_old_verified_at)
       OR (v_new_evidence <> '{}'::jsonb AND v_new_evidence IS DISTINCT FROM v_old_evidence) THEN
      RAISE insufficient_privilege
        USING MESSAGE='Only the dedicated provider-attestor principal may set or change adapter verification evidence';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.guard_application_provider_attestation_fields()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS guard_job_application_provider_attestation_fields
  ON public.job_applications;
CREATE TRIGGER guard_job_application_provider_attestation_fields
BEFORE INSERT OR UPDATE ON public.job_applications
FOR EACH ROW
EXECUTE FUNCTION private.guard_application_provider_attestation_fields();

DROP TRIGGER IF EXISTS guard_submission_case_provider_attestation_fields
  ON public.velora_submission_cases;
CREATE TRIGGER guard_submission_case_provider_attestation_fields
BEFORE INSERT OR UPDATE ON public.velora_submission_cases
FOR EACH ROW
EXECUTE FUNCTION private.guard_application_provider_attestation_fields();

COMMENT ON ROLE velora_provider_attestor IS
  'NOLOGIN isolated provider-attestation identity. No login, membership, credential or runtime is provisioned by this migration.';
COMMENT ON FUNCTION private.guard_application_provider_attestation_fields() IS
  'Prevents API-role self-attestation. The dedicated NOLOGIN provider-attestor may update only adapter verification columns on job applications and submission cases; it cannot mutate applicant or tenant data.';

COMMIT;
