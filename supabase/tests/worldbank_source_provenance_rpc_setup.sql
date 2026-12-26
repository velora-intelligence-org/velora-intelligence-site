\set ON_ERROR_STOP on

-- Disposable PostgreSQL fixture for the World Bank provenance RPC.
-- This file is used only by the dedicated GitHub Actions service container.
create schema if not exists extensions;
create extension if not exists pgtap with schema extensions;

do $roles$
begin
  if not exists (select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role nologin; end if;
end
$roles$;

grant usage on schema public to anon, authenticated, service_role;
grant usage on schema extensions to anon, authenticated, service_role;
set search_path = extensions, public;

create table public.sector_opportunities (
  id bigint generated always as identity primary key,
  organization_id uuid not null,
  sector text not null,
  opportunity_type text not null,
  title text not null,
  source_name text not null,
  source_url text not null,
  evidence_excerpt text,
  source_record_id text,
  duplicate_key text not null,
  source_verified boolean not null default false,
  match_explanation jsonb not null default '{}'::jsonb,
  eligibility_status text not null default 'unassessed',
  updated_at timestamptz not null default pg_catalog.now()
);

-- Reproduce the legacy signature so the draft can prove it is retired.
create function public.mark_worldbank_source_verified(text[], timestamptz)
returns integer
language sql
as $legacy$
  select 0;
$legacy$;

-- Apply the exact unshipped candidate RPC, then execute the pgTAP test.
\ir ../migrations/20261226140000_worldbank_source_provenance_rpc.sql
\ir worldbank_source_provenance_rpc_test.sql
