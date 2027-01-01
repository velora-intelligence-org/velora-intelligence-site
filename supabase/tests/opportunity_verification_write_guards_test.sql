\set ON_ERROR_STOP on
-- Disposable PostgreSQL 17 test fixture based on the live production columns,
-- grants and RLS policies. Never run against production.
do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'create role anon nologin';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'create role authenticated nologin';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    execute 'create role service_role nologin bypassrls';
  end if;
end $roles$;

create schema auth;
create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;
grant usage on schema auth to authenticated, service_role;
grant execute on function auth.uid(), auth.role() to authenticated, service_role;

create table public.organizations (
  id uuid primary key,
  owner_id uuid not null references auth.users(id)
);
create table public.sector_opportunities (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  sector text not null,
  opportunity_type text not null,
  title text not null,
  source_name text not null,
  source_url text not null,
  evidence_excerpt text not null,
  evidence_captured_at timestamptz not null default now(),
  status text not null default 'new',
  eligibility_status text not null default 'unassessed',
  source_verified boolean not null default false,
  current_status_verification text not null default 'unverified',
  current_status_checked_at timestamptz,
  eligible_countries text[] not null default '{}',
  deadline_at timestamptz,
  next_action text,
  created_by uuid,
  updated_at timestamptz not null default now()
);
create table public.sector_source_registry (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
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
  rights_status text not null default 'unreviewed',
  permitted_fields text[] not null default '{}',
  coverage_scope text not null default 'unspecified',
  country_codes text[] not null default '{}',
  language_codes text[] not null default '{}',
  refresh_interval_minutes integer,
  rate_limit_policy text
);

create table public.sector_source_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  source_registry_id uuid,
  started_at timestamptz,
  created_at timestamptz not null default now(),
  status text not null default 'running'
);
GRANT SELECT,INSERT ON public.sector_source_runs TO service_role;

