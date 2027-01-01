\set ON_ERROR_STOP on
-- Disposable PostgreSQL 17 regression test. Never run against production.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;

create schema auth;
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '')
$$;

create table public.organizations (
  id uuid primary key,
  owner_id uuid not null,
  created_at timestamptz not null default now()
);
create table public.organization_members (
  organization_id uuid not null references public.organizations(id),
  user_id uuid not null,
  primary key (organization_id,user_id)
);
create table public.velora_communication_policies (
  organization_id uuid primary key references public.organizations(id),
  email_enabled boolean not null default false,
  auto_send_enabled boolean not null default false,
  auto_negotiate_enabled boolean not null default false,
  approval_required_for_external_messages boolean not null default true,
  approval_required_for_price_or_terms boolean not null default true,
  approval_required_for_contracts boolean not null default true,
  max_auto_emails_per_day integer not null default 0,
  max_negotiation_value numeric not null default 0
);

-- Trusted business-outreach enqueue fixture tables. The function must validate
-- the real prospect and suppression rows rather than trusting caller flags.
create table public.global_sales_prospects (
  id uuid primary key,
  organization_id uuid not null references public.organizations(id),
  company_name text,
  email text,
  contact_basis text not null,
  verification_status text not null,
  lead_status text not null,
  source_url text
);
create table public.velora_action_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  created_by uuid not null,
  application_id uuid,
  action_type text not null,
  status text not null default 'pending_approval'
    constraint velora_action_requests_status_check
    check (status = any (array[
      'draft','pending_approval','approved','rejected','executing','completed',
      'failed','cancelled','queued','sending','executed','send_uncertain'
    ]::text[])),
  title text not null,
  recipient text,
  subject text,
  message_body text,
  target_url text,
  payload jsonb not null default '{}'::jsonb,
  risk_level text not null default 'normal',
  requires_human_approval boolean not null default true,
  approved_by uuid,
  approved_at timestamptz,
  executed_at timestamptz,
  result jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.velora_action_audit (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id),
  action_request_id uuid references public.velora_action_requests(id),
  actor_id uuid not null,
  event_type text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.velora_action_requests enable row level security;
alter table public.velora_action_audit enable row level security;

create policy org_select_owner on public.organizations for select to authenticated
  using (owner_id = (select auth.uid()));
create policy org_member_select on public.organization_members for select to authenticated
  using (user_id = (select auth.uid()));
create policy action_member_select on public.velora_action_requests for select to authenticated
  using (exists (select 1 from public.organization_members m where m.organization_id=velora_action_requests.organization_id and m.user_id=(select auth.uid())));
create policy action_member_insert on public.velora_action_requests for insert to authenticated
  with check (created_by=(select auth.uid()) and exists (select 1 from public.organization_members m where m.organization_id=velora_action_requests.organization_id and m.user_id=(select auth.uid())));
create policy action_owner_update on public.velora_action_requests for update to authenticated
  using (exists (select 1 from public.organizations o where o.id=velora_action_requests.organization_id and o.owner_id=(select auth.uid())))
  with check (exists (select 1 from public.organizations o where o.id=velora_action_requests.organization_id and o.owner_id=(select auth.uid())));
create policy audit_member_select on public.velora_action_audit for select to authenticated
  using (exists (select 1 from public.organization_members m where m.organization_id=velora_action_audit.organization_id and m.user_id=(select auth.uid())));
create policy "members create action audit" on public.velora_action_audit for insert to authenticated
  with check (actor_id=(select auth.uid()));

grant usage on schema auth to authenticated;
grant execute on function auth.uid(), auth.role() to authenticated;
grant select on public.organizations, public.organization_members to authenticated;
grant select,insert,update on public.velora_action_requests to authenticated;
grant select,insert,update on public.global_sales_prospects to authenticated;
grant select,insert,update,delete,truncate,references,trigger on public.velora_action_audit to authenticated;
grant select,insert,update,delete,truncate,references,trigger on public.velora_action_requests to anon;
grant select,insert,update,delete,truncate,references,trigger on public.velora_action_audit to anon;
grant all on public.velora_action_requests, public.velora_action_audit to service_role;

insert into public.organizations(id,owner_id)
values ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
insert into public.velora_communication_policies(organization_id)
values ('11111111-1111-4111-8111-111111111111');
insert into public.organization_members(organization_id,user_id) values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');

