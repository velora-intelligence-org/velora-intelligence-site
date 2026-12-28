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
language sql stable security definer set search_path=''
as $function$
  select
    exists (
      select 1 from public.velora_provider_attestations a
      where a.subject_type=p_subject_type and a.subject_id=p_subject_id
        and a.organization_id=p_organization_id and a.owner_id=p_owner_id
        and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
        and a.attestation_type='route' and a.issued_at<=now() and a.expires_at>now()
        and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
    )
    and exists (
      select 1 from public.velora_provider_attestations a
      where a.subject_type=p_subject_type and a.subject_id=p_subject_id
        and a.organization_id=p_organization_id and a.owner_id=p_owner_id
        and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
        and a.attestation_type='adapter_test' and a.issued_at<=now() and a.expires_at>now()
        and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
    )
    and (
      not p_require_permission or exists (
        select 1 from public.velora_provider_attestations a
        where a.subject_type=p_subject_type and a.subject_id=p_subject_id
          and a.organization_id=p_organization_id and a.owner_id=p_owner_id
          and lower(a.provider_key)=lower(p_provider_key) and a.exact_url=p_exact_url
          and a.attestation_type='automation_permission' and a.issued_at<=now() and a.expires_at>now()
          and not exists(select 1 from public.velora_provider_attestation_revocations r where r.attestation_id=a.id)
      )
    );
$function$;
revoke all on function private.provider_attestations_active(text,uuid,uuid,uuid,text,text,boolean) from public,anon,authenticated,service_role;

-- User-facing read-only check. It never exposes evidence payloads and binds the
-- requested subject to the authenticated owner before returning a boolean.
create or replace function public.velora_check_provider_attestations(
  p_subject_type text,p_subject_id uuid,p_organization_id uuid,p_owner_id uuid,
  p_provider_key text,p_exact_url text,p_require_permission boolean default true
) returns boolean
language plpgsql stable security definer set search_path=''
as $function$
declare v_ok boolean:=false;
begin
  if auth.uid() is null or auth.uid() is distinct from p_owner_id then
    raise insufficient_privilege using message='Only the subject owner may check provider attestations';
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
