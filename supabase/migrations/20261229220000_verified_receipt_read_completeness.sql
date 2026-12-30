-- Do not expose malformed or duplicate "verified" rows as collected revenue.
-- This read predicate is a completeness guard; provider authenticity still comes
-- exclusively from the independently verified payment reconciliation path.
CREATE OR REPLACE FUNCTION public.velora_list_verified_revenue_receipts(p_organization_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_actor IS NULL OR p_organization_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.organizations o WHERE o.id=p_organization_id AND o.owner_id=v_actor
  ) THEN
    RAISE EXCEPTION 'Workspace ownership verification failed.' USING ERRCODE='42501';
  END IF;
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id',l.id,'amount',l.amount,'currency_code',l.currency_code,
    'payment_reference',l.payment_reference,'evidence_url',l.evidence_url,
    'verified_at',l.verified_at,'title',l.title
  ) ORDER BY l.verified_at DESC),'[]'::jsonb)
  INTO v_result
  FROM (
    SELECT r.id,r.amount,r.currency_code,r.payment_reference,r.evidence_url,r.verified_at,r.title
    FROM (
      SELECT r.id,r.amount,r.currency_code,r.payment_reference,r.evidence_url,
             r.verified_at,r.title,
             CASE WHEN pg_input_is_valid(r.evidence_notes,'jsonb')
                  THEN r.evidence_notes::jsonb ELSE '{}'::jsonb END AS evidence_json,
             o.status AS order_status,o.paystack_reference AS order_reference,
             o.amount_kobo AS order_amount_kobo,o.currency_code AS order_currency,
             o.paid_at AS order_paid_at
      FROM public.global_revenue_ledger r
      JOIN public.store_orders o ON o.id=r.store_order_id
      WHERE r.organization_id=p_organization_id
        AND r.entry_type='receipt' AND r.status='verified'
    ) AS verified
    WHERE verified.order_status='paid'
      AND verified.payment_reference=verified.order_reference
      AND verified.amount*100=verified.order_amount_kobo::numeric
      AND verified.currency_code=verified.order_currency
      AND verified.evidence_json->>'provider'='Paystack'
      AND verified.evidence_json->>'verification'='paystack_webhook_signature'
      AND verified.evidence_json->>'paystack_domain'='live'
      AND NULLIF(btrim(verified.evidence_json->>'transaction_id'),'') IS NOT NULL
      AND verified.evidence_json->>'transaction_id' ~ '^[0-9]+
  ) l;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;

      AND verified.evidence_json->>'payload_sha256' ~ '^[a-f0-9]{64}
  ) l;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;

      AND pg_input_is_valid(verified.evidence_json->>'paid_at','timestamptz')
      AND pg_input_is_valid(verified.evidence_json->>'signature_timestamp','timestamptz')
      AND verified.evidence_json->>'paid_at' IS NOT NULL
      AND verified.evidence_json->>'signature_timestamp' IS NOT NULL
      AND NULLIF(btrim(verified.payment_reference),'') IS NOT NULL
      AND verified.verified_at IS NOT NULL
      AND verified.evidence_url ~* '^https://[a-z0-9][a-z0-9.-]*(:[0-9]{1,5})?([/?#][^[:space:]]*)?
  ) l;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;

      AND NOT EXISTS (
        SELECT 1 FROM public.global_revenue_ledger duplicate
        WHERE duplicate.organization_id=p_organization_id
          AND duplicate.entry_type='receipt' AND duplicate.status='verified'
          AND lower(btrim(duplicate.payment_reference))=lower(btrim(verified.payment_reference))
          AND duplicate.id<>verified.id
      )
    ORDER BY verified.verified_at DESC LIMIT 100
  ) l;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;