-- Reproduce a fresh production migration chain where the earlier suppression migration is still pending.
\ir ../migrations/20261224235000_velora_email_suppressions.sql
\ir ../migrations/20261226180000_harden_action_approval_and_audit.sql
\ir ../migrations/20261226190000_trusted_business_outreach_enqueue.sql
-- Match the live production status constraint and prove the migration adds the
-- sender's held state before any recipient-safety block can write it.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,status,title
) values (
  '10101010-1010-4010-8010-101010101010',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'email','held','Held-state compatibility regression'
);
reset role;
do $held_status_compatibility$
begin
  if not exists (
    select 1 from public.velora_action_requests
    where id='10101010-1010-4010-8010-101010101010' and status='held'
  ) then
    raise exception 'FAIL: production status constraint rejects sender held state';
  end if;
end
$held_status_compatibility$;
delete from public.velora_action_requests where id='10101010-1010-4010-8010-101010101010';


-- Only the workspace owner may verify and approve prospect contact fields.
insert into public.global_sales_prospects(
  id,organization_id,company_name,email,contact_basis,verification_status,lead_status,source_url
) values (
  '88888888-8888-4888-8888-888888888888',
  '11111111-1111-4111-8111-111111111111',
  'Batch Example Ltd','batch-contact@example.org','not_recorded','unverified','new',null
);
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $prospect_non_owner_guard$
begin
  begin
    update public.global_sales_prospects set verification_status='verified'
    where id='88888888-8888-4888-8888-888888888888';
    raise exception 'FAIL: non-owner verified a prospect';
  exception when insufficient_privilege then null;
  end;
end
$prospect_non_owner_guard$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
update public.global_sales_prospects
set verification_status='verified',contact_basis='public_business_contact',
    source_url='https://example.org/contact'
where id='88888888-8888-4888-8888-888888888888';
update public.global_sales_prospects
set lead_status='approved_to_contact'
where id='88888888-8888-4888-8888-888888888888';
reset role;

-- A member's forged approval/execution values are neutralized on INSERT.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,title,status,requires_human_approval,
  approved_by,approved_at,executed_at,result
) values (
  '22222222-2222-4222-8222-222222222222',
  '11111111-1111-4111-8111-111111111111',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'email','Forged request','approved',false,
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',now(),now(),'{"sent":true}'::jsonb
);

do $regression_block_1$
begin
  if not exists (
    select 1 from public.velora_action_requests
    where id='22222222-2222-4222-8222-222222222222'
      and status='pending_approval'
      and requires_human_approval is true
      and approved_by is null and approved_at is null
      and executed_at is null and result is null
  ) then raise exception 'FAIL: client-supplied approval metadata was not neutralized'; end if;

  if has_table_privilege('authenticated','public.velora_action_requests','TRUNCATE')
     or has_table_privilege('authenticated','public.velora_action_audit','TRUNCATE')
     or has_table_privilege('anon','public.velora_action_requests','TRUNCATE')
     or has_table_privilege('anon','public.velora_action_audit','TRUNCATE') then
    raise exception 'FAIL: anon/authenticated retain TRUNCATE';
  end if;

  begin
    insert into public.velora_action_audit(organization_id,action_request_id,actor_id,event_type,details)
    values ('11111111-1111-4111-8111-111111111111',
      '22222222-2222-4222-8222-222222222222',
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','human_approved','{"forged":true}');
    raise exception 'FAIL: member inserted protected audit event';
  exception when insufficient_privilege then null;
  end;
end $regression_block_1$;
reset role;

-- The trigger records request creation even though the client cannot write audit rows.
do $regression_block_2$
begin
  if not exists (
    select 1 from public.velora_action_audit
    where action_request_id='22222222-2222-4222-8222-222222222222'
      and event_type='action_requested'
      and actor_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
  ) then raise exception 'FAIL: request creation audit event missing'; end if;
end $regression_block_2$;

-- Pending-action edits are audited by field name without copying private content.
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
update public.velora_action_requests
set title='Reviewed request title', message_body='private message body must not enter audit'
where id='22222222-2222-4222-8222-222222222222';

do $regression_block_3$
declare
  v_details jsonb;
begin
  select details into v_details from public.velora_action_audit
  where action_request_id='22222222-2222-4222-8222-222222222222'
    and event_type='action_content_updated'
  order by created_at desc limit 1;
  if v_details is null
     or not (v_details->'changed_fields' ? 'title')
     or not (v_details->'changed_fields' ? 'message_body')
     or v_details::text like '%private message body must not enter audit%' then
    raise exception 'FAIL: pending content edit audit is missing, incomplete, or contains private content';
  end if;

  begin
    update public.velora_action_requests
    set result='{"forged":"client result"}'::jsonb
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: authenticated owner changed trusted action result';
  exception when insufficient_privilege then null;
  end;
end $regression_block_3$;

-- Only the owner can approve; the transition automatically creates the audit event.
update public.velora_action_requests
set status='approved', approved_by=auth.uid(), approved_at=now()
where id='22222222-2222-4222-8222-222222222222';
do $regression_block_4$
begin
  if not exists (
    select 1 from public.velora_action_audit
    where action_request_id='22222222-2222-4222-8222-222222222222'
      and event_type='human_approved'
      and actor_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and details->>'approval_digest' = (
        select approval_digest from public.velora_action_requests
        where id='22222222-2222-4222-8222-222222222222'
      )
  ) then raise exception 'FAIL: owner approval audit event or digest missing'; end if;
  if (select approval_digest from public.velora_action_requests
      where id='22222222-2222-4222-8222-222222222222') is null then
    raise exception 'FAIL: owner approval digest was not stored';
  end if;

  begin
    update public.velora_action_requests set message_body='tampered after approval'
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: approved action content was mutable';
  exception when insufficient_privilege then null;
  end;
end $regression_block_4$;

-- Service-role workers cannot rewrite approved content or manufacture approval.
reset role;
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $service_role_content_guard$
begin
  begin
    update public.velora_action_requests
    set message_body='trusted worker tamper attempt'
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: service_role changed approved content';
  exception when insufficient_privilege then null;
  end;
end
$service_role_content_guard$;
reset role;
set role authenticated;
select set_config('request.jwt.claim.role','authenticated',false);
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);

