-- Draft migration only: additive source metadata and protected live-verification evidence.
-- This PR does not execute this migration against Supabase production.

alter table public.sector_source_registry
  add column if not exists platform_family text,
  add column if not exists acquisition_channel text,
  add column if not exists isic_section_codes text[] not null default '{}',
  add column if not exists country_area_m49_codes text[] not null default '{}',
  add column if not exists official_documentation_url text,
  add column if not exists source_lifecycle_state text not null default 'discovered',
  add column if not exists policy_reviewed_at timestamptz,
  add column if not exists adapter_version text,
  add column if not exists freshness_sla_hours integer,
  add column if not exists last_record_seen_at timestamptz,
  add column if not exists live_verification_evidence_id uuid,
  add column if not exists live_verified_at timestamptz;

do $constraints$
begin
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_lifecycle_state_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_lifecycle_state_check
      check (source_lifecycle_state in ('discovered','policy_review','documented','approved_for_integration','sandbox_tested','live_verified','degraded','blocked','retired'));
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_freshness_sla_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_freshness_sla_check
      check (freshness_sla_hours is null or freshness_sla_hours > 0);
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_isic_codes_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_isic_codes_check
      check (isic_section_codes <@ array['A','B','C','D','E','F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T','U']::text[]);
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_m49_codes_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_m49_codes_check
      check (pg_catalog.array_to_json(country_area_m49_codes)::text ~ '^(\[\]|\["[0-9]{3}"(,"[0-9]{3}")*\])$');
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_live_evidence_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_live_evidence_check
      check (source_lifecycle_state <> 'live_verified' or
        (live_verification_evidence_id is not null and live_verified_at is not null));
  end if;
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_live_verified_at_check') then
    alter table public.sector_source_registry add constraint sector_source_registry_live_verified_at_check
      check (live_verified_at is null or source_lifecycle_state = 'live_verified');
  end if;
end
$constraints$;

create table if not exists public.sector_source_verification_evidence (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  source_registry_id uuid not null references public.sector_source_registry(id),
  official_endpoint text not null check (official_endpoint ~ '^https://'),
  adapter_version text not null check (length(btrim(adapter_version)) > 0),
  verification_status text not null check (verification_status in ('success','failed')),
  verified_at timestamptz not null,
  evidence_digest text not null check (evidence_digest ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default pg_catalog.clock_timestamp()
);

create index if not exists sector_source_verification_evidence_source_idx
  on public.sector_source_verification_evidence (organization_id, source_registry_id, verified_at desc);

alter table public.sector_source_verification_evidence enable row level security;
revoke all on public.sector_source_verification_evidence from public, anon, authenticated, service_role;
grant select, insert on public.sector_source_verification_evidence to service_role;

do $foreign_key$
begin
  if not exists (select 1 from pg_catalog.pg_constraint where conrelid='public.sector_source_registry'::regclass and conname='sector_source_registry_live_evidence_fk') then
    alter table public.sector_source_registry
      add constraint sector_source_registry_live_evidence_fk
      foreign key (live_verification_evidence_id)
      references public.sector_source_verification_evidence(id);
  end if;
end
$foreign_key$;

create or replace function public.enforce_source_live_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_evidence public.sector_source_verification_evidence%rowtype;
begin
  v_role := pg_catalog.current_setting('request.jwt.claim.role', true);

  if tg_op = 'INSERT' then
    if new.source_lifecycle_state = 'live_verified' then
      raise exception 'live_verified requires a prior server-created verification evidence record'
        using errcode = '42501';
    end if;
    if new.live_verification_evidence_id is not null or new.live_verified_at is not null then
      raise exception 'live verification evidence fields are server-managed'
        using errcode = '42501';
    end if;
    return new;
  end if;

  if v_role is distinct from 'service_role' and (
    new.source_lifecycle_state is distinct from old.source_lifecycle_state
    or new.live_verification_evidence_id is distinct from old.live_verification_evidence_id
    or new.live_verified_at is distinct from old.live_verified_at
  ) then
    raise exception 'source lifecycle verification fields are server-managed'
      using errcode = '42501';
  end if;

  if new.source_lifecycle_state = 'live_verified' and (
    old.source_lifecycle_state is distinct from 'live_verified'
    or new.live_verification_evidence_id is distinct from old.live_verification_evidence_id
    or new.organization_id is distinct from old.organization_id
    or new.source_url is distinct from old.source_url
    or new.adapter_version is distinct from old.adapter_version
    or new.freshness_sla_hours is distinct from old.freshness_sla_hours
  ) then
    if v_role is distinct from 'service_role' or new.live_verification_evidence_id is null then
      raise exception 'live_verified requires trusted server-side verification evidence'
        using errcode = '42501';
    end if;

    select e.* into v_evidence
    from public.sector_source_verification_evidence e
    where e.id = new.live_verification_evidence_id
      and e.organization_id = new.organization_id
      and e.source_registry_id = new.id
      and e.official_endpoint = new.source_url
      and e.adapter_version = new.adapter_version
      and e.verification_status = 'success'
      and new.freshness_sla_hours is not null
      and e.verified_at <= pg_catalog.clock_timestamp()
      and e.verified_at >= pg_catalog.clock_timestamp() - pg_catalog.make_interval(hours => new.freshness_sla_hours);

    if not found then
      raise exception 'verification evidence must match the source, workspace, official endpoint and adapter version'
        using errcode = '23514';
    end if;
    new.live_verified_at := v_evidence.verified_at;
  elsif old.source_lifecycle_state = 'live_verified'
    and new.source_lifecycle_state is distinct from 'live_verified' then
    new.live_verified_at := null;
  end if;

  return new;
end
$function$;

revoke all on function public.enforce_source_live_verification() from public, anon, authenticated;
drop trigger if exists sector_source_registry_live_verification_guard on public.sector_source_registry;
create trigger sector_source_registry_live_verification_guard
before insert or update on public.sector_source_registry
for each row execute function public.enforce_source_live_verification();

create index if not exists sector_source_registry_lifecycle_idx
  on public.sector_source_registry (organization_id, source_lifecycle_state);
create index if not exists sector_source_registry_platform_channel_idx
  on public.sector_source_registry (organization_id, platform_family, acquisition_channel);

comment on column public.sector_source_registry.platform_family is 'Extensible platform family; taxonomy presence does not imply integration.';
comment on column public.sector_source_registry.acquisition_channel is 'Documented permitted intake channel.';
comment on column public.sector_source_registry.isic_section_codes is 'ISIC Rev.4 section codes A-U; retain original source sector label.';
comment on column public.sector_source_registry.country_area_m49_codes is 'UN M49 country/area codes stored as three-digit strings, distinct from ISO alpha-2 country_codes.';
comment on column public.sector_source_registry.source_lifecycle_state is 'Evidence-based lifecycle; live_verified requires a matching service-role-created successful verification evidence record.';
comment on column public.sector_source_registry.last_record_seen_at is 'Latest observed source record timestamp, distinct from health-check time.';
comment on column public.sector_source_registry.live_verification_evidence_id is 'Server-created evidence record required for live_verified; never supplied by workspace members.';
comment on table public.sector_source_verification_evidence is 'Protected server-side evidence for source verification. Not a source-run telemetry table.';
