-- Protect opportunity verification and source-rights fields from member self-attestation.
-- Member-created imports remain possible, but are forced to unverified defaults.
-- Human eligibility review is owner-only, evidence-backed, and durably audited.

create table if not exists public.sector_opportunity_review_events (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete restrict,
  opportunity_id uuid not null references public.sector_opportunities(id) on delete restrict,
  actor_id uuid not null references auth.users(id),
  event_type text not null check (event_type in ('human_source_review','human_eligibility_review','human_workflow_review')),
  prior_state jsonb not null default '{}'::jsonb,
  new_state jsonb not null default '{}'::jsonb,
  evidence_url text,
  evidence_note text,
  created_at timestamptz not null default now()
);

create index if not exists sector_opportunity_review_events_org_created_idx
  on public.sector_opportunity_review_events (organization_id, created_at desc);
create index if not exists sector_opportunity_review_events_opportunity_created_idx
  on public.sector_opportunity_review_events (opportunity_id, created_at desc);

alter table public.sector_opportunity_review_events enable row level security;
drop policy if exists sector_opportunity_review_events_owner_select
  on public.sector_opportunity_review_events;
create policy sector_opportunity_review_events_owner_select
  on public.sector_opportunity_review_events
  for select to authenticated
  using (exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.owner_id = (select auth.uid())
  ));

revoke all on public.sector_opportunity_review_events from public, anon, authenticated, service_role;
grant select on public.sector_opportunity_review_events to authenticated;
revoke update, delete, truncate, references, trigger
  on public.sector_opportunity_review_events from public, anon, authenticated, service_role;

create or replace function public.velora_reject_sector_opportunity_review_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $review_audit$
begin
  raise insufficient_privilege using message = 'Opportunity review audit is append-only';
end;
$review_audit$;

revoke all on function public.velora_reject_sector_opportunity_review_event_mutation()
  from public, anon, authenticated, service_role;

drop trigger if exists trg_sector_opportunity_review_events_no_row_mutation
  on public.sector_opportunity_review_events;
create trigger trg_sector_opportunity_review_events_no_row_mutation
before update or delete on public.sector_opportunity_review_events
for each row execute function public.velora_reject_sector_opportunity_review_event_mutation();

drop trigger if exists trg_sector_opportunity_review_events_no_truncate
  on public.sector_opportunity_review_events;
create trigger trg_sector_opportunity_review_events_no_truncate
before truncate on public.sector_opportunity_review_events
for each statement execute function public.velora_reject_sector_opportunity_review_event_mutation();

create or replace function public.velora_guard_sector_opportunity_verification()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user in ('postgres', 'service_role')
     or coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  if coalesce(auth.role(), '') <> 'authenticated' or auth.uid() is null then
    raise insufficient_privilege using message = 'Authenticated workspace user required';
  end if;

  if tg_op = 'INSERT' then
    -- User-supplied listing data is never verification evidence.
    new.source_verified := false;
    new.current_status_verification := 'unverified';
    new.current_status_checked_at := null;
    new.eligibility_status := 'unassessed';
    new.eligible_countries := array[]::text[];
    new.status := 'new';
    return new;
  end if;

  if new.source_verified is distinct from old.source_verified
     or new.current_status_verification is distinct from old.current_status_verification
     or new.current_status_checked_at is distinct from old.current_status_checked_at
     or new.eligibility_status is distinct from old.eligibility_status
     or new.eligible_countries is distinct from old.eligible_countries then
    raise insufficient_privilege using message = 'Opportunity verification fields are controlled by trusted verifiers and the owner review RPC';
  end if;

  return new;
end;
$$;

revoke all on function public.velora_guard_sector_opportunity_verification()
  from public, anon, authenticated;

drop trigger if exists trg_velora_guard_sector_opportunity_verification
  on public.sector_opportunities;
create trigger trg_velora_guard_sector_opportunity_verification
before insert or update on public.sector_opportunities
for each row execute function public.velora_guard_sector_opportunity_verification();

-- Remove broad member UPDATE access. Importers and trusted verifiers use service_role.
revoke update on public.sector_opportunities from public, anon, authenticated;
revoke truncate, references, trigger on public.sector_opportunities from public, anon, authenticated;
revoke truncate, references, trigger on public.sector_source_registry from public, anon, authenticated;
revoke update (source_verified, current_status_verification, current_status_checked_at, eligibility_status, eligible_countries)
  on public.sector_opportunities from public, anon, authenticated;
drop policy if exists sector_opportunities_update_member on public.sector_opportunities;

