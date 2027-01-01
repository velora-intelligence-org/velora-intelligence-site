-- Preserve legacy verification values for audit, but do not continue trusting
-- flags whose writer provenance cannot be established from production history.
-- This is an additive snapshot plus fail-closed reset; no opportunity rows are deleted.

create table if not exists public.sector_opportunity_verification_legacy_snapshot (
  opportunity_id uuid primary key references public.sector_opportunities(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  source_verified boolean not null,
  current_status_verification text not null,
  current_status_checked_at timestamptz,
  eligibility_status text not null,
  eligible_countries text[] not null,
  workflow_status text not null,
  snapshot_at timestamptz not null default now(),
  snapshot_reason text not null
);

create index if not exists sector_opportunity_verification_legacy_snapshot_org_idx
  on public.sector_opportunity_verification_legacy_snapshot (organization_id, snapshot_at desc);

alter table public.sector_opportunity_verification_legacy_snapshot enable row level security;
drop policy if exists sector_opportunity_verification_legacy_snapshot_owner_select
  on public.sector_opportunity_verification_legacy_snapshot;
create policy sector_opportunity_verification_legacy_snapshot_owner_select
  on public.sector_opportunity_verification_legacy_snapshot
  for select to authenticated
  using (exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.owner_id = (select auth.uid())
  ));

revoke all on public.sector_opportunity_verification_legacy_snapshot
  from public, anon, authenticated, service_role;
grant select on public.sector_opportunity_verification_legacy_snapshot to authenticated;

create or replace function public.velora_reject_legacy_verification_snapshot_mutation()
returns trigger
language plpgsql
set search_path = ''
as $legacy_snapshot$
begin
  raise insufficient_privilege using message = 'Legacy verification snapshot is append-only';
end;
$legacy_snapshot$;

revoke all on function public.velora_reject_legacy_verification_snapshot_mutation()
  from public, anon, authenticated, service_role;

drop trigger if exists trg_sector_opportunity_legacy_snapshot_no_row_mutation
  on public.sector_opportunity_verification_legacy_snapshot;
create trigger trg_sector_opportunity_legacy_snapshot_no_row_mutation
before update or delete on public.sector_opportunity_verification_legacy_snapshot
for each row execute function public.velora_reject_legacy_verification_snapshot_mutation();

drop trigger if exists trg_sector_opportunity_legacy_snapshot_no_truncate
  on public.sector_opportunity_verification_legacy_snapshot;
create trigger trg_sector_opportunity_legacy_snapshot_no_truncate
before truncate on public.sector_opportunity_verification_legacy_snapshot
for each statement execute function public.velora_reject_legacy_verification_snapshot_mutation();

insert into public.sector_opportunity_verification_legacy_snapshot (
  opportunity_id, organization_id, source_verified, current_status_verification,
  current_status_checked_at, eligibility_status, eligible_countries, workflow_status, snapshot_reason
)
select
  s.id, s.organization_id, s.source_verified, s.current_status_verification,
  s.current_status_checked_at, s.eligibility_status, s.eligible_countries, s.status,
  'Legacy verification values have no trustworthy per-record writer provenance; retained for audit but reset pending independent re-verification.'
from public.sector_opportunities s
where s.source_verified is true
   or s.current_status_verification <> 'unverified'
   or s.current_status_checked_at is not null
   or s.eligibility_status <> 'unassessed'
   or cardinality(s.eligible_countries) > 0
on conflict (opportunity_id) do nothing;

update public.sector_opportunities
set source_verified = false,
    current_status_verification = 'unverified',
    current_status_checked_at = null,
    eligibility_status = 'unassessed',
    eligible_countries = array[]::text[],
    status = case when status = 'qualified' then 'screening' else status end,
    updated_at = now()
where source_verified is true
   or current_status_verification <> 'unverified'
   or current_status_checked_at is not null
   or eligibility_status <> 'unassessed'
   or cardinality(eligible_countries) > 0;

comment on table public.sector_opportunity_verification_legacy_snapshot is
  'Immutable snapshot of legacy opportunity verification flags reset because their writer provenance could not be established. Snapshot values are historical, not trusted evidence.';

