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
create table public.organization_members (
 organization_id uuid not null references public.organizations(id) on delete cascade,
 user_id uuid not null references auth.users(id) on delete cascade,
 role text not null default 'member',
 created_at timestamptz not null default now(),
 primary key (organization_id,user_id)
);
alter table public.organization_members
  add constraint organization_members_role_check
  check (role in ('owner','admin','member'));

create schema private;
create function private.is_org_member(p_org_id uuid,p_roles text[] default null::text[])
returns boolean language sql stable security definer set search_path to ''
as $function$
 select exists (
   select 1 from public.organization_members m
   where m.organization_id = p_org_id
     and m.user_id = (select auth.uid())
     and (p_roles is null or m.role = any(p_roles))
 );
$function$;

create table public.sector_opportunities (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete cascade,
 sector text not null check (sector in ('real_estate','aviation','energy','construction','technology','finance','agriculture','healthcare','transport','maritime','manufacturing','mining','telecoms','education','professional_services','hospitality','public_sector')),
 opportunity_type text not null, title text not null, buyer_or_counterparty text, country text, region text, city text,
 description text, eligibility_summary text, deadline_at timestamptz, published_at timestamptz,
 source_name text not null, source_url text not null check (source_url ~ '^https://'),
 evidence_excerpt text not null, evidence_captured_at timestamptz not null default now(),
 source_record_id text, estimated_value numeric check (estimated_value is null or estimated_value >= 0),
 currency char(3) check (currency is null or currency ~ '^[A-Z]{3}$'),
 status text not null default 'new' check (status in ('new','screening','qualified','disqualified','pursuing','proposal_draft','awaiting_human_action','submitted_by_user','won','lost','expired','on_hold')),
 eligibility_status text not null default 'unassessed' check (eligibility_status in ('unassessed','potential_match','eligible_verified','ineligible','unknown')),
 match_score integer not null default 0 check (match_score between 0 and 100),
 match_explanation jsonb not null default '{}'::jsonb, duplicate_key text not null,
 source_verified boolean not null default false, assigned_to uuid references auth.users(id) on delete set null,
 next_action text, next_action_at timestamptz, created_by uuid references auth.users(id),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 opportunity_category text, original_source_name text, source_reference_id text, submission_route text,
 submission_url text, qualification_requirements text, published_value numeric, published_currency char(3),
 partnership_commission_route text, current_status_verification text not null default 'unverified',
 current_status_checked_at timestamptz, engagement_type text, work_arrangement text,
 eligible_countries text[] not null default '{}', compensation_min numeric, compensation_max numeric,
 compensation_currency char(3), payment_terms text, country_code text, source_provider_key text,
 constraint sector_opportunities_organization_id_duplicate_key_key unique (organization_id,duplicate_key)
);
create index sector_opportunities_assigned_to_fk_idx on public.sector_opportunities(assigned_to);
create index sector_opportunities_country_code_idx on public.sector_opportunities(organization_id,country_code) where country_code is not null;
create index sector_opportunities_created_by_fk_idx on public.sector_opportunities(created_by);
create index sector_opportunities_grantsgov_detail_queue_idx on public.sector_opportunities(organization_id,created_at) where source_name='Grants.gov Applicant Search API' and source_record_id is not null;
create index sector_opportunities_grantsgov_status_queue_idx on public.sector_opportunities(organization_id,created_at) where source_name='Grants.gov Applicant Search API' and current_status_verification='unverified';
create index sector_opportunities_grantsgov_unprocessed_detail_idx on public.sector_opportunities(organization_id,created_at) where source_name='Grants.gov Applicant Search API' and source_record_id is not null and evidence_excerpt !~~* '%GRANTSGOV_DETAIL_CAPTURED%' and evidence_excerpt !~~* '%GRANTSGOV_DETAIL_ATTEMPTED_ERROR%';
create index sector_opportunities_org_category_idx on public.sector_opportunities(organization_id,opportunity_category);
create index sector_opportunities_org_country_idx on public.sector_opportunities(organization_id,country,sector);
create index sector_opportunities_org_current_status_idx on public.sector_opportunities(organization_id,current_status_verification);
create index sector_opportunities_org_score_idx on public.sector_opportunities(organization_id,match_score desc,created_at desc);
create index sector_opportunities_org_sector_status_idx on public.sector_opportunities(organization_id,sector,status,deadline_at);
create index sector_opportunities_source_provider_idx on public.sector_opportunities(organization_id,source_provider_key);
create index sector_opportunities_source_verification_probe_idx on public.sector_opportunities(organization_id,source_verified,source_url) include (id);
create index sector_opportunities_unverified_handoff_queue_idx on public.sector_opportunities(organization_id,deadline_at,created_at) where source_verified=false and source_url is not null and status in ('new','screening','qualified','pursuing','proposal_draft','awaiting_human_action');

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
alter table public.sector_source_registry
  drop constraint sector_source_registry_organization_id_fkey,
  add constraint sector_source_registry_organization_id_fkey
    foreign key (organization_id) references public.organizations(id) on delete cascade,
  add constraint sector_source_registry_access_mode_check
    check (access_mode in ('manual','public_no_key','api_key_required','oauth_required','licensed','restricted')),
  add constraint sector_source_registry_country_codes_check
    check (cardinality(country_codes)=0 or array_to_string(country_codes,',') ~ '^[A-Z]{2}(,[A-Z]{2})*$'),
  add constraint sector_source_registry_coverage_scope_check
    check (coverage_scope in ('unspecified','global','regional','single_country','multi_country')),
  add constraint sector_source_registry_created_by_fkey
    foreign key (created_by) references auth.users(id),
  add constraint sector_source_registry_health_status_check
    check (health_status in ('not_tested','healthy','degraded','auth_required','rate_limited','disabled','error')),
  add constraint sector_source_registry_organization_id_source_name_source_u_key
    unique (organization_id,source_name,source_url),
  add constraint sector_source_registry_refresh_interval_minutes_check
    check (refresh_interval_minutes is null or refresh_interval_minutes > 0),
  add constraint sector_source_registry_rights_status_check
    check (rights_status in ('unreviewed','open_data','permission_granted','licensed','manual_only','restricted','unknown')),
  add constraint sector_source_registry_sector_check
    check (sector in ('real_estate','aviation','energy','construction','technology','finance','agriculture','healthcare','transport','maritime','manufacturing','mining','telecoms','education','professional_services','hospitality','public_sector')),
  add constraint sector_source_registry_source_type_check
    check (source_type in ('official_api','public_feed','public_portal','licensed_provider','manual_evidence')),
  add constraint sector_source_registry_source_url_check
    check (source_url ~ '^https://'),
  add constraint sector_source_registry_terms_url_check
    check (terms_url is null or terms_url ~ '^https://');