create or replace function public.velora_guard_sector_source_registry_rights()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if current_user in ('postgres', 'supabase_admin') then
    return new;
  end if;

  if current_user = 'service_role'
     or coalesce(auth.role(), '') = 'service_role' then
    if tg_op = 'INSERT' then
      -- Importers may discover a source, but cannot approve its rights or activate it.
      new.rights_status := 'unreviewed';
      new.permitted_fields := array[]::text[];
      new.access_mode := 'manual';
      new.enabled := false;
      new.health_status := 'not_tested';
      new.last_checked_at := null;
      new.last_success_at := null;
      new.last_error := null;
      new.coverage_scope := 'unspecified';
      new.country_codes := array[]::text[];
      new.language_codes := array[]::text[];
      new.refresh_interval_minutes := null;
      new.rate_limit_policy := null;
      return new;
    end if;

    -- Shared service_role credentials are used by scheduled and user-triggered
    -- importers. Preserve all source identity and permission fields on conflict;
    -- workers may update operational health only.
    new.id := old.id;
    new.organization_id := old.organization_id;
    new.sector := old.sector;
    new.source_name := old.source_name;
    new.source_type := old.source_type;
    new.source_url := old.source_url;
    new.access_mode := old.access_mode;
    new.terms_url := old.terms_url;
    new.rights_status := old.rights_status;
    new.permitted_fields := old.permitted_fields;
    new.enabled := old.enabled;
    new.coverage_scope := old.coverage_scope;
    new.country_codes := old.country_codes;
    new.language_codes := old.language_codes;
    new.refresh_interval_minutes := old.refresh_interval_minutes;
    new.rate_limit_policy := old.rate_limit_policy;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    return new;
  end if;

  if coalesce(auth.role(), '') <> 'authenticated' or auth.uid() is null then
    raise insufficient_privilege using message = 'Authenticated workspace user required';
  end if;

  if tg_op = 'INSERT' then
    -- A member may suggest a source, but cannot grant it reuse rights.
    new.created_by := auth.uid();
    new.rights_status := 'unreviewed';
    new.permitted_fields := array[]::text[];
    new.access_mode := 'manual';
    new.enabled := false;
    new.health_status := 'not_tested';
    new.last_checked_at := null;
    new.last_success_at := null;
    new.last_error := null;
    new.coverage_scope := 'unspecified';
    new.country_codes := array[]::text[];
    new.language_codes := array[]::text[];
    new.refresh_interval_minutes := null;
    new.rate_limit_policy := null;
    return new;
  end if;

  if new.id is distinct from old.id
     or new.organization_id is distinct from old.organization_id
     or new.sector is distinct from old.sector
     or new.source_name is distinct from old.source_name
     or new.source_type is distinct from old.source_type
     or new.source_url is distinct from old.source_url
     or new.access_mode is distinct from old.access_mode
     or new.terms_url is distinct from old.terms_url
     or new.rights_status is distinct from old.rights_status
     or new.permitted_fields is distinct from old.permitted_fields
     or new.enabled is distinct from old.enabled
     or new.health_status is distinct from old.health_status
     or new.last_checked_at is distinct from old.last_checked_at
     or new.last_success_at is distinct from old.last_success_at
     or new.last_error is distinct from old.last_error
     or new.coverage_scope is distinct from old.coverage_scope
     or new.country_codes is distinct from old.country_codes
     or new.language_codes is distinct from old.language_codes
     or new.rate_limit_policy is distinct from old.rate_limit_policy
     or new.refresh_interval_minutes is distinct from old.refresh_interval_minutes
     or new.created_by is distinct from old.created_by
     or new.created_at is distinct from old.created_at then
    raise insufficient_privilege using message = 'Source identity, access and reuse rights are controlled by trusted administrators';
  end if;

  return new;
end;
$$;

revoke all on function public.velora_guard_sector_source_registry_rights()
  from public, anon, authenticated;

drop trigger if exists trg_velora_guard_sector_source_registry_rights
  on public.sector_source_registry;
create trigger trg_velora_guard_sector_source_registry_rights
before insert or update on public.sector_source_registry
for each row execute function public.velora_guard_sector_source_registry_rights();

