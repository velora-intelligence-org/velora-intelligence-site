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
    FROM public.global_revenue_ledger r
    WHERE r.organization_id=p_organization_id
      AND r.entry_type='receipt' AND r.status='verified'
      AND NULLIF(btrim(r.payment_reference),'') IS NOT NULL
      AND r.verified_at IS NOT NULL
      AND r.evidence_url ~* '^https://[a-z0-9][a-z0-9.-]*(:[0-9]{1,5})?([/?#][^[:space:]]*)?$'
      AND NOT EXISTS (
        SELECT 1 FROM public.global_revenue_ledger duplicate
        WHERE duplicate.organization_id=r.organization_id
          AND duplicate.entry_type='receipt' AND duplicate.status='verified'
          AND lower(btrim(duplicate.payment_reference))=lower(btrim(r.payment_reference))
          AND duplicate.id<>r.id
      )
    ORDER BY r.verified_at DESC LIMIT 100
  ) l;
  RETURN v_result;
END;
$function$;
ALTER FUNCTION public.velora_list_verified_revenue_receipts(uuid) OWNER TO velora_manual_revenue_executor;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts(uuid) TO authenticated;
