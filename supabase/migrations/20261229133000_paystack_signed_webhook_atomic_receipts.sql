-- Verify Paystack's timestamped webhook signature inside PostgreSQL and
-- atomically reconcile the paid order, verified receipt and fulfilment queue. The signing secret is
-- stored in Vault; the shared Edge Function service_role cannot read Vault
-- after 20261229120000_restrict_service_role_vault_access.sql.
begin;

-- Do not silently grandfather pre-migration paid orders or self-verified receipts.
do $legacy_state_guard$
begin
  if exists (
    select 1 from public.global_revenue_ledger
    where entry_type = 'receipt' and status = 'verified'
  ) then
    raise exception 'Verified receipt rows exist; audit them before enabling signed-webhook-only receipt verification';
  end if;
  if exists (
    select 1 from public.store_orders
    where status = 'paid'
  ) then
    raise exception 'Paid store orders exist; audit them before enabling signed-webhook-only paid transitions';
  end if;
end
$legacy_state_guard$;

create table if not exists private.velora_paystack_webhook_secrets (
  label text primary key,
  vault_secret_id uuid not null unique,
  provider_key_id text not null unique,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint velora_paystack_webhook_secret_label_check
    check (label ~ '^[a-z0-9][a-z0-9_-]{0,39}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, s.provider_key_id, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

drop function if exists public.velora_configure_paystack_webhook_secret(text,text,boolean);

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_provider_key_id text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_provider_key_id is null
     or p_provider_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, provider_key_id, active, updated_at)
  values (p_label, v_secret_id, p_provider_key_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        provider_key_id = excluded.provider_key_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'provider_key_id', p_provider_key_id,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;

         or v_signature_hex !~ '^[0-9a-f]{128}

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;

         or v_key_id is distinct from v_secret.provider_key_id then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;

     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;

         or v_signature_hex !~ '^[0-9a-f]{128}

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;

         or v_key_id is distinct from v_secret.provider_key_id then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
),
  constraint velora_paystack_webhook_provider_key_id_check
    check (provider_key_id ~ '^whk_[A-Za-z0-9_-]{1,100}
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
)
);
alter table private.velora_paystack_webhook_secrets enable row level security;
revoke all on table private.velora_paystack_webhook_secrets
  from public, anon, authenticated, service_role;

create or replace function private.velora_constant_time_bytea_equal(p_left bytea, p_right bytea)
returns boolean
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_diff integer := 0;
  v_index integer;
