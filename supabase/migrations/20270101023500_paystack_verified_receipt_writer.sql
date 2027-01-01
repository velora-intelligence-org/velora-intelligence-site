-- Narrow Paystack receipt writer. Direct table writes by shared roles are revoked.
DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='velora_paystack_receipt_writer') THEN
    CREATE ROLE velora_paystack_receipt_writer NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS;
  END IF;
END
$role$;

ALTER ROLE velora_paystack_receipt_writer NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION BYPASSRLS;
REVOKE velora_paystack_receipt_writer FROM anon,authenticated,service_role;

REVOKE INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER ON public.global_revenue_ledger FROM public,anon,authenticated,service_role;
REVOKE INSERT,UPDATE,DELETE ON public.store_orders FROM public,anon,authenticated;

GRANT USAGE ON SCHEMA public,auth,private TO velora_paystack_receipt_writer;
GRANT EXECUTE ON FUNCTION auth.uid() TO velora_paystack_receipt_writer;
GRANT EXECUTE ON FUNCTION private.is_org_member(uuid,text[]) TO velora_paystack_receipt_writer;
GRANT SELECT(id,owner_id,name) ON public.organizations TO velora_paystack_receipt_writer;
GRANT SELECT,UPDATE ON public.store_orders TO velora_paystack_receipt_writer;
GRANT INSERT,UPDATE,SELECT ON public.global_revenue_ledger TO velora_paystack_receipt_writer;

CREATE OR REPLACE FUNCTION public.velora_record_verified_paystack_receipt(
  p_store_order_id uuid,
  p_payment_reference text,
  p_transaction_id bigint,
  p_amount_kobo bigint,
  p_currency text,
  p_paid_at timestamptz,
  p_verification text,
  p_evidence_url text,
  p_payload_sha256 text DEFAULT NULL,
  p_signature_timestamp timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_order public.store_orders%rowtype;
  v_org uuid;
  v_org_count integer;
  v_org_owner uuid;
  v_amount numeric;
  v_receipt text;
  v_url text;
  v_id text;
  v_result jsonb;
BEGIN
  v_receipt := nullif(btrim(coalesce(p_payment_reference,'')),'');
  v_url := nullif(btrim(coalesce(p_evidence_url,'')),'');
  v_id := p_transaction_id::text;

  IF v_receipt is null
     OR v_receipt !~ '^VELORA-[A-F0-9]{32}$'
     OR p_store_order_id is null
     OR p_transaction_id is null OR p_transaction_id <= 0
     OR p_amount_kobo is null OR p_amount_kobo <= 0
     OR p_currency is null OR p_currency !~ '^[A-Z]{3}$'
     OR p_paid_at is null
     OR p_verification is null
     OR p_verification not in ('paystack_webhook_signature','server_to_server_success')
     OR v_url is null
     OR v_url !~* '^https://(?:[^./]+\.)*paystack\.[a-z]{2,}(?:/[^\s]*)?$'
  THEN
    RAISE EXCEPTION 'Invalid Paystack receipt evidence.' USING ERRCODE='22023';
  END IF;

  IF p_verification='paystack_webhook_signature'
     AND (p_payload_sha256 is null OR p_payload_sha256 !~ '^[a-f0-9]{64}$'
          OR p_signature_timestamp is null) THEN
    RAISE EXCEPTION 'Webhook signature evidence is incomplete.' USING ERRCODE='22023';
  END IF;

  IF p_verification='server_to_server_success'
     AND p_payload_sha256 is not null THEN
    RAISE EXCEPTION 'Server verification must not carry webhook payload evidence.' USING ERRCODE='22023';
  END IF;

  SELECT * INTO v_order
  FROM public.store_orders
  WHERE id=p_store_order_id
    AND paystack_reference=v_receipt
  FOR UPDATE;
  IF not found THEN
    RAISE EXCEPTION 'Paystack reference does not match the exact store order.' USING ERRCODE='22023';
  END IF;
  IF v_order.status <> 'paid'
     OR v_order.paid_at IS NULL
     OR v_order.paid_at <> p_paid_at
     OR v_order.amount_kobo <> p_amount_kobo
     OR v_order.currency_code <> p_currency THEN
    RAISE EXCEPTION 'Paystack transaction does not match the exact paid order.' USING ERRCODE='22023';
  END IF;

  -- Store receipts belong to Velora as the seller, not to the purchasing customer.
  -- The existing store-admin boundary identifies this seller workspace by its exact name.
  SELECT count(*), (array_agg(o.id ORDER BY o.id))[1], (array_agg(o.owner_id ORDER BY o.id))[1]
  INTO v_org_count, v_org, v_org_owner
  FROM public.organizations o
  WHERE o.name='VELORA INTELLIGENCE';
  IF v_org_count <> 1 OR v_org is null OR v_org_owner is null THEN
    RAISE EXCEPTION 'Paystack receipt seller workspace must resolve to exactly one VELORA INTELLIGENCE organization.' USING ERRCODE='22023';
  END IF;

  v_amount := p_amount_kobo::numeric / 100::numeric;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,store_order_id,entry_type,title,
    amount,currency_code,status,event_date,payment_reference,evidence_url,
    evidence_notes,verified_at,verified_by,updated_at
  )
  VALUES(
    v_org,v_org_owner,v_order.id,'receipt','Velora Store order payment',
    v_amount,p_currency,'verified',p_paid_at::date,v_receipt,v_url,
    jsonb_build_object(
      'provider','Paystack',
      'verification',p_verification,
      'paystack_domain','live',
      'transaction_id',v_id,
      'payload_sha256',p_payload_sha256,
      'paid_at',p_paid_at,
      'signature_timestamp',p_signature_timestamp
    )::text,
    now(),null,now()
  )
  ON CONFLICT (organization_id,store_order_id)
  DO UPDATE SET
    payment_reference=excluded.payment_reference,
    evidence_url=excluded.evidence_url,
    evidence_notes=excluded.evidence_notes,
    status='verified',
    updated_at=now()
  WHERE global_revenue_ledger.payment_reference=excluded.payment_reference
    AND global_revenue_ledger.status='verified'
    AND global_revenue_ledger.amount=excluded.amount
    AND global_revenue_ledger.currency_code=excluded.currency_code
    AND pg_input_is_valid(global_revenue_ledger.evidence_notes,'jsonb')
    AND global_revenue_ledger.evidence_notes::jsonb->>'transaction_id'
        = excluded.evidence_notes::jsonb->>'transaction_id'
  RETURNING jsonb_build_object(
    'id',id,'store_order_id',store_order_id,'payment_reference',payment_reference,
    'status',status,'verified_at',verified_at
  ) INTO v_result;

  IF v_result is null THEN
    RAISE EXCEPTION 'Existing receipt conflicts with verified Paystack evidence.' USING ERRCODE='22023';
  END IF;
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) OWNER TO velora_paystack_receipt_writer;
REVOKE ALL ON FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) FROM public,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) TO service_role;