insert into auth.users(id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.organizations(id,owner_id)
values ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organization_members(organization_id,user_id,role) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','owner'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','member');


alter table public.sector_opportunities enable row level security;
alter table public.sector_source_registry enable row level security;
alter table public.organization_members enable row level security;
create policy sector_opportunities_select_member on public.sector_opportunities for select to authenticated using (private.is_org_member(organization_id));
create policy sector_opportunities_insert_member on public.sector_opportunities for insert to authenticated with check (private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy sector_opportunities_update_member on public.sector_opportunities for update to authenticated using (private.is_org_member(organization_id)) with check (private.is_org_member(organization_id));
create policy sector_opportunities_delete_admin on public.sector_opportunities for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
create policy sector_source_registry_select_member on public.sector_source_registry for select to authenticated using (private.is_org_member(organization_id));
create policy sector_source_registry_insert_member on public.sector_source_registry for insert to authenticated with check (private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy sector_source_registry_update_member on public.sector_source_registry for update to authenticated using (private.is_org_member(organization_id)) with check (private.is_org_member(organization_id));
create policy sector_source_registry_delete_admin on public.sector_source_registry for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
create policy membership_delete_admin on public.organization_members for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text]));
create policy membership_insert_admin on public.organization_members for insert to authenticated with check (private.is_org_member(organization_id,array['owner'::text]) or (role='member'::text and private.is_org_member(organization_id,array['admin'::text])));
create policy membership_select_org on public.organization_members for select to authenticated using (user_id=(select auth.uid()) or private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
grant select,insert,update,delete on public.sector_opportunities to authenticated;
grant select,insert,update,delete on public.sector_source_registry to authenticated;
grant select,insert,update,delete on public.organization_members to authenticated;
grant select on public.organizations to authenticated;
grant all on public.sector_opportunities,public.sector_source_registry to service_role;
grant execute on function private.is_org_member(uuid,text[]) to authenticated,service_role;
-- Exact production operations activity dependencies.
create table public.operations_activity_events (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 entity_table text not null,
 entity_id uuid not null,
 entity_label text not null,
 action text not null check (action in ('created','updated','deleted')),
 previous_status text,
 current_status text,
 changed_fields text[] not null default '{}',
 actor_user_id uuid references auth.users(id) on delete set null,
 occurred_at timestamptz not null default now()
);
create index operations_activity_org_time_idx on public.operations_activity_events(organization_id,occurred_at desc);
create index operations_activity_entity_idx on public.operations_activity_events(organization_id,entity_table,entity_id,occurred_at desc);
alter table public.operations_activity_events enable row level security;
create policy operations_activity_select_member on public.operations_activity_events for select to authenticated
 using (exists(select 1 from public.organization_members m where m.organization_id=operations_activity_events.organization_id and m.user_id=(select auth.uid())));
create policy operations_activity_insert_member on public.operations_activity_events for insert to authenticated
 with check ((actor_user_id is null or actor_user_id=(select auth.uid())) and exists(select 1 from public.organization_members m where m.organization_id=operations_activity_events.organization_id and m.user_id=(select auth.uid())));
grant select,insert on public.operations_activity_events to authenticated;
grant insert on public.operations_activity_events to service_role;
create or replace function public.capture_operations_activity()
returns trigger language plpgsql set search_path to ''
as $function$
declare
  old_row jsonb;
  new_row jsonb;
  row_data jsonb;
  org_id uuid;
  entity_uuid uuid;
  label text;
  old_status text;
  new_status text;
  changed text[] := '{}';
  action_name text;
begin
  if tg_op = 'DELETE' then
    old_row := to_jsonb(old);
    row_data := old_row;
    action_name := 'deleted';
  elsif tg_op = 'INSERT' then
    new_row := to_jsonb(new);
    row_data := new_row;
    action_name := 'created';
  else
    old_row := to_jsonb(old);
    new_row := to_jsonb(new);
    row_data := new_row;
    action_name := 'updated';
    select coalesce(array_agg(k), '{}') into changed
    from jsonb_object_keys(new_row) as k
    where k not in ('updated_at','created_at')
      and old_row -> k is distinct from new_row -> k;
  end if;

  org_id := nullif(row_data ->> 'organization_id','')::uuid;
  entity_uuid := nullif(row_data ->> 'id','')::uuid;
  label := coalesce(
    nullif(row_data ->> 'title',''),
    nullif(row_data ->> 'document_title',''),
    nullif(row_data ->> 'request_title',''),
    nullif(row_data ->> 'supplier_name',''),
    'Workspace record'
  );
  if tg_op <> 'INSERT' then old_status := old_row ->> 'status'; end if;
  if tg_op <> 'DELETE' then new_status := new_row ->> 'status'; end if;

  insert into public.operations_activity_events
    (organization_id, entity_table, entity_id, entity_label, action,
     previous_status, current_status, changed_fields, actor_user_id)
  values
    (org_id, tg_table_name, entity_uuid, left(label,240), action_name,
     old_status, new_status, changed, auth.uid());

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$function$;
create trigger audit_sector_opportunities after insert or update or delete on public.sector_opportunities
for each row execute function public.capture_operations_activity();

-- Existing production-like rows have no trustworthy per-record verification writer history.
insert into public.sector_opportunities(
 id,duplicate_key,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '33333333-3333-4333-8333-333333333333',
 'legacy-listing-33333333',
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

\ir ../migrations/20261226200000_protect_opportunity_verification_and_source_rights.sql
\ir ../migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql
\ir ../migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql

-- The preflight is exact-identity, read-only, and requires explicit permission.
insert into public.sector_source_registry(
 organization_id,sector,source_name,source_type,source_url,access_mode,enabled,
 health_status,rights_status,permitted_fields
) values (
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Approved test feed','public_feed','https://example.org/approved-feed',
 'public_no_key',true,'healthy','open_data',array['title','source_url']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Disabled test feed','public_feed','https://example.org/disabled-feed',
 'public_no_key',false,'healthy','open_data',array['title']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Manual test feed','public_feed','https://example.org/manual-feed',
 'manual',true,'healthy','open_data',array['title']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Empty-scope test feed','public_feed','https://example.org/empty-feed',
 'public_no_key',true,'healthy','open_data',array[]::text[]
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
 id,duplicate_key,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '22222222-2222-4222-8222-222222222222',
 'member-listing-22222222',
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
 set rights_status='open_data',permitted_fields=array['title','deadline'],enabled=true,health_status='healthy',last_checked_at=now(),last_success_at=now()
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
),
  add constraint sector_source_registry_coverage_scope_check
    check (coverage_scope in ('unspecified','global','regional','single_country','multi_country')),
  add constraint sector_source_registry_created_by_fkey
    foreign key (created_by) references auth.users(id),
  add constraint sector_source_registry_health_status_check
    check (health_status in ('not_tested','healthy','degraded','auth_required','rate_limited','disabled','error')),
  add constraint sector_source_registry_organization_id_source_name_source_u_key
    unique (organization_id,source_name,source_url),
  add constraint sector_source_registry_refresh_interval_minutes_check
    check (refresh_interval_minutes is null or refresh_interval_minutes > 0),
  add constraint sector_source_registry_rights_status_check
    check (rights_status in ('unreviewed','open_data','permission_granted','licensed','manual_only','restricted','unknown')),
  add constraint sector_source_registry_sector_check
    check (sector in ('real_estate','aviation','energy','construction','technology','finance','agriculture','healthcare','transport','maritime','manufacturing','mining','telecoms','education','professional_services','hospitality','public_sector')),
  add constraint sector_source_registry_source_type_check
    check (source_type in ('official_api','public_feed','public_portal','licensed_provider','manual_evidence')),
  add constraint sector_source_registry_source_url_check
    check (source_url ~ '^https://'),
  add constraint sector_source_registry_terms_url_check
    check (terms_url is null or terms_url ~ '^https://');

insert into auth.users(id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.organizations(id,owner_id)
values ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organization_members(organization_id,user_id,role) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','owner'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','member');


alter table public.sector_opportunities enable row level security;
alter table public.sector_source_registry enable row level security;
alter table public.organization_members enable row level security;
create policy sector_opportunities_select_member on public.sector_opportunities for select to authenticated using (private.is_org_member(organization_id));
create policy sector_opportunities_insert_member on public.sector_opportunities for insert to authenticated with check (private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy sector_opportunities_update_member on public.sector_opportunities for update to authenticated using (private.is_org_member(organization_id)) with check (private.is_org_member(organization_id));
create policy sector_opportunities_delete_admin on public.sector_opportunities for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
create policy sector_source_registry_select_member on public.sector_source_registry for select to authenticated using (private.is_org_member(organization_id));
create policy sector_source_registry_insert_member on public.sector_source_registry for insert to authenticated with check (private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy sector_source_registry_update_member on public.sector_source_registry for update to authenticated using (private.is_org_member(organization_id)) with check (private.is_org_member(organization_id));
create policy sector_source_registry_delete_admin on public.sector_source_registry for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
create policy membership_delete_admin on public.organization_members for delete to authenticated using (private.is_org_member(organization_id,array['owner'::text]));
create policy membership_insert_admin on public.organization_members for insert to authenticated with check (private.is_org_member(organization_id,array['owner'::text]) or (role='member'::text and private.is_org_member(organization_id,array['admin'::text])));
create policy membership_select_org on public.organization_members for select to authenticated using (user_id=(select auth.uid()) or private.is_org_member(organization_id,array['owner'::text,'admin'::text]));
grant select,insert,update,delete on public.sector_opportunities to authenticated;
grant select,insert,update,delete on public.sector_source_registry to authenticated;
grant select,insert,update,delete on public.organization_members to authenticated;
grant select on public.organizations to authenticated;
grant all on public.sector_opportunities,public.sector_source_registry to service_role;
grant execute on function private.is_org_member(uuid,text[]) to authenticated,service_role;
-- Exact production operations activity dependencies.
create table public.operations_activity_events (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 entity_table text not null,
 entity_id uuid not null,
 entity_label text not null,
 action text not null check (action in ('created','updated','deleted')),
 previous_status text,
 current_status text,
 changed_fields text[] not null default '{}',
 actor_user_id uuid references auth.users(id) on delete set null,
 occurred_at timestamptz not null default now()
);
create index operations_activity_org_time_idx on public.operations_activity_events(organization_id,occurred_at desc);
create index operations_activity_entity_idx on public.operations_activity_events(organization_id,entity_table,entity_id,occurred_at desc);
alter table public.operations_activity_events enable row level security;
create policy operations_activity_select_member on public.operations_activity_events for select to authenticated
 using (exists(select 1 from public.organization_members m where m.organization_id=operations_activity_events.organization_id and m.user_id=(select auth.uid())));
create policy operations_activity_insert_member on public.operations_activity_events for insert to authenticated
 with check ((actor_user_id is null or actor_user_id=(select auth.uid())) and exists(select 1 from public.organization_members m where m.organization_id=operations_activity_events.organization_id and m.user_id=(select auth.uid())));
grant select,insert on public.operations_activity_events to authenticated;
grant insert on public.operations_activity_events to service_role;
create or replace function public.capture_operations_activity()
returns trigger language plpgsql set search_path to ''
as $function$
declare
  old_row jsonb;
  new_row jsonb;
  row_data jsonb;
  org_id uuid;
  entity_uuid uuid;
  label text;
  old_status text;
  new_status text;
  changed text[] := '{}';
  action_name text;
begin
  if tg_op = 'DELETE' then
    old_row := to_jsonb(old);
    row_data := old_row;
    action_name := 'deleted';
  elsif tg_op = 'INSERT' then
    new_row := to_jsonb(new);
    row_data := new_row;
    action_name := 'created';
  else
    old_row := to_jsonb(old);
    new_row := to_jsonb(new);
    row_data := new_row;
    action_name := 'updated';
    select coalesce(array_agg(k), '{}') into changed
    from jsonb_object_keys(new_row) as k
    where k not in ('updated_at','created_at')
      and old_row -> k is distinct from new_row -> k;
  end if;

  org_id := nullif(row_data ->> 'organization_id','')::uuid;
  entity_uuid := nullif(row_data ->> 'id','')::uuid;
  label := coalesce(
    nullif(row_data ->> 'title',''),
    nullif(row_data ->> 'document_title',''),
    nullif(row_data ->> 'request_title',''),
    nullif(row_data ->> 'supplier_name',''),
    'Workspace record'
  );
  if tg_op <> 'INSERT' then old_status := old_row ->> 'status'; end if;
  if tg_op <> 'DELETE' then new_status := new_row ->> 'status'; end if;

  insert into public.operations_activity_events
    (organization_id, entity_table, entity_id, entity_label, action,
     previous_status, current_status, changed_fields, actor_user_id)
  values
    (org_id, tg_table_name, entity_uuid, left(label,240), action_name,
     old_status, new_status, changed, auth.uid());

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$function$;
create trigger audit_sector_opportunities after insert or update or delete on public.sector_opportunities
for each row execute function public.capture_operations_activity();

-- Existing production-like rows have no trustworthy per-record verification writer history.
insert into public.sector_opportunities(
 id,duplicate_key,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '33333333-3333-4333-8333-333333333333',
 'legacy-listing-33333333',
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

\ir ../migrations/20261226200000_protect_opportunity_verification_and_source_rights.sql
\ir ../migrations/20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql
\ir ../migrations/20261226230000_enforce_scheduled_source_rights_preflight.sql

-- The preflight is exact-identity, read-only, and requires explicit permission.
insert into public.sector_source_registry(
 organization_id,sector,source_name,source_type,source_url,access_mode,enabled,
 health_status,rights_status,permitted_fields
) values (
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Approved test feed','public_feed','https://example.org/approved-feed',
 'public_no_key',true,'healthy','open_data',array['title','source_url']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Disabled test feed','public_feed','https://example.org/disabled-feed',
 'public_no_key',false,'healthy','open_data',array['title']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Manual test feed','public_feed','https://example.org/manual-feed',
 'manual',true,'healthy','open_data',array['title']
),(
 '11111111-1111-4111-8111-111111111111','public_sector',
 'Empty-scope test feed','public_feed','https://example.org/empty-feed',
 'public_no_key',true,'healthy','open_data',array[]::text[]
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
 id,duplicate_key,organization_id,sector,opportunity_type,title,source_name,source_url,evidence_excerpt,
 created_by,source_verified,current_status_verification,current_status_checked_at,
 eligibility_status,eligible_countries,status
) values (
 '22222222-2222-4222-8222-222222222222',
 'member-listing-22222222',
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
 set rights_status='open_data',permitted_fields=array['title','deadline'],enabled=true,health_status='healthy',last_checked_at=now(),last_success_at=now()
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
