-- Atomically reserve an approved source before any scheduled importer can fetch it.
-- The reservation survives the RPC transaction, closing the gap between preflight and run-row insertion.
create table if not exists public.sector_source_ingestion_reservations (
  source_registry_id uuid primary key
    references public.sector_source_registry(id) on delete cascade,
  organization_id uuid not null
    references public.organizations(id) on delete cascade,
  reserved_until timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.sector_source_ingestion_reservations enable row level security;
revoke all on public.sector_source_ingestion_reservations
  from public, anon, authenticated, service_role;

-- Convert only an explicit, machine-parseable publisher policy into a
-- conservative minimum interval between importer runs. Unknown/free-form policies
-- fail closed rather than being treated as authorization.
create or replace function public.velora_source_rate_limit_interval_minutes(p_policy text)
returns integer
language plpgsql
immutable
strict
set search_path = ''
as $rate_policy$
declare
  v_normalized text := lower(regexp_replace(trim(p_policy), '[-_]+', ' ', 'g'));
  v_match text[];
  v_count integer;
  v_period integer;
begin
  v_match := regexp_match(v_normalized, '^(one|[1-9][0-9]*) requests? per (minute|hour|day)
  p_organization_id uuid,
  p_source_name text,
  p_source_url text,
  p_required_fields text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $reserve_source$
declare
  v_id uuid;
  v_reserved_id uuid;
  v_interval_minutes integer;\n  v_policy_interval_minutes integer;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Scheduled source reservation is service-role only';
  end if;

  if p_organization_id is null
     or nullif(trim(p_source_name), '') is null
     or nullif(trim(p_source_url), '') is null
     or p_required_fields is null
     or cardinality(p_required_fields) = 0
     or array_position(p_required_fields, null) is not null
     or exists (select 1 from unnest(p_required_fields) f where nullif(trim(f), '') is null) then
    raise check_violation using message = 'A source identity and explicit non-empty required field list are mandatory';
  end if;

  select s.id, greatest(coalesce(s.refresh_interval_minutes, 60), 1),
         public.velora_source_rate_limit_interval_minutes(s.rate_limit_policy)
    into v_id, v_interval_minutes, v_policy_interval_minutes
  from public.sector_source_registry s
  where s.organization_id = p_organization_id
    and s.source_name = p_source_name
    and s.source_url = p_source_url
    and s.enabled is true
    and s.rights_status in ('open_data', 'permission_granted', 'licensed')
    and s.access_mode = 'public_no_key'
    and s.health_status = 'healthy'
    and s.last_checked_at is not null
    and s.last_checked_at >= now() - interval '7 days'
    and nullif(trim(s.rate_limit_policy), '') is not null
    and cardinality(s.permitted_fields) > 0
    and s.permitted_fields @> p_required_fields
  limit 1
  for share;

  if v_id is null then
    raise insufficient_privilege using message = 'Source is not approved, enabled, healthy, public-no-key, and permitted for every requested field';
  end if;

  v_interval_minutes := greatest(v_interval_minutes, v_policy_interval_minutes);\n\n  v_interval_minutes := greatest(v_interval_minutes, v_policy_interval_minutes);

  -- Transaction-scoped lock serializes all reservations for this exact org/source pair.
  perform pg_advisory_xact_lock(hashtextextended(p_organization_id::text || ':' || v_id::text, 0));

  if exists (
    select 1
    from public.sector_source_runs r
    where r.organization_id = p_organization_id
      and r.source_registry_id = v_id
      and coalesce(r.started_at, r.created_at) >
        now() - make_interval(mins => v_interval_minutes)
  ) then
    raise insufficient_privilege using message = 'Source refresh interval has not elapsed';
  end if;

  insert into public.sector_source_ingestion_reservations as existing_reservation
    (source_registry_id, organization_id, reserved_until, updated_at)
  values
    (v_id, p_organization_id, now() + make_interval(mins => v_interval_minutes), now())
  on conflict (source_registry_id) do update
    set organization_id = excluded.organization_id,
        reserved_until = excluded.reserved_until,
        created_at = now(),
        updated_at = now()
    where existing_reservation.reserved_until <= now()
      and existing_reservation.created_at
        + make_interval(mins => v_interval_minutes) <= now()
  returning source_registry_id into v_reserved_id;

  if v_reserved_id is null then
    raise insufficient_privilege using message = 'Source ingestion is already reserved within its refresh interval';
  end if;

  return v_id;
end;
$reserve_source$;

revoke all on function public.velora_source_rate_limit_interval_minutes(text) from public, anon, authenticated, service_role;\n\nrevoke all on function public.velora_reserve_source_ingestion(uuid,text,text,text[])
  from public, anon, authenticated, service_role;
grant execute on function public.velora_reserve_source_ingestion(uuid,text,text,text[])
  to service_role;

comment on table public.sector_source_ingestion_reservations is
  'Atomic per-source ingestion reservations. A reservation remains active for the approved refresh interval even if an importer exits before writing its run record.';
comment on function public.velora_reserve_source_ingestion(uuid,text,text,text[]) is
  'Service-role-only atomic source-rights gate and refresh-interval reservation. Uses a transaction-scoped advisory lock and a durable reservation row to prevent concurrent scheduled importers from passing the preflight gap.';
);
  if v_match is null then
    raise check_violation using message = 'Source rate-limit policy must use an explicit supported request-per-period format';
  end if;
  v_count := case when v_match[1] = 'one' then 1 else v_match[1]::integer end;
  v_period := case v_match[2] when 'minute' then 1 when 'hour' then 60 when 'day' then 1440 end;
  return greatest(1, ceil(v_period::numeric / v_count)::integer);
end;
$rate_policy$;

create or replace function public.velora_reserve_source_ingestion(
  p_organization_id uuid,
  p_source_name text,
  p_source_url text,
  p_required_fields text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $reserve_source$
declare
  v_id uuid;
  v_reserved_id uuid;
  v_interval_minutes integer;
  v_policy_interval_minutes integer;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Scheduled source reservation is service-role only';
  end if;

  if p_organization_id is null
     or nullif(trim(p_source_name), '') is null
     or nullif(trim(p_source_url), '') is null
     or p_required_fields is null
     or cardinality(p_required_fields) = 0
     or array_position(p_required_fields, null) is not null
     or exists (select 1 from unnest(p_required_fields) f where nullif(trim(f), '') is null) then
    raise check_violation using message = 'A source identity and explicit non-empty required field list are mandatory';
  end if;

  select s.id, greatest(coalesce(s.refresh_interval_minutes, 60), 1)
    into v_id, v_interval_minutes
  from public.sector_source_registry s
  where s.organization_id = p_organization_id
    and s.source_name = p_source_name
    and s.source_url = p_source_url
    and s.enabled is true
    and s.rights_status in ('open_data', 'permission_granted', 'licensed')
    and s.access_mode = 'public_no_key'
    and s.health_status = 'healthy'
    and s.last_checked_at is not null
    and s.last_checked_at >= now() - interval '7 days'
    and nullif(trim(s.rate_limit_policy), '') is not null
    and cardinality(s.permitted_fields) > 0
    and s.permitted_fields @> p_required_fields
  limit 1
  for share;

  if v_id is null then
    raise insufficient_privilege using message = 'Source is not approved, enabled, healthy, public-no-key, and permitted for every requested field';
  end if;

  -- Transaction-scoped lock serializes all reservations for this exact org/source pair.
  perform pg_advisory_xact_lock(hashtextextended(p_organization_id::text || ':' || v_id::text, 0));

  if exists (
    select 1
    from public.sector_source_runs r
    where r.organization_id = p_organization_id
      and r.source_registry_id = v_id
      and coalesce(r.started_at, r.created_at) >
        now() - make_interval(mins => v_interval_minutes)
  ) then
    raise insufficient_privilege using message = 'Source refresh interval has not elapsed';
  end if;

  insert into public.sector_source_ingestion_reservations as existing_reservation
    (source_registry_id, organization_id, reserved_until, updated_at)
  values
    (v_id, p_organization_id, now() + make_interval(mins => v_interval_minutes), now())
  on conflict (source_registry_id) do update
    set organization_id = excluded.organization_id,
        reserved_until = excluded.reserved_until,
        created_at = now(),
        updated_at = now()
    where existing_reservation.reserved_until <= now()
      and existing_reservation.created_at
        + make_interval(mins => v_interval_minutes) <= now()
  returning source_registry_id into v_reserved_id;

  if v_reserved_id is null then
    raise insufficient_privilege using message = 'Source ingestion is already reserved within its refresh interval';
  end if;

  return v_id;
end;
$reserve_source$;

revoke all on function public.velora_reserve_source_ingestion(uuid,text,text,text[])
  from public, anon, authenticated, service_role;
grant execute on function public.velora_reserve_source_ingestion(uuid,text,text,text[])
  to service_role;

comment on table public.sector_source_ingestion_reservations is
  'Atomic per-source ingestion reservations. A reservation remains active for the approved refresh interval even if an importer exits before writing its run record.';
comment on function public.velora_reserve_source_ingestion(uuid,text,text,text[]) is
  'Service-role-only atomic source-rights gate and refresh-interval reservation. Uses a transaction-scoped advisory lock and a durable reservation row to prevent concurrent scheduled importers from passing the preflight gap.';