create or replace function public.velora_record_sector_opportunity_review(
  p_opportunity_id uuid,
  p_eligibility_status text default null,
  p_workflow_status text default null,
  p_source_reviewed boolean default false,
  p_evidence_url text default null,
  p_evidence_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_org_id uuid;
  v_owner_id uuid;
  v_row public.sector_opportunities%rowtype;
  v_eligibility text;
  v_status text;
  v_next_action text;
  v_event text;
begin
  if v_actor is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise insufficient_privilege using message = 'Authenticated workspace owner required';
  end if;

  select s.*
    into v_row
  from public.sector_opportunities s
  where s.id = p_opportunity_id
  for update;

  if not found then
    raise no_data_found using message = 'Opportunity not found';
  end if;

  v_org_id := v_row.organization_id;
  select o.owner_id into v_owner_id
  from public.organizations o
  where o.id = v_org_id;
  if v_owner_id is distinct from v_actor then
    raise insufficient_privilege using message = 'Only the workspace owner may record verified eligibility reviews';
  end if;

  if p_eligibility_status is not null and p_eligibility_status not in
    ('unassessed','unknown','potential_match','eligible_verified','ineligible') then
    raise check_violation using message = 'Unsupported eligibility status';
  end if;

  if p_workflow_status is not null and p_workflow_status not in
    ('screening','qualified','disqualified','on_hold','expired') then
    raise check_violation using message = 'Unsupported workflow status';
  end if;

  if p_evidence_url is not null and (
    length(p_evidence_url) > 2000
    or p_evidence_url !~* '^https://[^[:space:]]+$'
  ) then
    raise check_violation using message = 'Evidence URL must be a valid HTTPS URL';
  end if;

  if p_source_reviewed
     or p_eligibility_status in ('eligible_verified','ineligible') then
    if p_evidence_url is null or p_evidence_note is null
       or length(trim(p_evidence_note)) < 20
       or length(p_evidence_note) > 3000 then
      raise check_violation using message = 'Source and verified eligibility reviews require an HTTPS evidence URL and a meaningful evidence note';
    end if;
  end if;

  if p_source_reviewed and p_evidence_url is distinct from v_row.source_url then
    raise check_violation using message = 'Human source review must cite the opportunity original source URL';
  end if;

  v_eligibility := coalesce(p_eligibility_status, v_row.eligibility_status);
  v_status := coalesce(p_workflow_status, v_row.status);

  if v_eligibility = 'eligible_verified' and v_row.source_verified is distinct from true then
    raise check_violation using message = 'Eligibility cannot be marked verified before trusted source verification';
  end if;

  if v_status = 'qualified' and (
    v_row.source_verified is distinct from true
    or v_row.current_status_verification is distinct from 'verified_open'
    or v_row.current_status_checked_at is null
    or v_eligibility is distinct from 'eligible_verified'
    or v_row.deadline_at is null
    or v_row.deadline_at < now()
  ) then
    raise check_violation using message = 'Qualification requires trusted source verification, independently verified open status, evidence-backed eligibility and a known, non-expired deadline';
  end if;

  v_next_action := v_row.next_action;
  if p_source_reviewed then
    v_next_action := 'Human source review recorded; independent system verification remains ' ||
      case when v_row.source_verified then 'verified.' else 'pending.' end;
  end if;
  if p_eligibility_status = 'eligible_verified' then
    v_next_action := 'Eligibility evidence recorded by workspace owner. Continue with application and commercial review; external actions still require approval.';
  elsif p_eligibility_status = 'ineligible' then
    v_next_action := 'Marked ineligible after evidence-backed owner review. Retain source and eligibility evidence.';
  end if;
  if p_workflow_status = 'qualified' then
    v_next_action := 'Qualified after trusted source verification and evidence-backed owner eligibility review. External actions still require approval.';
  elsif p_workflow_status = 'disqualified' then
    v_next_action := 'Disqualified during owner review; retain source evidence for audit.';
  end if;

  update public.sector_opportunities
  set eligibility_status = v_eligibility,
      status = v_status,
      next_action = v_next_action,
      updated_at = now()
  where id = p_opportunity_id;

  v_event := case
    when p_source_reviewed then 'human_source_review'
    when p_eligibility_status is not null then 'human_eligibility_review'
    else 'human_workflow_review'
  end;

  insert into public.sector_opportunity_review_events
    (organization_id, opportunity_id, actor_id, event_type,
     prior_state, new_state, evidence_url, evidence_note)
  values (
    v_org_id, p_opportunity_id, v_actor, v_event,
    jsonb_build_object('eligibility_status',v_row.eligibility_status,'status',v_row.status,
      'source_verified',v_row.source_verified),
    jsonb_build_object('eligibility_status',v_eligibility,'status',v_status,
      'source_verified',v_row.source_verified,'source_reviewed',p_source_reviewed),
    p_evidence_url, nullif(trim(p_evidence_note),'')
  );

  return jsonb_build_object(
    'ok', true,
    'opportunity_id', p_opportunity_id,
    'eligibility_status', v_eligibility,
    'status', v_status,
    'source_verified', v_row.source_verified,
    'source_review_recorded', p_source_reviewed
  );
end;
$$;

revoke all on function public.velora_record_sector_opportunity_review(uuid,text,text,boolean,text,text)
  from public, anon;
grant execute on function public.velora_record_sector_opportunity_review(uuid,text,text,boolean,text,text)
  to authenticated;

comment on function public.velora_record_sector_opportunity_review(uuid,text,text,boolean,text,text) is
  'Workspace-owner-only, evidence-backed human eligibility/workflow review. Does not set system source or current-status verification.';
