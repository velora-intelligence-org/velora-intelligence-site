\set ON_ERROR_STOP on
-- Disposable PostgreSQL 17 compatibility harness.
-- Reproduces the production columns, constraints, relevant indexes, grants,
-- RLS policies, organization membership helper, and representative data.
-- Never point this script at production.

create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;

create schema auth;
create schema private;
create table auth.users (id uuid primary key);
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

-- Production organization and membership shape.
create table public.organizations (
  id uuid primary key,
  name text not null check (length(trim(name)) >= 1 and length(trim(name)) <= 160),
  owner_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index idx_fk_organizations_owner_id_04d57a0852 on public.organizations(owner_id);

create table public.organization_members (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member',
  created_at timestamptz not null default now(),
  primary key (organization_id,user_id)
);
create index org_members_user_idx on public.organization_members(user_id);

create function private.is_org_member(p_org_id uuid, p_roles text[] default null)
returns boolean language sql stable security definer set search_path = '' as $fn$
  select exists (
    select 1 from public.organization_members m
    where m.organization_id = p_org_id
      and m.user_id = (select auth.uid())
      and (p_roles is null or m.role = any(p_roles))
  );
$fn$;
grant usage on schema auth, private to authenticated;
grant execute on function auth.uid() to authenticated;
grant execute on function auth.role() to authenticated;
grant execute on function private.is_org_member(uuid,text[]) to authenticated;

-- Production prospect columns and constraints relevant to the trigger and RLS.
create table public.global_sales_prospects (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  company_name text,
  contact_name text,
  email text,
  phone text,
  website text,
  country text,
  state_region text,
  city text,
  industry text,
  prospect_type text not null check (prospect_type in ('buyer','seller','landlord','tenant','agent','company','partner','investor','service_client','other')),
  source_type text not null check (source_type in ('manual','referral','public_directory','website','event','inbound','existing_relationship','other')),
  contact_basis text not null check (contact_basis in ('not_recorded','consent','existing_relationship','legitimate_interest_reviewed','public_business_contact','referral_permission','other')),
  verification_status text not null check (verification_status in ('unverified','in_review','verified','rejected')),
  lead_status text not null check (lead_status in ('new','researching','qualified','approved_to_contact','contacted','replied','meeting','negotiating','won','lost','do_not_contact')),
  source_url text,
  notes text,
  target_category text,
  commission_rate numeric check (commission_rate is null or (commission_rate >= 0 and commission_rate <= 100)),
  estimated_deal_value numeric check (estimated_deal_value is null or estimated_deal_value >= 0),
  expected_commission numeric check (expected_commission is null or expected_commission >= 0),
  currency_code text not null default 'USD',
  follow_up_at timestamptz,
  last_contacted_at timestamptz,
  converted_client_id uuid,
  converted_project_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index global_sales_prospects_org_country_type_idx on public.global_sales_prospects(organization_id,country,prospect_type);
create index global_sales_prospects_org_followup_idx on public.global_sales_prospects(organization_id,follow_up_at) where follow_up_at is not null;
create index global_sales_prospects_org_status_created_idx on public.global_sales_prospects(organization_id,lead_status,created_at desc);
create index idx_fk_global_sales_prospects_created_by_344f814484 on public.global_sales_prospects(created_by);

-- Production action-request columns/constraints used by the delivery-review FK and policies.
create table public.velora_action_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  action_type text not null check (action_type in ('email','negotiation','portal_submission','tender_submission','grant_submission','commercial_offer','contract_review','other')),
  title text not null,
  payload jsonb not null default '{}'::jsonb,
  recipient text,
  subject text,
  message_body text,
  target_url text,
  evidence_url text,
  application_id uuid,
  status text not null check (status in ('draft','pending_approval','approved','rejected','executing','completed','failed','cancelled','queued','sending','executed','send_uncertain')),
  risk_level text not null check (risk_level in ('low','normal','high','critical')),
  requires_human_approval boolean not null default true,
  approved_by uuid references auth.users(id),
  approved_at timestamptz,
  executed_at timestamptz,
  result jsonb,
  idempotency_key text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id,idempotency_key)
);
create index velora_action_requests_org_status_idx on public.velora_action_requests(organization_id,status,created_at desc);
create index velora_action_requests_uncertain_email_idx on public.velora_action_requests(organization_id,updated_at desc)
  where action_type='email' and status='send_uncertain';

-- Reproduce the production RLS policies relevant to the migration.
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.global_sales_prospects enable row level security;
alter table public.velora_action_requests enable row level security;

