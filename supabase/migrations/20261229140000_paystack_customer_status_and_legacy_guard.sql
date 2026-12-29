-- Fail closed on legacy payment state and expose read-only trust status
-- only after the signed Paystack webhook migration is installed.
begin;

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
        raise exception 'Verified revenue financial evidence is immutable; use a reversal or adjustment entry';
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

create or replace function private.velora_receipt_has_signed_paystack_proof(p_evidence_notes text)
returns boolean
language plpgsql
immutable
set search_path = ''
as $function$
declare
  v_evidence jsonb;
begin
  if p_evidence_notes is null then return false; end if;
  begin
    v_evidence := p_evidence_notes::jsonb;
  exception when others then
    return false;
  end;

  if jsonb_typeof(v_evidence) <> 'object' then return false; end if;
  return v_evidence ->> 'provider' = 'Paystack'
     and v_evidence ->> 'verification' = 'signed_webhook'
     and v_evidence ->> 'paystack_domain' = 'live'
     and coalesce(v_evidence ->> 'transaction_id','') ~ '^[0-9]+$'
     and coalesce(v_evidence ->> 'signature_key_id','') ~ '^whk_[A-Za-z0-9_-]{1,100}$'
     and coalesce(v_evidence ->> 'signature_timestamp','') ~ '^[0-9]{10}$'
     and coalesce(v_evidence ->> 'webhook_body_sha256','') ~ '^[0-9a-f]{64}$';
end;
$function$;

create or replace function public.velora_get_customer_order_status(p_reference text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_order public.store_orders%rowtype;
  v_has_signed_receipt boolean := false;
begin
  if auth.uid() is null then
    raise insufficient_privilege using message = 'Sign in to check your order';
  end if;

  if p_reference is null or p_reference !~ '^VELORA-[A-F0-9]{32}$' then
    return jsonb_build_object('found', false);
  end if;

  select * into v_order
  from public.store_orders o
  where o.paystack_reference = p_reference
    and o.user_id = auth.uid();

  if not found then
    return jsonb_build_object('found', false);
  end if;

  select exists (
    select 1
    from public.global_revenue_ledger r
    where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      and r.store_order_id = v_order.id
      and r.entry_type = 'receipt'
      and r.status = 'verified'
      and r.verified_at is not null
      and r.created_by = v_order.user_id
      and r.amount = (v_order.amount_kobo::numeric / 100.0)
      and r.currency_code = v_order.currency_code
      and r.payment_reference = v_order.paystack_reference
      and private.velora_receipt_has_signed_paystack_proof(r.evidence_notes)
  ) into v_has_signed_receipt;

  if v_order.status = 'paid' and v_has_signed_receipt then
    return jsonb_build_object(
      'found', true,
      'paid', true,
      'status', 'paid',
      'reference', v_order.paystack_reference,
      'paid_at', v_order.paid_at
    );
  elsif v_order.status = 'paid' then
    return jsonb_build_object(
      'found', true,
      'paid', false,
      'status', 'reconciliation_pending',
      'reference', v_order.paystack_reference
    );
  end if;

  return jsonb_build_object(
    'found', true,
    'paid', false,
    'status', v_order.status,
    'reference', v_order.paystack_reference
  );
end;
$function$;

revoke all on function private.velora_receipt_has_signed_paystack_proof(text)
  from public, anon, authenticated, service_role;
revoke all on function public.velora_get_customer_order_status(text)
  from public, anon, authenticated, service_role;
grant execute on function public.velora_get_customer_order_status(text)
  to authenticated;

create or replace function public.velora_get_store_order_trust_status(p_order_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_order public.store_orders%rowtype;
  v_has_signed_receipt boolean := false;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  select * into v_order
  from public.store_orders o
  where o.id = p_order_id;

  if not found then
    return jsonb_build_object('found', false);
  end if;

  select exists (
    select 1
    from public.global_revenue_ledger r
    where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      and r.store_order_id = v_order.id
      and r.entry_type = 'receipt'
      and r.status = 'verified'
      and r.verified_at is not null
      and r.created_by = v_order.user_id
      and r.amount = (v_order.amount_kobo::numeric / 100.0)
      and r.currency_code = v_order.currency_code
      and r.payment_reference = v_order.paystack_reference
      and private.velora_receipt_has_signed_paystack_proof(r.evidence_notes)
  ) into v_has_signed_receipt;

  return jsonb_build_object(
    'found', true,
    'paid', (v_order.status = 'paid' and v_has_signed_receipt),
    'status', case
      when v_order.status = 'paid' and not v_has_signed_receipt then 'reconciliation_pending'
      else v_order.status
    end,
    'reference', v_order.paystack_reference
  );
end;
$function$;

revoke all on function public.velora_get_store_order_trust_status(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.velora_get_store_order_trust_status(uuid)
  to service_role;

commit;
