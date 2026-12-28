\set ON_ERROR_STOP on
create schema if not exists auth;
create schema if not exists private;
create or replace function auth.role() returns text
language sql stable as $fn$
  select current_setting('request.jwt.claim.role', true)
$fn$;
create or replace function auth.uid() returns uuid
language sql stable as $fn$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$fn$;
create or replace function private.is_org_member(p_org uuid, p_roles text[] default null)
returns boolean language sql stable as $fn$
  select coalesce(current_setting('test.is_owner_or_admin', true), 'false') = 'true'
$fn$;

create table public.store_orders (id uuid primary key, user_id uuid, paystack_reference text, status text, currency_code text, amount_kobo bigint);

create table public.global_revenue_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  created_by uuid,
  deal_id uuid,
  prospect_id uuid,
  parent_entry_id uuid,
  entry_type text not null,
  title text not null,
  amount numeric not null,
  currency_code text not null,
  counterparty_name text,
  commission_rate numeric,
  status text not null,
  due_date date,
  event_date date,
  invoice_reference text,
  payment_reference text,
  evidence_url text,
  evidence_notes text,
  notes text,
  client_id uuid,
  created_at timestamptz default now(),
  store_order_id uuid,
  verified_at timestamptz,
  verified_by uuid,
  updated_at timestamptz
);
create unique index global_revenue_ledger_org_store_order_uidx
  on public.global_revenue_ledger(organization_id,store_order_id);
\ir ../migrations/20261227235900_require_independent_receipt_verification.sql
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

-- An owner cannot insert a self-verified receipt.
select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', false);
select set_config('test.is_owner_or_admin', 'true', false);
do $test$
begin
  begin
    insert into public.global_revenue_ledger(
      organization_id, created_by, entry_type, title, amount, currency_code, status,
      payment_reference, evidence_notes
    ) values (
      '11111111-1111-4111-8111-111111111111',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'receipt', 'Self-verified receipt', 100, 'USD', 'verified',
      'REF-FAKE', '{"provider":"Other","verification":"user_supplied"}'
    );
    raise exception 'FAIL: owner inserted a self-verified receipt';
  exception when others then
    if sqlerrm not like '%provider-confirmed settlement is required%' then raise; end if;
  end;
end
$test$;

insert into public.global_revenue_ledger(
  organization_id, created_by, entry_type, title, amount, currency_code, status,
  payment_reference, evidence_notes
) values (
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'receipt', 'Reported referral receipt', 100, 'USD', 'reported',
  'REF-REPORTED', 'User supplied evidence; pending review'
);
do $test$
begin
  if exists(select 1 from public.global_revenue_ledger where title='Reported referral receipt' and (verified_at is not null or verified_by is not null)) then
    raise exception 'FAIL: reported receipt received verification attribution';
  end if;
  begin
    update public.global_revenue_ledger set status='verified'
    where title='Reported referral receipt';
    raise exception 'FAIL: creator verified their own receipt';
  exception when others then
    if sqlerrm not like '%provider-confirmed settlement is required%' then raise; end if;
  end;
end
$test$;