create policy org_select_member on public.organizations for select to authenticated
  using (private.is_org_member(id));
create policy org_insert_owner on public.organizations for insert to authenticated
  with check (owner_id=(select auth.uid()));
create policy org_update_owner on public.organizations for update to authenticated
  using (owner_id=(select auth.uid()))
  with check (owner_id=(select auth.uid()));
create policy org_delete_owner on public.organizations for delete to authenticated
  using (owner_id=(select auth.uid()));

create policy organization_members_select_member on public.organization_members for select to authenticated
  using (private.is_org_member(organization_id));
create policy global_sales_prospects_select_member on public.global_sales_prospects for select to authenticated
  using (private.is_org_member(organization_id));
create policy global_sales_prospects_insert_member on public.global_sales_prospects for insert to authenticated
  with check (private.is_org_member(organization_id) and created_by=(select auth.uid()));
create policy global_sales_prospects_update_member on public.global_sales_prospects for update to authenticated
  using (private.is_org_member(organization_id))
  with check (private.is_org_member(organization_id));
create policy global_sales_prospects_delete_admin on public.global_sales_prospects for delete to authenticated
  using (private.is_org_member(organization_id,array['owner','admin']::text[]));

create policy "workspace members read action requests" on public.velora_action_requests for select to authenticated
  using (exists (
    select 1 from public.organization_members m
    where m.organization_id=velora_action_requests.organization_id and m.user_id=(select auth.uid())
  ));
create policy "creators create own action requests" on public.velora_action_requests for insert to authenticated
  with check (created_by=(select auth.uid()) and exists (
    select 1 from public.organization_members m
    where m.organization_id=velora_action_requests.organization_id and m.user_id=(select auth.uid())
  ));
create policy "workspace owners update action requests" on public.velora_action_requests for update to authenticated
  using (exists (
    select 1 from public.organizations o
    where o.id=velora_action_requests.organization_id and o.owner_id=(select auth.uid())
  ))
  with check (exists (
    select 1 from public.organizations o
    where o.id=velora_action_requests.organization_id and o.owner_id=(select auth.uid())
  ));

grant select on public.organizations, public.organization_members to authenticated;
grant select,insert,update,delete on public.global_sales_prospects to authenticated;
grant select,insert,update on public.velora_action_requests to authenticated;
grant select on public.organizations, public.organization_members to service_role;
grant select,insert,update,delete on public.global_sales_prospects, public.velora_action_requests to service_role;

-- Synthetic identities and organization membership: owner plus ordinary member.
insert into auth.users(id) values
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'),
 ('cccccccc-cccc-4ccc-8ccc-cccccccccccc');
