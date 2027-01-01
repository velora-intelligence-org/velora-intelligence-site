\set ON_ERROR_STOP on

create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as
$$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;

do $$
begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $$;

create table public.organizations(id uuid primary key, owner_id uuid not null, name text not null);
create schema if not exists private;
create or replace function private.is_org_member(p_org_id uuid,p_roles text[])
returns boolean language sql stable security definer set search_path=''
as $$ SELECT EXISTS (SELECT 1 FROM public.organizations o WHERE o.id=p_org_id AND o.owner_id=auth.uid() AND 'owner'=ANY(p_roles)) $$;

create table public.store_orders(
  id uuid primary key,
  user_id uuid not null,
  status text not null,
  paystack_reference text not null,
  amount_kobo bigint not null,
  currency_code text not null,
  paid_at timestamptz
);
create table public.global_revenue_ledger(
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  created_by uuid not null,
  store_order_id uuid,
  entry_type text not null,
  title text not null,
  amount numeric not null,
  currency_code text not null,
  counterparty_name text,
  commission_rate numeric,
  status text not null,
  event_date date not null,
  due_date date,
  invoice_reference text,
  notes text,
  payment_reference text,
  evidence_url text,
  evidence_notes text,
  verified_at timestamptz,
  verified_by uuid,
  updated_at timestamptz,
  unique(organization_id,store_order_id)
);
revoke all on public.global_revenue_ledger from public,anon,authenticated,service_role;

insert into public.organizations(id,owner_id,name)
values('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','VELORA INTELLIGENCE');
insert into public.store_orders(id,user_id,status,paystack_reference,amount_kobo,currency_code,paid_at)
values(
 '22222222-2222-4222-8222-222222222222',
 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
 'paid','VELORA-'||repeat('A',32),25000,'NGN',timestamptz '2027-01-01 00:00:00+00'
);

\ir ../migrations/20261229210000_manual_revenue_owner_rpc.sql
\ir ../migrations/20270101023500_paystack_verified_receipt_writer.sql
\ir ../migrations/20270101023510_verified_paystack_receipt_read.sql

DO $$
BEGIN
  IF has_table_privilege('service_role','public.global_revenue_ledger','TRUNCATE')
     OR has_table_privilege('service_role','public.global_revenue_ledger','TRIGGER') THEN
    RAISE EXCEPTION 'FAIL: shared service_role retains TRUNCATE or TRIGGER on the revenue ledger';
  END IF;
  IF has_table_privilege('authenticated','public.global_revenue_ledger','TRUNCATE')
     OR has_table_privilege('authenticated','public.global_revenue_ledger','TRIGGER') THEN
    RAISE EXCEPTION 'FAIL: authenticated retains TRUNCATE or TRIGGER on the revenue ledger';
  END IF;
END $$;

do $$
declare v_result jsonb;
begin
  v_result := public.velora_record_verified_paystack_receipt(
    '22222222-2222-4222-8222-222222222222',
    'VELORA-'||repeat('A',32),
    900001,25000,'NGN',timestamptz '2027-01-01 00:00:00+00',
    'paystack_webhook_signature',
    'https://paystack.com/transactions/900001',
    repeat('a',64),
    timestamptz '2027-01-01 00:00:00+00'
  );
  if v_result->>'status' <> 'verified' then
    raise exception 'FAIL: signed Paystack receipt was not verified';
  end if;
  if not exists (
    select 1 from public.global_revenue_ledger
    where store_order_id='22222222-2222-4222-8222-222222222222'
      and organization_id='11111111-1111-4111-8111-111111111111'
      and created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
  ) then
    raise exception 'FAIL: receipt was not attributed to the Velora seller workspace owner';
  end if;
  v_result := public.velora_record_verified_paystack_receipt(
    '22222222-2222-4222-8222-222222222222',
    'VELORA-'||repeat('A',32),
    900001,25000,'NGN',timestamptz '2027-01-01 00:00:00+00',
    'paystack_webhook_signature',
    'https://paystack.com/transactions/900001',
    repeat('a',64),
    timestamptz '2027-01-01 00:00:00+00'
  );
  if v_result->>'status' <> 'verified' then
    raise exception 'FAIL: duplicate Paystack receipt was not idempotent';
  end if;

  insert into public.organizations(id,owner_id,name)
  values('33333333-3333-4333-8333-333333333333','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','VELORA INTELLIGENCE');
  begin
    perform public.velora_record_verified_paystack_receipt(
      '22222222-2222-4222-8222-222222222222',
      'VELORA-'||repeat('A',32),
      900001,25000,'NGN',timestamptz '2027-01-01 00:00:00+00',
      'paystack_webhook_signature',
      'https://paystack.com/transactions/900001',
      repeat('a',64),
      timestamptz '2027-01-01 00:00:00+00'
    );
    raise exception 'FAIL: ambiguous seller workspace was accepted';
  exception
    when sqlstate '22023' then
      if sqlerrm not like 'Paystack receipt seller workspace must resolve to exactly one VELORA INTELLIGENCE organization%' then raise; end if;
  end;

  begin
    perform public.velora_record_verified_paystack_receipt(
      '22222222-2222-4222-8222-222222222222',
      'VELORA-'||repeat('A',32),
      900001,25000,'NGN',timestamptz '2027-01-01 00:00:00+00',
      null,
      'https://paystack.com/transactions/900001',
      repeat('a',64),
      timestamptz '2027-01-01 00:00:00+00'
    );
    raise exception 'FAIL: null Paystack verification mode was accepted';
  exception
    when sqlstate '22023' then null;
  end;

  begin
    perform public.velora_record_verified_paystack_receipt(
      '22222222-2222-4222-8222-222222222222',
      'VELORA-'||repeat('B',32),
      900002,25000,'NGN',now(),
      'server_to_server_success',
      'https://example.test/forged',
      null,null
    );
    raise exception 'FAIL: mismatched reference or forged evidence was accepted';
  exception
    when others then
      if sqlerrm='mismatched reference or forged evidence was accepted' then raise; end if;
  end;

  set role service_role;
  begin
    insert into public.global_revenue_ledger(
      organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,event_date,payment_reference
    ) values(
      '11111111-1111-4111-8111-111111111111',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      '22222222-2222-4222-8222-222222222222',
      'receipt','Direct forged receipt',250,'NGN','verified',current_date,'VELORA-'||repeat('C',32)
    );
    raise exception 'FAIL: direct shared-role ledger insert was allowed';
  exception
    when insufficient_privilege then null;
  end;
  reset role;
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $$
begin
  begin
    perform public.velora_record_verified_paystack_receipt(
      '22222222-2222-4222-8222-222222222222',
      'VELORA-'||repeat('A',32),
      900001,25000,'NGN',timestamptz '2027-01-01 00:00:00+00',
      'server_to_server_success',
      'https://paystack.com/transactions/900001',
      null,null
    );
    raise exception 'FAIL: authenticated role invoked the Paystack writer';
  exception
    when insufficient_privilege then null;
  end;
end $$;
reset role;
