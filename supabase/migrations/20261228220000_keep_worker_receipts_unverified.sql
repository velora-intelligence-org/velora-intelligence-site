-- Treat worker-reported portal receipts as unverified candidates.
-- Only a separate trusted/human review path may promote a case to submitted.

alter table public.velora_submission_cases
  drop constraint if exists velora_submission_cases_status_check;
alter table public.velora_submission_cases
  add constraint velora_submission_cases_status_check
  check (status in (
    'draft','ready_for_review','queued','claimed','filled_waiting_review',
    'human_checkpoint','submission_unknown','receipt_detected','receipt_claimed',
    'submitted','withdrawn'
  ));

-- Reclassify any legacy caller-asserted receipt state. A reference or HTTPS URL
-- supplied by a worker is a candidate, not independent proof of submission.
update public.velora_submission_cases
set status='receipt_claimed',
    submission_reference=null,
    submission_evidence_url=null,
    execution_report=coalesce(execution_report,'{}'::jsonb)
      || jsonb_build_object(
        'receipt_verification_status','pending',
        'legacy_receipt_state_reclassified',true
      ),
    updated_at=now()
where status='receipt_detected';

update public.job_applications
set execution_state='receipt_claimed',
    submission_reference=null,
    submission_evidence_url=null,
    execution_last_report=coalesce(execution_last_report,'{}'::jsonb)
      || jsonb_build_object(
        'receipt_verification_status','pending',
        'legacy_receipt_state_reclassified',true
      ),
    execution_last_error='Portal receipt candidate requires verification; it is not a confirmed submission.',
    updated_at=now()
where execution_state='receipt_detected';

update public.automation_jobs
set status='waiting_human',
    completed_at=null,
    locked_at=null,
    locked_by=null,
    output=coalesce(output,'{}'::jsonb)
      || jsonb_build_object(
        'execution_state','receipt_claimed',
        'receipt_verification_status','pending',
        'automatic_retry_blocked',true,
        'legacy_receipt_state_reclassified',true
      ),
    updated_at=now()
where task_family in ('application_submission','submission_execution')
  and output->>'execution_state'='receipt_detected';

-- Authenticated users may edit their own case data, but cannot directly set
-- a receipt/submission state. A future audited verifier must use a narrowly
-- scoped SECURITY DEFINER RPC after review.
drop policy if exists velora_submission_cases_insert_own on public.velora_submission_cases;
create policy velora_submission_cases_insert_own
on public.velora_submission_cases for insert to authenticated
with check (
  created_by=auth.uid()
  and status not in ('submitted','receipt_detected')
  and exists (
    select 1 from public.organization_members om
    where om.organization_id=velora_submission_cases.organization_id
      and om.user_id=auth.uid()
  )
);

drop policy if exists velora_submission_cases_update_own on public.velora_submission_cases;
create policy velora_submission_cases_update_own
on public.velora_submission_cases for update to authenticated
using (
  created_by=auth.uid()
  and exists (
    select 1 from public.organization_members om
    where om.organization_id=velora_submission_cases.organization_id
      and om.user_id=auth.uid()
  )
)
with check (
  created_by=auth.uid()
  and status not in ('submitted','receipt_detected')
  and exists (
    select 1 from public.organization_members om
    where om.organization_id=velora_submission_cases.organization_id
      and om.user_id=auth.uid()
  )
);

-- Preserve a receipt candidate across ordinary source synchronizations.
create or replace function public.velora_preserve_receipt_claimed_case_state()
returns trigger
language plpgsql
set search_path=''
as $function$
begin
  if old.status='receipt_claimed'
     and new.status in ('draft','ready_for_review','queued','claimed','filled_waiting_review') then
    new.status:='receipt_claimed';
  end if;
  return new;
end;
$function$;

drop trigger if exists trg_velora_preserve_receipt_claimed_case_state
  on public.velora_submission_cases;
create trigger trg_velora_preserve_receipt_claimed_case_state
before update of status on public.velora_submission_cases
for each row execute function public.velora_preserve_receipt_claimed_case_state();