insert into public.organizations(id,name,owner_id)
values ('11111111-1111-4111-8111-111111111111','Fixture Workspace','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.organization_members(organization_id,user_id,role) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','owner'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','member');

insert into public.global_sales_prospects(
 id,organization_id,created_by,prospect_type,source_type,contact_basis,verification_status,lead_status,email,source_url
) values
 ('22222222-2222-4222-8222-222222222222','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'company','public_directory','public_business_contact','unverified','new','person@example.com','https://example.com/contact'),
 ('33333333-3333-4333-8333-333333333333','11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'company','public_directory','public_business_contact','verified','qualified','verified@example.com','https://example.com/about');

insert into public.velora_action_requests(
 id,organization_id,created_by,action_type,title,payload,status,risk_level,requires_human_approval
) values (
 '44444444-4444-4444-8444-444444444444','11111111-1111-4111-8111-111111111111',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','email','Fixture action','{}','send_uncertain','normal',true
);

-- Minimal production-shaped inbound event table for the durable processing migration.
create table public.velora_email_events (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id),
 action_request_id uuid not null references public.velora_action_requests(id),
 kind text not null,
 gmail_message_id text not null unique,
 thread_id text,
 from_address text,
 snippet text,
 detected_at timestamptz not null default now(),
 classification text,
 subject text,
 received_at timestamptz
);
create index velora_email_events_action_idx on public.velora_email_events(action_request_id,detected_at);
grant select,insert,update,delete on public.velora_email_events to service_role;

-- Apply migration after seeding legacy rows, mirroring an existing production database.
\i supabase/migrations/20261224235000_velora_email_suppressions.sql
\i supabase/migrations/20261226193000_durable_email_event_processing.sql

-- Member RLS is intentionally broad enough to reach the row; trigger must enforce owner-only protected edits.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);

do $$
declare n integer;
begin
  select count(*) into n from public.global_sales_prospects;
  if n <> 2 then raise exception 'FAIL: member SELECT policy did not expose both workspace fixtures (count=%)',n; end if;
  begin
    update public.global_sales_prospects set verification_status='verified'
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: non-owner verification unexpectedly succeeded';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm not like 'Only the workspace owner%' then raise; end if;
  end;
  begin
    update public.global_sales_prospects set email='attacker@example.net'
    where id='33333333-3333-4333-8333-333333333333';
    raise exception 'FAIL: non-owner verified-prospect email edit unexpectedly succeeded';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm not like 'Only the workspace owner%' then raise; end if;
  end;
  -- Non-contact metadata edits remain available to workspace members.
  update public.global_sales_prospects set notes='member metadata edit'
    where id='33333333-3333-4333-8333-333333333333';
  if not found then raise exception 'FAIL: member could not update unrelated prospect metadata'; end if;
  -- The trigger rejects client-side organization reassignment before RLS can permit a cross-workspace move.
  begin
    update public.global_sales_prospects set organization_id='99999999-9999-4999-8999-999999999999'
      where id='33333333-3333-4333-8333-333333333333';
    raise exception 'FAIL: member moved prospect across organizations';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm not like 'Prospect organization cannot be changed by a client%' then raise; end if;
  end;
end $$;
reset role;

-- Owner may verify and approve with evidence; owner can set DNC but DNC cannot be reversed.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
update public.global_sales_prospects set verification_status='verified'
where id='22222222-2222-4222-8222-222222222222';
update public.global_sales_prospects set lead_status='approved_to_contact'
where id='22222222-2222-4222-8222-222222222222';
update public.global_sales_prospects set lead_status='do_not_contact'
where id='22222222-2222-4222-8222-222222222222';
do $$
begin
  begin
    update public.global_sales_prospects set lead_status='approved_to_contact'
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: Do Not Contact reversal unexpectedly succeeded';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm not like 'Do Not Contact is locked%' then raise; end if;
  end;
end $$;
reset role;

-- Insert-time approval and invalid evidence must also be rejected for a non-owner.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $$
begin
  begin
    insert into public.global_sales_prospects(
      organization_id,created_by,prospect_type,source_type,contact_basis,
      verification_status,lead_status,email,source_url
    ) values (
      '11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'company','public_directory','public_business_contact','verified','approved_to_contact',
      'new@example.com','https://example.com'
    );
    raise exception 'FAIL: non-owner inserted an approved prospect';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm not like 'Only the workspace owner%' then raise; end if;
  end;
end $$;
reset role;

-- Database evidence URL validator regression matrix; keep this in sync with
-- isValidEvidenceUrl() in outbound-email-safety.ts. Explicit ports are excluded.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $url_matrix$
declare
  candidate text;
  invalid_urls text[] := array[
    'http://example.com',
    'https://-bad.example',
    'https://bad-.example',
    'https://bad..example',
    'https://bad host.example',
    'https://user:pass@example.com',
    'https://bad_.example',
    'https://example.com:8443/path',
    'https://example.com:443/path',
    ' https://example.com',
    'https://example.com '
  ];
begin
  foreach candidate in array invalid_urls loop
    begin
      update public.global_sales_prospects
      set lead_status='approved_to_contact', source_url=candidate
      where id='33333333-3333-4333-8333-333333333333';
      raise exception 'FAIL: invalid evidence URL unexpectedly accepted: %',candidate;
    exception when others then
      if sqlerrm like 'FAIL:%' then raise; end if;
      if sqlerrm not like 'Contact approval requires%' then raise; end if;
    end;
  end loop;

  update public.global_sales_prospects
  set lead_status='approved_to_contact', source_url='HTTPS://sub.example.com/path?source=directory#contact'
  where id='33333333-3333-4333-8333-333333333333';
  if not found then raise exception 'FAIL: valid HTTPS evidence URL was not accepted'; end if;
end $url_matrix$;
reset role;

-- Atomic inbound-event claim/recovery regression: repeated claims cannot
-- process the same event twice; a post-insert failure remains recoverable.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $event_claim_tests$
declare
  claimed_count integer;
  event_id uuid := '55555555-5555-4555-8555-555555555555';
begin
  insert into public.velora_email_events(
    id,organization_id,action_request_id,kind,gmail_message_id,thread_id,
    classification,subject,snippet,processing_status
  ) values (
    event_id,'11111111-1111-4111-8111-111111111111',
    '44444444-4444-4444-8444-444444444444','reply','gmail-fixture-1','thread-fixture',
    'interested','Fixture reply','Please send details','pending'
  );

  select count(*) into claimed_count
  from public.velora_claim_email_events('44444444-4444-4444-8444-444444444444',50);
  if claimed_count <> 1 then raise exception 'FAIL: first worker did not claim pending event'; end if;

  -- A second overlapping worker sees no claimable row while the first lease is active.
  select count(*) into claimed_count
  from public.velora_claim_email_events('44444444-4444-4444-8444-444444444444',50);
  if claimed_count <> 0 then raise exception 'FAIL: duplicate worker claimed an in-flight event'; end if;

  -- Simulate failure after durable insertion and after the worker has claimed it.
  if not public.velora_finish_email_event(event_id,'review_required','simulated prospect RPC failure') then
    raise exception 'FAIL: failed event was not durably marked for review';
  end if;
  select count(*) into claimed_count
  from public.velora_claim_email_events('44444444-4444-4444-8444-444444444444',50);
  if claimed_count <> 0 then raise exception 'FAIL: review-required event was automatically replayed'; end if;

  -- Explicit recovery after an operator has inspected the partial side effect.
  update public.velora_email_events
  set processing_status='pending',processing_error=null,processing_lease_until=null
  where id=event_id and processing_status='review_required';
  select count(*) into claimed_count
  from public.velora_claim_email_events('44444444-4444-4444-8444-444444444444',50);
  if claimed_count <> 1 then raise exception 'FAIL: reviewed event could not be recovered'; end if;
  if not public.velora_finish_email_event(event_id,'completed',null) then
    raise exception 'FAIL: recovered event could not be completed';
  end if;
end
$event_claim_tests$;
reset role;

-- Effective privileges: verify both ACL grants and inherited PUBLIC access.
do $$
declare
  table_name text;
  privilege_name text;
  owner_name text;
begin
  foreach table_name in array array[
    'public.velora_email_suppressions',
    'public.velora_email_delivery_review',
    'public.velora_email_delivery_scan_state'
  ] loop
    select pg_get_userbyid(c.relowner) into owner_name
    from pg_class c where c.oid=table_name::regclass;
    if owner_name in ('anon','authenticated','service_role') then
      raise exception 'FAIL: unexpected client/service table owner % for %',owner_name,table_name;
    end if;

    foreach privilege_name in array array['SELECT','INSERT','UPDATE','DELETE'] loop
      if has_table_privilege('anon',table_name,privilege_name) then
        raise exception 'FAIL: anon has % on %',privilege_name,table_name;
      end if;
      if has_table_privilege('authenticated',table_name,privilege_name) then
        raise exception 'FAIL: authenticated has % on %',privilege_name,table_name;
      end if;
      if not has_table_privilege('service_role',table_name,privilege_name) then
        raise exception 'FAIL: service_role lacks % on %',privilege_name,table_name;
      end if;
    end loop;

    if exists (
      select 1
      from pg_class c
      cross join lateral aclexplode(coalesce(c.relacl,acldefault('r',c.relowner))) a
      where c.oid=table_name::regclass
        and a.grantee=0
        and a.privilege_type in ('SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER')
    ) then
      raise exception 'FAIL: PUBLIC has an effective table privilege on %',table_name;
    end if;
  end loop;

  if not has_function_privilege('service_role',
    'public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)','execute') then
    raise exception 'FAIL: service_role cannot execute suppression RPC';
  end if;
  if has_function_privilege('anon',
    'public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)','execute') then
    raise exception 'FAIL: anon can execute suppression RPC';
  end if;
  if has_function_privilege('authenticated',
    'public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)','execute') then
    raise exception 'FAIL: authenticated can execute suppression RPC';
  end if;
  if exists (
    select 1
    from pg_proc p
    cross join lateral aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
    where p.oid='public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)'::regprocedure
      and a.grantee=0 and a.privilege_type='EXECUTE'
  ) then
    raise exception 'FAIL: PUBLIC can execute suppression RPC';
  end if;
end $$;

-- Real client-role attempts must fail, not merely report RLS enabled.
set role anon;
select set_config('request.jwt.claim.role','anon',false);
do $$
begin
  begin
    perform count(*) from public.velora_email_suppressions;
    raise exception 'FAIL: anon SELECT on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from public.velora_email_delivery_review;
    raise exception 'FAIL: anon SELECT on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.velora_email_suppressions(organization_id,email_normalized,reason)
    values ('11111111-1111-4111-8111-111111111111','anon@example.com','hard_bounce');
    raise exception 'FAIL: anon INSERT into suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.velora_email_delivery_review set review_status='dismissed';
    raise exception 'FAIL: anon UPDATE on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.velora_email_delivery_review(
      organization_id,mailbox_email,gmail_message_id,notification_kind
    ) values (
      '11111111-1111-4111-8111-111111111111','anon@example.com','anon-message','hard_bounce_candidate'
    );
    raise exception 'FAIL: anon INSERT into delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.velora_email_suppressions set status='cleared';
    raise exception 'FAIL: anon UPDATE on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.velora_email_delivery_review;
    raise exception 'FAIL: anon DELETE on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.velora_record_email_suppression(
      '11111111-1111-4111-8111-111111111111','anon@example.com','hard_bounce'
    );
    raise exception 'FAIL: anon suppression RPC call unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.velora_email_suppressions;
    raise exception 'FAIL: anon DELETE on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
