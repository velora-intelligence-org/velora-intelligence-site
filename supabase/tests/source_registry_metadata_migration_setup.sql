\set ON_ERROR_STOP on
create extension if not exists pgcrypto;
do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end
$roles$;
grant usage on schema public to anon, authenticated, service_role;
create table public.sector_source_registry (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  sector text not null,
  source_name text not null,
  source_type text not null,
  source_url text not null,
  access_mode text not null default 'manual',
  terms_url text,
  enabled boolean not null default false,
  health_status text not null default 'not_tested',
  last_checked_at timestamptz,
  last_success_at timestamptz,
  last_error text,
  notes text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  coverage_scope text not null default 'unspecified',
  country_codes text[] not null default '{}',
  language_codes text[] not null default '{}',
  rights_status text not null default 'unreviewed',
  permitted_fields text[] not null default '{}',
  refresh_interval_minutes integer,
  rate_limit_policy text
);
grant select, insert, update, delete, references, trigger, truncate on public.sector_source_registry to authenticated;
grant select, references, trigger, truncate on public.sector_source_registry to anon;
grant select, insert, update, delete, references, trigger, truncate on public.sector_source_registry to service_role;

-- Reproduce the separately observed column-level REFERENCES grants as well
-- as table-level grants, so the migration test catches incomplete revocation.
grant references (id, organization_id, sector, source_name, source_type, source_url,
  access_mode, terms_url, enabled, health_status, last_checked_at, last_success_at,
  last_error, notes, created_by, created_at, updated_at, coverage_scope,
  country_codes, language_codes, rights_status, permitted_fields,
  refresh_interval_minutes, rate_limit_policy)
on table public.sector_source_registry to anon, authenticated;

-- Existing World Bank registry row uses the human-facing portal URL before
-- the evidence-writer migration normalizes it to the actual API request endpoint.
insert into public.sector_source_registry
  (id,organization_id,sector,source_name,source_type,source_url,enabled,health_status,rights_status)
values
  ('ecf2548a-4018-46bd-a525-1ea52be7736d',
   'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','public_sector',
   'World Bank Group Procurement Notice dataset','api',
   'https://projects.worldbank.org/en/projects-operations/procurement?srce=both',
   false,'degraded','open_data');