insert into auth.users(id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.organizations(id,owner_id)
values ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');

alter table public.sector_opportunities enable row level security;
alter table public.sector_source_registry enable row level security;
create policy opportunity_member_select on public.sector_opportunities for select to authenticated
 using (exists(select 1 from public.organizations o where o.id=organization_id));
create policy opportunity_member_insert on public.sector_opportunities for insert to authenticated
 with check (created_by=(select auth.uid()));
create policy sector_opportunities_update_member on public.sector_opportunities for update to authenticated
 using (true) with check (true);
create policy source_member_select on public.sector_source_registry for select to authenticated
 using (true);
create policy source_member_insert on public.sector_source_registry for insert to authenticated
 with check (created_by=(select auth.uid()));
create policy source_member_update on public.sector_source_registry for update to authenticated
 using (true) with check (true);

grant select,insert,update,delete on public.sector_opportunities to authenticated;
grant select,insert,update,delete on public.sector_source_registry to authenticated;
grant select on public.organizations to authenticated;
grant all on public.sector_opportunities,public.sector_source_registry to service_role;

-- Existing production-like rows have no trustworthy per-record verification writer history.
insert into public.sector_opportunities(
 id,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '33333333-3333-4333-8333-333333333333',
 '11111111-1111-4111-8111-111111111111',
 'technology','job','Legacy verified listing','Legacy source',
 'https://example.org/legacy','Legacy verification values',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,'verified_open',now(),
 'eligible_verified',array['NG'],'qualified'
);

insert into public.sector_source_registry(
 id,organization_id,sector,source_name,source_type,source_url,access_mode,terms_url,
 enabled,health_status,last_checked_at,last_success_at,last_error,created_by,
 rights_status,permitted_fields,coverage_scope,country_codes,language_codes,
 refresh_interval_minutes,rate_limit_policy
) values (
 '44444444-4444-4444-8444-444444444444',
 '11111111-1111-4111-8111-111111111111',
 'technology','Legacy trusted source','public_feed','https://example.org/legacy-feed',
 'public_no_key','https://example.org/terms',true,'healthy',now(),now(),null,
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','open_data',array['title','deadline'],
 'global',array['NG'],array['en'],60,'one-request-per-minute'
);


-- Additional production-shaped impact cohort: verified-not-open and legacy
-- eligibility-only rows must be preserved in the snapshot and reset distinctly.
insert into public.sector_opportunities(
 id,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values
 (
 '55555555-5555-4555-8555-555555555555',
 '11111111-1111-4111-8111-111111111111',
 'technology','job','Legacy closed listing','Legacy source',
 'https://example.org/closed','Timestamped closed status',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,'verified_not_open',now(),
 'unknown',array[]::text[],'screening'
 ),
 (
 '66666666-6666-4666-8666-666666666666',
 '11111111-1111-4111-8111-111111111111',
 'technology','grant','Legacy eligibility-only listing','Legacy source',
 'https://example.org/eligibility-only','Eligibility flag without current-status evidence',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false,'unverified',null,
 'potential_match',array['NG'],'new'
 );

-- An enabled manual-only row with legacy trust metadata is part of the reset
-- blast radius and must not be treated as an automatically ingestible source.
insert into public.sector_source_registry(
 id,organization_id,sector,source_name,source_type,source_url,access_mode,terms_url,
 enabled,health_status,last_checked_at,last_success_at,last_error,created_by,
 rights_status,permitted_fields,coverage_scope,country_codes,language_codes,
 refresh_interval_minutes,rate_limit_policy
) values (
 '77777777-7777-4777-8777-777777777777',
 '11111111-1111-4111-8111-111111111111',
 'technology','Legacy manual source','public_feed','https://example.org/manual-legacy',
 'manual','https://example.org/terms',true,'healthy',now(),now(),null,
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','permission_granted',array['title'],
 'global',array['NG'],array['en'],null,null
);


-- Negative controls: already-unverified/default rows should not be included in
-- the reset cohort or have ordinary workflow/source metadata rewritten.
insert into public.sector_opportunities(
 id,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '88888888-8888-4888-8888-888888888888',
 '11111111-1111-4111-8111-111111111111',
 'technology','job','Already unverified control','Control source',
 'https://example.org/control','No trust assertions',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false,'unverified',null,
 'unassessed',array[]::text[],'new'
);
insert into public.sector_source_registry(
 id,organization_id,sector,source_name,source_type,source_url,access_mode,enabled,
 health_status,rights_status,permitted_fields,coverage_scope,country_codes,language_codes,
 refresh_interval_minutes,rate_limit_policy
) values (
 '99999999-9999-4999-8999-999999999999',
 '11111111-1111-4111-8111-111111111111',
 'technology','Already unreviewed control','public_feed',
 'https://example.org/control-feed','manual',false,'not_tested','unreviewed',
 array[]::text[],'unspecified',array[]::text[],array[]::text[],null,null
);

-- Regression for the enabled-only reset case: enabled is the sole non-default
-- trust field, so the reset predicate must include it explicitly.
insert into public.sector_source_registry(
 id,organization_id,sector,source_name,source_type,source_url,access_mode,enabled,
 health_status,rights_status,permitted_fields,coverage_scope,country_codes,language_codes,
 refresh_interval_minutes,rate_limit_policy
) values (
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
 '11111111-1111-4111-8111-111111111111',
 'technology','Enabled-only legacy source','public_feed','https://example.org/enabled-only',
 'manual',true,'not_tested','unreviewed',array[]::text[],'unspecified',
 array[]::text[],array[]::text[],null,null
);

\ir ../migrations/20261226200000_protect_opportunity_verification_and_source_rights.sql
\ir ../migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql


-- Negative controls remain outside the reset cohort and retain their defaults.
do $reset_negative_controls$
begin
 if exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='88888888-8888-4888-8888-888888888888') then
   raise exception 'FAIL: already-unverified opportunity was unnecessarily snapshotted';
 end if;
 if not exists(select 1 from public.sector_opportunities
   where id='88888888-8888-4888-8888-888888888888'
     and source_verified is false and current_status_verification='unverified'
     and current_status_checked_at is null and eligibility_status='unassessed'
     and cardinality(eligible_countries)=0 and status='new') then
   raise exception 'FAIL: clean opportunity negative control changed during reset';
 end if;
 -- The migration intentionally snapshots the complete source registry,
 -- including clean rows, so rollback/audit history remains comprehensive.
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='99999999-9999-4999-8999-999999999999'
     and enabled is false and access_mode='manual'
     and rights_status='unreviewed' and health_status='not_tested'
     and cardinality(permitted_fields)=0 and coverage_scope='unspecified'
     and cardinality(country_codes)=0 and cardinality(language_codes)=0
     and refresh_interval_minutes is null and rate_limit_policy is null) then
   raise exception 'FAIL: clean source historical snapshot was not preserved accurately';
 end if;
 if not exists(select 1 from public.sector_source_registry
   where id='99999999-9999-4999-8999-999999999999'
     and enabled is false and access_mode='manual'
     and rights_status='unreviewed' and health_status='not_tested'
     and cardinality(permitted_fields)=0 and coverage_scope='unspecified'
     and cardinality(country_codes)=0 and cardinality(language_codes)=0) then
   raise exception 'FAIL: clean source negative control changed during reset';
 end if;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'
     and enabled is true and access_mode='manual'
     and rights_status='unreviewed' and health_status='not_tested'
     and cardinality(permitted_fields)=0 and coverage_scope='unspecified'
     and cardinality(country_codes)=0 and cardinality(language_codes)=0
     and refresh_interval_minutes is null and rate_limit_policy is null) then
   raise exception 'FAIL: enabled-only legacy source state was not preserved in the snapshot';
 end if;
 if not exists(select 1 from public.sector_source_registry
   where id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1'
     and enabled is false and access_mode='manual'
     and rights_status='unreviewed' and health_status='not_tested'
     and cardinality(permitted_fields)=0 and coverage_scope='unspecified'
     and cardinality(country_codes)=0 and cardinality(language_codes)=0
     and refresh_interval_minutes is null and rate_limit_policy is null) then
   raise exception 'FAIL: enabled-only legacy source was not disabled by reset';
 end if;
