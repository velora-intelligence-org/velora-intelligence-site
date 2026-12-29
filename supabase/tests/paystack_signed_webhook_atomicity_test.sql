\set ON_ERROR_STOP on

create extension if not exists pgcrypto with schema extensions;
create schema if not exists auth;
create schema if not exists private;

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end
$roles$;

create or replace function auth.jwt()
returns jsonb
language sql
stable
as $function$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$function$;

create or replace function auth.uid()
returns uuid
language sql
stable
as $function$
  select nullif(auth.jwt() ->> 'sub', '')::uuid
$function$;

create or replace function private.is_org_member(p_org uuid, p_roles text[] default null)
returns boolean
language sql
stable
as $function$
  select coalesce(current_setting('test.is_owner_or_admin', true), 'false') = 'true'
$function$;

create table public.store_products (
  id uuid primary key,
  product_type text not null
);

create table public.store_orders (
  id uuid primary key,
  user_id uuid not null,
  product_id uuid not null,
  customer_email text not null,
  amount_kobo bigint not null check (amount_kobo > 0),
  currency_code text not null default 'NGN',
  paystack_reference text not null unique,
  status text not null default 'pending' check (status in ('pending','paid','failed','refunded')),
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.store_order_fulfilments (
  order_id uuid primary key,
  user_id uuid not null,
  fulfilment_type text not null,
  delivery_status text not null,
  delivery_summary text,
  updated_at timestamptz not null default now()
);

create table public.global_revenue_ledger (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  created_by uuid not null,
  deal_id uuid,
  prospect_id uuid,
  parent_entry_id uuid,
  entry_type text not null,
  title text not null,
  counterparty_name text,
  amount numeric not null check (amount > 0),
  currency_code text not null,
  commission_rate numeric,
  status text not null,
  due_date date,
  event_date date not null default current_date,
  invoice_reference text,
  payment_reference text,
  evidence_url text,
  evidence_notes text,
  notes text,
  verified_at timestamptz,
  verified_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  store_order_id uuid,
  client_id uuid
);
create unique index global_revenue_ledger_org_store_order_key
  on public.global_revenue_ledger(organization_id, store_order_id);

grant usage on schema public to anon, authenticated, service_role;
-- Deliberately seed the broadest API-role TRUNCATE grants in this disposable
-- fixture. The candidate migration must remove both PUBLIC inheritance and
-- explicit role grants from every payment/fulfilment evidence table.
grant select, insert, update, delete, truncate on public.store_orders to service_role;
grant select on public.store_products to service_role;
grant truncate on public.store_orders, public.global_revenue_ledger,
  public.store_order_fulfilments to public, anon, authenticated, service_role;
revoke all on table public.global_revenue_ledger from public, anon, service_role;
grant select, insert, update, delete on public.global_revenue_ledger to authenticated;

-- The test uses the exact candidate migration and the Vault isolation migration
-- already applied by the preceding step in this disposable Supabase Postgres job.
\ir ../migrations/20261229133000_paystack_signed_webhook_atomic_receipts.sql
\ir ../migrations/20261229140000_paystack_customer_status_and_legacy_guard.sql

do $privileges$
begin
  if has_schema_privilege('service_role','vault','USAGE')
     or has_table_privilege('service_role','vault.decrypted_secrets','SELECT')
     or has_function_privilege('service_role','vault.create_secret(text,text,text,uuid)','EXECUTE') then
    raise exception 'FAIL: shared service_role can access Vault directly';
  end if;
  if has_table_privilege('service_role','public.global_revenue_ledger','INSERT')
     or has_table_privilege('service_role','public.global_revenue_ledger','UPDATE') then
    raise exception 'FAIL: shared service_role has direct revenue ledger write access';
  end if;
  if exists (
    select 1
    from unnest(array['anon','authenticated','service_role']::text[]) as roles(role_name)
    cross join unnest(array[
      'public.store_orders',
      'public.global_revenue_ledger',
      'public.store_order_fulfilments'
    ]::text[]) as tables(table_name)
    where has_table_privilege(roles.role_name, tables.table_name, 'TRUNCATE')
  ) then
    raise exception 'FAIL: an API role can TRUNCATE payment orders, verified revenue evidence or fulfilment records';
  end if;
  if not has_function_privilege('service_role','public.velora_process_paystack_webhook(text,text)','EXECUTE')
     or has_function_privilege('authenticated','public.velora_process_paystack_webhook(text,text)','EXECUTE')
     or has_function_privilege('anon','public.velora_process_paystack_webhook(text,text)','EXECUTE') then
    raise exception 'FAIL: Paystack processing RPC grants are not restricted to service_role';
  end if;
  if not has_function_privilege('service_role','public.velora_get_store_order_trust_status(uuid)','EXECUTE')
     or has_function_privilege('authenticated','public.velora_get_store_order_trust_status(uuid)','EXECUTE')
     or has_function_privilege('anon','public.velora_get_store_order_trust_status(uuid)','EXECUTE') then
    raise exception 'FAIL: internal order trust status RPC grants are not restricted to service_role';
  end if;
  if not has_function_privilege('authenticated','public.velora_configure_paystack_webhook_secret(text,text,text,boolean)','EXECUTE')
     or has_function_privilege('service_role','public.velora_configure_paystack_webhook_secret(text,text,text,boolean)','EXECUTE')
     or has_function_privilege('anon','public.velora_configure_paystack_webhook_secret(text,text,text,boolean)','EXECUTE') then
    raise exception 'FAIL: signing secret configuration grants are not restricted to authenticated owners';
  end if;
  if to_regprocedure('public.velora_configure_paystack_webhook_secret(text,text,boolean)') is not null then
    raise exception 'FAIL: legacy unbound webhook secret configuration overload remains available';
  end if;
  if not has_function_privilege('authenticated','public.velora_get_customer_order_status(text)','EXECUTE')
     or has_function_privilege('service_role','public.velora_get_customer_order_status(text)','EXECUTE')
     or has_function_privilege('anon','public.velora_get_customer_order_status(text)','EXECUTE') then
    raise exception 'FAIL: customer order status RPC grants are not restricted to authenticated users';
  end if;
end
$privileges$;

-- Configure a fixture-only signing secret as an authenticated workspace owner.
select set_config('request.jwt.claims',
  '{"role":"authenticated","sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}', false);
select set_config('test.is_owner_or_admin', 'true', false);
set role authenticated;
select public.velora_configure_paystack_webhook_secret(
  'live-test',
  'whk_testkey123',
  ('whsec_' || 'test_secret_value_1234567890'),
  true
);
select public.velora_configure_paystack_webhook_secret(
  'live-rotation',
  'whk_testkey456',
  ('whsec_' || 'rotation_secret_value_9876543210'),
  true
);
reset role;

insert into public.store_products(id,product_type)
values ('11111111-1111-4111-8111-111111111111','digital');

insert into public.store_orders(
  id,user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status
) values (
  '22222222-2222-4222-8222-222222222222',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  '11111111-1111-4111-8111-111111111111',
  'buyer@example.test',
  12500,
  'NGN',
  'VELORA-0123456789ABCDEF0123456789ABCDEF',
  'pending'
);

-- Generate a provider-shaped signed event using a test-only Vault secret.
select jsonb_build_object(
  'event','charge.success',
  'data',jsonb_build_object(
    'id',987654321,
    'status','success',
    'domain','live',
    'reference','VELORA-0123456789ABCDEF0123456789ABCDEF',
    'amount',12500,
    'currency','NGN',
    'paid_at',to_char(clock_timestamp() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'channel','card'
  )
)::text as webhook_body \gset
select extract(epoch from clock_timestamp())::bigint::text as webhook_timestamp \gset
select encode(extensions.hmac(
  convert_to(:'webhook_timestamp' || '.' || :'webhook_body','UTF8'),
  convert_to(('whsec_' || 'test_secret_value_1234567890'),'UTF8'),
  'sha512'
),'hex') as webhook_sig \gset
select encode(extensions.hmac(
  convert_to(:'webhook_timestamp' || '.' || :'webhook_body','UTF8'),
  convert_to(('whsec_' || 'rotation_secret_value_9876543210'),'UTF8'),
  'sha512'
),'hex') as webhook_sig_rotated \gset
select 't=' || :'webhook_timestamp' || ',v1=whk_testkey123:' || :'webhook_sig' ||
       ',v1=whk_testkey456:' || :'webhook_sig_rotated' as webhook_header \gset

select set_config('request.jwt.claims','{"role":"service_role"}',false);
set role service_role;

-- A correctly signed test-mode event is acknowledged but never credits a live order.
select jsonb_set(
  :'webhook_body'::jsonb,
  '{data,domain}',
  '"test"'::jsonb
)::text as test_domain_body \gset
select encode(extensions.hmac(
  convert_to(:'webhook_timestamp' || '.' || :'test_domain_body','UTF8'),
  convert_to(('whsec_' || 'test_secret_value_1234567890'),'UTF8'),
  'sha512'
),'hex') as test_domain_sig \gset
select 't=' || :'webhook_timestamp' || ',v1=whk_testkey123:' || :'test_domain_sig' as test_domain_header \gset
select public.velora_process_paystack_webhook(:'test_domain_body', :'test_domain_header');
reset role;
do $test_domain$
begin
  if not exists(select 1 from public.store_orders where id='22222222-2222-4222-8222-222222222222' and status='pending')
     or exists(select 1 from public.global_revenue_ledger where store_order_id='22222222-2222-4222-8222-222222222222')
     or exists(select 1 from public.store_order_fulfilments where order_id='22222222-2222-4222-8222-222222222222') then
    raise exception 'FAIL: test-mode webhook changed live payment, revenue or fulfilment state';
  end if;
end
$test_domain$;

-- Invalid provider signatures are rejected by the only permitted RPC.
set role service_role;
select set_config('test.invalid_body', :'webhook_body', false);
select set_config(
  'test.invalid_header',
  't=' || :'webhook_timestamp' || ',v1=whk_testkey123:' || repeat('0',128),
  false
);
do $invalid_signature$
begin
  begin
    perform public.velora_process_paystack_webhook(
      current_setting('test.invalid_body', true),
      current_setting('test.invalid_header', true)
    );
    raise exception 'FAIL: invalid Paystack signature was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%Invalid or expired Paystack webhook signature%' then raise; end if;
  end;
end
$invalid_signature$;

-- A valid HMAC paired with a different provider key ID must be rejected.
select set_config('test.mismatch_body', :'webhook_body', false);
select set_config(
  'test.mismatch_header',
  't=' || :'webhook_timestamp' || ',v1=whk_wrongkey999:' || :'webhook_sig',
  false
);
do $mismatched_key_id$
begin
  begin
    perform public.velora_process_paystack_webhook(
      current_setting('test.mismatch_body', true),
      current_setting('test.mismatch_header', true)
    );
    raise exception 'FAIL: valid HMAC with mismatched provider key ID was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%Invalid or expired Paystack webhook signature%' then raise; end if;
  end;
end
$mismatched_key_id$;

-- A valid HMAC outside the timestamp window is still rejected.
select (:'webhook_timestamp'::bigint - 600)::text as stale_timestamp \gset
select encode(extensions.hmac(
  convert_to(:'stale_timestamp' || '.' || :'webhook_body','UTF8'),
  convert_to(('whsec_' || 'test_secret_value_1234567890'),'UTF8'),
  'sha512'
),'hex') as stale_sig \gset
select 't=' || :'stale_timestamp' || ',v1=whk_testkey123:' || :'stale_sig' as stale_header \gset
select set_config('test.stale_body', :'webhook_body', false);
select set_config('test.stale_header', :'stale_header', false);
do $stale_signature$
begin
  begin
    perform public.velora_process_paystack_webhook(
      current_setting('test.stale_body', true),
      current_setting('test.stale_header', true)
    );
    raise exception 'FAIL: stale Paystack signature was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%Invalid or expired Paystack webhook signature%' then raise; end if;
  end;
end
$stale_signature$;

-- A generic service_role caller cannot set an order paid directly.
do $negative_order$
begin
  begin
    update public.store_orders set status='paid'
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: direct service_role paid transition succeeded';
  exception when others then
    if sqlerrm not like '%timestamped provider-signed Paystack webhook is required%' then
      raise;
    end if;
  end;
end
$negative_order$;

-- The signed RPC is the only service-role path that can set paid and create
-- the verified receipt, in the same database transaction.
select public.velora_process_paystack_webhook(:'webhook_body', :'webhook_header');
reset role;

do $positive$
begin
  if not exists (
    select 1 from public.store_orders
    where id='22222222-2222-4222-8222-222222222222'
      and status='paid'
      and paid_at is not null
  ) then
    raise exception 'FAIL: signed webhook did not mark the matching order paid';
  end if;
  if not exists (
    select 1 from public.store_order_fulfilments
    where order_id='22222222-2222-4222-8222-222222222222'
      and user_id='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and fulfilment_type='digital'
      and delivery_status='not_started'
  ) then
    raise exception 'FAIL: signed webhook did not atomically queue fulfilment';
  end if;
  if not exists (
    select 1 from public.global_revenue_ledger
    where organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'
      and store_order_id='22222222-2222-4222-8222-222222222222'
      and entry_type='receipt'
      and status='verified'
      and created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
      and amount=125
      and currency_code='NGN'
      and payment_reference='VELORA-0123456789ABCDEF0123456789ABCDEF'
      and verified_by is null
      and evidence_notes::jsonb->>'verification'='signed_webhook'
      and evidence_notes::jsonb->>'transaction_id'='987654321'
  ) then
    raise exception 'FAIL: signed webhook did not create the matching verified receipt';
  end if;
end
$positive$;

-- A generic service_role caller cannot delete a paid order and orphan its
-- immutable receipt or fulfilment evidence.
set role service_role;
do $paid_order_delete$
begin
  begin
    delete from public.store_orders
    where id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: paid store order deletion succeeded';
  exception when others then
    if sqlerrm not like '%Paid store orders cannot be deleted%' then raise; end if;
  end;
end
$paid_order_delete$;
reset role;

select set_config('request.jwt.claims','{"role":"service_role"}',false);
set role service_role;
do $internal_trust$
declare
  v_status jsonb;
begin
  v_status := public.velora_get_store_order_trust_status('22222222-2222-4222-8222-222222222222');
  if v_status ->> 'found' <> 'true' or v_status ->> 'paid' <> 'true' then
    raise exception 'FAIL: service-role trust status did not confirm the signed receipt';
  end if;
end
$internal_trust$;
reset role;

-- Customer status is paid only when the matching signed receipt exists, and
-- the RPC reveals no order belonging to another user.
select set_config('request.jwt.claims',
  '{"role":"authenticated","sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}', false);
set role authenticated;
do $customer_status$
declare
  v_status jsonb;
begin
  v_status := public.velora_get_customer_order_status('VELORA-0123456789ABCDEF0123456789ABCDEF');
  if v_status ->> 'found' <> 'true' or v_status ->> 'paid' <> 'true' or v_status ->> 'status' <> 'paid' then
    raise exception 'FAIL: customer status RPC did not recognize a signed paid order';
  end if;
end
$customer_status$;
reset role;

select set_config('request.jwt.claims',
  '{"role":"authenticated","sub":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}', false);
set role authenticated;
do $other_customer$
declare
  v_status jsonb;
begin
  v_status := public.velora_get_customer_order_status('VELORA-0123456789ABCDEF0123456789ABCDEF');
  if v_status ->> 'found' <> 'false' then
    raise exception 'FAIL: customer status RPC exposed another user order';
  end if;
end
$other_customer$;
reset role;

-- Duplicate signed delivery is idempotent and cannot replace the verified row.
select set_config('request.jwt.claims','{"role":"service_role"}',false);
set role service_role;
select public.velora_process_paystack_webhook(:'webhook_body', :'webhook_header');
reset role;

do $duplicate$
begin
  if (select count(*) from public.global_revenue_ledger
      where store_order_id='22222222-2222-4222-8222-222222222222') <> 1 then
    raise exception 'FAIL: duplicate signed webhook created a duplicate receipt';
  end if;
  if (select count(*) from public.store_order_fulfilments
      where order_id='22222222-2222-4222-8222-222222222222') <> 1 then
    raise exception 'FAIL: duplicate signed webhook created a duplicate fulfilment row';
  end if;
end
$duplicate$;

-- Pending -> failed remains available to the checkout initialization path.
insert into public.store_orders(
  id,user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status
) values (
  '33333333-3333-4333-8333-333333333333',
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  '11111111-1111-4111-8111-111111111111',
  'buyer@example.test',
  12500,
  'NGN',
  'VELORA-1123456789ABCDEF0123456789ABCDEF',
  'pending'
);
set role service_role;
update public.store_orders set status='failed'
where id='33333333-3333-4333-8333-333333333333';
reset role;

do $failed$
begin
  if not exists(select 1 from public.store_orders where id='33333333-3333-4333-8333-333333333333' and status='failed') then
    raise exception 'FAIL: pending-to-failed checkout update was blocked';
  end if;
end
$failed$;

-- A later authentic provider event may recover a failed initialization; it still
-- requires the exact signed reference, amount and currency.
select jsonb_set(
  jsonb_set(
    :'webhook_body'::jsonb,
    '{data,reference}',
    '"VELORA-1123456789ABCDEF0123456789ABCDEF"'::jsonb
  ),
  '{data,id}',
  '987654322'::jsonb
)::text as failed_order_body \gset
select extract(epoch from clock_timestamp())::bigint::text as failed_order_timestamp \gset
select encode(extensions.hmac(
  convert_to(:'failed_order_timestamp' || '.' || :'failed_order_body','UTF8'),
  convert_to(('whsec_' || 'test_secret_value_1234567890'),'UTF8'),
  'sha512'
),'hex') as failed_order_sig \gset
select 't=' || :'failed_order_timestamp' || ',v1=whk_testkey123:' || :'failed_order_sig' as failed_order_header \gset
set role service_role;
select public.velora_process_paystack_webhook(:'failed_order_body', :'failed_order_header');
reset role;

do $failed_recovered$
begin
  if not exists(select 1 from public.store_orders where id='33333333-3333-4333-8333-333333333333' and status='paid') then
    raise exception 'FAIL: signed webhook did not recover a failed order';
  end if;
  if not exists(select 1 from public.global_revenue_ledger where store_order_id='33333333-3333-4333-8333-333333333333' and status='verified') then
    raise exception 'FAIL: recovered order has no verified receipt';
  end if;
  if not exists(select 1 from public.store_order_fulfilments where order_id='33333333-3333-4333-8333-333333333333') then
    raise exception 'FAIL: recovered order has no fulfilment queue row';
  end if;
end
$failed_recovered$;

-- An authenticated owner still cannot self-verify a receipt from supplied text.
select set_config('request.jwt.claims',
  '{"role":"authenticated","sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}', false);
set role authenticated;
do $owner_receipt$
begin
  begin
    insert into public.global_revenue_ledger(
      organization_id,created_by,entry_type,title,amount,currency_code,status,payment_reference,evidence_notes
    ) values (
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'receipt','Forged owner receipt',125,'NGN','verified',
      'FAKE-REFERENCE','{"provider":"Paystack","verification":"signed_webhook"}'
    );
    raise exception 'FAIL: owner inserted a self-verified receipt';
  exception when others then
    if sqlerrm not like '%provider-signed Paystack webhook is required%' then raise; end if;
  end;
end
$owner_receipt$;

-- A verified receipt is immutable and cannot be deleted by an owner/admin.
do $delete_guard$
begin
  begin
    delete from public.global_revenue_ledger
    where store_order_id='22222222-2222-4222-8222-222222222222';
    raise exception 'FAIL: owner deleted a verified receipt';
  exception when others then
    if sqlerrm not like '%Verified revenue evidence cannot be deleted%' then raise; end if;
  end;
end
$delete_guard$;
reset role;

select 'PASS: Paystack HMAC proof, order-paid guard, atomic receipt, idempotency and delete protection' as result;
