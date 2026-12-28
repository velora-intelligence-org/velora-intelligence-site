-- Establish a non-spoofable database principal for submission-case approvals.
-- The executor is NOLOGIN, has no memberships, and owns only the atomic approval
-- function. A caller-settable custom GUC is deliberately NOT an authorization
-- signal: the trigger checks current_user, which changes only under this
-- SECURITY DEFINER function's owner context.
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_submission_approval_executor') THEN
    EXECUTE 'CREATE ROLE velora_submission_approval_executor NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS';
  END IF;
END;
$roles$;
ALTER ROLE velora_submission_approval_executor
  NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS;
DO $executor_membership$
DECLARE v_role_oid oid;
BEGIN
  SELECT oid INTO v_role_oid FROM pg_roles WHERE rolname='velora_submission_approval_executor';
  IF EXISTS (SELECT 1 FROM pg_auth_members WHERE roleid=v_role_oid OR member=v_role_oid) THEN
    RAISE EXCEPTION 'Approval executor role must have no role memberships';
  END IF;
END;
$executor_membership$;
GRANT USAGE ON SCHEMA public, auth TO velora_submission_approval_executor;
GRANT EXECUTE ON FUNCTION auth.uid() TO velora_submission_approval_executor;
GRANT SELECT ON public.automation_jobs TO velora_submission_approval_executor;
GRANT UPDATE (status,approved_by,approved_at,approval_reason,available_at,output,updated_at)
  ON public.automation_jobs TO velora_submission_approval_executor;
GRANT SELECT ON public.organizations,public.organization_members TO velora_submission_approval_executor;
GRANT SELECT ON public.velora_submission_cases TO velora_submission_approval_executor;
-- SELECT ... FOR UPDATE requires UPDATE privilege. This role is NOLOGIN and
-- has no membership grants; the only executable owner function below uses
-- this narrow column privilege solely to lock the case snapshot.
GRANT UPDATE (status) ON public.velora_submission_cases TO velora_submission_approval_executor;
GRANT INSERT (organization_id,job_id,actor_id,event_type,message,details)
  ON public.automation_job_events TO velora_submission_approval_executor;
GRANT CREATE ON SCHEMA public TO velora_submission_approval_executor;

