-- Append-only, subject-bound provider attestations.
-- Existing mutable JSON evidence is intentionally NOT backfilled: it is not trusted provenance.
-- No issuer credential is provisioned by this migration. The dedicated role remains NOLOGIN.

do $roles$
begin
  if not exists(select 1 from pg_roles where rolname='velora_provider_attestor') then
    create role velora_provider_attestor nologin nosuperuser nobypassrls;
  end if;
  if not exists(select 1 from pg_roles where rolname='velora_provider_revoker') then
    create role velora_provider_revoker nologin nosuperuser nobypassrls;
  end if;
end;
$roles$;

alter role velora_provider_attestor nologin nosuperuser nocreaterole nocreatedb nobypassrls;
alter role velora_provider_revoker nologin nosuperuser nocreaterole nocreatedb nobypassrls;

create table if not exists public.velora_provider_attestations (
  id uuid primary key default gen_random_uuid(),
  subject_type text not null check (subject_type in ('job_application','submission_case')),
  subject_id uuid not null,
  organization_id uuid not null,
  owner_id uuid not null,
  provider_key text not null check (length(btrim(provider_key)) between 2 and 120),
  exact_url text not null check (exact_url ~* '^https://'),
  attestation_type text not null check (attestation_type in ('route','adapter_test','automation_permission')),
  evidence jsonb not null check (jsonb_typeof(evidence)='object' and evidence <> '{}'::jsonb),
  evidence_reference text not null check (length(btrim(evidence_reference)) >= 6),
  issuer_principal text not null,
  issued_at timestamptz not null default now(),
  expires_at timestamptz not null,
  constraint velora_provider_attestations_expiry check (expires_at > issued_at and expires_at <= issued_at + interval '30 days')
);

create index if not exists velora_provider_attestations_subject_lookup
  on public.velora_provider_attestations(subject_type,subject_id,attestation_type,issued_at desc);
create index if not exists velora_provider_attestations_scope_lookup
  on public.velora_provider_attestations(organization_id,owner_id,provider_key,exact_url);

create table if not exists public.velora_provider_attestation_revocations (
  id uuid primary key default gen_random_uuid(),
  attestation_id uuid not null references public.velora_provider_attestations(id),
  revoked_by text not null,
  reason text not null check (length(btrim(reason)) >= 12),
  revoked_at timestamptz not null default now(),
  evidence_reference text
);
create index if not exists velora_provider_attestation_revocations_lookup
  on public.velora_provider_attestation_revocations(attestation_id,revoked_at);

alter table public.velora_provider_attestations enable row level security;
alter table public.velora_provider_attestation_revocations enable row level security;
revoke all on public.velora_provider_attestations,public.velora_provider_attestation_revocations from public,anon,authenticated,service_role;
grant usage on schema public to velora_provider_attestor,velora_provider_revoker;
grant insert on public.velora_provider_attestations to velora_provider_attestor;
grant insert on public.velora_provider_attestation_revocations to velora_provider_revoker;
grant select on public.velora_provider_attestations,public.velora_provider_attestation_revocations to velora_provider_attestor,velora_provider_revoker;

create policy velora_provider_attestations_issuer_read
  on public.velora_provider_attestations for select
  to velora_provider_attestor,velora_provider_revoker using (true);
create policy velora_provider_attestations_issuer_insert
  on public.velora_provider_attestations for insert
  to velora_provider_attestor with check (true);
create policy velora_provider_revocations_issuer_read
  on public.velora_provider_attestation_revocations for select
  to velora_provider_attestor,velora_provider_revoker using (true);
create policy velora_provider_revocations_issuer_insert
  on public.velora_provider_attestation_revocations for insert
  to velora_provider_revoker with check (true);

create or replace function private.guard_provider_attestation_append_only()
returns trigger language plpgsql set search_path=''
as $guard$
begin
  if tg_op <> 'INSERT' then
    raise insufficient_privilege using message='Provider attestations and revocations are append-only; UPDATE and DELETE are forbidden';
  end if;
  if tg_table_name='velora_provider_attestations' then
    if current_user <> 'velora_provider_attestor' then
      raise insufficient_privilege using message='Only the dedicated provider-attestor principal may issue attestations';
    end if;
    if new.issuer_principal is distinct from current_user then
      raise insufficient_privilege using message='Attestation issuer principal must match the effective database role';
    end if;
    if new.issued_at > now() or new.issued_at < now()-interval '1 minute' then
      raise check_violation using message='Attestation issue time must be current and cannot be backdated';
    end if;
    if new.expires_at <= now() or new.expires_at > now()+interval '30 days' then
      raise check_violation using message='Attestation expiry must be in the future and no more than 30 days away';
    end if;
  else
    if current_user <> 'velora_provider_revoker' then
      raise insufficient_privilege using message='Only the dedicated provider-revoker principal may append revocations';
    end if;
    if new.revoked_by is distinct from current_user then
      raise insufficient_privilege using message='Revocation actor must match the effective database role';
    end if;
    if not exists(select 1 from public.velora_provider_attestations a where a.id=new.attestation_id) then
      raise foreign_key_violation using message='Revocation must reference an existing attestation';
    end if;
  end if;
  return new;
