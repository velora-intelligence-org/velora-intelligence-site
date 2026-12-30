\set ON_ERROR_STOP on
create schema if not exists auth;
do $roles$ begin
  create role anon nologin;
exception when duplicate_object then null; end $roles$;
do $roles$ begin
  create role authenticated nologin;
exception when duplicate_object then null; end $roles$;
do $roles$ begin
  create role service_role nologin;
exception when duplicate_object then null; end $roles$;
create or replace function auth.role() returns text
language sql stable as $fn$
  select current_setting('request.jwt.claim.role', true)
$fn$;

create table public.organizations (id uuid primary key);
create table public.sector_source_registry (
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  source_name text not null,
  source_url text not null,
  enabled boolean not null,
  rights_status text not null,
  access_mode text not null,
  health_status text not null,
  last_checked_at timestamptz,
  rate_limit_policy text,
  permitted_fields text[] not null,
  refresh_interval_minutes integer
);
create table public.sector_source_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  source_registry_id uuid,
  started_at timestamptz,
  created_at timestamptz not null default now()
);

\ir ../supabase/migrations/20261227234500_atomic_source_ingestion_reservations.sql

select 1 / ((public.velora_source_rate_limit_interval_minutes('one request per hour') = 60)::int);
select 1 / ((public.velora_source_rate_limit_interval_minutes('60-requests-per-hour') = 1)::int);
select 1 / ((public.velora_source_rate_limit_interval_minutes('2 requests per day') = 720)::int);
select 1 / ((public.velora_source_rate_limit_interval_minutes('Daily CSV refresh; one sequential fetch per 24 hours') = 1440)::int);
select 1 / ((public.velora_source_rate_limit_interval_minutes('Sequential polling; max 3 pages per run') = 1)::int);
select 1 / ((public.velora_source_rate_limit_interval_minutes('Follow provider published API/feed terms and exact rate limits. If the provider limit is undocumented, use sequential low-concurrency requests, honor Retry-After, exponential backoff on 429/5xx.') = 60)::int);
do $rate_parser$
begin
  begin
    perform public.velora_source_rate_limit_interval_minutes('contact publisher for limits');
    raise exception 'FAIL: unparseable publisher rate policy was accepted';
  exception when check_violation then null;
  end;
end
$rate_parser$;

insert into public.organizations(id)
values ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7');
insert into public.sector_source_registry(
  id, organization_id, source_name, source_url, enabled, rights_status,
  access_mode, health_status, last_checked_at, rate_limit_policy,
  permitted_fields, refresh_interval_minutes
) values (
  '10000000-0000-0000-0000-000000000001',
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
  'Test public source', 'https://example.gov/feed', true, 'open_data',
  'public_no_key', 'healthy', now(), 'one request per hour',
  array['title','source_url'], 60
);

select set_config('request.jwt.claim.role', 'service_role', false);
select public.velora_reserve_source_ingestion(
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
  'Test public source', 'https://example.gov/feed', array['title']
);

do $test$
begin
  begin
    perform public.velora_reserve_source_ingestion(
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'Test public source', 'https://example.gov/feed', array['title']
    );
    raise exception 'FAIL: duplicate active reservation was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%already reserved%' then raise; end if;
  end;
end
$test$;

-- A policy increase must extend the effective interval from the original reservation,
-- even when the old stored expiry has elapsed and no source-run row was written.
update public.sector_source_registry
set refresh_interval_minutes = 120
where id = '10000000-0000-0000-0000-000000000001';
update public.sector_source_ingestion_reservations
set reserved_until = now() - interval '1 second';

do $policy_increase$
begin
  begin
    perform public.velora_reserve_source_ingestion(
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'Test public source', 'https://example.gov/feed', array['title']
    );
    raise exception 'FAIL: increased current refresh interval was bypassed by old reservation expiry';
  exception when insufficient_privilege then
    if sqlerrm not like '%already reserved%' then raise; end if;
  end;
end
$policy_increase$;

-- Age the reservation past the new interval so the independent run-history
-- guard can be exercised separately.
update public.sector_source_ingestion_reservations
set created_at = now() - interval '121 minutes';

insert into public.sector_source_runs(organization_id, source_registry_id, started_at)
values (
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
  '10000000-0000-0000-0000-000000000001',
  now()
);

do $test$
begin
  begin
    perform public.velora_reserve_source_ingestion(
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'Test public source', 'https://example.gov/feed', array['title']
    );
    raise exception 'FAIL: recent source run bypassed refresh interval';
  exception when insufficient_privilege then
    if sqlerrm not like '%refresh interval%' then raise; end if;
  end;
end
$test$;

select set_config('request.jwt.claim.role', 'authenticated', false);
do $test$
begin
  begin
    perform public.velora_reserve_source_ingestion(
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'Test public source', 'https://example.gov/feed', array['title']
    );
    raise exception 'FAIL: authenticated role reserved source ingestion';
  exception when insufficient_privilege then
    if sqlerrm not like '%service-role only%' then raise; end if;
  end;
end
$test$;

delete from public.sector_source_runs;
update public.sector_source_ingestion_reservations
set reserved_until = now() - interval '1 second';

-- Unknown free-form policy text must fail closed at the actual reservation gate.
update public.sector_source_registry
set rate_limit_policy = 'contact publisher for limits'
where id = '10000000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.role', 'service_role', false);
do $unknown_policy$
begin
  begin
    perform public.velora_reserve_source_ingestion(
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'Test public source', 'https://example.gov/feed', array['title']
    );
    raise exception 'FAIL: unparseable rate policy passed reservation';
  exception when check_violation then null;
  end;
end
$unknown_policy$;

-- Restore the approved fixture before the separate overlapping-reservation test
-- runs in this same database.
update public.sector_source_registry
set rate_limit_policy = 'one request per hour'
where id = '10000000-0000-0000-0000-000000000001';

select 'atomic source ingestion reservation and explicit rate-policy tests passed' as result;