create or replace function public.velora_report_browser_application_task(
  p_job_id uuid,
  p_worker_id text,
  p_report jsonb,
  p_outcome text
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_job public.automation_jobs%rowtype;
  v_app_id uuid;
  v_app public.job_applications%rowtype;
  v_now timestamptz:=now();
  v_report jsonb:=coalesce(p_report,'{}'::jsonb);
begin
  if v_user is null then
    raise insufficient_privilege using message='Sign-in required';
  end if;
  if p_outcome not in ('filled','blocked','submission_unknown','receipt_detected') then
    raise invalid_parameter_value using message='Unsupported execution outcome';
  end if;

  select * into v_job
  from public.automation_jobs
  where id=p_job_id
    and task_family='application_submission'
    and status='running'
    and locked_by=p_worker_id
    and created_by=v_user
    and organization_id in (
      select organization_id from public.organization_members where user_id=v_user
    )
  for update;
  if not found then
    raise insufficient_privilege using message='Active task lease not found for this user, creator and worker';
  end if;

  select (x->>'entity_id')::uuid into v_app_id
  from jsonb_array_elements(v_job.input_refs) x
  where x->>'entity_type'='job_application'
  limit 1;

  select * into v_app
  from public.job_applications
  where id=v_app_id and organization_id=v_job.organization_id and created_by=v_user
  for update;
  if not found then
    raise insufficient_privilege using message='Application not found or not owned by this user';
  end if;

  if p_outcome='filled' then
    update public.automation_jobs
    set status='completed',completed_at=v_now,locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object('execution_state','filled_waiting_review','last_report',v_report,'reported_at',v_now),
        updated_at=v_now
    where id=p_job_id;
    update public.job_applications
    set execution_state='filled_waiting_review',execution_last_report=v_report,
        execution_last_error=null,updated_at=v_now
    where id=v_app_id;
  elsif p_outcome='blocked' then
    update public.automation_jobs
    set status='waiting_human',locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object('execution_state','human_checkpoint','last_report',v_report,'reported_at',v_now),
        updated_at=v_now
    where id=p_job_id;
    update public.job_applications
    set execution_state='human_checkpoint',execution_last_report=v_report,updated_at=v_now
    where id=v_app_id;
  elsif p_outcome='submission_unknown' then
    update public.automation_jobs
    set status='waiting_human',locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object('execution_state','submission_unknown','automatic_retry_blocked',true,'last_report',v_report,'reported_at',v_now),
        updated_at=v_now
    where id=p_job_id;
    update public.job_applications
    set execution_state='submission_unknown',execution_last_report=v_report,
        execution_last_error='Submission outcome is uncertain; automatic retry blocked.',updated_at=v_now
    where id=v_app_id;
  else
    if coalesce(v_report->>'confirmation_reference','')=''
       and coalesce(v_report->>'confirmation_url','') !~* '^https://' then
      raise invalid_parameter_value using message='A portal receipt reference or HTTPS candidate URL is required';
    end if;
    if length(coalesce(v_report->>'confirmation_reference',''))>300
       or length(coalesce(v_report->>'confirmation_url',''))>2048 then
      raise invalid_parameter_value using message='Receipt candidate fields exceed their allowed length';
    end if;

    v_report:=v_report || jsonb_build_object(
      'receipt_verification_status','pending',
      'receipt_claimed_at',v_now
    );
    update public.automation_jobs
    set status='waiting_human',completed_at=null,locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object(
            'execution_state','receipt_claimed',
            'receipt_candidate',v_report,
            'receipt_verification_status','pending',
            'automatic_retry_blocked',true,
            'reported_at',v_now
          ),
        updated_at=v_now
    where id=p_job_id;
    update public.job_applications
    set execution_state='receipt_claimed',
        execution_last_report=v_report,
        execution_last_error='Portal receipt candidate requires verification; it is not a confirmed submission.',
        submission_reference=null,
        submission_evidence_url=null,
        updated_at=v_now
    where id=v_app_id;
    update public.velora_submission_cases
    set status='receipt_claimed',
        execution_report=coalesce(execution_report,'{}'::jsonb)
          || jsonb_build_object('receipt_candidate',v_report,'receipt_verification_status','pending'),
        submission_reference=null,
        submission_evidence_url=null,
        updated_at=v_now
    where source_table='job_applications'
      and source_record_id=v_app_id
      and created_by=v_user
      and status not in ('submitted','withdrawn');
  end if;

  insert into public.automation_job_events
    (organization_id,job_id,actor_id,event_type,message,details)
  values (
    v_job.organization_id,p_job_id,v_user,
    'browser_agent_'||case when p_outcome='receipt_detected' then 'receipt_claimed' else p_outcome end,
    case when p_outcome='receipt_detected'
      then 'Browser agent submitted a receipt candidate; verification remains pending'
      else 'Browser agent reported execution outcome' end,
    jsonb_build_object('application_id',v_app_id,'report',v_report)
  );

  return jsonb_build_object(
    'ok',true,'job_id',p_job_id,'application_id',v_app_id,
    'execution_state',case when p_outcome='receipt_detected' then 'receipt_claimed' else p_outcome end,
    'receipt_verification_required',p_outcome='receipt_detected',
    'automatic_retry_blocked',p_outcome in ('submission_unknown','receipt_detected')
  );
end;
$function$;

revoke all on function public.velora_report_browser_application_task(uuid,text,jsonb,text)
  from public,anon;
grant execute on function public.velora_report_browser_application_task(uuid,text,jsonb,text)
  to authenticated;

create or replace function public.velora_report_submission_task(
  p_job_id uuid,
  p_worker_id text,
  p_outcome text,
  p_report jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_job public.automation_jobs%rowtype;
  v_case public.velora_submission_cases%rowtype;
  v_case_id uuid;
  v_now timestamptz:=now();
  v_report jsonb:=coalesce(p_report,'{}'::jsonb);
begin
  if v_user is null then
    raise insufficient_privilege using message='Sign-in required';
  end if;
  if p_outcome not in ('filled','blocked','submission_unknown','receipt_detected') then
    raise invalid_parameter_value using message='Unsupported outcome';
  end if;

  select * into v_job
  from public.automation_jobs j
  where j.id=p_job_id
    and j.task_family='submission_execution'
    and j.status='running'
    and j.locked_by=p_worker_id
    and j.created_by=v_user
    and j.organization_id in (
      select organization_id from public.organization_members where user_id=v_user
    )
  for update;
  if not found then
    raise insufficient_privilege using message='Active execution lease not found for this user, creator and worker';
  end if;

  select (x->>'entity_id')::uuid into v_case_id
  from jsonb_array_elements(v_job.input_refs) x
  where x->>'entity_type'='submission_case'
  limit 1;

  select * into v_case
  from public.velora_submission_cases c
  where c.id=v_case_id and c.organization_id=v_job.organization_id and c.created_by=v_user
  for update;
  if not found then
    raise insufficient_privilege using message='Submission case not found or not owned by this user';
  end if;

  if p_outcome='receipt_detected' then
    if coalesce(v_report->>'confirmation_reference','')=''
       and coalesce(v_report->>'confirmation_url','') !~* '^https://' then
      raise invalid_parameter_value using message='A portal receipt reference or HTTPS candidate URL is required';
    end if;
    if length(coalesce(v_report->>'confirmation_reference',''))>300
       or length(coalesce(v_report->>'confirmation_url',''))>2048 then
      raise invalid_parameter_value using message='Receipt candidate fields exceed their allowed length';
    end if;

    v_report:=v_report || jsonb_build_object(
      'receipt_verification_status','pending',
      'receipt_claimed_at',v_now
    );
    update public.velora_submission_cases
    set status='receipt_claimed',
        execution_report=coalesce(execution_report,'{}'::jsonb)
          || jsonb_build_object('receipt_candidate',v_report,'receipt_verification_status','pending'),
        submission_reference=null,
        submission_evidence_url=null,
        updated_at=v_now
    where id=v_case_id;
    update public.automation_jobs
    set status='waiting_human',completed_at=null,locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object(
            'execution_state','receipt_claimed',
            'receipt_candidate',v_report,
            'receipt_verification_status','pending',
            'automatic_retry_blocked',true,
            'reported_at',v_now
          ),
        updated_at=v_now
    where id=p_job_id;
  else
    update public.velora_submission_cases
    set status=case p_outcome
          when 'filled' then 'filled_waiting_review'
          when 'blocked' then 'human_checkpoint'
          else 'submission_unknown'
        end,
        execution_report=v_report,
        execution_error=case when p_outcome='submission_unknown'
          then 'Uncertain submission outcome; automatic retry blocked.' else null end,
        updated_at=v_now
    where id=v_case_id;
    update public.automation_jobs
    set status=case when p_outcome='filled' then 'completed' else 'waiting_human' end,
        completed_at=case when p_outcome='filled' then v_now else completed_at end,
        locked_at=null,locked_by=null,
        output=coalesce(output,'{}'::jsonb)
          || jsonb_build_object(
            'execution_state',case when p_outcome='filled' then 'filled_waiting_review'
              when p_outcome='blocked' then 'human_checkpoint' else 'submission_unknown' end,
            'automatic_retry_blocked',p_outcome='submission_unknown',
            'last_report',v_report,
            'reported_at',v_now
          ),
        updated_at=v_now
    where id=p_job_id;
  end if;

  insert into public.automation_job_events
    (organization_id,job_id,actor_id,event_type,message,details)
  values (
    v_job.organization_id,p_job_id,v_user,
    'submission_agent_'||case when p_outcome='receipt_detected' then 'receipt_claimed' else p_outcome end,
    case when p_outcome='receipt_detected'
      then 'Submission agent submitted a receipt candidate; verification remains pending'
      else 'Submission agent reported an outcome' end,
    jsonb_build_object('case_id',v_case_id,'report',v_report)
  );

  return jsonb_build_object(
    'ok',true,'case_id',v_case_id,'application_type',v_case.application_type,
    'status',case when p_outcome='receipt_detected' then 'receipt_claimed' else p_outcome end,
    'receipt_verification_required',p_outcome='receipt_detected',
    'automatic_retry_blocked',p_outcome in ('submission_unknown','receipt_detected')
  );
end;
$function$;

revoke all on function public.velora_report_submission_task(uuid,text,text,jsonb)
  from public,anon;
grant execute on function public.velora_report_submission_task(uuid,text,text,jsonb)
  to authenticated;

comment on function public.velora_report_browser_application_task(uuid,text,jsonb,text) is
  'Records browser execution outcomes. Worker receipt reports remain pending candidates and never confirm submission.';
comment on function public.velora_report_submission_task(uuid,text,text,jsonb) is
  'Records submission task outcomes. Worker receipt reports remain pending candidates and never confirm submission.';