end;
$guard$;
revoke all on function private.guard_provider_attestation_append_only() from public,anon,authenticated,service_role;
create trigger velora_provider_attestations_append_only
before insert or update or delete on public.velora_provider_attestations
for each row execute function private.guard_provider_attestation_append_only();
create trigger velora_provider_attestation_revocations_append_only
before insert or update or delete on public.velora_provider_attestation_revocations
for each row execute function private.guard_provider_attestation_append_only();

create or replace function private.provider_attestations_active(
  p_subject_type text,p_subject_id uuid,p_organization_id uuid,p_owner_id uuid,
  p_provider_key text,p_exact_url text,p_require_permission boolean
) returns boolean
language plpgsql volatile security definer set search_path=''
as $function$
declare v_route uuid; v_adapter uuid; v_permission uuid;
begin
  -- Lock the selected immutable assertions. A concurrent revocation insert
  -- takes a foreign-key KEY SHARE lock and must serialize against these locks.
  select a.id into v_route
  from public.velora_provider_attestations a
  where a.subject_type=p_subject_type and a.subject_id=p_subject_id
    and a.organization_id=p_organization_id and a.owner_id=p_owner_id
    and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
    and a.attestation_type='route' and a.issued_at<=statement_timestamp() and a.expires_at>statement_timestamp()
    and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
  order by a.issued_at desc limit 1 for update;
  if v_route is null then return false; end if;
  -- Re-read revocation after any lock wait so a concurrently committed event
  -- cannot be hidden by the original statement snapshot.
  perform 1 from public.velora_provider_attestation_revocations r where r.attestation_id=v_route;
  if found then return false; end if;

  select a.id into v_adapter
  from public.velora_provider_attestations a
  where a.subject_type=p_subject_type and a.subject_id=p_subject_id
    and a.organization_id=p_organization_id and a.owner_id=p_owner_id
    and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
    and a.attestation_type='adapter_test' and a.issued_at<=statement_timestamp() and a.expires_at>statement_timestamp()
    and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
  order by a.issued_at desc limit 1 for update;
  if v_adapter is null then return false; end if;
  perform 1 from public.velora_provider_attestation_revocations r where r.attestation_id=v_adapter;
  if found then return false; end if;

  if p_require_permission then
    select a.id into v_permission
    from public.velora_provider_attestations a
    where a.subject_type=p_subject_type and a.subject_id=p_subject_id
      and a.organization_id=p_organization_id and a.owner_id=p_owner_id
      and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
      and a.attestation_type='automation_permission' and a.issued_at<=statement_timestamp() and a.expires_at>statement_timestamp()
      and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
    order by a.issued_at desc limit 1 for update;
    if v_permission is null then return false; end if;
    perform 1 from public.velora_provider_attestation_revocations r where r.attestation_id=v_permission;
    if found then return false; end if;
  end if;
  return true;
end;
$function$;
revoke all on function private.provider_attestations_active(text,uuid,uuid,uuid,text,text,boolean) from public,anon,authenticated,service_role;
;
revoke all on function private.provider_attestations_active(text,uuid,uuid,uuid,text,text,boolean) from public,anon,authenticated,service_role;

-- User-facing read-only check. It never exposes evidence payloads and binds the
-- requested subject to the authenticated owner before returning a boolean.
create or replace function public.velora_check_provider_attestations(
  p_subject_type text,p_subject_id uuid,p_organization_id uuid,p_owner_id uuid,
  p_provider_key text,p_exact_url text,p_require_permission boolean default true
) returns boolean
language plpgsql volatile security definer set search_path=''
as $function$
declare v_ok boolean:=false;
begin
  if auth.uid() is null or auth.uid() is distinct from p_owner_id then
    return false;
  end if;
  if p_subject_type='job_application' then
    select private.provider_attestations_active(p_subject_type,a.id,a.organization_id,a.created_by,
      a.portal_provider,a.verified_submission_url,p_require_permission)
      into v_ok
    from public.job_applications a
    where a.id=p_subject_id and a.organization_id=p_organization_id and a.created_by=p_owner_id
      and a.portal_provider=p_provider_key and a.verified_submission_url=p_exact_url;
  elsif p_subject_type='submission_case' then
    select private.provider_attestations_active(p_subject_type,c.id,c.organization_id,c.created_by,
      c.portal_provider,c.verified_submission_url,p_require_permission)
      into v_ok
    from public.velora_submission_cases c
    where c.id=p_subject_id and c.organization_id=p_organization_id and c.created_by=p_owner_id
      and c.portal_provider=p_provider_key and c.verified_submission_url=p_exact_url;
  else
    raise invalid_parameter_value using message='Unsupported provider attestation subject type';
  end if;
  return coalesce(v_ok,false);
