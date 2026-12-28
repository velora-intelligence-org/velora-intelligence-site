-- Provider-specific application execution authorization.
-- Routine job applications have no per-application human review gate, but every
-- submission requires standing owner opt-in, a fresh verified-open opportunity,
-- a tested adapter bound to the exact provider and URL, and explicit provider permission.
-- Generic funding/procurement cases remain owner-approved and require the same adapter gates.
-- Reconcile pre-existing application tasks conservatively without touching
-- submitting/submission_unknown attempts. Authorized ordinary jobs remain
-- eligible for automatic execution without a per-application approval step.
UPDATE public.automation_jobs j
SET status='queued',requires_human_approval=false,approved_by=NULL,approved_at=NULL,
    approval_reason=NULL,locked_at=NULL,locked_by=NULL,
    output=coalesce(j.output,'{}'::jsonb)||jsonb_build_object('execution_state','queued','submission_allowed',true),
    updated_at=now()
FROM public.job_applications a
JOIN public.application_profiles p ON p.user_id=a.created_by
JOIN public.sector_opportunities o ON o.id=coalesce(a.source_opportunity_id,a.opportunity_id)
WHERE j.task_family='application_submission'
  AND j.requires_human_approval=true
  AND j.status IN ('queued','running','waiting_human')
  AND coalesce(j.output->>'execution_state','') NOT IN ('submitting','submission_unknown')
  AND a.id=(SELECT (x->>'entity_id')::uuid FROM jsonb_array_elements(j.input_refs) x WHERE x->>'entity_type'='job_application' LIMIT 1)
  AND a.organization_id=j.organization_id AND a.created_by=j.created_by
  AND p.auto_submit_enabled=true AND p.require_approval_for_portal=false
  AND a.status='Ready for review' AND a.application_route='Permitted browser workflow'
  AND a.submission_route_verified=true AND a.verified_submission_url ~* '^https://'
  AND a.cv_document_id IS NOT NULL AND a.tailored_cv_draft IS NOT NULL
  AND a.adapter_verified=true
  AND a.adapter_verification_evidence->>'adapter_test_result'='passed'
  AND nullif(btrim(a.portal_provider),'') IS NOT NULL
  AND lower(coalesce(a.adapter_verification_evidence->>'provider_key',''))=lower(a.portal_provider)
  AND lower(coalesce(a.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(a.portal_provider)
  AND a.adapter_verification_evidence->>'tested_submission_url'=a.verified_submission_url
  AND a.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=a.verified_submission_url
  AND CASE WHEN pg_input_is_valid(a.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
    THEN (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() ELSE false END
  AND CASE WHEN pg_input_is_valid(a.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
    THEN (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() ELSE false END
  AND a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
  AND a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
  AND length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
  AND (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
    OR length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
  AND o.source_verified=true AND o.current_status_verification='verified_open'
  AND o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now();

-- Keep unverified, unsupported, stale or provider-mismatched applications as
-- genuine exceptions; do not treat them as ordinary auto-submit work.
UPDATE public.automation_jobs j
SET status='waiting_human',requires_human_approval=true,approved_by=NULL,approved_at=NULL,
    locked_at=NULL,locked_by=NULL,
    approval_reason='Manual exception: current-open status, exact provider permission, route or adapter verification is missing.',
    output=coalesce(j.output,'{}'::jsonb)||jsonb_build_object('execution_state','human_checkpoint','submission_allowed',false),
    updated_at=now()
WHERE j.task_family='application_submission'
  AND j.status IN ('queued','running')
  AND coalesce(j.output->>'execution_state','') NOT IN ('submitting','submission_unknown')
  AND NOT EXISTS (
    SELECT 1 FROM public.job_applications a
    JOIN public.application_profiles p ON p.user_id=a.created_by
    JOIN public.sector_opportunities o ON o.id=coalesce(a.source_opportunity_id,a.opportunity_id)
    WHERE a.id=(SELECT (x->>'entity_id')::uuid FROM jsonb_array_elements(j.input_refs) x WHERE x->>'entity_type'='job_application' LIMIT 1)
      AND a.organization_id=j.organization_id AND a.created_by=j.created_by
      AND p.auto_submit_enabled=true AND p.require_approval_for_portal=false
      AND a.status='Ready for review' AND a.application_route='Permitted browser workflow'
      AND a.submission_route_verified=true AND a.verified_submission_url ~* '^https://'
      AND a.cv_document_id IS NOT NULL AND a.tailored_cv_draft IS NOT NULL
      AND a.adapter_verified=true
      AND a.adapter_verification_evidence->>'adapter_test_result'='passed'
      AND nullif(btrim(a.portal_provider),'') IS NOT NULL
      AND lower(coalesce(a.adapter_verification_evidence->>'provider_key',''))=lower(a.portal_provider)
      AND lower(coalesce(a.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(a.portal_provider)
      AND a.adapter_verification_evidence->>'tested_submission_url'=a.verified_submission_url
      AND a.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=a.verified_submission_url
      AND CASE WHEN pg_input_is_valid(a.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
        THEN (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() ELSE false END
      AND CASE WHEN pg_input_is_valid(a.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
        THEN (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() ELSE false END
      AND a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
      AND a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      AND length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
      AND (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
        OR length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
      AND o.source_verified=true AND o.current_status_verification='verified_open'
      AND o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
  );

-- Funding, tender and procurement submission cases remain owner-approved.
UPDATE public.automation_jobs
SET status='waiting_human',locked_at=NULL,locked_by=NULL,
    approval_reason=coalesce(approval_reason,'Category-specific owner checkpoint required.'),
    output=coalesce(output,'{}'::jsonb)||jsonb_build_object('execution_state','awaiting_human_approval'),
    updated_at=now()
WHERE task_family='submission_execution' AND requires_human_approval=true
  AND approved_at IS NULL AND status IN ('queued','running')
  AND coalesce(output->>'execution_state','') NOT IN ('submitting','submission_unknown');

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
    where o.source_verified=true and o.current_status_verification='verified_open'
      and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
      and a.organization_id=v_org and a.created_by=v_user and a.status='Ready for review'
      and a.application_route='Permitted browser workflow' and a.submission_route_verified=true
      and a.verified_submission_url ~* '^https://' and a.cv_document_id is not null
      and a.tailored_cv_draft is not null and a.execution_state in ('not_queued','queued','ready')
      and p.auto_submit_enabled=true and p.require_approval_for_portal=false
      and a.adapter_verified=true
      and a.adapter_verification_evidence->>'adapter_test_result'='passed'
      and nullif(btrim(a.portal_provider),'') is not null
      and lower(coalesce(a.adapter_verification_evidence->>'provider_key',''))=lower(a.portal_provider)
      and lower(coalesce(a.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(a.portal_provider)
      and a.adapter_verification_evidence->>'tested_submission_url'=a.verified_submission_url
      and a.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=a.verified_submission_url
      and case when pg_input_is_valid(a.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
        then (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() else false end
      and case when pg_input_is_valid(a.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
        then (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() else false end
      and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
      and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
      and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
      and (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
        or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
      and o.source_verified=true
      and o.current_status_verification='verified_open'
      and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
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
      and a.cv_document_id is not null and a.tailored_cv_draft is not null
      and a.submission_route_verified=true and a.verified_submission_url ~* '^https://'
      and a.adapter_verified=true
      and a.adapter_verification_evidence->>'adapter_test_result'='passed'
      and nullif(btrim(a.portal_provider),'') is not null
      and lower(coalesce(a.adapter_verification_evidence->>'provider_key',''))=lower(a.portal_provider)
      and lower(coalesce(a.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(a.portal_provider)
      and a.adapter_verification_evidence->>'tested_submission_url'=a.verified_submission_url
      and a.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=a.verified_submission_url
      and case when pg_input_is_valid(a.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
        then (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() else false end
      and case when pg_input_is_valid(a.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
        then (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() else false end
      and nullif(a.adapter_verification_evidence->>'adapter_tested_at', '') is not null
      and nullif(a.adapter_verification_evidence #>> '{automation_permission,checked_at}', '') is not null
  and a.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
      and a.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
      and length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
      and (a.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
        or length(coalesce(a.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
      and exists(select 1 from public.sector_opportunities o
        where o.id=coalesce(a.source_opportunity_id,a.opportunity_id)
          and o.source_verified=true
      and o.current_status_verification='verified_open'
          and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now())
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
  from public.velora_submission_cases c
  join public.sector_opportunities o on o.id=c.opportunity_id
  where c.organization_id=v_org and c.created_by=v_user and c.status='ready_for_review'
    and c.submission_route_verified=true and c.verified_submission_url ~* '^https://'
    and c.adapter_verified=true and c.cv_document_id is not null
    and c.adapter_verification_evidence->>'adapter_test_result'='passed'
    and nullif(btrim(c.portal_provider),'') is not null
    and lower(coalesce(c.adapter_verification_evidence->>'provider_key',''))=lower(c.portal_provider)
    and lower(coalesce(c.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(c.portal_provider)
    and c.adapter_verification_evidence->>'tested_submission_url'=c.verified_submission_url
    and c.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=c.verified_submission_url
    and case when pg_input_is_valid(c.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
      then (c.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (c.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() else false end
    and case when pg_input_is_valid(c.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
      then (c.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (c.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() else false end
    and c.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
    and c.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
    and length(coalesce(c.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
    and (c.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
      or length(coalesce(c.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
    and o.source_verified=true and o.current_status_verification='verified_open'
    and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
    and c.execution_job_id is null
  on conflict(organization_id,idempotency_key) do nothing;
 end loop;
 return query with candidates as (
  select j.id from public.automation_jobs j join lateral(select (x->>'entity_id')::uuid case_id from jsonb_array_elements(j.input_refs) x where x->>'entity_type'='submission_case' limit 1) ref on true
  join public.velora_submission_cases c on c.id=ref.case_id and c.organization_id=j.organization_id and c.created_by=v_user
  join public.sector_opportunities o on o.id=c.opportunity_id
  where j.task_family='submission_execution' and j.organization_id in(select organization_id from public.organization_members where user_id=v_user)
    and j.available_at<=now() and j.attempts<j.max_attempts and c.status in ('queued','ready_for_review')
    and c.submission_route_verified=true and c.verified_submission_url ~* '^https://'
    and c.adapter_verified=true and c.cv_document_id is not null
    and c.adapter_verification_evidence->>'adapter_test_result'='passed'
    and nullif(btrim(c.portal_provider),'') is not null
    and lower(coalesce(c.adapter_verification_evidence->>'provider_key',''))=lower(c.portal_provider)
    and lower(coalesce(c.adapter_verification_evidence #>> '{automation_permission,provider_key}',''))=lower(c.portal_provider)
    and c.adapter_verification_evidence->>'tested_submission_url'=c.verified_submission_url
    and c.adapter_verification_evidence #>> '{automation_permission,verified_submission_url}'=c.verified_submission_url
    and case when pg_input_is_valid(c.adapter_verification_evidence->>'adapter_tested_at','timestamptz')
      then (c.adapter_verification_evidence->>'adapter_tested_at')::timestamptz>=now()-interval '30 days' AND (c.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now() else false end
    and case when pg_input_is_valid(c.adapter_verification_evidence #>> '{automation_permission,checked_at}','timestamptz')
      then (c.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz>=now()-interval '30 days' AND (c.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now() else false end
    and c.adapter_verification_evidence #>> '{automation_permission,status}'='permitted'
    and c.adapter_verification_evidence #>> '{automation_permission,terms_url}' ~* '^https://'
    and length(coalesce(c.adapter_verification_evidence #>> '{automation_permission,permission_basis}',''))>=30
    and (c.adapter_verification_evidence #>> '{automation_permission,explicit_vendor_approval}'='true'
      or length(coalesce(c.adapter_verification_evidence #>> '{automation_permission,terms_clause}',''))>=20)
    and o.source_verified=true and o.current_status_verification='verified_open'
    and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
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


-- Application and submission-case records are personal work products.
-- Organization membership alone must not let another member replace a CV, alter
-- tailored content, change the owner, or mutate a submission case.
CREATE OR REPLACE FUNCTION public.velora_guard_personal_application_ownership()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $function$
DECLARE
  v_old jsonb := to_jsonb(OLD);
  v_new jsonb := to_jsonb(NEW);
  v_field text;
BEGIN
  IF current_user = 'anon' THEN
    RAISE insufficient_privilege USING message='Only the application owner may update this record';
  ELSIF current_user = 'authenticated' THEN
    IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM OLD.created_by THEN
      RAISE insufficient_privilege USING message='Only the application owner may update this record';
    END IF;
    IF NEW.created_by IS DISTINCT FROM OLD.created_by
       OR NEW.organization_id IS DISTINCT FROM OLD.organization_id THEN
      RAISE insufficient_privilege USING message='Application ownership and workspace binding are immutable';
    END IF;
    -- Route, provider, adapter and permission evidence are system attestations.
    -- An owner may edit their CV/draft, but cannot mint, revoke or rewrite these
    -- fields directly; trusted server-side verification must do so.
    FOREACH v_field IN ARRAY ARRAY[
      'application_route',
      'submission_route_verified',
      'verified_submission_url',
      'portal_provider',
      'adapter_verified',
      'adapter_verification_evidence'
    ] LOOP
      IF v_old->v_field IS DISTINCT FROM v_new->v_field THEN
        RAISE insufficient_privilege USING message='Only trusted server-side verification may change route, provider or adapter attestations';
      END IF;
    END LOOP;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS velora_guard_job_application_owner ON public.job_applications;
CREATE TRIGGER velora_guard_job_application_owner
BEFORE UPDATE ON public.job_applications
FOR EACH ROW EXECUTE FUNCTION public.velora_guard_personal_application_ownership();

DROP TRIGGER IF EXISTS velora_guard_submission_case_owner ON public.velora_submission_cases;
CREATE TRIGGER velora_guard_submission_case_owner
BEFORE UPDATE ON public.velora_submission_cases
FOR EACH ROW EXECUTE FUNCTION public.velora_guard_personal_application_ownership();

-- Owner/admin decisions are committed with their audit event in one transaction.
-- Atomically record an application-task approval decision and its audit event.
-- This migration must be tested in staging before any production application.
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

  IF NOT FOUND OR (v_owner_id <> p_approver_id AND lower(coalesce(v_role, '')) NOT IN ('owner', 'admin')) THEN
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

-- Provision separate non-login identities. The external issuer connects as
-- the login role only after out-of-band credential provisioning, then explicitly
-- SET ROLE to the non-login attestor. INHERIT FALSE prevents accidental privilege
-- inheritance; never grant either role to service_role or authenticator.
DO $provider_attestor_roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_provider_attestor') THEN
    EXECUTE 'CREATE ROLE velora_provider_attestor NOLOGIN NOSUPERUSER NOBYPASSRLS';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_provider_attestor_login') THEN
    EXECUTE 'CREATE ROLE velora_provider_attestor_login NOLOGIN NOSUPERUSER NOBYPASSRLS';
  END IF;
END;
$provider_attestor_roles$;
ALTER ROLE velora_provider_attestor NOLOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS;
ALTER ROLE velora_provider_attestor_login NOLOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS;
GRANT velora_provider_attestor TO velora_provider_attestor_login WITH INHERIT FALSE;
COMMENT ON ROLE velora_provider_attestor IS
  'Non-login least-privilege role for provider attestation writes; only the isolated verifier login may SET ROLE to it.';
COMMENT ON ROLE velora_provider_attestor_login IS
  'Non-login connection identity for the isolated provider verifier; enable LOGIN and set a secret out of band only after staging review.';

-- Provider route and adapter attestations are security-sensitive server evidence.
-- Application owners may edit application content, but cannot mint or alter
-- verified route, adapter-test, or provider-permission assertions themselves.
CREATE OR REPLACE FUNCTION private.guard_application_provider_attestations()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $guard$
DECLARE
  v_is_provider_attestor boolean := current_user = 'velora_provider_attestor';
  v_attestation_columns text[] := ARRAY[
    'submission_route_verified','adapter_verified','verified_submission_url',
    'portal_provider','adapter_verification_evidence'
  ];
BEGIN
  -- Fail closed for every principal except the explicitly designated role.
  -- This migration creates locked NOLOGIN identities and SET-only membership; it does not provision credentials or an issuer runtime.
  IF TG_OP='INSERT' THEN
    IF v_is_provider_attestor THEN
      RAISE insufficient_privilege USING MESSAGE='Provider attestors may update attestations only; they cannot create application records';
    END IF;
    IF NEW.submission_route_verified IS TRUE
       OR NEW.adapter_verified IS TRUE
       OR nullif(btrim(coalesce(NEW.verified_submission_url,'')),'') IS NOT NULL
       OR (nullif(btrim(coalesce(NEW.portal_provider,'')),'') IS NOT NULL AND lower(btrim(NEW.portal_provider)) <> 'generic')
       OR coalesce(NEW.adapter_verification_evidence,'{}'::jsonb) <> '{}'::jsonb THEN
      RAISE insufficient_privilege USING MESSAGE='Verified provider routes and adapter evidence must be issued by the dedicated provider-attestor role';
    END IF;
  ELSIF v_is_provider_attestor THEN
    RAISE NOTICE 'attestor trigger table=% caller=% old_role_title=% new_role_title=% old_title=% new_title=%', TG_TABLE_NAME,current_user,to_jsonb(OLD)->>'role_title',to_jsonb(NEW)->>'role_title',to_jsonb(OLD)->>'title',to_jsonb(NEW)->>'title';
    -- A broader future grant still cannot let the issuer change applicant data.
    IF TG_TABLE_NAME='job_applications' THEN
      IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.role_title IS DISTINCT FROM OLD.role_title
        OR NEW.source_opportunity_id IS DISTINCT FROM OLD.source_opportunity_id
        OR NEW.opportunity_id IS DISTINCT FROM OLD.opportunity_id
        OR NEW.status IS DISTINCT FROM OLD.status
        OR NEW.application_route IS DISTINCT FROM OLD.application_route
        OR NEW.cv_document_id IS DISTINCT FROM OLD.cv_document_id
        OR NEW.tailored_cv_draft IS DISTINCT FROM OLD.tailored_cv_draft
        OR NEW.execution_state IS DISTINCT FROM OLD.execution_state
        OR NEW.execution_last_error IS DISTINCT FROM OLD.execution_last_error
        OR NEW.updated_at IS DISTINCT FROM OLD.updated_at THEN
        RAISE insufficient_privilege USING MESSAGE='Provider attestors may modify provider attestation columns only';
      END IF;
    ELSIF TG_TABLE_NAME='velora_submission_cases' THEN
      IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.organization_id IS DISTINCT FROM OLD.organization_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.application_type IS DISTINCT FROM OLD.application_type
        OR NEW.title IS DISTINCT FROM OLD.title
        OR NEW.status IS DISTINCT FROM OLD.status
        OR NEW.opportunity_id IS DISTINCT FROM OLD.opportunity_id
        OR NEW.cv_document_id IS DISTINCT FROM OLD.cv_document_id
        OR NEW.execution_job_id IS DISTINCT FROM OLD.execution_job_id
        OR NEW.updated_at IS DISTINCT FROM OLD.updated_at THEN
        RAISE insufficient_privilege USING MESSAGE='Provider attestors may modify provider attestation columns only';
      END IF;
    END IF;
    IF EXISTS (
      SELECT 1
      FROM jsonb_each(to_jsonb(NEW)) AS n(key,value)
      FULL JOIN jsonb_each(to_jsonb(OLD)) AS o(key,value) USING (key)
      WHERE NOT (key = ANY(v_attestation_columns))
        AND n.value IS DISTINCT FROM o.value
    ) THEN
      RAISE insufficient_privilege USING MESSAGE='Provider attestors may modify provider attestation columns only';
    END IF;
  ELSIF NEW.submission_route_verified IS DISTINCT FROM OLD.submission_route_verified
     OR NEW.adapter_verified IS DISTINCT FROM OLD.adapter_verified
     OR NEW.verified_submission_url IS DISTINCT FROM OLD.verified_submission_url
     OR NEW.portal_provider IS DISTINCT FROM OLD.portal_provider
     OR NEW.adapter_verification_evidence IS DISTINCT FROM OLD.adapter_verification_evidence THEN
    RAISE insufficient_privilege USING MESSAGE='Only the dedicated provider-attestor role may change provider attestations';
  END IF;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION private.guard_application_provider_attestations() FROM PUBLIC,anon,authenticated;

-- The dedicated issuer is not an RLS bypass role. Give it narrowly scoped
-- read access to route/provider metadata and column-level updates only.
GRANT USAGE ON SCHEMA public TO velora_provider_attestor;
-- The existing personal-record trigger calls Supabase Auth helpers as the
-- invoking database role. Grant only the helper access required by that guard.
GRANT USAGE ON SCHEMA auth TO velora_provider_attestor;
GRANT EXECUTE ON FUNCTION auth.role() TO velora_provider_attestor;
GRANT EXECUTE ON FUNCTION auth.uid() TO velora_provider_attestor;
GRANT SELECT (
  id,organization_id,created_by,role_title,portal_provider,source_opportunity_id,
  opportunity_id,status,application_route,submission_route_verified,
  verified_submission_url,adapter_verified,adapter_verification_evidence
) ON public.job_applications TO velora_provider_attestor;
GRANT UPDATE (
  submission_route_verified,adapter_verified,verified_submission_url,
  portal_provider,adapter_verification_evidence
) ON public.job_applications TO velora_provider_attestor;
GRANT SELECT (
  id,organization_id,created_by,application_type,title,status,opportunity_id,
  portal_provider,submission_route_verified,verified_submission_url,
  adapter_verified,adapter_verification_evidence
) ON public.velora_submission_cases TO velora_provider_attestor;
GRANT UPDATE (
  submission_route_verified,adapter_verified,verified_submission_url,
  portal_provider,adapter_verification_evidence
) ON public.velora_submission_cases TO velora_provider_attestor;

DROP POLICY IF EXISTS job_applications_provider_attestor_select ON public.job_applications;
CREATE POLICY job_applications_provider_attestor_select
  ON public.job_applications FOR SELECT TO velora_provider_attestor
  USING (organization_id IS NOT NULL AND created_by IS NOT NULL AND status='Ready for review');
DROP POLICY IF EXISTS job_applications_provider_attestor_update ON public.job_applications;
CREATE POLICY job_applications_provider_attestor_update
  ON public.job_applications FOR UPDATE TO velora_provider_attestor
  USING (organization_id IS NOT NULL AND created_by IS NOT NULL AND status='Ready for review')
  WITH CHECK (organization_id IS NOT NULL AND created_by IS NOT NULL AND status='Ready for review');

DROP POLICY IF EXISTS velora_submission_cases_provider_attestor_select ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_provider_attestor_select
  ON public.velora_submission_cases FOR SELECT TO velora_provider_attestor
  USING (organization_id IS NOT NULL AND created_by IS NOT NULL AND status IN ('draft','ready_for_review'));
DROP POLICY IF EXISTS velora_submission_cases_provider_attestor_update ON public.velora_submission_cases;
CREATE POLICY velora_submission_cases_provider_attestor_update
  ON public.velora_submission_cases FOR UPDATE TO velora_provider_attestor
  USING (organization_id IS NOT NULL AND created_by IS NOT NULL AND status IN ('draft','ready_for_review'))
  WITH CHECK (organization_id IS NOT NULL AND created_by IS NOT NULL AND status IN ('draft','ready_for_review'));

-- Previously stored JSON attestations have no trusted provenance guarantee.
-- Invalidate them until a trusted server-side verifier reissues the exact evidence.
UPDATE public.job_applications
SET submission_route_verified=false,
    adapter_verified=false,
    adapter_verification_evidence='{}'::jsonb,
    updated_at=now()
WHERE submission_route_verified IS TRUE
   OR adapter_verified IS TRUE
   OR coalesce(adapter_verification_evidence,'{}'::jsonb) <> '{}'::jsonb;

UPDATE public.velora_submission_cases
SET submission_route_verified=false,
    adapter_verified=false,
    adapter_verification_evidence='{}'::jsonb,
    updated_at=now()
WHERE submission_route_verified IS TRUE
   OR adapter_verified IS TRUE
   OR coalesce(adapter_verification_evidence,'{}'::jsonb) <> '{}'::jsonb;

-- Install the deny-by-default trigger only after the one-time migration cleanup.
-- The cleanup above is migration-owner work, not an attestation issuance path.
DROP TRIGGER IF EXISTS guard_job_application_provider_attestations ON public.job_applications;
CREATE TRIGGER guard_job_application_provider_attestations
BEFORE INSERT OR UPDATE ON public.job_applications
FOR EACH ROW EXECUTE FUNCTION private.guard_application_provider_attestations();

DROP TRIGGER IF EXISTS guard_submission_case_provider_attestations ON public.velora_submission_cases;
CREATE TRIGGER guard_submission_case_provider_attestations
BEFORE INSERT OR UPDATE ON public.velora_submission_cases
FOR EACH ROW EXECUTE FUNCTION private.guard_application_provider_attestations();

-- Legacy JSON evidence was used by the earlier reconciliation above. Once that
-- evidence is invalidated, move every non-in-flight application task back to a
-- fail-closed human checkpoint. The claim RPC also rechecks the application,
-- but queue state must never advertise stale authorization as submission-ready.
UPDATE public.automation_jobs
SET status='waiting_human',
    requires_human_approval=true,
    approved_by=NULL,
    approved_at=NULL,
    approval_reason='Provider route and adapter attestations were invalidated; trusted verification is required before re-queueing.',
    locked_at=NULL,
    locked_by=NULL,
    output=coalesce(output,'{}'::jsonb)||jsonb_build_object(
      'execution_state','human_checkpoint',
      'submission_allowed',false
    ),
    updated_at=now()
WHERE task_family='application_submission'
  AND status IN ('queued','running','waiting_human')
  AND coalesce(output->>'execution_state','') NOT IN ('submitting','submission_unknown');

