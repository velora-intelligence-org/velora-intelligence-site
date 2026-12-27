-- Prevent owner-created referral receipts from being self-certified as collected cash.
-- Paystack receipts are trusted only when written by the service role with the
-- server-to-server live transaction evidence persisted by the webhook/verifier.
create or replace function public.guard_global_revenue_verification()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_payment_evidence jsonb;
  v_order public.store_orders%rowtype;
begin
  -- Once any ledger entry is verified, it cannot be downgraded or converted
  -- into a different revenue type. Use a separate reversal or adjustment.
  if tg_op = 'UPDATE' and old.status = 'verified' then
    if new.status <> 'verified' then
      raise exception 'A verified revenue entry cannot be downgraded; use a reversal or adjustment entry';
    end if;
    if new.entry_type is distinct from old.entry_type then
      raise exception 'A verified revenue entry type cannot be changed';
    end if;
  end if;

  -- A verified receipt is immutable. Corrections require a separate reversal or
  -- adjustment entry so the original payment evidence remains auditable.
  if tg_op = 'UPDATE' and old.entry_type = 'receipt' and old.status = 'verified' then
    if new.status <> 'verified' then
      raise exception 'A verified receipt cannot be downgraded; use a reversal or adjustment entry';
    end if;
    if new.id is distinct from old.id
       or new.organization_id is distinct from old.organization_id
       or new.created_by is distinct from old.created_by
       or new.entry_type is distinct from old.entry_type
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

  -- Preserve the original verification attribution on already-verified rows.
  if tg_op = 'UPDATE' and old.status = 'verified' and new.status = 'verified' then
    new.verified_at := old.verified_at;
    new.verified_by := old.verified_by;

  elsif new.entry_type = 'receipt' and new.status = 'verified' then
    if coalesce(auth.role(), '') = 'service_role' then
      begin
        v_payment_evidence := nullif(new.evidence_notes, '')::jsonb;
      exception when others then
        raise exception 'Provider-verified receipts require structured Paystack evidence';
      end;

      if new.store_order_id is null
         or nullif(trim(new.payment_reference), '') is null
         or v_payment_evidence->>'provider' is distinct from 'Paystack'
         or v_payment_evidence->>'verification' is distinct from 'server_to_server_success'
         or v_payment_evidence->>'paystack_domain' is distinct from 'live'
         or nullif(v_payment_evidence->>'transaction_id', '') is null
         or nullif(v_payment_evidence->>'amount_minor', '') is null
         or nullif(v_payment_evidence->>'amount_major', '') is null
         or (v_payment_evidence->>'amount_major')::numeric is distinct from new.amount
         or v_payment_evidence->>'currency' is distinct from new.currency_code then
        raise exception 'Service-role receipt verification requires a matching live Paystack order and transaction evidence';
      end if;

      select * into v_order
      from public.store_orders o
      where o.id = new.store_order_id
        and o.paystack_reference = new.payment_reference
        and o.user_id = new.created_by
        and o.status = 'paid'
        and o.currency_code = new.currency_code
        and o.amount_kobo::numeric = (v_payment_evidence->>'amount_minor')::numeric;
      if not found then
        raise exception 'Paystack receipt does not match a paid store order, reference, amount and currency';
      end if;

      new.verified_at := now();
      new.verified_by := null;
    else
      if tg_op <> 'UPDATE' then
        raise exception 'A receipt must first be reported; it cannot be verified on insertion';
      end if;
      if old.status <> 'reported' then
        raise exception 'Only a reported receipt can be independently verified';
      end if;
      if new.created_by is distinct from old.created_by
         or old.created_by is null
         or old.created_by = auth.uid() then
        raise exception 'A receipt must be verified by an owner or admin other than its creator';
      end if;
      if not private.is_org_member(new.organization_id, array['owner','admin']) then
        raise exception 'Only a different workspace owner or admin can verify a reported receipt';
      end if;
      if new.id is distinct from old.id
         or new.organization_id is distinct from old.organization_id
         or new.entry_type is distinct from old.entry_type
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
        raise exception 'Independent receipt review cannot change the reported payment evidence';
      end if;

      new.verified_at := now();
      new.verified_by := auth.uid();
    end if;

  elsif new.status = 'verified' then
    if not private.is_org_member(new.organization_id, array['owner','admin']) then
      raise exception 'Only workspace owners or admins can verify revenue entries.';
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
