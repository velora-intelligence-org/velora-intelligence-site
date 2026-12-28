update public.automation_jobs
set status='waiting_human', locked_at=null, locked_by=null,
    approval_reason=coalesce(approval_reason,'Explicit workspace approval is required before this submission case can be claimed.'),
    output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','awaiting_human_approval','submission_allowed',false),
    updated_at=now()
where task_family='submission_execution' and requires_human_approval is true
  and (approved_by is null or approved_at is null) and status='queued'
  and coalesce(output->>'execution_state','') not in ('submitting','submission_unknown');

create or replace function public.velora_decide_automation_job_approval(
  p_job_id uuid, p_approve boolean, p_reason text default null
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_job public.automation_jobs%rowtype;
  v_case public.velora_submission_cases%rowtype;
  v_case_id uuid;
  v_case_snapshot_hash text;
  v_owner_id uuid;
  v_role text;
  v_status text;
  v_now timestamptz:=now();
  v_reason text:=left(coalesce(nullif(btrim(p_reason),''),'Rejected by workspace approver'),1000);
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='42501'; end if;
  if p_job_id is null or p_approve is null then raise exception 'Job and approval decision are required' using errcode='22023'; end if;
  select * into v_job from public.automation_jobs where id=p_job_id for update;
  if not found then raise exception 'Automation task not found' using errcode='42501'; end if;
  if v_job.status not in ('waiting_human','queued') or v_job.requires_human_approval is not true then
    raise exception 'Task is not awaiting human approval' using errcode='40001';
  end if;
  if v_job.task_family is distinct from 'submission_execution' then
    raise exception 'Approval RPC is restricted to submission execution tasks' using errcode='42501';
  end if;
  if p_approve then
  if (select count(*) from jsonb_array_elements(v_job.input_refs) x where x->>'entity_type'='submission_case')<>1 then
    raise exception 'Submission task must reference exactly one case' using errcode='22023';
  end if;
  select (x->>'entity_id')::uuid into v_case_id
  from jsonb_array_elements(v_job.input_refs) x where x->>'entity_type'='submission_case' limit 1;
  select * into v_case from public.velora_submission_cases c
  where c.id=v_case_id and c.organization_id=v_job.organization_id and c.created_by=v_job.created_by
  for update;
  if not found or v_case.status not in ('queued','ready_for_review')
     or v_case.submission_route_verified is not true or v_case.verified_submission_url is null then
    raise exception 'Submission case is no longer eligible for approval' using errcode='40001';
  end if;
  v_case_snapshot_hash:=encode(sha256(convert_to((to_jsonb(v_case)-array['status','execution_job_id','execution_report','execution_error','submitted_at','submission_reference','submission_evidence_url'])::text,'UTF8')),'hex');
  if v_job.status='queued' and (
    not p_approve or
    v_job.output->>'approval_case_snapshot_hash' is not distinct from v_case_snapshot_hash
  ) then
    raise exception 'Queued task can only be re-approved after its case snapshot changes' using errcode='40001';
  end if;
  end if;
  select o.owner_id,m.role into v_owner_id,v_role
  from public.organizations o
  left join public.organization_members m on m.organization_id=o.id and m.user_id=v_actor
  where o.id=v_job.organization_id;
  if not found or (v_owner_id is distinct from v_actor and lower(coalesce(v_role,'')) not in ('owner','admin')) then
    raise exception 'Workspace owner or administrator permission required' using errcode='42501';
  end if;
  v_status:=case when p_approve then 'queued' else 'cancelled' end;
  perform set_config('velora.approval_rpc','true',true);
  update public.automation_jobs
  set status=v_status,
      approved_by=case when p_approve then v_actor else null end,
      approved_at=case when p_approve then v_now else null end,
      approval_reason=case when p_approve then approval_reason else v_reason end,
      available_at=case when p_approve then v_now else available_at end,
      output=coalesce(output,'{}'::jsonb)||jsonb_build_object(
        'approval_decision',case when p_approve then 'approved' else 'rejected' end,
        'approval_decided_at',v_now,'approval_decided_by',v_actor,
        'approval_case_id',case when p_approve then v_case_id else null end,
        'approval_case_snapshot_hash',case when p_approve then v_case_snapshot_hash else null end),
      updated_at=v_now
  where id=p_job_id and requires_human_approval is true
    and (status='waiting_human' or (status='queued' and p_approve
      and output->>'approval_case_snapshot_hash' is distinct from v_case_snapshot_hash));
  if not found then raise exception 'Task approval lost a concurrent state transition' using errcode='40001'; end if;
  perform set_config('velora.approval_rpc','',true);
  insert into public.automation_job_events(organization_id,job_id,actor_id,event_type,message,details)
  values(v_job.organization_id,p_job_id,v_actor,
    case when p_approve then 'approved' else 'rejected' end,
    case when p_approve then 'Human approval granted; task returned to queue' else 'Human approval rejected; task cancelled' end,
    jsonb_build_object('reason',nullif(btrim(p_reason),''),'decision',v_status));
  return jsonb_build_object('ok',true,'status',v_status,'decided_at',v_now);
end;
$function$;
create or replace function public.guard_automation_job_approval_stamp()
returns trigger
language plpgsql
set search_path=''
as $guard$
begin
  if (tg_op='INSERT' and (new.approved_by is not null or new.approved_at is not null))
     or (tg_op='UPDATE' and (
       new.approved_by is distinct from old.approved_by
       or new.approved_at is distinct from old.approved_at
     )) then
    if coalesce(auth.role(),'')<>'authenticated'
       or coalesce(current_setting('velora.approval_rpc',true),'')<>'true' then
      raise exception 'Approval stamps may only be changed by the authenticated atomic approval RPC'
        using errcode='42501';
    end if;
  end if;
  return new;
end;
$guard$;
revoke all on function public.guard_automation_job_approval_stamp() from public,anon,authenticated,service_role;
drop trigger if exists trg_guard_automation_job_approval_stamp on public.automation_jobs;
create trigger trg_guard_automation_job_approval_stamp
before insert or update of approved_by,approved_at on public.automation_jobs
for each row execute function public.guard_automation_job_approval_stamp();

revoke all on function public.velora_decide_automation_job_approval(uuid,boolean,text) from public,anon,service_role;
grant execute on function public.velora_decide_automation_job_approval(uuid,boolean,text) to authenticated;

create or replace function public.velora_claim_submission_tasks(p_worker_id text,p_limit integer default 1)
returns setof public.automation_jobs language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_limit integer:=least(greatest(coalesce(p_limit,1),1),3);
begin
 if v_user is null then raise insufficient_privilege using message='Sign-in required'; end if;
 if p_worker_id is null or length(trim(p_worker_id))<8 or length(p_worker_id)>120 then
   raise invalid_parameter_value using message='Valid worker ID required';
 end if;
 if not exists(select 1 from public.application_profiles p where p.user_id=v_user and p.automation_enabled=true and p.run_when_online=true) then
   raise insufficient_privilege using message='Browser automation is disabled';
 end if;
 perform public.velora_sync_submission_cases();
 perform public.velora_sync_submission_case_documents();
 for v_org in select distinct organization_id from public.organization_members where user_id=v_user loop
  insert into public.automation_jobs(organization_id,created_by,job_type,title,instructions,input_refs,output,status,priority,requires_human_approval,idempotency_key,task_family)
  select c.organization_id,v_user,'submission_execution',left('Submission execution: '||c.application_type||' — '||c.title,240),
   'Use only verified official HTTPS routes. Fill truthful supported fields and attach only linked documents. Never bypass human checkpoints or retry uncertain submissions.',
   jsonb_build_array(jsonb_build_object('entity_type','submission_case','entity_id',c.id::text)),
   jsonb_build_object('execution_state','awaiting_human_approval','submission_allowed',false,'application_type',c.application_type),
   'waiting_human',65,true,'submission-execution:'||c.id::text,'submission_execution'
  from public.velora_submission_cases c
  where c.organization_id=v_org and c.created_by=v_user and c.status='ready_for_review'
   and c.submission_route_verified=true and c.verified_submission_url is not null and c.execution_job_id is null
  on conflict(organization_id,idempotency_key) do nothing;
 end loop;
 return query with candidates as (
  select j.id from public.automation_jobs j
  join lateral(select (x->>'entity_id')::uuid case_id from jsonb_array_elements(j.input_refs) x
    where x->>'entity_type'='submission_case' limit 1) ref on true
  join public.velora_submission_cases c on c.id=ref.case_id and c.organization_id=j.organization_id and c.created_by=v_user
  where j.task_family='submission_execution' and j.created_by=v_user
   and j.organization_id in(select organization_id from public.organization_members where user_id=v_user)
   and j.available_at<=now() and j.attempts<j.max_attempts
   and c.status in ('queued','ready_for_review')
   and (select count(*) from jsonb_array_elements(j.input_refs) x where x->>'entity_type'='submission_case')=1
   and j.output->>'approval_case_id'=c.id::text
   and j.output->>'approval_case_snapshot_hash'=encode(sha256(convert_to((to_jsonb(c)-array['status','execution_job_id','execution_report','execution_error','submitted_at','submission_reference','submission_evidence_url'])::text,'UTF8')),'hex')
   and j.requires_human_approval is true and j.approved_by is not null and j.approved_at is not null
   and exists (
     select 1 from public.organizations o
     where o.id=j.organization_id
       and (o.owner_id=j.approved_by or exists (
         select 1 from public.organization_members approver
         where approver.organization_id=o.id and approver.user_id=j.approved_by
           and lower(coalesce(approver.role,'')) in ('owner','admin')
       ))
   )
   and j.status='queued' and coalesce(j.output->>'execution_state','') not in ('submitting','submission_unknown')
  order by j.priority desc,j.created_at for update of j,c skip locked limit v_limit
 ), claimed as (
  update public.automation_jobs j set status='running',attempts=j.attempts+1,locked_at=now(),locked_by=p_worker_id,
   started_at=coalesce(j.started_at,now()),updated_at=now(),
   output=coalesce(j.output,'{}'::jsonb)||jsonb_build_object('execution_state','claimed','submission_allowed',false,
     'claimed_by_user',v_user,'claimed_by_worker',p_worker_id,'claimed_at',now())
  from candidates x where j.id=x.id returning j.*
 ), mark_cases as (
  update public.velora_submission_cases c set status='claimed',execution_job_id=j.id,updated_at=now()
  from claimed j cross join lateral jsonb_array_elements(j.input_refs) x
  where x->>'entity_type'='submission_case' and c.id=(x->>'entity_id')::uuid returning c.id
 ) select * from claimed;
end;
$function$;
revoke all on function public.velora_claim_submission_tasks(text,integer) from public,anon,service_role;
grant execute on function public.velora_claim_submission_tasks(text,integer) to authenticated;
comment on function public.velora_decide_automation_job_approval(uuid,boolean,text) is
 'Atomic authenticated owner/admin approval and audit event. Uses auth.uid() rather than caller-supplied approver identity; service_role cannot execute.';
comment on function public.velora_claim_submission_tasks(text,integer) is
 'Claims only submission_execution jobs with a matching owner/admin approval stamp. New jobs wait_human, and submission_allowed remains false.';
