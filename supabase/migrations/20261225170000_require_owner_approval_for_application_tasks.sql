-- Routine job applications use the owner's standing automation preference plus
-- per-platform permission and adapter verification; they do not enter a per-application
-- approval queue. General funding/tender submission cases remain gated until their
-- category-specific authorization and adapter checks are implemented.
update public.automation_jobs j
set status = 'queued',
    requires_human_approval = false,
    approved_by = null,
    approved_at = null,
    approval_reason = null,
    locked_at = null,
    locked_by = null,
    output = coalesce(j.output, '{}'::jsonb) || jsonb_build_object('execution_state', 'queued', 'submission_allowed', true),
    updated_at = now()
from public.job_applications a
join public.application_profiles p on p.user_id = a.created_by
join public.sector_opportunities o on o.id = coalesce(a.source_opportunity_id, a.opportunity_id)
where j.task_family = 'application_submission'
  and j.requires_human_approval = true
  and j.status in ('queued', 'running', 'waiting_human')
  and coalesce(j.output->>'execution_state', '') not in ('submitting', 'submission_unknown')
  and a.id = (select (x->>'entity_id')::uuid from jsonb_array_elements(j.input_refs) x where x->>'entity_type'='job_application' limit 1)
  and p.auto_submit_enabled = true
  and p.require_approval_for_portal = false
  and a.application_route = 'Permitted browser workflow'
  and a.submission_route_verified = true
  and a.verified_submission_url ~* '^https://'
  and a.adapter_verified = true
  and a.adapter_verification_evidence->>'adapter_test_result' = 'passed'
  and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
  and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}' = 'permitted'
  and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
  and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}', '')) >= 30
  and (
    a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}' = 'true'
    or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}', '')) >= 20
  )
  and o.current_status_verification = 'verified_open'
  and o.current_status_checked_at >= now() - interval '7 days';

-- Keep unsupported or unverified job routes visible as exceptions, not routine approvals.
update public.automation_jobs j
set status = 'waiting_human',
    locked_at = null,
    locked_by = null,
    approval_reason = 'Manual exception: official route, current-open status, platform permission or adapter verification is missing.',
    output = coalesce(j.output, '{}'::jsonb) || jsonb_build_object('execution_state', 'human_checkpoint', 'submission_allowed', false),
    updated_at = now()
where j.task_family = 'application_submission'
  and j.status in ('queued', 'running')
  and coalesce(j.output->>'execution_state', '') not in ('submitting', 'submission_unknown')
  and not exists (
    select 1
    from public.job_applications a
    join public.application_profiles p on p.user_id = a.created_by
    join public.sector_opportunities o on o.id = coalesce(a.source_opportunity_id, a.opportunity_id)
    where a.id = (select (x->>'entity_id')::uuid from jsonb_array_elements(j.input_refs) x where x->>'entity_type'='job_application' limit 1)
      and p.auto_submit_enabled = true and p.require_approval_for_portal = false
      and a.application_route = 'Permitted browser workflow' and a.submission_route_verified = true
      and a.verified_submission_url ~* '^https://'
      and a.adapter_verified = true
      and a.adapter_verification_evidence->>'adapter_test_result' = 'passed'
      and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
      and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}' = 'permitted'
      and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}', '')) >= 30
      and (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}' = 'true'
        or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}', '')) >= 20)
      and o.current_status_verification = 'verified_open'
      and o.current_status_checked_at >= now() - interval '7 days'
  );

-- Non-job submission categories (funding, tenders and procurement) keep their
-- category-specific owner checkpoint until their permitted adapter contracts exist.
update public.automation_jobs
set status = 'waiting_human',
    locked_at = null,
    locked_by = null,
    approval_reason = coalesce(approval_reason, 'Category-specific submission authorization is required.'),
    output = coalesce(output, '{}'::jsonb) || jsonb_build_object('execution_state', 'awaiting_human_approval'),
    updated_at = now()
where task_family = 'submission_execution'
  and requires_human_approval = true
  and approved_at is null
  and status in ('queued', 'running')
  and coalesce(output->>'execution_state', '') not in ('submitting', 'submission_unknown');

