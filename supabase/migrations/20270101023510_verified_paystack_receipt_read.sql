-- Dashboard receipts accept exactly one provider-verification evidence contract:
-- modern signed webhook evidence or exact server-to-server Paystack verification.
CREATE OR REPLACE FUNCTION public.velora_list_verified_revenue_receipts(p_organization_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_actor IS NULL OR p_organization_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.organizations o
    WHERE o.id=p_organization_id AND o.owner_id=v_actor
  ) THEN
    RAISE EXCEPTION 'Workspace ownership verification failed.' USING ERRCODE='42501';
  END IF;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id',r.id,'amount',r.amount,'currency_code',r.currency_code,
    'payment_reference',r.payment_reference,'evidence_url',r.evidence_url,
    'verified_at',r.verified_at,'title',r.title
  ) ORDER BY r.verified_at DESC),'[]'::jsonb)
  INTO v_result
  FROM public.global_revenue_ledger r
  JOIN public.store_orders o ON o.id=r.store_order_id
  WHERE r.organization_id=p_organization_id
    AND r.entry_type='receipt'
    AND r.status='verified'
    AND o.status='paid'
    AND r.payment_reference=o.paystack_reference
    AND r.amount*100=o.amount_kobo::numeric
    AND r.currency_code=o.currency_code
    AND r.evidence_url ~* '^https://(?:[^./]+\.)*paystack\.[a-z]{2,}(?:/[^\s]*)?$'
    AND r.verified_at IS NOT NULL
    AND pg_input_is_valid(r.evidence_notes,'jsonb')
    AND (
      (
        r.evidence_notes::jsonb->>'provider'='Paystack'
        AND r.evidence_notes::jsonb->>'paystack_domain'='live'
        AND r.evidence_notes::jsonb->>'verification'='paystack_webhook_signature'
        AND r.evidence_notes::jsonb->>'transaction_id' ~ '^[0-9]+$'
        AND r.evidence_notes::jsonb->>'payload_sha256' ~ '^[a-f0-9]{64}$'
        AND r.evidence_notes::jsonb->>'signature_timestamp' IS NOT NULL
        AND pg_input_is_valid(r.evidence_notes::jsonb->>'signature_timestamp','timestamptz')
      ) OR (
        r.evidence_notes::jsonb->>'provider'='Paystack'
        AND r.evidence_notes::jsonb->>'paystack_domain'='live'
        AND r.evidence_notes::jsonb->>'verification'='server_to_server_success'
        AND r.evidence_notes::jsonb->>'transaction_id' ~ '^[0-9]+$'
      )
    )
    AND NULLIF(r.evidence_notes::jsonb->>'paid_at','') IS NOT NULL
    AND pg_input_is_valid(r.evidence_notes::jsonb->>'paid_at','timestamptz')
    AND r.evidence_notes::jsonb->>'paid_at' IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.global_revenue_ledger duplicate
      WHERE duplicate.organization_id=p_organization_id
        AND duplicate.entry_type='receipt'
        AND duplicate.status='verified'
        AND duplicate.store_order_id=r.store_order_id
        AND duplicate.id<>r.id
    );
  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM public,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;
