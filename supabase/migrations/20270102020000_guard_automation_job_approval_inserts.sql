-- Prevent API clients from inserting pre-approved or execution-family automation jobs.
-- The authenticated claim RPCs are SECURITY DEFINER and execute as their trusted owner;
-- ordinary API roles must not be able to manufacture approval stamps or execution tasks.

BEGIN;

CREATE OR REPLACE FUNCTION private.guard_automation_job_client_approval()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  IF current_user IN ('anon', 'authenticated', 'service_role') THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL THEN
        RAISE insufficient_privilege
          USING MESSAGE = 'Approval stamps can only be written by the trusted owner-approval RPC';
      END IF;

      IF coalesce(NEW.task_family, '') IN ('application_submission', 'submission_execution') THEN
        RAISE insufficient_privilege
          USING MESSAGE = 'Application execution tasks must be created by the trusted claim RPC';
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE insufficient_privilege
          USING MESSAGE = 'Approval stamps can only be written by the trusted owner-approval RPC';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION private.guard_automation_job_client_approval()
  FROM PUBLIC, anon, authenticated, service_role;

DROP TRIGGER IF EXISTS guard_automation_job_client_approval
  ON public.automation_jobs;
CREATE TRIGGER guard_automation_job_client_approval
BEFORE INSERT OR UPDATE ON public.automation_jobs
FOR EACH ROW
EXECUTE FUNCTION private.guard_automation_job_client_approval();

COMMENT ON FUNCTION private.guard_automation_job_client_approval() IS
  'Blocks API-role insertion of forged approval stamps and direct creation of application execution task families. Trusted SECURITY DEFINER claim/approval RPCs run as the database owner.';

COMMIT;