end;
$function$;
revoke all on function public.velora_check_provider_attestations(text,uuid,uuid,uuid,text,text,boolean) from public,anon;
grant execute on function public.velora_check_provider_attestations(text,uuid,uuid,uuid,text,text,boolean) to authenticated;

-- Central claim guard: every SQL claim path must pass the same append-only
-- evidence test at the instant the job transitions to running/claimed.
create or replace function private.guard_provider_attested_job_claim()
returns trigger language plpgsql security definer set search_path=''
as $function$
declare v_ref jsonb; v_subject_id uuid; v_org uuid; v_owner uuid; v_provider text; v_url text; v_type text; v_need_permission boolean;
begin
  if coalesce(new.task_family,'') not in ('application_submission','submission_execution')
     or new.status <> 'running'
     or coalesce(new.output->>'execution_state','') <> 'claimed' then
    return new;
  end if;
  select e.value into v_ref from jsonb_array_elements(coalesce(new.input_refs,'[]'::jsonb)) as e(value)
    where e.value->>'entity_type'=case when new.task_family='application_submission' then 'job_application' else 'submission_case' end
    limit 1;
  if v_ref is null or nullif(v_ref->>'entity_id','') is null then
    raise insufficient_privilege using message='Claim blocked: provider-attested subject reference is missing';
  end if;
  begin v_subject_id:=(v_ref->>'entity_id')::uuid;
  exception when others then
    raise insufficient_privilege using message='Claim blocked: provider-attested subject reference is invalid';
  end;
  v_need_permission := new.task_family='application_submission';
  if v_need_permission then
    select a.organization_id,a.created_by,a.portal_provider,a.verified_submission_url
      into v_org,v_owner,v_provider,v_url
    from public.job_applications a
    where a.id=v_subject_id and a.organization_id=new.organization_id and a.created_by=new.created_by;
  else
    select c.organization_id,c.created_by,c.portal_provider,c.verified_submission_url
      into v_org,v_owner,v_provider,v_url
    from public.velora_submission_cases c
    where c.id=v_subject_id and c.organization_id=new.organization_id and c.created_by=new.created_by;
  end if;
  if v_org is null or v_owner is null or v_provider is null or v_url is null
     or not private.provider_attestations_active(
       case when v_need_permission then 'job_application' else 'submission_case' end,
       v_subject_id,v_org,v_owner,v_provider,v_url,v_need_permission
     ) then
    raise insufficient_privilege using message='Claim blocked: missing, mismatched, expired or revoked append-only provider attestations';
  end if;
  return new;
end;
$function$;
revoke all on function private.guard_provider_attested_job_claim() from public,anon,authenticated,service_role;
drop trigger if exists automation_jobs_provider_attestation_claim_guard on public.automation_jobs;
create trigger automation_jobs_provider_attestation_claim_guard
before insert or update of status,output,task_family,input_refs on public.automation_jobs
for each row execute function private.guard_provider_attested_job_claim();

comment on table public.velora_provider_attestations is
  'Append-only provider route, adapter-test and automation-permission assertions. Mutable legacy JSON is not authoritative.';
comment on table public.velora_provider_attestation_revocations is
  'Append-only authenticated revocation events. Revocation invalidates an attestation without rewriting history.';


-- Override both claim RPCs so append-only attestations participate in candidate
-- selection as well as the central BEFORE UPDATE claim guard above. Legacy JSON
-- remains a compatibility consistency check, never sufficient authority alone.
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
      and private.provider_attestations_active('job_application',a.id,a.organization_id,a.created_by,a.portal_provider,a.verified_submission_url,true)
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
      and private.provider_attestations_active('job_application',a.id,a.organization_id,a.created_by,a.portal_provider,a.verified_submission_url,true)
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
          and o.current_status_checked_at>=now()-interval '7 days' AND o.current_status_checked_at<=now()
      and private.provider_attestations_active('job_application',a.id,a.organization_id,a.created_by,a.portal_provider,a.verified_submission_url,true))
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
    and private.provider_attestations_active('submission_case',c.id,c.organization_id,c.created_by,c.portal_provider,c.verified_submission_url,false)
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
    and private.provider_attestations_active('submission_case',c.id,c.organization_id,c.created_by,c.portal_provider,c.verified_submission_url,false)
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