end $reset_negative_controls$;

-- Quantified isolated impact assertions. This fixture deliberately contains
-- three different opportunity reset reasons and one enabled manual source.
do $reset_impact$
begin
 if (select count(*) from public.sector_opportunity_verification_legacy_snapshot) <> 3 then
   raise exception 'FAIL: expected exactly three legacy opportunity rows in impact snapshot';
 end if;
 if not exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='55555555-5555-4555-8555-555555555555'
     and current_status_verification='verified_not_open'
     and current_status_checked_at is not null
     and eligibility_status='unknown') then
   raise exception 'FAIL: timestamped verified_not_open impact row was not preserved';
 end if;
 if not exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='66666666-6666-4666-8666-666666666666'
     and current_status_verification='unverified'
     and current_status_checked_at is null
     and eligibility_status='potential_match') then
   raise exception 'FAIL: eligibility-only impact row was not preserved';
 end if;
 if exists(select 1 from public.sector_opportunities
   where id in (
     '55555555-5555-4555-8555-555555555555',
     '66666666-6666-4666-8666-666666666666'
   ) and (
     source_verified is true
     or current_status_verification <> 'unverified'
     or current_status_checked_at is not null
     or eligibility_status <> 'unassessed'
     or cardinality(eligible_countries) <> 0
   )) then
   raise exception 'FAIL: impact cohort did not reset to fail-closed verification defaults';
 end if;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='77777777-7777-4777-8777-777777777777'
     and enabled is true and access_mode='manual'
     and rights_status='permission_granted'
     and permitted_fields=array['title']) then
   raise exception 'FAIL: enabled manual source impact row was not preserved';
 end if;
 if not exists(select 1 from public.sector_source_registry
   where id='77777777-7777-4777-8777-777777777777'
     and enabled is false and access_mode='manual'
     and rights_status='unreviewed'
     and cardinality(permitted_fields)=0
     and health_status='not_tested') then
   raise exception 'FAIL: enabled manual source was not reset to unreviewed manual state';
 end if;
end $reset_impact$;

\ir ../migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql

