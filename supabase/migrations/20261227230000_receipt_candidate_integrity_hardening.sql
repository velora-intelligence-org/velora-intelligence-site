-- Receipt reports from browser workers are untrusted candidates, never provider-confirmed receipts.
-- Only a separate server-side provider verification / explicit completed human handoff may
-- promote a candidate to a confirmed receipt or Submitted status.
ALTER TABLE public.velora_submission_cases
  DROP CONSTRAINT IF EXISTS velora_submission_cases_status_check;
ALTER TABLE public.velora_submission_cases
  ADD CONSTRAINT velora_submission_cases_status_check
  CHECK (status IN (
    'draft','ready_for_review','queued','claimed','filled_waiting_review',
    'human_checkpoint','submission_unknown','receipt_candidate',
    'receipt_detected','submitted','withdrawn'
  ));

CREATE OR REPLACE FUNCTION private.guard_job_application_execution_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $guard$
BEGIN
  IF current_user IN ('anon','authenticated','service_role') THEN
    IF TG_OP='INSERT' THEN
      IF coalesce(NEW.execution_state,'') IN ('receipt_candidate','receipt_detected','submitted')
         OR NEW.status='Submitted'
         OR NEW.submitted_at IS NOT NULL
         OR NEW.submission_reference IS NOT NULL
         OR NEW.submission_evidence_url IS NOT NULL THEN
        RAISE insufficient_privilege USING MESSAGE='Worker execution state and submission evidence require a trusted execution function or completed human-confirmation handoff';
      END IF;
    ELSIF (coalesce(NEW.execution_state,'') IN ('receipt_candidate','receipt_detected','submitted')
           AND NEW.execution_state IS DISTINCT FROM OLD.execution_state)
       OR NEW.execution_last_report IS DISTINCT FROM OLD.execution_last_report
       OR (
         NEW.submitted_at IS DISTINCT FROM OLD.submitted_at
         OR NEW.submission_reference IS DISTINCT FROM OLD.submission_reference
         OR NEW.submission_evidence_url IS DISTINCT FROM OLD.submission_evidence_url
       ) THEN
      RAISE insufficient_privilege USING MESSAGE='Worker execution state and submission evidence require a trusted execution function or completed human-confirmation handoff';
    END IF;
  END IF;
  RETURN NEW;
END;
$guard$;

CREATE OR REPLACE FUNCTION private.guard_submission_case_receipt_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $guard$
BEGIN
  -- Repeated source synchronization may refresh descriptive fields, but must never
  -- downgrade an already observed receipt candidate to draft/ready/queued.
  IF TG_OP='UPDATE' AND OLD.status='receipt_candidate'
     AND NEW.status IN ('draft','ready_for_review','queued','claimed') THEN
    NEW.status := OLD.status;
  END IF;

  IF current_user IN ('anon','authenticated','service_role') THEN
    IF TG_OP='INSERT' THEN
      IF NEW.status IN ('receipt_candidate','receipt_detected','submitted')
         OR NEW.submitted_at IS NOT NULL
         OR NEW.submission_reference IS NOT NULL
         OR NEW.submission_evidence_url IS NOT NULL THEN
        RAISE insufficient_privilege USING MESSAGE='Submission status and receipt fields can only be written by trusted execution functions';
      END IF;
    ELSIF OLD.status IN ('receipt_candidate','receipt_detected','submitted')
       OR NEW.status IN ('receipt_candidate','receipt_detected','submitted')
       OR NEW.submitted_at IS DISTINCT FROM OLD.submitted_at
       OR NEW.submission_reference IS DISTINCT FROM OLD.submission_reference
       OR NEW.submission_evidence_url IS DISTINCT FROM OLD.submission_evidence_url
       OR NEW.execution_report IS DISTINCT FROM OLD.execution_report THEN
      RAISE insufficient_privilege USING MESSAGE='Submission status and receipt fields can only be written by trusted execution functions';
    END IF;
  END IF;
  RETURN NEW;
