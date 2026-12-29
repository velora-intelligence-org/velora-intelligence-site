-- Allow authenticated workspace owners to create forecast/agreement/invoice ledger entries
-- without restoring shared service_role write access to the payment ledger.
CREATE OR REPLACE FUNCTION public.velora_record_manual_revenue(
  p_entry_type text,
  p_title text,
  p_amount numeric,
  p_currency_code text,
  p_counterparty_name text DEFAULT NULL,
  p_commission_rate numeric DEFAULT NULL,
  p_event_date date DEFAULT NULL,
  p_due_date date DEFAULT NULL,
  p_invoice_reference text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_status text;
  v_result jsonb;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'A signed-in workspace owner is required.' USING ERRCODE='42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.organizations o
    WHERE o.id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      AND o.owner_id=v_actor
  ) THEN
    RAISE EXCEPTION 'Workspace ownership verification failed.' USING ERRCODE='42501';
  END IF;

  IF p_entry_type NOT IN ('expected_commission','commission_agreement','invoice')
     OR p_entry_type IS NULL
     OR p_title IS NULL OR char_length(btrim(p_title))<2 OR char_length(btrim(p_title))>200
     OR p_amount IS NULL OR p_amount::text IN ('NaN','Infinity','-Infinity') OR p_amount<=0
     OR p_currency_code IS NULL OR p_currency_code !~ '^[A-Z]{3}$'
     OR (p_commission_rate IS NOT NULL AND (
       p_commission_rate::text IN ('NaN','Infinity','-Infinity')
       OR p_commission_rate<0 OR p_commission_rate>100
     ))
     OR (p_invoice_reference IS NOT NULL AND char_length(p_invoice_reference)>180)
  THEN
    RAISE EXCEPTION 'Invalid manual revenue entry.' USING ERRCODE='22023';
  END IF;

  v_status := CASE p_entry_type
    WHEN 'invoice' THEN 'issued'
    WHEN 'commission_agreement' THEN 'agreed'
    ELSE 'forecast'
  END;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,entry_type,title,counterparty_name,amount,currency_code,
    commission_rate,status,event_date,due_date,invoice_reference,payment_reference,
    evidence_url,evidence_notes,notes,verified_at,verified_by,store_order_id
  ) VALUES (
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,v_actor,p_entry_type,btrim(p_title),
    NULLIF(btrim(COALESCE(p_counterparty_name,'')),''),p_amount,p_currency_code,
    p_commission_rate,v_status,COALESCE(p_event_date,current_date),p_due_date,
    NULLIF(btrim(COALESCE(p_invoice_reference,'')),''),NULL,NULL,NULL,
    NULLIF(btrim(COALESCE(p_notes,'')),''),NULL,NULL,NULL
  )
  RETURNING jsonb_build_object(
    'id',id,'entry_type',entry_type,'title',title,'amount',amount,
    'currency_code',currency_code,'status',status,'payment_reference',payment_reference,
    'evidence_url',evidence_url,'verified_at',verified_at
  ) INTO v_result;

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.velora_record_manual_revenue(
  text,text,numeric,text,text,numeric,date,date,text,text
) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.velora_record_manual_revenue(
  text,text,numeric,text,text,numeric,date,date,text,text
) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_record_manual_revenue(
  text,text,numeric,text,text,numeric,date,date,text,text
) TO authenticated;

-- Read-only dashboard access is also owner-authenticated; the shared service_role
-- intentionally has no SELECT privilege on the revenue ledger after PR #220.
CREATE OR REPLACE FUNCTION public.velora_list_verified_revenue_receipts()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_result jsonb;
BEGIN
  IF v_actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.organizations o
    WHERE o.id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      AND o.owner_id=v_actor
  ) THEN
    RAISE EXCEPTION 'Workspace ownership verification failed.' USING ERRCODE='42501';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id',l.id,'amount',l.amount,'currency_code',l.currency_code,
        'payment_reference',l.payment_reference,'evidence_url',l.evidence_url,
        'verified_at',l.verified_at,'title',l.title
      ) ORDER BY l.verified_at DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM (
    SELECT id,amount,currency_code,payment_reference,evidence_url,verified_at,title
    FROM public.global_revenue_ledger
    WHERE organization_id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      AND entry_type='receipt' AND status='verified'
    ORDER BY verified_at DESC
    LIMIT 100
  ) l;

  RETURN v_result;
END;
$function$;

ALTER FUNCTION public.velora_list_verified_revenue_receipts() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.velora_list_verified_revenue_receipts() FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.velora_list_verified_revenue_receipts() TO authenticated;