create or replace function public.velora_claim_browser_application_tasks(p_worker_id text,p_limit integer default 1)
returns setof public.automation_jobs
language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_limit integer:=least(greatest(coalesce(p_limit,1),1),3);
begin
  if v_user is null then raise insufficient_privilege using message='Sign-in required'; end if;
  if p_worker_id is null or length(trim(p_worker_id))<8 or length(p_worker_id)>120 then
    raise invalid_parameter_value using message='A worker identifier between 8 and 120 characters is required';
  end if;
  if not exists(select 1 from public.application_profiles p where p.user_id=v_user and p.automation_enabled=true and p.run_when_online=true) then
    raise insufficient_privilege using message='Browser automation is not enabled for this profile';
  end if;
  for v_org in select distinct om.organization_id from public.organization_members om where om.user_id=v_user loop
    insert into public.automation_jobs(organization_id,created_by,job_type,title,instructions,input_refs,output,status,priority,requires_human_approval,idempotency_key,task_family,source_opportunity_id)
    select a.organization_id,v_user,'application_draft',left('Browser application execution: '||a.role_title,240),
      'Use only the verified official application route. Complete supported truthful fields and attach the exact tailored CV and linked supporting documents. Never bypass CAPTCHA, MFA, consent, legal declarations, signatures, fees or other human checkpoints. Never retry an uncertain submission.',
      jsonb_build_array(jsonb_build_object('entity_type','job_application','entity_id',a.id::text)),
      jsonb_build_object('execution_state','queued','submission_allowed',true),'queued',70,false,
      'application-execution:'||a.id::text,'application_submission',a.source_opportunity_id
    from public.job_applications a
    join public.application_profiles p on p.user_id=a.created_by
    join public.sector_opportunities o on o.id=coalesce(a.source_opportunity_id,a.opportunity_id)
    where a.organization_id=v_org and a.created_by=v_user and a.status='Ready for review'
      and a.application_route='Permitted browser workflow' and a.submission_route_verified=true
      and a.verified_submission_url ~* '^https://' and a.cv_document_id is not null
      and a.tailored_cv_draft is not null and a.execution_state in ('not_queued','queued','ready')
      and p.auto_submit_enabled=true and p.require_approval_for_portal=false
      and a.adapter_verified=true
      and a.adapter_verification_evidence->>'adapter_test_result'='passed'
      and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
      and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
      and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
      and (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
        or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
      and o.current_status_verification='verified_open'
      and o.current_status_checked_at>=now()-interval '7 days'
    on conflict(organization_id,idempotency_key) do nothing;
  end loop;
  return query
  with candidates as (
    select j.id from public.automation_jobs j
    join lateral (select (x->>'entity_id')::uuid application_id from jsonb_array_elements(j.input_refs) x
      where x->>'entity_type'='job_application' limit 1) ref on true
    join public.job_applications a on a.id=ref.application_id and a.organization_id=j.organization_id and a.created_by=v_user
    join public.application_profiles p on p.user_id=v_user
    where j.organization_id in(select organization_id from public.organization_members where user_id=v_user)
      and j.task_family='application_submission' and j.available_at<=now() and j.attempts<j.max_attempts
      and j.requires_human_approval is false
      and a.status='Ready for review' and a.application_route='Permitted browser workflow'
      and a.submission_route_verified=true and a.verified_submission_url ~* '^https://'
      and a.adapter_verified=true
      and a.adapter_verification_evidence->>'adapter_test_result'='passed'
      and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
      and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
      and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
      and (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
        or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
      and exists(select 1 from public.sector_opportunities o
        where o.id=coalesce(a.source_opportunity_id,a.opportunity_id)
          and o.current_status_verification='verified_open'
          and o.current_status_checked_at>=now()-interval '7 days')
      and p.automation_enabled=true and p.run_when_online=true
      and p.auto_submit_enabled=true and p.require_approval_for_portal=false
      and (j.status='queued' or (j.status='running' and j.locked_at<now()-interval '10 minutes'
        and coalesce(j.output->>'execution_state','') not in ('submitting','submission_unknown')))
      and coalesce(j.output->>'execution_state','') not in ('submitting','submission_unknown')
    order by j.priority desc,j.created_at asc for update of j skip locked limit v_limit
  ), claimed as (
    update public.automation_jobs j set status='running',attempts=j.attempts+1,locked_at=now(),locked_by=p_worker_id,
      started_at=coalesce(j.started_at,now()),updated_at=now(),
      output=coalesce(j.output,'{}'::jsonb)||jsonb_build_object('execution_state','claimed','claimed_by_user',v_user,'claimed_by_worker',p_worker_id,'claimed_at',now())
    from candidates c where j.id=c.id returning j.*
  ), app_state as (
    update public.job_applications a set execution_state='claimed',execution_last_error=null,updated_at=now()
    from claimed j cross join lateral jsonb_array_elements(j.input_refs) x
    where x->>'entity_type'='job_application' and a.id=(x->>'entity_id')::uuid and a.created_by=v_user returning a.id
  ) select c.* from claimed c;
end;
$function$;
revoke all on function public.velora_claim_browser_application_tasks(text,integer) from public,anon;
grant execute on function public.velora_claim_browser_application_tasks(text,integer) to authenticated;

create or replace function public.velora_claim_submission_tasks(p_worker_id text,p_limit integer default 1)
returns setof public.automation_jobs language plpgsql security definer set search_path='' as $function$
declare v_user uuid:=auth.uid(); v_org uuid; v_limit integer:=least(greatest(coalesce(p_limit,1),1),3);
begin
 if v_user is null then raise insufficient_privilege using message='Sign-in required'; end if;
 if p_worker_id is null or length(trim(p_worker_id))<8 or length(p_worker_id)>120 then raise invalid_parameter_value using message='Valid worker ID required'; end if;
 if not exists(select 1 from public.application_profiles p where p.user_id=v_user and p.automation_enabled=true and p.run_when_online=true) then raise insufficient_privilege using message='Browser automation is disabled'; end if;
 perform public.velora_sync_submission_cases(); perform public.velora_sync_submission_case_documents();
 for v_org in select distinct organization_id from public.organization_members where user_id=v_user loop
  insert into public.automation_jobs(organization_id,created_by,job_type,title,instructions,input_refs,output,status,priority,requires_human_approval,idempotency_key,task_family)
  select c.organization_id,v_user,'submission_execution',left('Submission execution: '||c.application_type||' — '||c.title,240),'Use only verified official HTTPS routes. Fill truthful supported fields and attach only linked documents. Never bypass human checkpoints or retry uncertain submissions.',jsonb_build_array(jsonb_build_object('entity_type','submission_case','entity_id',c.id::text)),jsonb_build_object('execution_state','awaiting_human_approval','submission_allowed',false,'application_type',c.application_type),'waiting_human',65,true,'submission-execution:'||c.id::text,'submission_execution'
  from public.velora_submission_cases c where c.organization_id=v_org and c.created_by=v_user and c.status='ready_for_review' and c.submission_route_verified=true and c.verified_submission_url is not null and c.execution_job_id is null
  on conflict(organization_id,idempotency_key) do nothing;
 end loop;
 return query with candidates as (
  select j.id from public.automation_jobs j join lateral(select (x->>'entity_id')::uuid case_id from jsonb_array_elements(j.input_refs) x where x->>'entity_type'='submission_case' limit 1) ref on true
  join public.velora_submission_cases c on c.id=ref.case_id and c.organization_id=j.organization_id and c.created_by=v_user
  where j.task_family='submission_execution' and j.organization_id in(select organization_id from public.organization_members where user_id=v_user)
    and j.available_at<=now() and j.attempts<j.max_attempts and c.status in ('queued','ready_for_review')
    and j.requires_human_approval is true and j.approved_by is not null and j.approved_at is not null
    and j.status='queued' and coalesce(j.output->>'execution_state','') not in ('submitting','submission_unknown')
  order by j.priority desc,j.created_at for update of j skip locked limit v_limit
 ), claimed as (
  update public.automation_jobs j set status='running',attempts=j.attempts+1,locked_at=now(),locked_by=p_worker_id,
    started_at=coalesce(j.started_at,now()),updated_at=now(),
    output=coalesce(j.output,'{}'::jsonb)||jsonb_build_object('execution_state','claimed','claimed_by_user',v_user,'claimed_by_worker',p_worker_id,'claimed_at',now())
  from candidates x where j.id=x.id returning j.*
 ), mark_cases as (
  update public.velora_submission_cases c set status='claimed',execution_job_id=j.id,updated_at=now()
  from claimed j cross join lateral jsonb_array_elements(j.input_refs) x
  where x->>'entity_type'='submission_case' and c.id=(x->>'entity_id')::uuid returning c.id
 ) select * from claimed;
end;
$function$;
revoke all on function public.velora_claim_submission_tasks(text,integer) from public,anon;
grant execute on function public.velora_claim_submission_tasks(text,integer) to authenticated;