-- Deliberately forge the browser payload. The RPC must record the persisted
-- policy values instead of caller-supplied claims.
select public.velora_record_policy_audit(
  '11111111-1111-4111-8111-111111111111',
  '{"email_enabled":true,"auto_send_enabled":true,"max_auto_emails_per_day":50,"max_negotiation_value":999999}'::jsonb
);
reset role;

do $regression_block_5$
begin
  if not exists (
    select 1 from public.velora_action_audit
    where event_type='communication_policy_updated'
      and organization_id='11111111-1111-4111-8111-111111111111'
      and actor_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and details->>'email_enabled' = 'false'
      and details->>'auto_send_enabled' = 'false'
      and details->>'max_auto_emails_per_day' = '0'
      and details->>'max_negotiation_value' = '0'
      and not (details ? 'forged_claim')
  ) then raise exception 'FAIL: policy audit did not snapshot persisted policy values'; end if;
end $regression_block_5$;


-- Client roles cannot invoke digest verification or provider-finalization RPCs.
do $regression_block_6$
begin
  if has_function_privilege('authenticated',
    'public.velora_verify_action_approval(uuid)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_verify_action_approval(uuid)','EXECUTE') then
    raise exception 'FAIL: client role can execute approval digest verification';
  end if;
  if has_function_privilege('authenticated',
    'public.velora_finalize_action_email_send(uuid,text,text,uuid)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_finalize_action_email_send(uuid,text,text,uuid)','EXECUTE') then
    raise exception 'FAIL: client role can execute trusted email finalizer';
  end if;
  if has_function_privilege('authenticated',
    'public.velora_claim_approved_email_action(uuid)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_claim_approved_email_action(uuid)','EXECUTE') then
    raise exception 'FAIL: client role can execute trusted approval claim';
  end if;
end $regression_block_6$;

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $regression_block_7$
begin
  if public.velora_verify_action_approval('22222222-2222-4222-8222-222222222222') is not true then
    raise exception 'FAIL: valid owner approval digest did not verify';
  end if;
end $regression_block_7$;
reset role;

-- Client roles cannot invoke the provider-finalization RPC.
do $regression_block_8$
begin
  if has_function_privilege('authenticated',
    'public.velora_finalize_action_email_send(uuid,text,text,uuid)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_finalize_action_email_send(uuid,text,text,uuid)','EXECUTE') then
    raise exception 'FAIL: client role can execute trusted email finalizer';
  end if;
end $regression_block_8$;

