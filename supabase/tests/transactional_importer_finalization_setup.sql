\set ON_ERROR_STOP on
create schema if not exists extensions;
create extension if not exists pgtap with schema extensions;
create extension if not exists pgcrypto with schema extensions;
do $roles$
begin
 if not exists(select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon nologin; end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
 if not exists(select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $roles$;
grant usage on schema public to anon, authenticated, service_role;
grant usage on schema extensions to anon, authenticated, service_role;
set search_path=extensions,public;
create table public.sector_opportunities(
 id bigint generated always as identity primary key, organization_id uuid not null, sector text not null,
 opportunity_type text not null, title text not null, source_name text not null, source_url text not null,
 evidence_excerpt text, source_record_id text, duplicate_key text not null, source_verified boolean not null default false,
 match_explanation jsonb not null default '{}'::jsonb, eligibility_status text not null default 'unassessed',
 updated_at timestamptz not null default pg_catalog.now()
);
create function public.mark_worldbank_source_verified(text[],timestamptz) returns integer language sql as $$select 0$$;
create table public.sector_source_registry(
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, source_name text not null,
 source_url text not null, enabled boolean not null default false, rights_status text not null default 'unreviewed',
 health_status text not null default 'not_tested', last_checked_at timestamptz, last_success_at timestamptz, last_error text
);
create table public.sector_source_runs(
 id uuid primary key default gen_random_uuid(), organization_id uuid not null,
 source_registry_id uuid references public.sector_source_registry(id),
 source_name text not null, importer_key text not null, trigger_type text not null default 'scheduled',
 status text not null, fetched_count integer not null default 0,
 candidate_count integer not null default 0, inserted_count integer not null default 0,
 duplicate_count integer not null default 0, rejected_count integer not null default 0,
 error_count integer not null default 0, started_at timestamptz, completed_at timestamptz,
 result_summary jsonb not null default '{}'::jsonb
);
create table public.ted_iteration_state(
 id uuid primary key default gen_random_uuid(), organization_id uuid not null, source_name text not null,
 status text not null, iteration_next_token text, pages_fetched integer not null default 0,
 notices_fetched bigint not null default 0, first_total_notice_count bigint,
 updated_at timestamptz not null, completed_at timestamptz, last_error text
);
\ir ../migrations/20261226120000_extend_global_source_inventory_metadata.sql
-- Seed the two trusted publisher identities before installing their immutability trigger.
insert into public.sector_source_registry(id,organization_id,source_name,source_url,enabled,rights_status,health_status,adapter_version)
values
('123e4567-e89b-42d3-a456-426614174000','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','TED Europe public procurement Search API','https://api.ted.europa.eu/v3/notices/search',true,'open_data','degraded','ted-notices-v1'),
('323e4567-e89b-42d3-a456-426614174000','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','World Bank Group Procurement Notice dataset','https://search.worldbank.org/api/v2/procnotices',true,'open_data','degraded','worldbank-procnotices-v1');
\ir ../migrations/20261226130000_revoke_unsafe_source_registry_grants.sql
\ir ../migrations/20261226140000_worldbank_source_provenance_rpc.sql
\ir ../migrations/20261226150000_server_only_source_evidence_writer.sql
\ir ../migrations/20261226160000_transactional_importer_finalization.sql
\ir transactional_importer_finalization_test.sql
\ir ../migrations/20261226170000_fail_closed_importer_finalization_gate.sql
\ir importer_finalization_fail_closed_gate_test.sql
\ir ../migrations/20261226180000_add_private_source_attestation_canonical_encoder.sql
\ir source_attestation_sql_canonical_test.sql
\ir ../migrations/20261226190000_add_private_source_attestation_hmac_verifier.sql
\ir source_attestation_sql_hmac_verifier_test.sql

\ir ../migrations/20261226230000_run_bound_source_attestation.sql
\ir source_run_attestation_writer_test.sql
\ir ../migrations/20261227010000_atomic_attested_importer_finalization.sql
\ir source_run_attested_finalizer_test.sql
\ir ../migrations/20261227030000_bind_attestation_to_finalizer_run.sql
\ir source_run_attested_finalizer_run_binding_test.sql
-- Exercise signed evidence append + successful finalization and forced downstream rollback.
\ir source_run_attested_finalizer_atomicity_test.sql
\ir source_run_attested_worldbank_finalizer_atomicity_test.sql