COMMENT ON FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) IS 'Narrow Paystack receipt writer: exact order/reference/amount/currency and signed or server-verified provider evidence only.';

-- Preserve the live owner/admin rule for ordinary revenue while allowing only
-- the isolated NOLOGIN receipt-writer identity to verify exact Paystack receipts.
CREATE OR REPLACE FUNCTION public.guard_global_revenue_verification()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $function$
BEGIN
  IF TG_OP='UPDATE' AND OLD.entry_type='receipt' AND OLD.status='verified'
     AND current_user<>'velora_paystack_receipt_writer' THEN
    RAISE EXCEPTION 'Verified provider receipts are immutable outside the trusted Paystack receipt writer.';
  END IF;

  IF TG_OP='UPDATE' AND OLD.status='verified' AND OLD.entry_type<>'receipt'
     AND NOT private.is_org_member(NEW.organization_id,ARRAY['owner','admin']) THEN
    RAISE EXCEPTION 'Only workspace owners or admins can update verified revenue entries.';
  END IF;

  IF NEW.entry_type='receipt' AND NEW.status='verified' THEN
    IF current_user<>'velora_paystack_receipt_writer' THEN
      RAISE EXCEPTION 'Receipt verification must be performed by the trusted Paystack receipt writer.';
    END IF;
    NEW.verified_at:=COALESCE(NEW.verified_at,now());
    NEW.verified_by:=NULL;
  ELSIF NEW.status='verified' THEN
    IF NOT private.is_org_member(NEW.organization_id,ARRAY['owner','admin']) THEN
      RAISE EXCEPTION 'Only workspace owners or admins can verify revenue entries.';
    END IF;
    NEW.verified_at:=COALESCE(NEW.verified_at,now());
    NEW.verified_by:=auth.uid();
  ELSE
    NEW.verified_at:=NULL;
    NEW.verified_by:=NULL;
  END IF;

  NEW.updated_at:=now();
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS guard_global_revenue_verification ON public.global_revenue_ledger;
CREATE TRIGGER guard_global_revenue_verification
BEFORE INSERT OR UPDATE ON public.global_revenue_ledger
FOR EACH ROW EXECUTE FUNCTION public.guard_global_revenue_verification();

COMMENT ON FUNCTION public.guard_global_revenue_verification() IS
  'Owner/admin verification for ordinary revenue; verified Paystack receipts require the isolated NOLOGIN receipt-writer identity.';