-- Force audit insertion to fail and prove the action status update rolls back atomically.
create function public.test_reject_email_sent_audit()
returns trigger language plpgsql as $$
begin
  if new.event_type in ('email_sent','email_auto_sent') then
    raise exception 'injected audit failure';
  end if;
  return new;
end;
$$;
create trigger test_reject_email_sent_audit
before insert on public.velora_action_audit
for each row execute function public.test_reject_email_sent_audit();

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $approved_atomic_claim$
begin
  if public.velora_claim_approved_email_action('22222222-2222-4222-8222-222222222222') is not true then
    raise exception 'FAIL: digest-bound approved action could not be atomically claimed';
  end if;
end
$approved_atomic_claim$;

do $regression_block_9$
begin
  begin
    perform public.velora_finalize_action_email_send(
      '22222222-2222-4222-8222-222222222222',
      'gmail-message-rollback-test',
      'gmail-thread-rollback-test',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    );
    raise exception 'FAIL: injected audit failure did not abort finalization';
  exception when others then
    if sqlerrm = 'FAIL: injected audit failure did not abort finalization' then raise; end if;
  end;
  if not exists (
    select 1 from public.velora_action_requests
    where id='22222222-2222-4222-8222-222222222222' and status='sending' and executed_at is null
  ) then
    raise exception 'FAIL: action update was not rolled back with audit failure';
  end if;
end $regression_block_9$;

-- Trigger DDL requires the database owner, not service_role.
reset role;
reset role;
drop trigger test_reject_email_sent_audit on public.velora_action_audit;
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
select public.velora_finalize_action_email_send(
  '22222222-2222-4222-8222-222222222222',
  'gmail-message-confirmed',
  'gmail-thread-confirmed',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
);
reset role;

do $regression_block_10$
begin
  if not exists (
    select 1 from public.velora_action_requests
    where id='22222222-2222-4222-8222-222222222222'
      and status='executed' and executed_at is not null
      and result->>'provider_message_id'='gmail-message-confirmed'
  ) then raise exception 'FAIL: trusted email finalizer did not mark action executed'; end if;
  if not exists (
    select 1 from public.velora_action_audit
    where action_request_id='22222222-2222-4222-8222-222222222222'
      and event_type='email_sent'
      and details->>'provider_message_id'='gmail-message-confirmed'
  ) then raise exception 'FAIL: trusted email finalizer did not write matching audit event'; end if;
end $regression_block_10$;

-- Privileged application workers can append/read audit events, but cannot mutate history.
do $audit_priv_check$
begin
  if has_table_privilege('service_role','public.velora_action_audit','UPDATE')
     or has_table_privilege('service_role','public.velora_action_audit','DELETE')
     or has_table_privilege('service_role','public.velora_action_audit','TRUNCATE') then
    raise exception 'FAIL: service_role retains audit mutation privileges';
  end if;
end
$audit_priv_check$;

-- Even an accidental future re-grant cannot bypass the append-only triggers.
grant update, delete, truncate on public.velora_action_audit to service_role;
set role service_role;
do $audit_mutation_check$
begin
  begin
    update public.velora_action_audit set details='{"tampered":true}'::jsonb
    where event_type='action_requested';
    raise exception 'FAIL: service_role updated an audit row';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.velora_action_audit where event_type='action_requested';
    raise exception 'FAIL: service_role deleted an audit row';
  exception when insufficient_privilege then null;
  end;
  begin
    execute 'truncate table public.velora_action_audit';
    raise exception 'FAIL: service_role truncated the audit table';
  exception when insufficient_privilege then null;
  end;
end
$audit_mutation_check$;
reset role;
revoke update, delete, truncate on public.velora_action_audit from service_role;

select 'PASS: action approval and audit integrity regression tests' as result;


-- Trusted automatic enqueue is separate from browser-created actions.
insert into public.velora_communication_policies(
  organization_id,email_enabled,auto_send_enabled,auto_negotiate_enabled,
  approval_required_for_external_messages,max_auto_emails_per_day
) values (
  '11111111-1111-4111-8111-111111111111',true,true,false,false,1
) on conflict (organization_id) do update set
  email_enabled=true,auto_send_enabled=true,auto_negotiate_enabled=false,
  approval_required_for_external_messages=false,max_auto_emails_per_day=1;
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,status,title,recipient,subject,message_body,
  payload,risk_level,requires_human_approval
) values (
  '33333333-3333-4333-8333-333333333333',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'email','queued','Trusted business outreach',
  'public-contact@example.org','Partnership enquiry','A factual introductory message.',
  '{"auto_send_category":"business_outreach","prospect_id":"44444444-4444-4444-8444-444444444444"}'::jsonb,
  'normal',false
);
select public.velora_authorize_auto_email_action('33333333-3333-4333-8333-333333333333');
do $auto_claim_test$
begin
  if public.velora_claim_auto_email_action('33333333-3333-4333-8333-333333333333') is not true then
    raise exception 'FAIL: valid server-authorized automatic action was not claimed';
  end if;