begin
  if octet_length(p_left) <> 64 or octet_length(p_right) <> 64 then
    return false;
  end if;
  for v_index in 0..63 loop
    v_diff := v_diff | (get_byte(p_left, v_index) # get_byte(p_right, v_index));
  end loop;
  return v_diff = 0;
end;
$function$;

create or replace function private.velora_verified_paystack_event(
  p_raw_body text,
  p_signature_header text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_part text;
  v_timestamp text;
  v_v1_parts text[] := array[]::text[];
  v_key_id text;
  v_signature_hex text;
  v_message bytea;
  v_expected bytea;
  v_received bytea;
  v_secret record;
  v_event jsonb;
begin
  if p_raw_body is null
     or octet_length(convert_to(p_raw_body, 'UTF8')) > 262144
     or p_signature_header is null
     or length(p_signature_header) > 4096 then
    return null;
  end if;

  foreach v_part in array string_to_array(p_signature_header, ',') loop
    v_part := btrim(v_part);
    if left(v_part, 2) = 't=' then
      if v_timestamp is not null then return null; end if;
      v_timestamp := substr(v_part, 3);
    elsif left(v_part, 3) = 'v1=' then
      v_v1_parts := array_append(v_v1_parts, substr(v_part, 4));
    end if;
  end loop;

  if v_timestamp is null
     or v_timestamp !~ '^[0-9]{10}$'
     or cardinality(v_v1_parts) = 0
     or abs(extract(epoch from clock_timestamp())::bigint - v_timestamp::bigint) > 300 then
    return null;
  end if;

  v_message := convert_to(v_timestamp || '.' || p_raw_body, 'UTF8');

  for v_secret in
    select s.label, d.decrypted_secret
    from private.velora_paystack_webhook_secrets s
    join vault.decrypted_secrets d on d.id = s.vault_secret_id
    where s.active = true
    order by s.label
  loop
    foreach v_part in array v_v1_parts loop
      if position(':' in v_part) = 0 then continue; end if;
      v_key_id := split_part(v_part, ':', 1);
      v_signature_hex := split_part(v_part, ':', 2);
      if v_key_id !~ '^whk_[A-Za-z0-9_-]{1,100}$'
         or v_signature_hex !~ '^[0-9a-f]{128}$' then
        continue;
      end if;

      v_expected := extensions.hmac(
        v_message,
        convert_to(v_secret.decrypted_secret, 'UTF8'),
        'sha512'
      );
      v_received := decode(v_signature_hex, 'hex');
      if private.velora_constant_time_bytea_equal(v_expected, v_received) then
        begin
          v_event := p_raw_body::jsonb;
        exception when others then
          return null;
        end;
        if jsonb_typeof(v_event) <> 'object' then return null; end if;
        return jsonb_build_object(
          'event', v_event,
          'key_id', v_key_id,
          'timestamp', v_timestamp
        );
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

create or replace function private.velora_paystack_event_matches_order(
  p_event jsonb,
  p_order public.store_orders
)
returns boolean
language plpgsql
stable
set search_path = ''
as $function$
declare
  v_data jsonb;
  v_paid_at text;
begin
  if jsonb_typeof(p_event) <> 'object'
     or p_event ->> 'event' is distinct from 'charge.success'
     or jsonb_typeof(p_event -> 'data') <> 'object' then
    return false;
  end if;

  v_data := p_event -> 'data';
  if v_data ->> 'status' is distinct from 'success'
     or v_data ->> 'domain' is distinct from 'live'
     or v_data ->> 'reference' is distinct from p_order.paystack_reference
     or v_data ->> 'currency' is distinct from p_order.currency_code
     or coalesce(v_data ->> 'amount', '') !~ '^[0-9]+$'
     or coalesce(v_data ->> 'id', '') !~ '^[0-9]+$'
     or (v_data ->> 'amount')::numeric <> p_order.amount_kobo::numeric
     or (v_data ->> 'id')::numeric <= 0 then
    return false;
  end if;

  v_paid_at := nullif(v_data ->> 'paid_at', '');
  if v_paid_at is not null then
    begin
      perform v_paid_at::timestamptz;
    exception when others then
      return false;
    end;
  end if;

  return true;
end;
$function$;

create or replace function public.velora_configure_paystack_webhook_secret(
  p_label text,
  p_secret text,
  p_active boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_secret_id uuid;
  v_stored_secret text;
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  if p_label is null
     or p_label !~ '^[a-z0-9][a-z0-9_-]{0,39}$'
     or p_secret is null
     or length(p_secret) < 20
     or length(p_secret) > 1024
     or left(p_secret, 6) <> 'whsec_'
     or p_secret !~ '^[!-~]+$' then
    raise invalid_parameter_value using message = 'A valid Paystack webhook signing secret and label are required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('velora:paystack-webhook:' || p_label, 0));

  select s.vault_secret_id into v_secret_id
  from private.velora_paystack_webhook_secrets s
  where s.label = p_label
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_secret,
      'velora-paystack-webhook-' || p_label,
      'Paystack live webhook signing secret; read only by the database verifier.',
      null
    );
  end if;

  select d.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets d
  where d.id = v_secret_id;

  if v_stored_secret is distinct from p_secret then
    raise exception 'Paystack webhook signing secret could not be verified in Vault';
  end if;

  insert into private.velora_paystack_webhook_secrets(label, vault_secret_id, active, updated_at)
  values (p_label, v_secret_id, coalesce(p_active, true), now())
  on conflict (label) do update
    set vault_secret_id = excluded.vault_secret_id,
        active = excluded.active,
        updated_at = now();

  return jsonb_build_object(
    'configured', true,
    'label', p_label,
    'active', coalesce(p_active, true)
  );
end;
$function$;

revoke all on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  from public, anon, service_role;
grant execute on function public.velora_configure_paystack_webhook_secret(text,text,boolean)
  to authenticated;

create or replace function public.velora_deactivate_paystack_webhook_secret(p_label text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
     or not private.is_org_member(
       'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
       array['owner','admin']::text[]
     ) then
    raise insufficient_privilege using message = 'Velora workspace owner/admin access required';
  end if;

  update private.velora_paystack_webhook_secrets
     set active = false, updated_at = now()
   where label = p_label;

  return found;
end;
$function$;

revoke all on function public.velora_deactivate_paystack_webhook_secret(text)
  from public, anon, service_role;
grant execute on function public.velora_deactivate_paystack_webhook_secret(text)
  to authenticated;

create or replace function public.guard_store_order_payment_transition()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_paid_at text;
begin
  if tg_op = 'INSERT' then
    if new.status = 'paid' or new.status = 'refunded' then
      raise exception 'Store orders must be created pending; provider-signed payment proof is required';
    end if;
    return new;
  end if;

  if old.status = 'paid' then
    if new.status <> 'paid' then
      raise exception 'A paid order cannot be downgraded without a separate verified refund workflow';
    end if;
    if new.id is distinct from old.id
       or new.user_id is distinct from old.user_id
       or new.product_id is distinct from old.product_id
       or new.customer_email is distinct from old.customer_email
       or new.amount_kobo is distinct from old.amount_kobo
       or new.currency_code is distinct from old.currency_code
       or new.paystack_reference is distinct from old.paystack_reference
       or new.paid_at is distinct from old.paid_at then
      raise exception 'Paid order identity and financial terms are immutable';
    end if;
    return new;
  end if;

  if new.status = 'refunded' then
    raise exception 'Refund state requires a separate provider-signed refund workflow';
  end if;

  if new.status = 'paid' then
    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A timestamped provider-signed Paystack webhook is required to mark an order paid';
    end if;
    v_event := v_signed -> 'event';
    if not private.velora_paystack_event_matches_order(v_event, new) then
      raise exception 'Signed Paystack event does not match this order';
    end if;
    v_paid_at := nullif(v_event -> 'data' ->> 'paid_at', '');
    new.paid_at := case when v_paid_at is null then now() else v_paid_at::timestamptz end;
  end if;

  return new;
end;
$function$;

drop trigger if exists guard_store_order_payment_transition on public.store_orders;
create trigger guard_store_order_payment_transition
before insert or update on public.store_orders
for each row execute function public.guard_store_order_payment_transition();

create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_order public.store_orders%rowtype;
begin
  if tg_op = 'UPDATE' then
    if old.status = 'verified' then
      if new.status <> 'verified' then
        raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
      end if;
      if new.entry_type is distinct from old.entry_type then
        raise exception 'A verified revenue entry type cannot be changed';
      end if;

      if old.entry_type = 'receipt' then
        if new.id is distinct from old.id
           or new.organization_id is distinct from old.organization_id
           or new.created_by is distinct from old.created_by
           or new.title is distinct from old.title
           or new.amount is distinct from old.amount
           or new.currency_code is distinct from old.currency_code
           or new.counterparty_name is distinct from old.counterparty_name
           or new.deal_id is distinct from old.deal_id
           or new.prospect_id is distinct from old.prospect_id
           or new.client_id is distinct from old.client_id
           or new.parent_entry_id is distinct from old.parent_entry_id
           or new.event_date is distinct from old.event_date
           or new.due_date is distinct from old.due_date
           or new.invoice_reference is distinct from old.invoice_reference
           or new.commission_rate is distinct from old.commission_rate
           or new.payment_reference is distinct from old.payment_reference
           or new.evidence_url is distinct from old.evidence_url
           or new.evidence_notes is distinct from old.evidence_notes
           or new.notes is distinct from old.notes
           or new.created_at is distinct from old.created_at
           or new.store_order_id is distinct from old.store_order_id then
          raise exception 'Verified receipt financial evidence is immutable; use a reversal or adjustment entry';
        end if;
      end if;

      new.verified_at := old.verified_at;
      new.verified_by := old.verified_by;
      new.updated_at := now();
      return new;
    end if;
  end if;

  if new.entry_type = 'receipt' and new.status = 'verified' then

    v_signed := private.velora_verified_paystack_event(
      current_setting('velora.paystack.raw_body', true),
      current_setting('velora.paystack.signature', true)
    );
    if v_signed is null then
      raise exception 'A provider-signed Paystack webhook is required to verify a receipt';
    end if;
    v_event := v_signed -> 'event';

    if new.store_order_id is null
       or new.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
       or nullif(trim(new.payment_reference), '') is null then
      raise exception 'Provider-verified receipt must be linked to the Velora store order';
    end if;

    select * into v_order
    from public.store_orders o
    where o.id = new.store_order_id
      and o.status = 'paid'
    for share;

    if not found
       or not private.velora_paystack_event_matches_order(v_event, v_order)
       or new.created_by is distinct from v_order.user_id
       or new.payment_reference is distinct from v_order.paystack_reference
       or new.currency_code is distinct from v_order.currency_code
       or new.amount is distinct from (v_order.amount_kobo::numeric / 100.0) then
      raise exception 'Signed Paystack receipt does not match a paid store order, user, reference, amount and currency';
    end if;

    new.verified_at := now();
    new.verified_by := null;
  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']::text[]) then
      raise exception 'Only workspace owners or admins can verify non-receipt revenue entries';
    end if;
    new.verified_at := now();
    new.verified_by := auth.uid();
  else
    new.verified_at := null;
    new.verified_by := null;
  end if;

  new.updated_at := now();
  return new;
end;
$function$;

drop trigger if exists guard_global_revenue_verification on public.global_revenue_ledger;
create trigger guard_global_revenue_verification
before insert or update on public.global_revenue_ledger
for each row execute function public.guard_global_revenue_verification();

create or replace function public.guard_verified_revenue_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.status = 'verified' then
    raise exception 'Verified revenue evidence cannot be deleted; use a reversal or adjustment entry';
  end if;
  return old;
end;
$function$;

drop trigger if exists guard_verified_revenue_delete on public.global_revenue_ledger;
create trigger guard_verified_revenue_delete
before delete on public.global_revenue_ledger
for each row execute function public.guard_verified_revenue_delete();

create or replace function public.velora_process_paystack_webhook(
  p_raw_body text,
  p_signature text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_signed jsonb;
  v_event jsonb;
  v_data jsonb;
  v_order public.store_orders%rowtype;
  v_product_type text;
  v_reference text;
  v_paid_at timestamptz;
  v_amount_major numeric(18,2);
  v_evidence text;
  v_receipt public.global_revenue_ledger%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if not exists (
    select 1 from private.velora_paystack_webhook_secrets s where s.active = true
  ) then
    raise exception 'Paystack webhook signing secret is not configured';
  end if;

  v_signed := private.velora_verified_paystack_event(p_raw_body, p_signature);
  if v_signed is null then
    raise insufficient_privilege using message = 'Invalid or expired Paystack webhook signature, or no active signing secret is configured';
  end if;

  v_event := v_signed -> 'event';
  if v_event ->> 'event' is distinct from 'charge.success' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  v_data := v_event -> 'data';
  if v_data ->> 'domain' is distinct from 'live' then
    return jsonb_build_object('received', true, 'ignored', true, 'reason', 'non_live_domain');
  end if;

  v_reference := v_data ->> 'reference';
  if v_reference is null or v_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = v_reference
  for update;

  if not found then
    return jsonb_build_object('received', true, 'ignored', true);
  end if;

  if not private.velora_paystack_event_matches_order(v_event, v_order) then
    raise exception 'Signed Paystack event does not match the pending store order';
  end if;

  if v_order.status not in ('pending','failed','paid') then
    raise exception 'Store order is not eligible for payment reconciliation';
  end if;

  v_paid_at := coalesce(nullif(v_data ->> 'paid_at', '')::timestamptz, now());
  v_amount_major := v_order.amount_kobo::numeric / 100.0;
  v_evidence := jsonb_build_object(
    'provider', 'Paystack',
    'verification', 'signed_webhook',
    'paystack_domain', 'live',
    'transaction_id', v_data ->> 'id',
    'amount_minor', v_order.amount_kobo,
    'amount_major', v_amount_major,
    'currency', v_order.currency_code,
    'channel', v_data ->> 'channel',
    'paid_at', v_paid_at,
    'signature_key_id', v_signed ->> 'key_id',
    'signature_timestamp', v_signed ->> 'timestamp',
    'webhook_body_sha256', encode(extensions.digest(convert_to(p_raw_body, 'UTF8'), 'sha256'), 'hex')
  )::text;

  perform set_config('velora.paystack.raw_body', p_raw_body, true);
  perform set_config('velora.paystack.signature', p_signature, true);

  if v_order.status <> 'paid' then
    update public.store_orders
       set status = 'paid',
           paid_at = v_paid_at,
           updated_at = now()
     where id = v_order.id;
  end if;

  insert into public.global_revenue_ledger as existing(
    organization_id, created_by, store_order_id, entry_type, title,
    amount, currency_code, status, event_date, payment_reference,
    evidence_notes, verified_at, verified_by, updated_at
  ) values (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,
    v_order.id,
    'receipt',
    'Velora Store order payment',
    v_amount_major,
    v_order.currency_code,
    'verified',
    v_paid_at::date,
    v_order.paystack_reference,
    v_evidence,
    now(),
    null,
    now()
  )
  on conflict (organization_id, store_order_id) do update
    set title = excluded.title,
        status = 'verified',
        amount = excluded.amount,
        currency_code = excluded.currency_code,
        event_date = excluded.event_date,
        payment_reference = excluded.payment_reference,
        evidence_notes = excluded.evidence_notes,
        verified_at = now(),
        verified_by = null,
        updated_at = now()
    where existing.entry_type = 'receipt'
      and existing.status = 'reported'
      and existing.created_by = excluded.created_by
      and existing.amount = excluded.amount
      and existing.currency_code = excluded.currency_code
      and existing.payment_reference = excluded.payment_reference;

  select * into v_receipt
  from public.global_revenue_ledger r
  where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and r.store_order_id = v_order.id
  for share;

  if not found
     or v_receipt.entry_type <> 'receipt'
     or v_receipt.status <> 'verified'
     or v_receipt.created_by is distinct from v_order.user_id
     or v_receipt.amount is distinct from v_amount_major
     or v_receipt.currency_code is distinct from v_order.currency_code
     or v_receipt.payment_reference is distinct from v_order.paystack_reference
     or (v_receipt.evidence_notes::jsonb ->> 'transaction_id') is distinct from (v_data ->> 'id') then
    raise exception 'Paystack order and verified revenue receipt could not be reconciled atomically';
  end if;

  select p.product_type into v_product_type
  from public.store_products p
  where p.id = v_order.product_id;

  insert into public.store_order_fulfilments(
    order_id, user_id, fulfilment_type, delivery_status, delivery_summary, updated_at
  ) values (
    v_order.id,
    v_order.user_id,
    case when v_product_type = 'digital' then 'digital' else 'service' end,
    'not_started',
    'Payment confirmed by a database-verified signed Paystack webhook. Awaiting manual fulfilment.',
    now()
  )
  on conflict (order_id) do nothing;

  return jsonb_build_object(
    'received', true,
    'paid', true,
    'reference', v_reference,
    'order_id', v_order.id,
    'user_id', v_order.user_id,
    'product_type', v_product_type,
    'paid_at', v_paid_at,
    'duplicate', (v_order.status = 'paid')
  );
end;
$function$;

revoke all on function public.velora_process_paystack_webhook(text,text)
  from public, anon, authenticated;
grant execute on function public.velora_process_paystack_webhook(text,text)
  to service_role;

revoke all on function private.velora_constant_time_bytea_equal(bytea,bytea)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_verified_paystack_event(text,text)
  from public, anon, authenticated, service_role;
revoke all on function private.velora_paystack_event_matches_order(jsonb,public.store_orders)
  from public, anon, authenticated, service_role;
revoke all on function public.guard_store_order_payment_transition()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_global_revenue_verification()
  from public, anon, authenticated, service_role;
revoke all on function public.guard_verified_revenue_delete()
  from public, anon, authenticated, service_role;

commit;