CREATE OR REPLACE FUNCTION public.velora_decide_automation_job_approval(
  p_job_id uuid, p_approve boolean, p_reason text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_job public.automation_jobs%ROWTYPE;
  v_case public.velora_submission_cases%ROWTYPE;
  v_case_id uuid;
  v_case_snapshot_hash text;
  v_owner_id uuid;
  v_role text;
  v_status text;
  v_now timestamptz := now();
  v_reason text := left(coalesce(nullif(btrim(p_reason),''),'Rejected by workspace approver'),1000);
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='42501'; END IF;
  IF p_job_id IS NULL OR p_approve IS NULL THEN RAISE EXCEPTION 'Job and approval decision are required' USING errcode='22023'; END IF;

  SELECT * INTO v_job FROM public.automation_jobs WHERE id=p_job_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Automation task not found' USING errcode='42501'; END IF;
  IF v_job.status NOT IN ('waiting_human','queued') OR v_job.requires_human_approval IS NOT TRUE THEN
    RAISE EXCEPTION 'Task is not awaiting human approval' USING errcode='40001';
  END IF;
  IF v_job.task_family IS DISTINCT FROM 'submission_execution' THEN
    RAISE EXCEPTION 'Approval RPC is restricted to submission execution tasks' USING errcode='42501';
  END IF;

  IF p_approve THEN
    IF (SELECT count(*) FROM jsonb_array_elements(v_job.input_refs) x
        WHERE x->>'entity_type'='submission_case') <> 1 THEN
      RAISE EXCEPTION 'Submission task must reference exactly one case' USING errcode='22023';
    END IF;
    SELECT (x->>'entity_id')::uuid INTO v_case_id
    FROM jsonb_array_elements(v_job.input_refs) x
    WHERE x->>'entity_type'='submission_case' LIMIT 1;
    SELECT * INTO v_case FROM public.velora_submission_cases c
    WHERE c.id=v_case_id AND c.organization_id=v_job.organization_id
      AND c.created_by=v_job.created_by FOR UPDATE;
    IF NOT FOUND OR v_case.status NOT IN ('queued','ready_for_review')
       OR v_case.submission_route_verified IS NOT TRUE
       OR v_case.verified_submission_url IS NULL THEN
      RAISE EXCEPTION 'Submission case is no longer eligible for approval' USING errcode='40001';
    END IF;
    v_case_snapshot_hash := encode(
      pg_catalog.sha256(convert_to(
        (to_jsonb(v_case)-ARRAY['status','execution_job_id','execution_report','execution_error',
          'submitted_at','submission_reference','submission_evidence_url'])::text,'UTF8'
      )),'hex'
    );
    IF v_job.status='queued' AND (
      NOT p_approve OR
      v_job.output->>'approval_case_snapshot_hash' IS NOT DISTINCT FROM v_case_snapshot_hash
    ) THEN
      RAISE EXCEPTION 'Queued task can only be re-approved after its case snapshot changes' USING errcode='40001';
    END IF;
  END IF;

  SELECT o.owner_id,m.role INTO v_owner_id,v_role
  FROM public.organizations o
  LEFT JOIN public.organization_members m
    ON m.organization_id=o.id AND m.user_id=v_actor
  WHERE o.id=v_job.organization_id;
  IF NOT FOUND OR (v_owner_id IS DISTINCT FROM v_actor
      AND lower(coalesce(v_role,'')) NOT IN ('owner','admin')) THEN
    RAISE EXCEPTION 'Workspace owner or administrator permission required' USING errcode='42501';
  END IF;

  v_status := CASE WHEN p_approve THEN 'queued' ELSE 'cancelled' END;
  UPDATE public.automation_jobs
  SET status=v_status,
      approved_by=CASE WHEN p_approve THEN v_actor ELSE NULL END,
      approved_at=CASE WHEN p_approve THEN v_now ELSE NULL END,
      approval_reason=CASE WHEN p_approve THEN approval_reason ELSE v_reason END,
      available_at=CASE WHEN p_approve THEN v_now ELSE available_at END,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object(
        'approval_decision',CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'approval_decided_at',v_now,'approval_decided_by',v_actor,
        'approval_case_id',CASE WHEN p_approve THEN v_case_id ELSE NULL END,
        'approval_case_snapshot_hash',CASE WHEN p_approve THEN v_case_snapshot_hash ELSE NULL END
      ),
      updated_at=v_now
  WHERE id=p_job_id AND requires_human_approval IS TRUE
    AND (status='waiting_human' OR (status='queued' AND p_approve
      AND output->>'approval_case_snapshot_hash' IS DISTINCT FROM v_case_snapshot_hash));
  IF NOT FOUND THEN RAISE EXCEPTION 'Task approval lost a concurrent state transition' USING errcode='40001'; END IF;

  INSERT INTO public.automation_job_events(
    organization_id,job_id,actor_id,event_type,message,details
  ) VALUES (
    v_job.organization_id,p_job_id,v_actor,
    CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    CASE WHEN p_approve THEN 'Human approval granted; task returned to queue'
      ELSE 'Human approval rejected; task cancelled' END,
    jsonb_build_object('reason',nullif(btrim(p_reason),''),'decision',v_status)
  );
  RETURN jsonb_build_object('ok',true,'status',v_status,'decided_at',v_now);
END;
$function$;

-- The trigger trusts only the effective role of the SECURITY DEFINER function.
-- Setting arbitrary custom GUCs cannot impersonate this role.
CREATE OR REPLACE FUNCTION public.guard_automation_job_approval_stamp()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=''
AS $guard$
BEGIN
  IF (TG_OP='INSERT' AND (NEW.approved_by IS NOT NULL OR NEW.approved_at IS NOT NULL))
     OR (TG_OP='UPDATE' AND (
       NEW.approved_by IS DISTINCT FROM OLD.approved_by
       OR NEW.approved_at IS DISTINCT FROM OLD.approved_at
     )) THEN
    IF current_user <> 'velora_submission_approval_executor' THEN
      RAISE EXCEPTION 'Approval stamps may only be changed by the atomic approval executor'
        USING errcode='42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$guard$;

REVOKE ALL ON FUNCTION public.guard_automation_job_approval_stamp()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS trg_guard_automation_job_approval_stamp ON public.automation_jobs;
CREATE TRIGGER trg_guard_automation_job_approval_stamp
BEFORE INSERT OR UPDATE OF approved_by,approved_at ON public.automation_jobs
FOR EACH ROW EXECUTE FUNCTION public.guard_automation_job_approval_stamp();

-- Preserve the provider-aware claim function from PR #148 while adding the
-- case-snapshot and current-approver checks from the approval workflow. This
-- trigger supplements (does not replace) the provider-attestation claim guard.
CREATE OR REPLACE FUNCTION private.guard_submission_case_approval_snapshot_claim()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $guard$
DECLARE
  v_case_id uuid;
  v_case public.velora_submission_cases%ROWTYPE;
  v_snapshot_hash text;
  v_owner_id uuid;
  v_approver_role text;
BEGIN
  IF NEW.task_family IS DISTINCT FROM 'submission_execution'
     OR NEW.status IS DISTINCT FROM 'running'
     OR NEW.output->>'execution_state' IS DISTINCT FROM 'claimed' THEN
    RETURN NEW;
  END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(coalesce(NEW.input_refs,'[]'::jsonb)) x
      WHERE x->>'entity_type'='submission_case') <> 1 THEN
    RAISE insufficient_privilege USING MESSAGE='Submission claim requires exactly one case reference';
  END IF;
  SELECT (x->>'entity_id')::uuid INTO v_case_id
  FROM jsonb_array_elements(NEW.input_refs) x
  WHERE x->>'entity_type'='submission_case' LIMIT 1;
  SELECT * INTO v_case
  FROM public.velora_submission_cases c
  WHERE c.id=v_case_id AND c.organization_id=NEW.organization_id
    AND c.created_by=NEW.created_by
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE insufficient_privilege USING MESSAGE='Submission claim case is missing or outside its owner/workspace';
  END IF;
  v_snapshot_hash := encode(
    pg_catalog.sha256(convert_to(
      (to_jsonb(v_case)-ARRAY['status','execution_job_id','execution_report','execution_error',
        'submitted_at','submission_reference','submission_evidence_url'])::text,'UTF8'
    )),'hex'
  );
  IF NEW.approved_by IS NULL OR NEW.approved_at IS NULL
     OR NEW.output->>'approval_case_id' IS DISTINCT FROM v_case_id::text
     OR NEW.output->>'approval_case_snapshot_hash' IS DISTINCT FROM v_snapshot_hash THEN
    RAISE insufficient_privilege USING MESSAGE='Submission claim requires a current approval for the exact case snapshot';
  END IF;
  SELECT o.owner_id,m.role INTO v_owner_id,v_approver_role
  FROM public.organizations o
  LEFT JOIN public.organization_members m
    ON m.organization_id=o.id AND m.user_id=NEW.approved_by
  WHERE o.id=NEW.organization_id;
  IF NOT FOUND OR (v_owner_id IS DISTINCT FROM NEW.approved_by
      AND lower(coalesce(v_approver_role,'')) NOT IN ('owner','admin')) THEN
    RAISE insufficient_privilege USING MESSAGE='Submission approval is no longer held by a workspace owner or administrator';
  END IF;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION private.guard_submission_case_approval_snapshot_claim()
  FROM PUBLIC,anon,authenticated,service_role;