end $auto_claim_test$;

-- A second authorization can be created, but the atomic daily-cap claim must
-- refuse it after the first accepted provider message consumes the sole slot.
insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,status,title,recipient,subject,message_body,
  payload,risk_level,requires_human_approval
) values (
  '55555555-5555-4555-8555-555555555555',
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'email','queued','Second trusted business outreach',
  'another-public-contact@example.org','Another partnership enquiry','A second factual introductory message.',
  '{"auto_send_category":"business_outreach","prospect_id":"66666666-6666-4666-8666-666666666666"}'::jsonb,
  'normal',false
);
select public.velora_authorize_auto_email_action('55555555-5555-4555-8555-555555555555');
reset role;
create trigger test_reject_auto_email_sent_audit
before insert on public.velora_action_audit
for each row execute function public.test_reject_email_sent_audit();
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $regression_block_12$
begin
  if public.velora_claim_auto_email_action('55555555-5555-4555-8555-555555555555') is not false then
    raise exception 'FAIL: daily cap allowed a second concurrent/extra send';
  end if;
end $regression_block_12$;

-- Injected audit failure must roll back the automatic sender's action update.
do $regression_block_13$
begin
  begin
    perform public.velora_finalize_auto_email_send(
      '33333333-3333-4333-8333-333333333333',
      'gmail-auto-rollback-test','gmail-auto-thread-test',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
    );
    raise exception 'FAIL: automatic finalizer ignored injected audit failure';
  exception when others then
    if sqlerrm = 'FAIL: automatic finalizer ignored injected audit failure' then raise; end if;
  end;
  if not exists (
    select 1 from public.velora_action_requests
    where id='33333333-3333-4333-8333-333333333333'
      and status='sending' and executed_at is null
  ) then raise exception 'FAIL: automatic finalizer did not roll back action update'; end if;
end $regression_block_13$;
reset role;
drop trigger test_reject_auto_email_sent_audit on public.velora_action_audit;

set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
select public.velora_finalize_auto_email_send(
  '33333333-3333-4333-8333-333333333333',
  'gmail-auto-confirmed','gmail-auto-thread-confirmed',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
);
reset role;

do $regression_block_14$
begin
  if not exists (
    select 1 from public.velora_action_requests
    where id='33333333-3333-4333-8333-333333333333'
      and status='executed' and executed_at is not null
      and result->>'provider_message_id'='gmail-auto-confirmed'
  ) then raise exception 'FAIL: automatic finalizer did not mark action executed'; end if;
  if not exists (
    select 1 from public.velora_action_audit
    where action_request_id='33333333-3333-4333-8333-333333333333'
      and event_type='email_auto_sent'
      and details->>'provider_message_id'='gmail-auto-confirmed'
  ) then raise exception 'FAIL: automatic finalizer did not record daily-limit event'; end if;
  if has_table_privilege('service_role','public.velora_auto_email_authorizations','UPDATE')
     or has_table_privilege('authenticated','public.velora_auto_email_authorizations','INSERT') then
    raise exception 'FAIL: automatic authorization table is directly mutable by application roles';
  end if;
end $regression_block_14$;


-- Dedicated enqueue tests: only an independently verified, approved public
-- business contact may receive low-risk automated outreach.
insert into public.velora_communication_policies(
  organization_id,email_enabled,auto_send_enabled,auto_negotiate_enabled,
  approval_required_for_external_messages,max_auto_emails_per_day
) values (
  '11111111-1111-4111-8111-111111111111',true,true,false,false,2
) on conflict (organization_id) do update set
  email_enabled=true,auto_send_enabled=true,auto_negotiate_enabled=false,
  approval_required_for_external_messages=false,max_auto_emails_per_day=2;
