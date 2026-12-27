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
  IF current_user IN ('anon','authenticated') THEN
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
         (NEW.submitted_at IS DISTINCT FROM OLD.submitted_at
          OR NEW.submission_reference IS DISTINCT FROM OLD.submission_reference
          OR NEW.submission_evidence_url IS DISTINCT FROM OLD.submission_evidence_url)
         AND NEW.status IS DISTINCT FROM 'Submitted'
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
  IF current_user IN ('anon','authenticated') THEN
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

REVOKE ALL ON FUNCTION private.guard_job_application_execution_fields() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION private.guard_submission_case_receipt_fields() FROM PUBLIC,anon,authenticated;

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