-- A different workspace owner/admin also cannot convert user-submitted
-- evidence into collected revenue; only provider-confirmed settlement qualifies.
select set_config('request.jwt.claim.sub', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', false);
do $test$
begin
  begin
    update public.global_revenue_ledger set status='verified'
    where title='Reported referral receipt';
    raise exception 'FAIL: workspace reviewer self-certified reported payment evidence';
  exception when others then
    if sqlerrm not like '%provider-confirmed settlement is required%' then raise; end if;
  end;
  if not exists(select 1 from public.global_revenue_ledger where title='Reported referral receipt' and status='reported' and verified_by is null and verified_at is null) then
    raise exception 'FAIL: reported receipt was changed by a reviewer';
  end if;
end
$test$;

-- A verified non-receipt entry cannot be converted into a receipt or downgraded.
insert into public.global_revenue_ledger(
  organization_id, created_by, entry_type, title, amount, currency_code, status
) values (
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'invoice', 'Verified invoice', 100, 'USD', 'verified'
);
do $test$
begin
  begin
    update public.global_revenue_ledger set entry_type='receipt' where title='Verified invoice';
    raise exception 'FAIL: verified invoice was converted to receipt';
  exception when others then
    if sqlerrm not like '%entry type cannot be changed%' then raise; end if;
  end;
  begin
    update public.global_revenue_ledger set status='reported' where title='Verified invoice';
    raise exception 'FAIL: verified invoice was downgraded';
  exception when others then
    if sqlerrm not like '%cannot be downgraded%' then raise; end if;
  end;
end
$test$;

-- The trusted Paystack service role may insert a receipt only with a live,
-- server-verified transaction bound to an exactly matching paid order.
insert into public.store_orders(id,user_id,paystack_reference,status,currency_code,amount_kobo)
values ('22222222-2222-4222-8222-222222222222','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','VELORA-0123456789ABCDEF0123456789ABCDEF','paid','USD',10000);
select set_config('request.jwt.claim.role', 'service_role', false);
select set_config('request.jwt.claim.sub', '', false);
-- A previously reported row for this exact paid order can be promoted by
-- the trusted server-side provider path after it supplies matching live evidence.
insert into public.global_revenue_ledger(
  organization_id, created_by, entry_type, title, amount, currency_code, status,
  payment_reference, evidence_notes, store_order_id
) values (
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'receipt', 'Reported Paystack order receipt', 100, 'USD', 'reported',
  'VELORA-0123456789ABCDEF0123456789ABCDEF',
  'User supplied receipt; pending independent settlement verification',
  '22222222-2222-4222-8222-222222222222'
);

update public.global_revenue_ledger
set title='Paystack live receipt',
    status='verified',
    evidence_notes='{"provider":"Paystack","verification":"server_to_server_success","paystack_domain":"live","transaction_id":12345,"amount_minor":10000,"amount_major":100,"currency":"USD"}',
    verified_at=now(),
    verified_by=null
where title='Reported Paystack order receipt'
  and status='reported'
  and created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  and payment_reference='VELORA-0123456789ABCDEF0123456789ABCDEF'
  and amount=100
  and currency_code='USD';
-- A duplicate provider event must not replace an already-verified receipt.
insert into public.global_revenue_ledger(
  organization_id, created_by, entry_type, title, amount, currency_code, status,
  payment_reference, evidence_notes, store_order_id
) values (
  '11111111-1111-4111-8111-111111111111',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'receipt', 'Duplicate Paystack event', 999, 'USD', 'verified',
  'VELORA-0123456789ABCDEF0123456789ABCDEF',
  '{"provider":"Paystack","verification":"server_to_server_success","paystack_domain":"live","transaction_id":12345,"amount_minor":10000,"amount_major":100,"currency":"USD"}',
  '22222222-2222-4222-8222-222222222222'
) on conflict (organization_id,store_order_id) do nothing;

do $test$
begin
  if not exists(select 1 from public.global_revenue_ledger where title='Paystack live receipt' and verified_by is null and verified_at is not null) then
    raise exception 'FAIL: valid Paystack receipt was not accepted';
  end if;
  if exists(select 1 from public.global_revenue_ledger where store_order_id='22222222-2222-4222-8222-222222222222' and (title <> 'Paystack live receipt' or amount <> 100)) then
    raise exception 'FAIL: duplicate provider event changed verified receipt';
  end if;
  begin
    update public.global_revenue_ledger set amount=101 where title='Paystack live receipt';
    raise exception 'FAIL: verified receipt amount was mutable';
  exception when others then
    if sqlerrm not like '%financial evidence is immutable%' then raise; end if;
  end;
  begin
    update public.global_revenue_ledger set evidence_url='https://example.invalid/forged' where title='Paystack live receipt';
    raise exception 'FAIL: verified receipt evidence URL was mutable';
  exception when others then
    if sqlerrm not like '%financial evidence is immutable%' then raise; end if;
  end;
  begin
    update public.global_revenue_ledger set id='33333333-3333-4333-8333-333333333333' where title='Paystack live receipt';
    raise exception 'FAIL: verified receipt identity was mutable';
  exception when others then
    if sqlerrm not like '%financial evidence is immutable%' then raise; end if;
  end;
  begin
    update public.global_revenue_ledger set status='reported' where title='Paystack live receipt';
    raise exception 'FAIL: verified receipt status was downgraded';
  exception when others then
    if sqlerrm not like '%cannot be downgraded%' then raise; end if;
  end;
  begin
    insert into public.global_revenue_ledger(
      organization_id, created_by, entry_type, title, amount, currency_code, status,
      payment_reference, evidence_notes, store_order_id
    ) values (
      '11111111-1111-4111-8111-111111111111',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'receipt', 'Forged service receipt', 100, 'USD', 'verified',
      'FAKE', '{"provider":"Paystack","verification":"server_to_server_success","paystack_domain":"live","transaction_id":12345,"amount_minor":10000,"amount_major":100,"currency":"USD"}',
      '22222222-2222-4222-8222-222222222222'
    );
    raise exception 'FAIL: mismatched service-role receipt was accepted';
  exception when others then
    if sqlerrm not like '%does not match a paid store order%' then raise; end if;
  end;
  begin
    insert into public.global_revenue_ledger(
      organization_id, created_by, entry_type, title, amount, currency_code, status,
      payment_reference, evidence_notes, store_order_id
    ) values (
      '11111111-1111-4111-8111-111111111111',
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'receipt', 'Wrong user service receipt', 100, 'USD', 'verified',
      'VELORA-0123456789ABCDEF0123456789ABCDEF',
      '{"provider":"Paystack","verification":"server_to_server_success","paystack_domain":"live","transaction_id":12345,"amount_minor":10000,"amount_major":100,"currency":"USD"}',
      '22222222-2222-4222-8222-222222222222'
    );
    raise exception 'FAIL: receipt for a different user was accepted';
  exception when others then
    if sqlerrm not like '%does not match a paid store order%' then raise; end if;
  end;
end
$test$;

select 'independent receipt verification regression tests passed' as result;