do $$
begin
  begin
    perform count(*) from public.velora_email_suppressions;
    raise exception 'FAIL: authenticated SELECT on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from public.velora_email_delivery_review;
    raise exception 'FAIL: authenticated SELECT on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.velora_email_suppressions(organization_id,email_normalized,reason)
    values ('11111111-1111-4111-8111-111111111111','blocked@example.com','hard_bounce');
    raise exception 'FAIL: authenticated INSERT into suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.velora_email_delivery_review(
      organization_id,mailbox_email,gmail_message_id,notification_kind
    ) values (
      '11111111-1111-4111-8111-111111111111','mailbox@example.com','message-client','hard_bounce_candidate'
    );
    raise exception 'FAIL: authenticated INSERT into delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.velora_email_delivery_review set review_status='dismissed';
    raise exception 'FAIL: authenticated UPDATE on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.velora_email_suppressions set status='cleared';
    raise exception 'FAIL: authenticated UPDATE on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.velora_email_delivery_review;
    raise exception 'FAIL: authenticated DELETE on delivery review unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.velora_email_suppressions;
    raise exception 'FAIL: authenticated DELETE on suppression register unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.velora_record_email_suppression(
      '11111111-1111-4111-8111-111111111111','blocked@example.com','hard_bounce'
    );
    raise exception 'FAIL: authenticated suppression RPC call unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
