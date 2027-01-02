-- Enforce owner/admin approval stamps before unified submission tasks can be leased.
-- Approval and its audit event are committed atomically by a service-role-only RPC.
-- This migration is a repository candidate; it has not been applied to production.

BEGIN;

-- Reconcile legacy unapproved tasks into an explicit checkpoint. Preserve any task
-- whose execution may already have reached a submit/receipt/uncertain state.
UPDATE public.automation_jobs
SET status = 'waiting_human',
    requires_human_approval = true,
    approved_by = NULL,
    approved_at = NULL,
    approval_reason = coalesce(
      nullif(btrim(approval_reason), ''),
      'Owner/admin approval is required before this submission task can be claimed.'
    ),
    locked_at = NULL,
    locked_by = NULL,
    output = coalesce(output, '{}'::jsonb) || jsonb_build_object(
      'execution_state', 'awaiting_human_approval',
      'submission_allowed', false,
      'approval_required', true
    ),
    updated_at = now()
WHERE task_family = 'submission_execution'
  AND status IN ('queued', 'running', 'waiting_human')
  AND (
    requires_human_approval IS DISTINCT FROM TRUE
    OR approved_by IS NULL
    OR approved_at IS NULL
  )
  AND coalesce(output->>'execution_state', '') NOT IN (
    'submitting', 'submission_unknown', 'receipt_candidate',
    'receipt_detected', 'submitted'
  );