-- Preserve source-registry trust and health metadata that could have been
-- edited by ordinary members before the server-only guard was installed.
create table if not exists public.sector_source_registry_legacy_snapshot (
  source_registry_id uuid primary key references public.sector_source_registry(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  source_name text not null,
  source_url text not null,
  access_mode text not null,
  rights_status text not null,
  permitted_fields text[] not null,
  enabled boolean not null,
  health_status text not null,
  last_checked_at timestamptz,
  last_success_at timestamptz,
  last_error text,
  coverage_scope text not null,
  country_codes text[] not null,
  language_codes text[] not null,
  refresh_interval_minutes integer,
  rate_limit_policy text,
  snapshot_at timestamptz not null default now(),
  snapshot_reason text not null
);

create index if not exists sector_source_registry_legacy_snapshot_org_idx
  on public.sector_source_registry_legacy_snapshot (organization_id, snapshot_at desc);

alter table public.sector_source_registry_legacy_snapshot enable row level security;
drop policy if exists sector_source_registry_legacy_snapshot_owner_select
  on public.sector_source_registry_legacy_snapshot;
create policy sector_source_registry_legacy_snapshot_owner_select
  on public.sector_source_registry_legacy_snapshot
  for select to authenticated
  using (exists (
    select 1 from public.organizations o
    where o.id = organization_id and o.owner_id = (select auth.uid())
  ));

revoke all on public.sector_source_registry_legacy_snapshot
  from public, anon, authenticated, service_role;
grant select on public.sector_source_registry_legacy_snapshot to authenticated;

drop trigger if exists trg_sector_source_registry_legacy_snapshot_no_row_mutation
  on public.sector_source_registry_legacy_snapshot;
create trigger trg_sector_source_registry_legacy_snapshot_no_row_mutation
before update or delete on public.sector_source_registry_legacy_snapshot
for each row execute function public.velora_reject_legacy_verification_snapshot_mutation();

drop trigger if exists trg_sector_source_registry_legacy_snapshot_no_truncate
  on public.sector_source_registry_legacy_snapshot;
create trigger trg_sector_source_registry_legacy_snapshot_no_truncate
before truncate on public.sector_source_registry_legacy_snapshot
for each statement execute function public.velora_reject_legacy_verification_snapshot_mutation();

insert into public.sector_source_registry_legacy_snapshot (
  source_registry_id, organization_id, source_name, source_url, access_mode,
  rights_status, permitted_fields, enabled, health_status, last_checked_at,
  last_success_at, last_error, coverage_scope, country_codes, language_codes,
  refresh_interval_minutes, rate_limit_policy, snapshot_reason
)
select
  s.id, s.organization_id, s.source_name, s.source_url, s.access_mode,
  s.rights_status, s.permitted_fields, s.enabled, s.health_status, s.last_checked_at,
  s.last_success_at, s.last_error, s.coverage_scope, s.country_codes, s.language_codes,
  s.refresh_interval_minutes, s.rate_limit_policy,
  'Legacy source rights, activation, coverage and health metadata has no trustworthy per-record writer provenance; retained for audit and reset pending independent verification.'
from public.sector_source_registry s
on conflict (source_registry_id) do nothing;

update public.sector_source_registry
set enabled = false,
    rights_status = case
      when rights_status in ('open_data','permission_granted','licensed') then 'unreviewed'
      else rights_status
    end,
    permitted_fields = array[]::text[],
    access_mode = 'manual',
    enabled = false,
    health_status = 'not_tested',
    last_checked_at = null,
    last_success_at = null,
    last_error = null,
    coverage_scope = 'unspecified',
    country_codes = array[]::text[],
    language_codes = array[]::text[],
    refresh_interval_minutes = null,
    rate_limit_policy = null,
    updated_at = now()
where enabled is true
   or rights_status in ('open_data','permission_granted','licensed')
   or cardinality(permitted_fields) > 0
   or access_mode <> 'manual'
   or health_status <> 'not_tested'
   or last_checked_at is not null
   or last_success_at is not null
   or last_error is not null
   or coverage_scope <> 'unspecified'
   or cardinality(country_codes) > 0
   or cardinality(language_codes) > 0
   or refresh_interval_minutes is not null
   or rate_limit_policy is not null;

comment on table public.sector_source_registry_legacy_snapshot is
  'Immutable snapshot of legacy source-registry trust, rights, coverage and health fields retained before fail-closed reset. Snapshot values are historical, not proof of permission or current health.';