-- The preflight is exact-identity, read-only, and requires explicit permission.
insert into public.sector_source_registry(
 organization_id,sector,source_name,source_type,source_url,access_mode,enabled,
 health_status,rights_status,permitted_fields,last_checked_at,last_success_at,refresh_interval_minutes,rate_limit_policy
) values (
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Approved test feed','public_feed','https://example.org/approved-feed',
 'public_no_key',true,'healthy','open_data',array['title','source_url'],
 now(),now(),60,'One request per hour; honour Retry-After.'
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Disabled test feed','public_feed','https://example.org/disabled-feed',
 'public_no_key',false,'healthy','open_data',array['title'],now(),now(),60,'One request per hour.'
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Manual test feed','public_feed','https://example.org/manual-feed',
 'manual',true,'healthy','open_data',array['title'],now(),now(),60,'One request per hour.'
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Empty-scope test feed','public_feed','https://example.org/empty-feed',
 'public_no_key',true,'healthy','open_data',array[]::text[],now(),now(),60,'One request per hour.'
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Stale health test feed','public_feed','https://example.org/stale-feed',
 'public_no_key',true,'healthy','open_data',array['title'],
 now()-interval '8 days',now()-interval '8 days',60,'One request per hour.'
);

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $source_preflight$
declare v_id uuid;
begin
  select public.velora_assert_source_ingestion_allowed(
    '11111111-1111-4111-8111-111111111111',
    'Approved test feed','https://example.org/approved-feed',
    array['title','source_url']
  ) into v_id;
  if v_id is null then raise exception 'FAIL: approved source preflight returned no registry id'; end if;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Legacy trusted source','https://example.org/legacy-feed',
      array['title']
    );
    raise exception 'FAIL: reset/unreviewed source passed preflight';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Approved test feed','https://example.org/approved-feed',
      array['title','deadline']
    );
    raise exception 'FAIL: source passed preflight for an unpermitted field';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Approved test feed','https://example.org/wrong-url',
      array['title']
    );
    raise exception 'FAIL: mismatched source URL passed preflight';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Stale health test feed','https://example.org/stale-feed',array['title']
    );
    raise exception 'FAIL: stale source health passed preflight';
  exception when insufficient_privilege then null;
  end;

  insert into public.sector_source_runs(organization_id,source_registry_id,started_at)
  select organization_id,id,now() from public.sector_source_registry
  where source_name='Approved test feed';

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Approved test feed','https://example.org/approved-feed',array['title']
    );
    raise exception 'FAIL: source passed preflight inside its minimum refresh interval';
  exception when insufficient_privilege then null;
  end;

  if not exists (
    select 1 from public.sector_source_registry
    where source_name='Approved test feed' and enabled is true
      and rights_status='open_data' and health_status='healthy'
      and permitted_fields=array['title','source_url']
  ) then
    raise exception 'FAIL: preflight modified source rights, activation, health, or scope';
  end if;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Missing test feed','https://example.org/missing-feed',array['title']
    );
    raise exception 'FAIL: missing source row passed preflight';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Disabled test feed','https://example.org/disabled-feed',array['title']
    );
    raise exception 'FAIL: disabled source passed preflight';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Manual test feed','https://example.org/manual-feed',array['title']
    );
    raise exception 'FAIL: manual-only source passed preflight';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Empty-scope test feed','https://example.org/empty-feed',array['title']
    );
    raise exception 'FAIL: empty-scope source passed preflight';
  exception when insufficient_privilege then null;
  end;
end
$source_preflight$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
do $source_preflight_denied$
begin
  begin
    perform public.velora_assert_source_ingestion_allowed(
      '11111111-1111-4111-8111-111111111111',
      'Approved test feed','https://example.org/approved-feed',array['title']
    );
    raise exception 'FAIL: authenticated user executed service-only source preflight';
  exception when insufficient_privilege then null;
  end;
end
$source_preflight_denied$;
reset role;