select public.velora_record_email_suppression(
 '11111111-1111-4111-8111-111111111111','Person@Example.com','hard_bounce',
 'test_harness','message-1','thread-1','{"test":true}'::jsonb
);
select public.velora_record_email_suppression(
 '11111111-1111-4111-8111-111111111111','person@example.com','hard_bounce',
 'test_harness','message-1','thread-1','{"repeat":true}'::jsonb
);
do $$
begin
  begin
    perform public.velora_record_email_suppression(
      '11111111-1111-4111-8111-111111111111','temporary@example.com','temporary_deferral'
    );
    raise exception 'FAIL: temporary deferral was accepted as an active suppression';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    if sqlerrm <> 'Invalid suppression reason' then raise; end if;
  end;
end $$;
reset role;

-- Temporary delivery deferrals are review-only and cannot enter the suppression register.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $$
begin
  begin
    insert into public.velora_email_suppressions(
      organization_id,email_normalized,reason,hold_until
    ) values (
      '11111111-1111-4111-8111-111111111111','temporary@example.com',
      'temporary_deferral',now()+interval '1 hour'
    );
    raise exception 'FAIL: temporary deferral was inserted into suppression register';
  exception when check_violation then null;
  end;
end $$;
reset role;

do $$
declare n integer;
begin
  select count(*) into n from public.velora_email_suppressions
  where organization_id='11111111-1111-4111-8111-111111111111'
    and email_normalized='person@example.com' and reason='hard_bounce' and status='active';
  if n <> 1 then raise exception 'FAIL: suppression RPC was not idempotent (count=%)',n; end if;
  if not (select relrowsecurity from pg_class where oid='public.velora_email_suppressions'::regclass) then
    raise exception 'FAIL: suppression RLS is not enabled';
  end if;
  if not (select relrowsecurity from pg_class where oid='public.velora_email_delivery_review'::regclass) then
    raise exception 'FAIL: delivery review RLS is not enabled';
  end if;
end $$;

select 'PASS: production-shaped schema/RLS, owner trigger, member metadata update, DNC lock, private suppression grants, and idempotent RPC' as result;