insert into public.global_sales_prospects(
  id,organization_id,company_name,email,contact_basis,verification_status,lead_status,source_url
) values (
  '77777777-7777-4777-8777-777777777777',
  '11111111-1111-4111-8111-111111111111',
  'Verified Example Ltd','public-contact@example.org','public_business_contact',
  'verified','approved_to_contact','https://example.org/contact'
);
grant all on public.global_sales_prospects, public.velora_email_suppressions,
  public.velora_communication_policies to service_role;
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $trusted_enqueue_positive$
declare v_result jsonb; v_action uuid;
begin
  v_result := public.velora_enqueue_trusted_business_outreach(
    '11111111-1111-4111-8111-111111111111',
    '77777777-7777-4777-8777-777777777777',
    'Partnership introduction',
    'Hello, we would like to introduce our business and explore whether a public partnership conversation may be useful.',
    'test-enqueue-key-0001'
  );
  v_action := (v_result->>'action_id')::uuid;
  perform set_config('test.trusted_enqueue_action_id', coalesce(v_action::text,''), false);
  if v_result->>'queued' <> 'true' or v_result->>'already_exists' <> 'false'
     or v_action is null then
    raise exception 'FAIL: trusted business outreach was not safely queued';
  end if;
  v_result := public.velora_enqueue_trusted_business_outreach(
    '11111111-1111-4111-8111-111111111111',
    '77777777-7777-4777-8777-777777777777',
    'Partnership introduction',
    'Hello, we would like to introduce our business and explore whether a public partnership conversation may be useful.',
    'test-enqueue-key-0001'
  );
  if v_result->>'already_exists' <> 'true' or (v_result->>'action_id')::uuid <> v_action then
    raise exception 'FAIL: idempotent retry created a duplicate action';
  end if;
end
$trusted_enqueue_positive$;
reset role;

-- Inspect authorization rows as the test owner, not as the service-role caller.
do $trusted_enqueue_assert$
declare v_action_id uuid := nullif(current_setting('test.trusted_enqueue_action_id',true),'')::uuid;
begin
  if v_action_id is null then
    raise exception 'FAIL: trusted enqueue action id was not captured';
  end if;
  if not exists (
    select 1 from public.velora_action_requests a
    join public.velora_auto_email_authorizations z on z.action_request_id=a.id
    where a.id=v_action_id
      and a.organization_id='11111111-1111-4111-8111-111111111111'
      and a.action_type='email' and a.subject='Partnership introduction'
      and a.application_id is null and a.requires_human_approval=false
      and a.status='queued' and z.category='business_outreach'
      and a.payload->>'prospect_verified'='true'
      and a.payload->>'prospect_email'='public-contact@example.org'
  ) then
    raise exception 'FAIL: trusted authorization/payload missing for action %, action row %, authorization row %',
      v_action_id,
      (select to_jsonb(a) from public.velora_action_requests a where a.id=v_action_id),
      (select to_jsonb(z) from public.velora_auto_email_authorizations z where z.action_request_id=v_action_id);
  end if;
end
$trusted_enqueue_assert$;

-- Batch producer enqueues the second eligible prospect exactly once.
set role service_role;
select set_config('request.jwt.claim.role','service_role',false);
do $trusted_batch_test$
declare v_result jsonb;
begin
  v_result := public.velora_enqueue_trusted_business_outreach_batch(
    '11111111-1111-4111-8111-111111111111',5
  );
  if (v_result->>'queued')::integer <> 1 then
    raise exception 'FAIL: batch producer did not enqueue exactly one new prospect: %',v_result;
  end if;
end
$trusted_batch_test$;
reset role;

do $trusted_batch_assert$
begin
  if not exists (
    select 1 from public.velora_action_requests a
    join public.velora_auto_email_authorizations z on z.action_request_id=a.id
    join public.velora_auto_email_enqueue_keys k on k.action_request_id=a.id
    where k.prospect_id='88888888-8888-4888-8888-888888888888'
      and a.status='queued' and z.category='business_outreach'
  ) then raise exception 'FAIL: batch producer did not persist the queue authorization'; end if;
end
$trusted_batch_assert$;