do $legacy_snapshot$
begin
 if not exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='33333333-3333-4333-8333-333333333333'
   and source_verified is true and current_status_verification='verified_open'
   and eligibility_status='eligible_verified' and eligible_countries=array['NG']
     and workflow_status='qualified') then
   raise exception 'FAIL: legacy verification values were not preserved in the snapshot';
 end if;
 if not exists(select 1 from public.sector_opportunities
   where id='33333333-3333-4333-8333-333333333333'
   and source_verified is false and current_status_verification='unverified'
   and current_status_checked_at is null and eligibility_status='unassessed'
   and cardinality(eligible_countries)=0 and status='screening') then
   raise exception 'FAIL: legacy unproven verification flags were not reset while preserving workflow status';
 end if;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444'
   and rights_status='open_data' and permitted_fields=array['title','deadline']
   and health_status='healthy' and enabled is true and coverage_scope='global') then
   raise exception 'FAIL: legacy source trust metadata was not preserved in snapshot';
 end if;
 if not exists(select 1 from public.sector_source_registry
   where id='44444444-4444-4444-8444-444444444444'
   and rights_status='unreviewed' and cardinality(permitted_fields)=0
   and access_mode='manual' and health_status='not_tested'
   and last_checked_at is null and last_success_at is null
   and coverage_scope='unspecified' and cardinality(country_codes)=0
   and cardinality(language_codes)=0 and refresh_interval_minutes is null
   and rate_limit_policy is null and enabled is false) then
   raise exception 'FAIL: legacy source rights and health metadata were not reset safely';
 end if;
 begin
   delete from public.sector_source_registry
   where id='44444444-4444-4444-8444-444444444444';
   raise exception 'FAIL: source with legacy trust snapshot was deleted';
 exception when foreign_key_violation then null;
 end;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444'
   and rights_status='open_data' and permitted_fields=array['title','deadline']
   and health_status='healthy' and enabled is true and coverage_scope='global') then
   raise exception 'FAIL: legacy source trust metadata was not preserved in snapshot';
 end if;
 if not exists(select 1 from public.sector_source_registry
   where id='44444444-4444-4444-8444-444444444444'
   and rights_status='unreviewed' and cardinality(permitted_fields)=0
   and access_mode='manual' and health_status='not_tested'
   and last_checked_at is null and last_success_at is null
   and coverage_scope='unspecified' and cardinality(country_codes)=0
   and cardinality(language_codes)=0 and refresh_interval_minutes is null
   and rate_limit_policy is null and enabled is false) then
   raise exception 'FAIL: legacy source rights and health metadata were not reset safely';
 end if;
end $legacy_snapshot$;

-- Snapshot is owner-readable and immutable; ordinary workspace members cannot read it.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $snapshot_owner$
begin
 if not exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='33333333-3333-4333-8333-333333333333') then
   raise exception 'FAIL: workspace owner cannot read legacy verification snapshot';
 end if;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444') then
   raise exception 'FAIL: workspace owner cannot read legacy source-registry snapshot';
 end if;
 begin
   update public.sector_opportunity_verification_legacy_snapshot
   set snapshot_reason='tampered'
   where opportunity_id='33333333-3333-4333-8333-333333333333';
   raise exception 'FAIL: workspace owner modified immutable snapshot';
 exception when insufficient_privilege then null;
 end;
 if not exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444') then
   raise exception 'FAIL: workspace owner cannot read legacy source-registry snapshot';
 end if;
end $snapshot_owner$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $snapshot_member$
begin
 if exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='33333333-3333-4333-8333-333333333333') then
   raise exception 'FAIL: ordinary member read owner-only legacy snapshot';
 end if;
 if exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444') then
   raise exception 'FAIL: ordinary member read owner-only legacy source-registry snapshot';
 end if;
 if exists(select 1 from public.sector_source_registry_legacy_snapshot
   where source_registry_id='44444444-4444-4444-8444-444444444444') then
   raise exception 'FAIL: ordinary member read owner-only legacy source-registry snapshot';
 end if;
end $snapshot_member$;
reset role;

-- A member cannot self-attest verification flags during INSERT.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
insert into public.sector_opportunities(
 id,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '22222222-2222-4222-8222-222222222222',
 '11111111-1111-4111-8111-111111111111',
 'technology','job','Forged opportunity','Member supplied source',
 'https://example.org/listing','Member supplied content',
 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true,'verified_open',now(),
 'eligible_verified',array['NG'],'qualified'
);