END;
$guard$;

DROP TRIGGER IF EXISTS guard_job_application_execution_fields ON public.job_applications;
CREATE TRIGGER guard_job_application_execution_fields
BEFORE INSERT OR UPDATE ON public.job_applications
FOR EACH ROW EXECUTE FUNCTION private.guard_job_application_execution_fields();

DROP TRIGGER IF EXISTS guard_submission_case_receipt_fields ON public.velora_submission_cases;
CREATE TRIGGER guard_submission_case_receipt_fields
BEFORE INSERT OR UPDATE ON public.velora_submission_cases
FOR EACH ROW EXECUTE FUNCTION private.guard_submission_case_receipt_fields();

REVOKE ALL ON FUNCTION private.guard_job_application_execution_fields() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION private.guard_submission_case_receipt_fields() FROM PUBLIC,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION public.velora_report_browser_application_task(
  p_job_id uuid,p_worker_id text,p_report jsonb,p_outcome text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_user uuid:=auth.uid();
  v_job public.automation_jobs%rowtype;
  v_app_id uuid;
  v_app public.job_applications%rowtype;
  v_now timestamptz:=now();
BEGIN
  IF v_user IS NULL THEN RAISE insufficient_privilege USING MESSAGE='Sign-in required'; END IF;
  IF p_outcome IS NULL OR p_outcome NOT IN ('filled','blocked','submission_unknown','receipt_candidate') THEN
    RAISE invalid_parameter_value USING MESSAGE='Unsupported execution outcome; receipt verification is not available through this authenticated RPC';
  END IF;
  IF p_outcome='receipt_candidate'
     AND coalesce(p_report->>'confirmation_reference','')=''
     AND coalesce(p_report->>'confirmation_url','') !~* '^https://' THEN
    RAISE invalid_parameter_value USING MESSAGE='A receipt candidate reference or HTTPS evidence URL is required';
  END IF;

  SELECT * INTO v_job FROM public.automation_jobs
  WHERE id=p_job_id AND task_family='application_submission'
    AND status='running' AND locked_by=p_worker_id
    AND organization_id IN (SELECT organization_id FROM public.organization_members WHERE user_id=v_user)
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE='Active task lease not found for this user and worker'; END IF;

  SELECT (x->>'entity_id')::uuid INTO v_app_id
  FROM jsonb_array_elements(v_job.input_refs) x
  WHERE x->>'entity_type'='job_application' LIMIT 1;
  SELECT * INTO v_app FROM public.job_applications
  WHERE id=v_app_id AND organization_id=v_job.organization_id AND created_by=v_user
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE='Application not found or not owned by this user'; END IF;

  IF p_outcome='filled' THEN
    UPDATE public.automation_jobs SET status='completed',completed_at=v_now,locked_at=NULL,locked_by=NULL,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','filled_waiting_review','last_report',coalesce(p_report,'{}'::jsonb),'reported_at',v_now),
      updated_at=v_now WHERE id=p_job_id;
    UPDATE public.job_applications SET execution_state='filled_waiting_review',
      execution_last_report=coalesce(p_report,'{}'::jsonb),execution_last_error=NULL,updated_at=v_now WHERE id=v_app_id;
  ELSIF p_outcome='blocked' THEN
    UPDATE public.automation_jobs SET status='waiting_human',locked_at=NULL,locked_by=NULL,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','human_checkpoint','last_report',coalesce(p_report,'{}'::jsonb),'reported_at',v_now),
      updated_at=v_now WHERE id=p_job_id;
    UPDATE public.job_applications SET execution_state='human_checkpoint',
      execution_last_report=coalesce(p_report,'{}'::jsonb),updated_at=v_now WHERE id=v_app_id;
  ELSIF p_outcome='submission_unknown' THEN
    UPDATE public.automation_jobs SET status='waiting_human',locked_at=NULL,locked_by=NULL,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','submission_unknown','automatic_retry_blocked',true,'last_report',coalesce(p_report,'{}'::jsonb),'reported_at',v_now),
      updated_at=v_now WHERE id=p_job_id;
    UPDATE public.job_applications SET execution_state='submission_unknown',
      execution_last_report=coalesce(p_report,'{}'::jsonb),
      execution_last_error='Submission outcome is uncertain; automatic retry blocked.',updated_at=v_now WHERE id=v_app_id;
  ELSE
    UPDATE public.automation_jobs SET status='waiting_human',locked_at=NULL,locked_by=NULL,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','receipt_candidate','receipt_candidate',coalesce(p_report,'{}'::jsonb),'reported_at',v_now),
      updated_at=v_now WHERE id=p_job_id;
    UPDATE public.job_applications SET execution_state='receipt_candidate',
      submission_reference=nullif(p_report->>'confirmation_reference',''),
      submission_evidence_url=nullif(p_report->>'confirmation_url',''),
      execution_last_report=coalesce(p_report,'{}'::jsonb),updated_at=v_now WHERE id=v_app_id;
  END IF;

  INSERT INTO public.automation_job_events(organization_id,job_id,actor_id,event_type,message,details)
  VALUES(v_job.organization_id,p_job_id,v_user,'browser_agent_'||p_outcome,
    'Browser agent reported an outcome; receipt candidates require independent verification',
    jsonb_build_object('application_id',v_app_id,'report',coalesce(p_report,'{}'::jsonb)));
  RETURN jsonb_build_object('ok',true,'job_id',p_job_id,'application_id',v_app_id,
    'execution_state',p_outcome,'receipt_verified',false,
    'automatic_retry_blocked',p_outcome='submission_unknown');
END;
$function$;

CREATE OR REPLACE FUNCTION public.velora_report_submission_task(
  p_job_id uuid,p_worker_id text,p_outcome text,p_report jsonb DEFAULT '{}'::jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE
  v_user uuid:=auth.uid();
  v_job public.automation_jobs%rowtype;
  v_case public.velora_submission_cases%rowtype;
  v_case_id uuid;
  v_now timestamptz:=now();
BEGIN
  IF v_user IS NULL THEN RAISE insufficient_privilege USING MESSAGE='Sign-in required'; END IF;
  IF p_outcome IS NULL OR p_outcome NOT IN ('filled','blocked','submission_unknown','receipt_candidate') THEN
    RAISE invalid_parameter_value USING MESSAGE='Unsupported outcome; receipt verification is not available through this authenticated RPC';
  END IF;
  IF p_outcome='receipt_candidate'
     AND coalesce(p_report->>'confirmation_reference','')=''
     AND coalesce(p_report->>'confirmation_url','') !~* '^https://' THEN
    RAISE invalid_parameter_value USING MESSAGE='Receipt candidate reference or HTTPS evidence URL required';
  END IF;

  SELECT * INTO v_job FROM public.automation_jobs j
  WHERE j.id=p_job_id AND j.task_family='submission_execution' AND j.status='running'
    AND j.locked_by=p_worker_id
    AND j.organization_id IN (SELECT organization_id FROM public.organization_members WHERE user_id=v_user)
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE='Active execution lease not found'; END IF;
  SELECT (x->>'entity_id')::uuid INTO v_case_id
  FROM jsonb_array_elements(v_job.input_refs) x
  WHERE x->>'entity_type'='submission_case' LIMIT 1;
  SELECT * INTO v_case FROM public.velora_submission_cases c
  WHERE c.id=v_case_id AND c.organization_id=v_job.organization_id AND c.created_by=v_user
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE='Submission case not found'; END IF;

  UPDATE public.velora_submission_cases
  SET status=CASE p_outcome WHEN 'filled' THEN 'filled_waiting_review'
        WHEN 'blocked' THEN 'human_checkpoint' WHEN 'submission_unknown' THEN 'submission_unknown'
        ELSE 'receipt_candidate' END,
      execution_report=coalesce(p_report,'{}'::jsonb),
      execution_error=CASE WHEN p_outcome='submission_unknown'
        THEN 'Uncertain submission outcome; automatic retry blocked.' ELSE NULL END,
      submission_reference=CASE WHEN p_outcome='receipt_candidate'
        THEN nullif(p_report->>'confirmation_reference','') ELSE submission_reference END,
      submission_evidence_url=CASE WHEN p_outcome='receipt_candidate'
        THEN nullif(p_report->>'confirmation_url','') ELSE submission_evidence_url END,
      updated_at=v_now WHERE id=v_case_id;

  UPDATE public.automation_jobs
  SET status=CASE WHEN p_outcome='filled' THEN 'completed' ELSE 'waiting_human' END,
      completed_at=CASE WHEN p_outcome='filled' THEN v_now ELSE completed_at END,
      locked_at=NULL,locked_by=NULL,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object(
        'execution_state',p_outcome,'receipt_verified',false,
        'automatic_retry_blocked',p_outcome='submission_unknown',
        'last_report',coalesce(p_report,'{}'::jsonb),'reported_at',v_now
      ),updated_at=v_now WHERE id=p_job_id;

  INSERT INTO public.automation_job_events(organization_id,job_id,actor_id,event_type,message,details)
  VALUES(v_job.organization_id,p_job_id,v_user,'submission_agent_'||p_outcome,
    'Submission agent reported an outcome; receipt candidates require independent verification',
    jsonb_build_object('case_id',v_case_id,'report',coalesce(p_report,'{}'::jsonb)));
  RETURN jsonb_build_object('ok',true,'case_id',v_case_id,
    'application_type',v_case.application_type,'status',p_outcome,
    'receipt_verified',false,'automatic_retry_blocked',p_outcome='submission_unknown');
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_report_browser_application_task(uuid,text,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_report_browser_application_task(uuid,text,jsonb,text) TO authenticated;
REVOKE ALL ON FUNCTION public.velora_report_submission_task(uuid,text,text,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_report_submission_task(uuid,text,text,jsonb) TO authenticated;


-- Bind task heartbeats to the authenticated owner of the referenced application/case,
-- not merely to any workspace member who knows a worker ID and task UUID.
CREATE OR REPLACE FUNCTION public.velora_heartbeat_browser_application_task(p_job_id uuid,p_worker_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_count integer;
BEGIN
  IF v_user IS NULL THEN RAISE insufficient_privilege USING MESSAGE='Sign-in required'; END IF;
  UPDATE public.automation_jobs j SET locked_at=now(),updated_at=now()
  WHERE j.id=p_job_id AND j.task_family='application_submission'
    AND j.status='running' AND j.locked_by=p_worker_id
    AND j.organization_id IN (SELECT organization_id FROM public.organization_members WHERE user_id=v_user)
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(j.input_refs,'[]'::jsonb)) x
      JOIN public.job_applications a ON a.id=(x->>'entity_id')::uuid
      WHERE x->>'entity_type'='job_application'
        AND a.organization_id=j.organization_id AND a.created_by=v_user
    );
  GET DIAGNOSTICS v_count=ROW_COUNT;
  IF v_count=0 THEN RAISE insufficient_privilege USING MESSAGE='Active task lease not found for this application owner and worker'; END IF;
  RETURN jsonb_build_object('ok',true,'lease_refreshed_at',now());
END;
$function$;

CREATE OR REPLACE FUNCTION public.velora_heartbeat_submission_task(p_job_id uuid,p_worker_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_count integer;
BEGIN
  IF v_user IS NULL THEN RAISE insufficient_privilege USING MESSAGE='Sign-in required'; END IF;
  UPDATE public.automation_jobs j SET locked_at=now(),updated_at=now()
  WHERE j.id=p_job_id AND j.task_family='submission_execution'
    AND j.status='running' AND j.locked_by=p_worker_id
    AND j.organization_id IN (SELECT organization_id FROM public.organization_members WHERE user_id=v_user)
    AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(j.input_refs,'[]'::jsonb)) x
      JOIN public.velora_submission_cases c ON c.id=(x->>'entity_id')::uuid
      WHERE x->>'entity_type'='submission_case'
        AND c.organization_id=j.organization_id AND c.created_by=v_user
    );
  GET DIAGNOSTICS v_count=ROW_COUNT;
  IF v_count=0 THEN RAISE insufficient_privilege USING MESSAGE='Active submission lease not found for this case owner and worker'; END IF;
  RETURN jsonb_build_object('ok',true,'lease_refreshed_at',now());
END;
$function$;
REVOKE ALL ON FUNCTION public.velora_heartbeat_browser_application_task(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_heartbeat_browser_application_task(uuid,text) TO authenticated;
REVOKE ALL ON FUNCTION public.velora_heartbeat_submission_task(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_heartbeat_submission_task(uuid,text) TO authenticated;


-- A worker observation is never a verified receipt. The case creator may,
-- however, explicitly attest that they personally completed the official
-- submission after checking the portal. Preserve that as a user attestation,
-- not as provider-verified evidence.
CREATE OR REPLACE FUNCTION public.velora_confirm_submission_case_handoff(
  p_case_id uuid,
  p_human_confirmed boolean,
  p_confirmation_reference text DEFAULT NULL,
  p_confirmation_url text DEFAULT NULL,
  p_confirmation_note text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_user uuid:=auth.uid();
  v_case public.velora_submission_cases%rowtype;
  v_now timestamptz:=now();
BEGIN
  IF v_user IS NULL OR p_human_confirmed IS DISTINCT FROM true THEN
    RAISE insufficient_privilege USING MESSAGE='Explicit authenticated user confirmation is required';
  END IF;

  SELECT * INTO v_case
  FROM public.velora_submission_cases c
  WHERE c.id=p_case_id
    AND c.created_by=v_user
    AND EXISTS (
      SELECT 1 FROM public.organization_members om
      WHERE om.organization_id=c.organization_id AND om.user_id=v_user
    )
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE insufficient_privilege USING MESSAGE='Submission case is not owned by this authenticated workspace user';
  END IF;

  IF v_case.status='submitted' THEN
    IF v_case.execution_report->>'human_confirmed_submission'='true'
       AND v_case.submission_reference IS NOT DISTINCT FROM nullif(btrim(coalesce(p_confirmation_reference,'')),'')
       AND v_case.submission_evidence_url IS NOT DISTINCT FROM nullif(btrim(coalesce(p_confirmation_url,'')),'') THEN
      RETURN jsonb_build_object(
        'ok',true,'case_id',v_case.id,'status','submitted',
        'human_confirmed_submission',true,'receipt_verified',false,'idempotent',true
      );
    END IF;
    RAISE check_violation USING MESSAGE='Submission case is already submitted with different confirmation evidence';
  END IF;

  IF v_case.status NOT IN ('receipt_candidate','filled_waiting_review','human_checkpoint','submission_unknown') THEN
    RAISE check_violation USING MESSAGE='Only a prepared, candidate, checkpointed or uncertain case can be human-confirmed as submitted';
  END IF;

  IF nullif(btrim(coalesce(p_confirmation_reference,'')),'') IS NULL
     AND nullif(btrim(coalesce(p_confirmation_url,'')),'') IS NULL THEN
    RAISE invalid_parameter_value USING MESSAGE='A portal-issued reference or HTTPS confirmation URL is required';
  END IF;
  IF length(coalesce(p_confirmation_reference,''))>200 THEN
    RAISE invalid_parameter_value USING MESSAGE='Confirmation reference is too long';
  END IF;
  IF p_confirmation_url IS NOT NULL AND (
    length(p_confirmation_url)>2000
    OR p_confirmation_url !~* '^https://[^[:space:]]+$'
  ) THEN
    RAISE invalid_parameter_value USING MESSAGE='Confirmation URL must be a valid HTTPS URL';
  END IF;
  IF length(btrim(coalesce(p_confirmation_note,'')))<20
     OR length(p_confirmation_note)>1000 THEN
    RAISE invalid_parameter_value USING MESSAGE='A meaningful human confirmation note is required';
  END IF;

  UPDATE public.velora_submission_cases
  SET status='submitted',
      submitted_at=v_now,
      submission_reference=nullif(btrim(coalesce(p_confirmation_reference,'')),''),
      submission_evidence_url=nullif(btrim(coalesce(p_confirmation_url,'')),''),
      execution_error=NULL,
      execution_report=coalesce(execution_report,'{}'::jsonb)||jsonb_build_object(
        'human_confirmed_submission',true,
        'confirmed_by',v_user,
        'confirmed_at',v_now,
        'confirmation_method','explicit_user_handoff',
        'confirmation_note',btrim(p_confirmation_note),
        'receipt_independently_verified',false
      ),
      updated_at=v_now
  WHERE id=p_case_id;

  IF v_case.execution_job_id IS NOT NULL THEN
    UPDATE public.automation_jobs
    SET status='completed',
        completed_at=v_now,
        locked_at=NULL,
        locked_by=NULL,
        output=coalesce(output,'{}'::jsonb)||jsonb_build_object(
          'execution_state','human_confirmed_submitted',
          'human_confirmed_submission',true,
          'receipt_verified',false,
          'confirmed_by',v_user,
          'confirmed_at',v_now
        ),
        updated_at=v_now
    WHERE id=v_case.execution_job_id
      AND organization_id=v_case.organization_id;

    INSERT INTO public.automation_job_events(
      organization_id,job_id,actor_id,event_type,message,details
    ) VALUES (
      v_case.organization_id,v_case.execution_job_id,v_user,
      'human_confirmed_submission',
      'Case creator explicitly confirmed portal submission; receipt remains user-attested, not independently verified.',
      jsonb_build_object(
        'case_id',p_case_id,
        'confirmation_reference',nullif(btrim(coalesce(p_confirmation_reference,'')),''),
        'confirmation_url_present',p_confirmation_url IS NOT NULL,
        'confirmation_note',btrim(p_confirmation_note),
        'receipt_verified',false
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'ok',true,'case_id',p_case_id,'status','submitted',
    'human_confirmed_submission',true,'receipt_verified',false,'idempotent',false
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_confirm_submission_case_handoff(uuid,boolean,text,text,text)
  FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_confirm_submission_case_handoff(uuid,boolean,text,text,text)
  TO authenticated;

COMMENT ON FUNCTION public.velora_confirm_submission_case_handoff(uuid,boolean,text,text,text) IS
  'Case-creator-only explicit human handoff for a portal submission. Stores a user attestation and evidence reference; it does not independently verify the external receipt.';


-- Preserve the existing authenticated human portal-confirmation workflow while
-- the table trigger blocks direct authenticated writes to submission evidence.
-- This narrowly scoped SECURITY DEFINER RPC keeps all actor/owner/handoff checks.
CREATE OR REPLACE FUNCTION public.velora_confirm_portal_submission(
  p_application_id uuid,
  p_handoff_id uuid,
  p_submission_reference text DEFAULT NULL,
  p_submission_evidence_url text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_app public.job_applications%rowtype;
  v_handoff public.velora_application_portal_handoffs%rowtype;
  v_reference text := nullif(btrim(coalesce(p_submission_reference,'')), '');
  v_evidence text := nullif(btrim(coalesce(p_submission_evidence_url,'')), '');
  v_now timestamptz := now();
BEGIN
  IF v_user_id IS NULL THEN RAISE insufficient_privilege USING MESSAGE = 'Sign-in required'; END IF;
  IF p_application_id IS NULL OR p_handoff_id IS NULL THEN
    RAISE invalid_parameter_value USING MESSAGE = 'Application and handoff IDs are required';
  END IF;
  IF v_reference IS NULL AND v_evidence IS NULL THEN
    RAISE invalid_parameter_value USING MESSAGE = 'Provide a submission reference or HTTPS receipt URL';
  END IF;
  IF v_reference IS NOT NULL AND length(v_reference) > 300 THEN
    RAISE invalid_parameter_value USING MESSAGE = 'Submission reference is too long';
  END IF;
  IF v_evidence IS NOT NULL AND (length(v_evidence) > 2048 OR v_evidence !~* '^https://') THEN
    RAISE invalid_parameter_value USING MESSAGE = 'Evidence URL must be a valid HTTPS URL';
  END IF;

  SELECT * INTO v_app
  FROM public.job_applications
  WHERE id = p_application_id AND created_by = v_user_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE = 'Application not found or not owned by this user'; END IF;

  IF v_app.status = 'Submitted'
     AND v_app.submitted_at IS NOT NULL
     AND coalesce(v_app.submission_reference,'') = coalesce(v_reference,'')
     AND coalesce(v_app.submission_evidence_url,'') = coalesce(v_evidence,'') THEN
    RETURN jsonb_build_object('ok', true, 'idempotent', true, 'application_id', v_app.id, 'status', v_app.status);
  END IF;
  IF v_app.status <> 'Ready for review' THEN
    RAISE check_violation USING MESSAGE = 'Only a prepared application can be confirmed as submitted';
  END IF;

  SELECT * INTO v_handoff
  FROM public.velora_application_portal_handoffs
  WHERE id = p_handoff_id
    AND application_id = p_application_id
    AND organization_id = v_app.organization_id
    AND initiated_by = v_user_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege USING MESSAGE = 'Active portal handoff not found or not owned by this user'; END IF;
  IF v_handoff.state NOT IN ('prepared','awaiting_user','opened') THEN
    RAISE check_violation USING MESSAGE = 'Portal handoff is not active';
  END IF;

  UPDATE public.velora_application_portal_handoffs
  SET state = 'completed',
      completed_at = v_now,
      evidence = coalesce(evidence, '{}'::jsonb) || jsonb_build_object(
        'human_confirmed_submission', true,
        'confirmed_by', v_user_id,
        'confirmed_at', v_now,
        'submission_reference', v_reference,
        'submission_evidence_url', v_evidence,
        'provider_delivery_independently_verified', false
      ),
      updated_at = v_now
  WHERE id = p_handoff_id AND organization_id = v_app.organization_id;

  UPDATE public.job_applications
  SET status = 'Submitted',
      submitted_at = v_now,
      submission_reference = v_reference,
      submission_evidence_url = v_evidence,
      next_action = 'Track employer acknowledgement and application outcome',
      updated_at = v_now
  WHERE id = p_application_id AND organization_id = v_app.organization_id AND created_by = v_user_id;

  INSERT INTO public.velora_action_audit
    (organization_id, action_request_id, actor_id, event_type, details)
  VALUES
    (v_app.organization_id, null, v_user_id, 'portal_submission_human_confirmed',
     jsonb_build_object(
       'application_id', p_application_id,
       'handoff_id', p_handoff_id,
       'submission_reference', v_reference,
       'submission_evidence_url', v_evidence,
       'confirmation_source', 'user_attestation',
       'external_submission_independently_verified', false
     ));

  RETURN jsonb_build_object('ok', true, 'idempotent', false, 'application_id', p_application_id,
    'handoff_id', p_handoff_id, 'status', 'Submitted', 'submitted_at', v_now);
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_confirm_portal_submission(uuid,uuid,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.velora_confirm_portal_submission(uuid,uuid,text,text) TO authenticated;

COMMENT ON FUNCTION public.velora_confirm_portal_submission(uuid,uuid,text,text) IS
  'Creator-only human confirmation of a completed portal handoff. Evidence is user-attested and not independently provider-verified.';