set role service_role;
do $trusted_enqueue_negative$
declare v_count integer;
begin
  select count(*) into v_count from public.velora_action_requests
    where payload->>'auto_send_category'='business_outreach';
  begin
    perform public.velora_enqueue_trusted_business_outreach(
      '11111111-1111-4111-8111-111111111111',
      '77777777-7777-4777-8777-777777777777',
      'Pricing discussion','We can discuss pricing and contract terms after reviewing your requirements.',
      'test-enqueue-key-0002'
    );
    raise exception 'FAIL: pricing/contract content bypassed human review';
  exception when insufficient_privilege then null;
  end;
  update public.global_sales_prospects set lead_status='do_not_contact'
    where id='77777777-7777-4777-8777-777777777777';
  begin
    perform public.velora_enqueue_trusted_business_outreach(
      '11111111-1111-4111-8111-111111111111',
      '77777777-7777-4777-8777-777777777777',
      'Partnership introduction',
      'Hello, we would like to introduce our business and explore whether a public partnership conversation may be useful.',
      'test-enqueue-key-0003'
    );
    raise exception 'FAIL: do-not-contact prospect was enqueued';
  exception when insufficient_privilege then null; end;
  insert into public.global_sales_prospects(
    id,organization_id,company_name,email,contact_basis,verification_status,lead_status,source_url
  ) values (
    '99999999-9999-4999-8999-999999999999',
    '11111111-1111-4111-8111-111111111111',
    'Suppressed Example Ltd','suppressed-contact@example.org','public_business_contact',
    'verified','approved_to_contact','https://example.org/contact'
  );
  insert into public.velora_email_suppressions(organization_id,email_normalized,reason)
  values ('11111111-1111-4111-8111-111111111111','suppressed-contact@example.org','manual_do_not_contact');
  begin
    perform public.velora_enqueue_trusted_business_outreach(
      '11111111-1111-4111-8111-111111111111',
      '99999999-9999-4999-8999-999999999999',
      'Partnership introduction',
      'Hello, we would like to introduce our business and explore whether a public partnership conversation may be useful.',
      'test-enqueue-key-0004'
    );
    raise exception 'FAIL: suppressed recipient was enqueued';
  exception when insufficient_privilege then null; end;
  delete from public.velora_email_suppressions;
  update public.velora_communication_policies set approval_required_for_external_messages=true
    where organization_id='11111111-1111-4111-8111-111111111111';
  begin
    perform public.velora_enqueue_trusted_business_outreach(
      '11111111-1111-4111-8111-111111111111',
      '99999999-9999-4999-8999-999999999999',
      'Partnership introduction',
      'Hello, we would like to introduce our business and explore whether a public partnership conversation may be useful.',
      'test-enqueue-key-0005'
    );
    raise exception 'FAIL: workspace human-approval policy was bypassed';
  exception when insufficient_privilege then null; end;
  if (select count(*) from public.velora_action_requests
      where payload->>'auto_send_category'='business_outreach') <> v_count then
    raise exception 'FAIL: a rejected enqueue attempt created an action';
  end if;
end
$trusted_enqueue_negative$;
reset role;

do $trusted_enqueue_permissions$
begin
  if has_function_privilege('authenticated',
    'public.velora_enqueue_trusted_business_outreach(uuid,uuid,text,text,text)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_enqueue_trusted_business_outreach(uuid,uuid,text,text,text)','EXECUTE') then
    raise exception 'FAIL: client role can invoke trusted enqueue';
  end if;
  if has_function_privilege('authenticated',
    'public.velora_enqueue_trusted_business_outreach_batch(uuid,integer)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_enqueue_trusted_business_outreach_batch(uuid,integer)','EXECUTE') then
    raise exception 'FAIL: client role can invoke trusted batch enqueue';
  end if;
  if has_table_privilege('authenticated','public.velora_auto_email_enqueue_keys','SELECT')
     or has_table_privilege('service_role','public.velora_auto_email_enqueue_keys','INSERT') then
    raise exception 'FAIL: enqueue key table has direct role access';
  end if;
  if has_table_privilege('authenticated','public.velora_email_delivery_review','SELECT')
     or not has_table_privilege('service_role','public.velora_email_delivery_review','INSERT')
     or not has_table_privilege('service_role','public.velora_email_suppressions','SELECT') then
    raise exception 'FAIL: suppression/review tables do not have service-only access';
  end if;
  if has_function_privilege('authenticated',
    'public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)','EXECUTE')
     or has_function_privilege('anon',
    'public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb)','EXECUTE') then
    raise exception 'FAIL: client role can write trusted email suppressions';
  end if;
end
$trusted_enqueue_permissions$;