CREATE OR REPLACE FUNCTION public.velora_decide_automation_job_approval(
  p_job_id uuid,
  p_approver_id uuid,
  p_approve boolean,
  p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_job public.automation_jobs%ROWTYPE;
  v_owner_id uuid;
  v_role text;
  v_status text;
  v_now timestamptz := now();
  v_reason text := left(coalesce(nullif(btrim(p_reason), ''), 'Rejected by workspace approver'), 1000);
BEGIN
  IF p_job_id IS NULL OR p_approver_id IS NULL OR p_approve IS NULL THEN
    RAISE EXCEPTION 'Job, approver and decision are required' USING errcode = '22023';
  END IF;

  SELECT * INTO v_job
  FROM public.automation_jobs
  WHERE id = p_job_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Automation task not found' USING errcode = '42501';
  END IF;
  IF v_job.status <> 'waiting_human' OR v_job.requires_human_approval IS NOT TRUE THEN
    RAISE EXCEPTION 'Task is not awaiting human approval' USING errcode = '40001';
  END IF;

  SELECT o.owner_id, m.role
  INTO v_owner_id, v_role
  FROM public.organizations o
  LEFT JOIN public.organization_members m
    ON m.organization_id = o.id AND m.user_id = p_approver_id
  WHERE o.id = v_job.organization_id;

  IF NOT FOUND OR (
    v_owner_id IS DISTINCT FROM p_approver_id
    AND lower(coalesce(v_role, '')) NOT IN ('owner', 'admin')
  ) THEN
    RAISE EXCEPTION 'Workspace owner or administrator permission required' USING errcode = '42501';
  END IF;

  v_status := CASE WHEN p_approve THEN 'queued' ELSE 'cancelled' END;

  UPDATE public.automation_jobs
  SET status = v_status,
      approved_by = CASE WHEN p_approve THEN p_approver_id ELSE NULL END,
      approved_at = CASE WHEN p_approve THEN v_now ELSE NULL END,
      approval_reason = CASE WHEN p_approve THEN approval_reason ELSE v_reason END,
      available_at = CASE WHEN p_approve THEN v_now ELSE available_at END,
      output = coalesce(output, '{}'::jsonb) || jsonb_build_object(
        'approval_decision', CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
        'approval_decided_at', v_now,
        'approval_decided_by', p_approver_id
      ),
      updated_at = v_now
  WHERE id = p_job_id
    AND status = 'waiting_human'
    AND requires_human_approval IS TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Task approval lost a concurrent state transition' USING errcode = '40001';
  END IF;

  INSERT INTO public.automation_job_events(
    organization_id, job_id, actor_id, event_type, message, details
  ) VALUES (
    v_job.organization_id,
    p_job_id,
    p_approver_id,
    CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END,
    CASE WHEN p_approve THEN 'Human approval granted; task returned to queue' ELSE 'Human approval rejected; task cancelled' END,
    jsonb_build_object('reason', nullif(btrim(p_reason), ''), 'decision', v_status)
  );

  RETURN jsonb_build_object('ok', true, 'status', v_status, 'decided_at', v_now);
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_decide_automation_job_approval(uuid,uuid,boolean,text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_decide_automation_job_approval(uuid,uuid,boolean,text)
  TO service_role;

CREATE OR REPLACE FUNCTION public.velora_claim_submission_tasks(
  p_worker_id text,
  p_limit integer DEFAULT 1
)
RETURNS SETOF public.automation_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_org uuid;
  v_limit integer := least(greatest(coalesce(p_limit, 1), 1), 3);
BEGIN
  IF v_user IS NULL THEN
    RAISE insufficient_privilege USING message = 'Sign-in required';
  END IF;
  IF p_worker_id IS NULL OR length(trim(p_worker_id)) < 8 OR length(p_worker_id) > 120 THEN
    RAISE invalid_parameter_value USING message = 'Valid worker ID required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.application_profiles p
    WHERE p.user_id = v_user AND p.automation_enabled = true AND p.run_when_online = true
  ) THEN
    RAISE insufficient_privilege USING message = 'Browser automation is disabled';
  END IF;

  PERFORM public.velora_sync_submission_cases();
  PERFORM public.velora_sync_submission_case_documents();

  FOR v_org IN
    SELECT DISTINCT organization_id
    FROM public.organization_members
    WHERE user_id = v_user
  LOOP
    INSERT INTO public.automation_jobs(
      organization_id, created_by, job_type, title, instructions, input_refs,
      output, status, priority, requires_human_approval, idempotency_key, task_family
    )
    SELECT
      c.organization_id,
      v_user,
      'submission_execution',
      left('Submission execution: ' || c.application_type || ' — ' || c.title, 240),
      'Use only verified official HTTPS routes. Fill truthful supported fields and attach only linked documents. Never bypass CAPTCHA, MFA, consent, declarations, signatures, fees or other human checkpoints. Never retry uncertain submissions.',
      jsonb_build_array(jsonb_build_object('entity_type', 'submission_case', 'entity_id', c.id::text)),
      jsonb_build_object(
        'execution_state', 'awaiting_human_approval',
        'submission_allowed', false,
        'approval_required', true,
        'application_type', c.application_type
      ),
      'waiting_human',
      65,
      true,
      'submission-execution:' || c.id::text,
      'submission_execution'
    FROM public.velora_submission_cases c
    WHERE c.organization_id = v_org
      AND c.created_by = v_user
      AND c.status = 'ready_for_review'
      AND c.submission_route_verified IS TRUE
      AND c.verified_submission_url ~* '^https://'
      AND c.execution_job_id IS NULL
    ON CONFLICT (organization_id, idempotency_key) DO NOTHING;
  END LOOP;

  RETURN QUERY
  WITH candidates AS (
    SELECT j.id
    FROM public.automation_jobs j
    JOIN LATERAL (
      SELECT (x->>'entity_id')::uuid AS case_id
      FROM jsonb_array_elements(j.input_refs) x
      WHERE x->>'entity_type' = 'submission_case'
      LIMIT 1
    ) ref ON true
    JOIN public.velora_submission_cases c
      ON c.id = ref.case_id
      AND c.organization_id = j.organization_id
      AND c.created_by = v_user
    WHERE j.task_family = 'submission_execution'
      AND j.organization_id IN (
        SELECT organization_id FROM public.organization_members WHERE user_id = v_user
      )
      AND j.available_at <= now()
      AND j.attempts < j.max_attempts
      AND c.status IN ('queued', 'ready_for_review')
      AND j.requires_human_approval IS TRUE
      AND j.approved_by IS NOT NULL
      AND j.approved_at IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.organizations o
        LEFT JOIN public.organization_members approver
          ON approver.organization_id = o.id
          AND approver.user_id = j.approved_by
        WHERE o.id = j.organization_id
          AND (
            o.owner_id = j.approved_by
            OR lower(coalesce(approver.role, '')) IN ('owner', 'admin')
          )
      )
      AND j.status = 'queued'
      AND coalesce(j.output->>'execution_state', '') NOT IN (
        'submitting', 'submission_unknown', 'receipt_candidate',
        'receipt_detected', 'submitted'
      )
    ORDER BY j.priority DESC, j.created_at
    FOR UPDATE OF j SKIP LOCKED
    LIMIT v_limit
  ),
  claimed AS (
    UPDATE public.automation_jobs j
    SET status = 'running',
        attempts = j.attempts + 1,
        locked_at = now(),
        locked_by = p_worker_id,
        started_at = coalesce(j.started_at, now()),
        updated_at = now(),
        output = coalesce(j.output, '{}'::jsonb) || jsonb_build_object(
          'execution_state', 'claimed',
          'claimed_by_user', v_user,
          'claimed_by_worker', p_worker_id,
          'claimed_at', now()
        )
    FROM candidates x
    WHERE j.id = x.id
    RETURNING j.*
  ),
  mark_cases AS (
    UPDATE public.velora_submission_cases c
    SET status = 'claimed',
        execution_job_id = j.id,
        updated_at = now()
    FROM claimed j
    CROSS JOIN LATERAL jsonb_array_elements(j.input_refs) x
    WHERE x->>'entity_type' = 'submission_case'
      AND c.id = (x->>'entity_id')::uuid
    RETURNING c.id
  )
  SELECT * FROM claimed;
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_claim_submission_tasks(text,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.velora_claim_submission_tasks(text,integer) TO authenticated;

COMMENT ON FUNCTION public.velora_decide_automation_job_approval(uuid,uuid,boolean,text) IS
  'Atomically records an owner/admin approval decision and its audit event. Service-role only; the calling Edge Function must authenticate the approver.';
COMMENT ON FUNCTION public.velora_claim_submission_tasks(text,integer) IS
  'Claims only creator-owned submission tasks with an owner/admin approval stamp; new submission tasks remain waiting_human until approved.';

COMMIT;