DROP TRIGGER IF EXISTS automation_jobs_submission_approval_snapshot_guard ON public.automation_jobs;
CREATE TRIGGER automation_jobs_submission_approval_snapshot_guard
BEFORE UPDATE OF status,output ON public.automation_jobs
FOR EACH ROW EXECUTE FUNCTION private.guard_submission_case_approval_snapshot_claim();

-- Transfer ownership only after all required privileges exist. The executor
-- cannot log in, create objects, or be assumed by API roles.
ALTER FUNCTION public.velora_decide_automation_job_approval(uuid,boolean,text)
  OWNER TO velora_submission_approval_executor;
REVOKE CREATE ON SCHEMA public FROM velora_submission_approval_executor;
REVOKE ALL ON FUNCTION public.velora_decide_automation_job_approval(uuid,boolean,text)
  FROM PUBLIC,anon,service_role,authenticated;
GRANT EXECUTE ON FUNCTION public.velora_decide_automation_job_approval(uuid,boolean,text)
  TO authenticated;

-- Retire the legacy service-role overload that accepted a caller-supplied actor.
REVOKE ALL ON FUNCTION public.velora_decide_automation_job_approval(uuid,uuid,boolean,text)
  FROM PUBLIC,anon,authenticated,service_role;

COMMENT ON ROLE velora_submission_approval_executor IS
  'NOLOGIN isolated owner of the submission approval SECURITY DEFINER RPC; no API role may assume this identity.';
COMMENT ON FUNCTION public.velora_decide_automation_job_approval(uuid,boolean,text) IS
  'Atomic authenticated owner/admin approval and audit event. Effective current_user is a dedicated NOLOGIN executor; caller-settable GUCs cannot authorize stamp writes.';
