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
begin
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
         or nullif(v_payment_evidence->>'transaction_id', '') is null then
        raise exception 'Service-role receipt verification requires a matching live Paystack order and transaction evidence';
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