do $member_snapshot$
begin
 if exists(select 1 from public.sector_opportunity_verification_legacy_snapshot
   where opportunity_id='33333333-3333-4333-8333-333333333333') then
   raise exception 'FAIL: non-owner member can read legacy verification snapshot';
 end if;
 if not exists(select 1 from public.sector_opportunities where id='22222222-2222-4222-8222-222222222222'
   and source_verified is false and current_status_verification='unverified'
   and current_status_checked_at is null and eligibility_status='unassessed'
   and cardinality(eligible_countries)=0 and status='new') then
   raise exception 'FAIL: forged INSERT verification fields were not reset';
 end if;
 if has_table_privilege('authenticated','public.sector_opportunities','UPDATE')
   or has_column_privilege('authenticated','public.sector_opportunities','source_verified','UPDATE')
   or has_column_privilege('authenticated','public.sector_opportunities','eligibility_status','UPDATE')
   or has_table_privilege('authenticated','public.sector_opportunities','TRUNCATE')
   or has_table_privilege('authenticated','public.sector_source_registry','TRUNCATE') then
   raise exception 'FAIL: authenticated retains direct opportunity UPDATE';
 end if;
 begin
   update public.sector_opportunities set source_verified=true
   where id='22222222-2222-4222-8222-222222222222';
   raise exception 'FAIL: member directly updated source_verified';
 exception when insufficient_privilege then null;
 end;
 begin
   truncate table public.sector_opportunities;
   raise exception 'FAIL: member truncated opportunity records';
 exception when insufficient_privilege then null;
 end;
 begin
   perform public.velora_record_sector_opportunity_review(
     '22222222-2222-4222-8222-222222222222','eligible_verified',null,false,
     'https://example.org/eligibility','The employer accepts applicants from Nigeria.'
   );
   raise exception 'FAIL: non-owner invoked eligibility review RPC';
 exception when insufficient_privilege then null;
 end;
end $member_snapshot$;

-- A member may propose a source, but cannot grant reuse rights on INSERT.
insert into public.sector_source_registry(
 organization_id,sector,source_name,source_type,source_url,access_mode,
 terms_url,enabled,health_status,last_checked_at,last_success_at,created_by,rights_status,permitted_fields,
 coverage_scope,country_codes,language_codes,refresh_interval_minutes,rate_limit_policy
) values (
 '11111111-1111-4111-8111-111111111111','technology','Member proposed source',
 'public_feed','https://example.org/feed','public_no_key',
 'https://example.org/terms',true,'healthy',now(),now(),
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','open_data',array['title','deadline'],
 'global',array['NG'],array['en'],5,'unlimited'
);
do $$
begin
 if not exists(select 1 from public.sector_source_registry where source_name='Member proposed source'
   and created_by='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
   and rights_status='unreviewed' and cardinality(permitted_fields)=0
   and access_mode='manual' and enabled is false and health_status='not_tested' and last_checked_at is null and last_success_at is null
   and coverage_scope='unspecified' and cardinality(country_codes)=0 and cardinality(language_codes)=0
   and refresh_interval_minutes is null and rate_limit_policy is null) then
   raise exception 'FAIL: member supplied source rights were not neutralized';
 end if;
 begin
   update public.sector_source_registry set rights_status='licensed'
   where source_name='Member proposed source';
   raise exception 'FAIL: member changed source rights status';
 exception when insufficient_privilege then null;
 end;
 begin
   update public.sector_source_registry set source_url='https://attacker.example/feed'
   where source_name='Member proposed source';
   raise exception 'FAIL: member changed source identity URL';
 exception when insufficient_privilege then null;
 end;
 begin
   update public.sector_source_registry set enabled=true
   where source_name='Member proposed source';
   raise exception 'FAIL: member enabled a proposed source';
 exception when insufficient_privilege then null;
 end;
 begin
   update public.sector_source_registry set health_status='healthy',last_success_at=now()
   where source_name='Member proposed source';
   raise exception 'FAIL: member self-attested source health';
 exception when insufficient_privilege then null;
 end;
 begin
   truncate table public.sector_source_registry;
   raise exception 'FAIL: member truncated source registry';
 exception when insufficient_privilege then null;
 end;
end $$;
reset role;

-- Trusted verifier can update source evidence; member cannot.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
update public.sector_opportunities
 set source_verified=true
 where id='22222222-2222-4222-8222-222222222222';
update public.sector_source_registry
 set rights_status='open_data',permitted_fields=array['title','deadline'],
     access_mode='public_no_key',enabled=true,health_status='healthy',
     last_checked_at=now(),last_success_at=now()
 where source_name='Member proposed source';
do $service_role_rights$
begin
 if not exists(select 1 from public.sector_source_registry
   where source_name='Member proposed source'
   and rights_status='unreviewed' and cardinality(permitted_fields)=0
   and access_mode='manual' and enabled is false) then
   raise exception 'FAIL: service_role importer changed source rights or re-enabled an unapproved source';
 end if;
end $service_role_rights$;
-- Operational health can be recorded without changing the rights or activation decision.
update public.sector_source_registry
 set health_status='healthy',last_checked_at=now(),last_success_at=now()
 where source_name='Member proposed source';
reset role;

-- Source provenance alone cannot qualify an opportunity while current status is unverified.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $open_status$
begin
  begin
    perform public.velora_record_sector_opportunity_review(
      '22222222-2222-4222-8222-222222222222',
      'eligible_verified','qualified',true,
      'https://example.org/listing',
      'Original publisher listing reviewed; Nigeria eligibility is explicitly stated in the source terms.'
    );
    raise exception 'FAIL: unverified current status was qualified';
  exception when check_violation then null;
  end;
end $open_status$;
reset role;

-- The trusted current-status verifier must independently confirm open status.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
update public.sector_opportunities
 set current_status_verification='verified_open',
     current_status_checked_at=now(),eligible_countries=array['NG']
 where id='22222222-2222-4222-8222-222222222222';
reset role;

-- A missing deadline is not proof that an opportunity remains open.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $missing_deadline$
begin
  begin
    perform public.velora_record_sector_opportunity_review(
      '22222222-2222-4222-8222-222222222222',
      'eligible_verified','qualified',true,
      'https://example.org/listing',
      'Original publisher listing reviewed; Nigeria eligibility is explicitly stated in the source terms.'
    );
    raise exception 'FAIL: opportunity with unknown deadline was qualified';
  exception when check_violation then null;
  end;
end $missing_deadline$;
reset role;

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
update public.sector_opportunities
 set deadline_at=now()+interval '7 days'
 where id='22222222-2222-4222-8222-222222222222';
reset role;

-- Only the workspace owner can record evidence-backed eligibility and qualification.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
select public.velora_record_sector_opportunity_review(
 '22222222-2222-4222-8222-222222222222',
 'eligible_verified','qualified',true,
 'https://example.org/listing',
 'Original publisher listing reviewed; Nigeria eligibility is explicitly stated in the source terms.'
);
reset role;

do $$
begin
 if not exists(select 1 from public.sector_opportunities where id='22222222-2222-4222-8222-222222222222'
   and source_verified is true and current_status_verification='verified_open'
   and eligibility_status='eligible_verified' and status='qualified') then
   raise exception 'FAIL: owner review did not update only permitted review fields';
 end if;
 if not exists(select 1 from public.sector_opportunity_review_events
   where opportunity_id='22222222-2222-4222-8222-222222222222'
   and actor_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
   and event_type='human_source_review'
   and evidence_url='https://example.org/listing') then
   raise exception 'FAIL: owner review audit evidence missing';
 end if;
 if has_table_privilege('service_role','public.sector_opportunity_review_events','INSERT')
    or has_table_privilege('service_role','public.sector_opportunity_review_events','UPDATE')
    or has_table_privilege('service_role','public.sector_opportunity_review_events','DELETE')
    or has_table_privilege('service_role','public.sector_opportunity_review_events','TRUNCATE') then
   raise exception 'FAIL: service_role retains opportunity review audit mutation privileges';
 end if;
end $$;

-- Even an accidental future grant must not permit privileged workers to rewrite review history.
grant select, update, delete, truncate on public.sector_opportunity_review_events to service_role;
set role service_role;
do $source_registry_member$
begin
  begin
    update public.sector_opportunity_review_events set new_state='{"tampered":true}'::jsonb
    where opportunity_id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: service_role updated opportunity review audit';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.sector_opportunity_review_events
    where opportunity_id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: service_role deleted opportunity review audit';
  exception when insufficient_privilege then null;
  end;
  begin
    execute 'truncate table public.sector_opportunity_review_events';
    raise exception 'FAIL: service_role truncated opportunity review audit';
  exception when insufficient_privilege then null;
  end;
end $source_registry_member$;
reset role;
revoke all on public.sector_opportunity_review_events from service_role;

do $retention$
begin
  begin
    delete from public.sector_opportunities
    where id='33333333-3333-4333-8333-333333333333';
    raise exception 'FAIL: opportunity with legacy verification snapshot was deleted';
  exception when foreign_key_violation then null;
  end;
  begin
    delete from public.sector_opportunities
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: opportunity with human review audit was deleted';
  exception when foreign_key_violation then null;
  end;
end
$retention$;

select 'PASS: opportunity verification and source-rights write guards' as result;
