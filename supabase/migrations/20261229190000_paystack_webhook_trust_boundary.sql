BEGIN;

-- The verifier is a NOLOGIN execution identity. No application role is a member of it.
DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='velora_paystack_verifier') THEN
    CREATE ROLE velora_paystack_verifier NOLOGIN NOINHERIT NOBYPASSRLS;
  END IF;
END
$role$;

ALTER ROLE velora_paystack_verifier NOLOGIN NOINHERIT BYPASSRLS;
GRANT USAGE ON SCHEMA public, private, extensions, auth TO velora_paystack_verifier;
GRANT CREATE ON SCHEMA private TO velora_paystack_verifier;

CREATE TABLE IF NOT EXISTS private.paystack_webhook_secret_registry (
  secret_name text PRIMARY KEY,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

CREATE TABLE IF NOT EXISTS private.paystack_webhook_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  payload_sha256 text NOT NULL UNIQUE,
  transaction_id text UNIQUE,
  order_id uuid,
  reference text,
  amount_minor bigint,
  currency_code text,
  signature_timestamp timestamptz,
  outcome text NOT NULL CHECK (outcome IN ('processed','duplicate','manual_review','ignored')),
  reason text,
  received_at timestamptz NOT NULL DEFAULT now(),
  processed_at timestamptz
);

REVOKE ALL ON private.paystack_webhook_secret_registry FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON private.paystack_webhook_events FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON private.paystack_webhook_secret_registry TO velora_paystack_verifier;
GRANT SELECT, INSERT, UPDATE ON private.paystack_webhook_events TO velora_paystack_verifier;

-- This filtered view exposes only explicitly registered LIVE webhook-signing secrets.
-- It never exposes API keys, Shopify tokens, scheduler secrets, or test-mode secrets.
CREATE OR REPLACE VIEW private.velora_paystack_live_webhook_secrets
WITH (security_barrier=true) AS
SELECT d.decrypted_secret
FROM vault.decrypted_secrets AS d
JOIN private.paystack_webhook_secret_registry AS r
  ON r.secret_name=d.name
WHERE r.active=true
  AND (
    (r.secret_name IN ('VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET','VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_OLD','VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_NEXT') AND left(d.decrypted_secret,6)='whsec_')
    OR (r.secret_name='VELORA_PAYSTACK_LIVE_API_SECRET_LEGACY' AND left(d.decrypted_secret,8)='sk_live_')
  );

ALTER VIEW private.velora_paystack_live_webhook_secrets OWNER TO postgres;
REVOKE ALL ON private.velora_paystack_live_webhook_secrets FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON private.velora_paystack_live_webhook_secrets TO velora_paystack_verifier;

-- Prevent ordinary Edge Functions (service_role) from reading or managing any Vault secret.
-- SECURITY DEFINER database routines owned by postgres (e.g. Shopify OAuth and pg_cron)
-- continue to work without granting Vault access to the shared service_role credential.
REVOKE USAGE ON SCHEMA vault FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON vault.decrypted_secrets FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA vault FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON ALL TABLES IN SCHEMA vault FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION private.constant_time_bytea_equal(p_left bytea,p_right bytea)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
STRICT
SET search_path=''
AS $function$
DECLARE
  i integer;
  difference integer := 0;
BEGIN
  IF pg_catalog.length(p_left) <> pg_catalog.length(p_right) THEN
    RETURN false;
  END IF;
  IF pg_catalog.length(p_left)=0 THEN
    RETURN true;
  END IF;
  FOR i IN 0..pg_catalog.length(p_left)-1 LOOP
    difference := difference | (pg_catalog.get_byte(p_left,i) # pg_catalog.get_byte(p_right,i));
  END LOOP;
  RETURN difference=0;
END;
$function$;

REVOKE ALL ON FUNCTION private.constant_time_bytea_equal(bytea,bytea) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.constant_time_bytea_equal(bytea,bytea) TO velora_paystack_verifier;

-- The secret is imported from the existing Edge Function environment by an owner-only
-- one-time endpoint. The value is never returned from this function or stored in source.
CREATE OR REPLACE FUNCTION public.velora_register_paystack_webhook_secret(
  p_secret text,
  p_secret_name text DEFAULT 'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_secret_id uuid;
  v_owner_id uuid;
BEGIN
  SELECT o.owner_id INTO v_owner_id
  FROM public.organizations AS o
  WHERE o.id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid;

  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM v_owner_id THEN
    RAISE EXCEPTION 'Only the workspace owner can register the Paystack webhook signing secret.';
  END IF;

  IF p_secret_name NOT IN (
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET',
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_OLD',
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_NEXT',
    'VELORA_PAYSTACK_LIVE_API_SECRET_LEGACY'
  ) THEN
    RAISE EXCEPTION 'Unsupported Paystack live webhook secret name.';
  END IF;

  IF p_secret IS NULL OR length(p_secret)<30 OR left(p_secret,6)<>'whsec_' OR p_secret ~ '\s' THEN
    RAISE EXCEPTION 'A valid Paystack live webhook signing secret is required.';
  END IF;

  IF EXISTS (SELECT 1 FROM vault.decrypted_secrets WHERE name=p_secret_name)
     OR EXISTS (SELECT 1 FROM private.paystack_webhook_secret_registry WHERE secret_name=p_secret_name) THEN
    RAISE EXCEPTION 'That Paystack webhook secret name is already registered; rotation requires a new name.';
  END IF;

  SELECT s.id INTO v_secret_id
  FROM vault.create_secret(p_secret,p_secret_name,'Velora live Paystack webhook signing secret',NULL) AS s;

  INSERT INTO private.paystack_webhook_secret_registry(secret_name,active)
  VALUES(p_secret_name,true);

  RETURN jsonb_build_object('ok',true,'secret_name',p_secret_name,'secret_id',v_secret_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_register_paystack_webhook_secret(text,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.velora_register_paystack_webhook_secret(text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.velora_retire_paystack_webhook_secret(p_secret_name text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_owner_id uuid;
  v_rows integer;
BEGIN
  SELECT o.owner_id INTO v_owner_id
  FROM public.organizations AS o
  WHERE o.id='fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid;
  IF auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM v_owner_id THEN
    RAISE EXCEPTION 'Only the workspace owner can retire a Paystack webhook signing secret.';
  END IF;
  IF p_secret_name NOT IN (
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET',
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_OLD',
    'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_NEXT'
  ) THEN
    RAISE EXCEPTION 'Unsupported Paystack live webhook secret name.';
  END IF;
  UPDATE private.paystack_webhook_secret_registry
  SET active=false,retired_at=now()
  WHERE secret_name=p_secret_name AND active=true;
  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'Active Paystack webhook secret was not found.';
  END IF;
  RETURN jsonb_build_object('ok',true,'retired_secret_name',p_secret_name);
END;
$function$;

REVOKE ALL ON FUNCTION public.velora_retire_paystack_webhook_secret(text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.velora_retire_paystack_webhook_secret(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.guard_store_order_paid_transition()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $function$
BEGIN
  IF TG_OP='INSERT' AND NEW.status='paid' AND current_user<>'velora_paystack_verifier' THEN
    RAISE EXCEPTION 'A store order can only be created as paid by the trusted Paystack verifier.';
  END IF;

  IF TG_OP='UPDATE' THEN
    IF NEW.status='paid' AND OLD.status IS DISTINCT FROM 'paid'
       AND current_user<>'velora_paystack_verifier' THEN
      RAISE EXCEPTION 'Only the trusted Paystack verifier can mark a store order paid.';
    END IF;
    IF OLD.status='paid' AND current_user<>'velora_paystack_verifier' THEN
      RAISE EXCEPTION 'Paid store orders are immutable outside the trusted Paystack verifier.';
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS guard_store_order_paid_transition ON public.store_orders;
CREATE TRIGGER guard_store_order_paid_transition
BEFORE INSERT OR UPDATE ON public.store_orders
FOR EACH ROW EXECUTE FUNCTION public.guard_store_order_paid_transition();

CREATE OR REPLACE FUNCTION public.guard_global_revenue_verification()
RETURNS trigger
LANGUAGE plpgsql
SET search_path=''
AS $function$
BEGIN
  IF TG_OP='UPDATE' AND OLD.entry_type='receipt' AND OLD.status='verified'
     AND current_user<>'velora_paystack_verifier' THEN
    RAISE EXCEPTION 'Verified provider receipts are immutable outside the trusted Paystack verifier.';
  END IF;

  IF TG_OP='UPDATE' AND OLD.status='verified' AND OLD.entry_type<>'receipt'
     AND NOT private.is_org_member(NEW.organization_id,ARRAY['owner','admin']) THEN
    RAISE EXCEPTION 'Only workspace owners or admins can update verified revenue entries.';
  END IF;

  IF NEW.entry_type='receipt' AND NEW.status='verified' THEN
    IF current_user<>'velora_paystack_verifier' THEN
      RAISE EXCEPTION 'Receipt verification must be performed by the trusted Paystack webhook verifier.';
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

REVOKE INSERT,UPDATE,DELETE ON public.global_revenue_ledger FROM service_role;

-- The core routine executes as the NOLOGIN verifier role. The public RPC below is
-- an invoker wrapper so auth.role() continues to reflect the calling service_role JWT.
CREATE OR REPLACE FUNCTION private.velora_process_paystack_webhook_core(
  p_raw_body_base64 text,
  p_signature text,
  p_legacy_signature text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path=''
AS $function$
DECLARE
  v_raw_body bytea;
  v_payload jsonb;
  v_data jsonb;
  v_event text;
  v_timestamp_text text;
  v_timestamp bigint;
  v_part text;
  v_equal integer;
  v_key text;
  v_value text;
  v_colon integer;
  v_key_id text;
  v_sig_hex text;
  v_signatures text[] := ARRAY[]::text[];
  v_secret text;
  v_secret_count integer := 0;
  v_expected bytea;
  v_received bytea;
  v_signature_valid boolean := false;
  v_legacy_signature text;
  v_reference text;
  v_transaction_id text;
  v_amount_minor bigint;
  v_currency text;
  v_order_id uuid;
  v_customer_email text;
  v_product_slug text;
  v_payload_hash text;
  v_order record;
  v_paid_at timestamptz;
  v_event_id uuid;
  v_rows integer;
  v_existing record;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RETURN jsonb_build_object('ok',false,'http_status',403,'code','service_role_required');
  END IF;

  IF p_raw_body_base64 IS NULL OR length(p_raw_body_base64)>200000
     OR coalesce(length(p_signature),0)>4096 OR coalesce(length(p_legacy_signature),0)>256
     OR (coalesce(p_signature,'')='' AND coalesce(p_legacy_signature,'')='') THEN
    RETURN jsonb_build_object('ok',false,'http_status',400,'code','invalid_webhook_input');
  END IF;

  BEGIN
    v_raw_body:=decode(p_raw_body_base64,'base64');
    IF length(v_raw_body)=0 OR length(v_raw_body)>100000 THEN
      RETURN jsonb_build_object('ok',false,'http_status',400,'code','invalid_body_size');
    END IF;
    v_payload:=convert_from(v_raw_body,'UTF8')::jsonb;
  EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('ok',false,'http_status',400,'code','invalid_raw_json');
  END;

  IF coalesce(p_signature,'')<>'' THEN
  FOR v_part IN
    SELECT btrim(part) FROM regexp_split_to_table(p_signature,',') AS parts(part)
  LOOP
    v_equal:=strpos(v_part,'=');
    IF v_equal<2 THEN CONTINUE; END IF;
    v_key:=btrim(substr(v_part,1,v_equal-1));
    v_value:=btrim(substr(v_part,v_equal+1));

    IF v_key='t' THEN
      IF v_timestamp_text IS NOT NULL OR v_value !~ '^[0-9]{10,}$' THEN
        RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_signature_header');
      END IF;
      v_timestamp_text:=v_value;
    ELSIF v_key='v1' THEN
      v_colon:=strpos(v_value,':');
      IF v_colon>1 THEN
        v_key_id:=substr(v_value,1,v_colon-1);
        v_sig_hex:=substr(v_value,v_colon+1);
        IF v_key_id ~ '^whk_[A-Za-z0-9_-]+$' AND v_sig_hex ~* '^[0-9a-f]{128} THEN
          v_signatures:=array_append(v_signatures,v_sig_hex);
        END IF;
      END IF;
    END IF;
  END LOOP;
  END IF;

  IF p_legacy_signature IS NOT NULL AND p_legacy_signature !~* '^[0-9a-f]{128}

  SELECT count(*) INTO v_secret_count
  FROM private.velora_paystack_live_webhook_secrets;
  IF v_secret_count=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',503,'code','webhook_signing_secret_not_configured');
  END IF;

  FOR v_secret IN
    SELECT decrypted_secret FROM private.velora_paystack_live_webhook_secrets
  LOOP
    IF left(v_secret,6)='whsec_' AND cardinality(v_signatures)>0 THEN
      v_expected:=extensions.hmac(
        convert_to(v_timestamp_text||'.','UTF8')||v_raw_body,
        convert_to(v_secret,'UTF8'),
        'sha512'
      );
      FOREACH v_sig_hex IN ARRAY v_signatures LOOP
        v_received:=decode(lower(v_sig_hex),'hex');
        IF private.constant_time_bytea_equal(v_expected,v_received) THEN
          v_signature_valid:=true;
          EXIT;
        END IF;
      END LOOP;
    ELSIF left(v_secret,8)='sk_live_' AND p_legacy_signature IS NOT NULL THEN
      v_expected:=extensions.hmac(v_raw_body,convert_to(v_secret,'UTF8'),'sha512');
      v_received:=decode(lower(p_legacy_signature),'hex');
      v_signature_valid:=private.constant_time_bytea_equal(v_expected,v_received);
    END IF;
    IF v_signature_valid THEN EXIT; END IF;
  END LOOP;

  IF NOT v_signature_valid THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_signature');
  END IF;

  v_event:=v_payload->>'event';
  IF v_event IS DISTINCT FROM 'charge.success' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'ignored',true,'reason','unsupported_event');
  END IF;

  v_data:=v_payload->'data';
  v_reference:=v_data->>'reference';
  v_transaction_id:=v_data->>'id';
  IF v_reference IS NULL OR v_reference !~ '^VELORA-[A-F0-9]{32}$'
     OR v_transaction_id IS NULL OR v_transaction_id !~ '^[0-9]+$'
     OR coalesce(v_data->>'status','')<>'success'
     OR coalesce(v_data->>'domain','')<>'live'
     OR coalesce(v_data->>'currency','')<>'NGN'
     OR coalesce(v_data->>'amount','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_not_eligible_for_live_revenue');
  END IF;

  v_amount_minor:=(v_data->>'amount')::bigint;
  v_currency:=v_data->>'currency';
  BEGIN
    v_order_id:=(v_data#>>'{metadata,order_id}')::uuid;
  EXCEPTION WHEN OTHERS THEN
    v_order_id:=NULL;
  END;
  v_customer_email:=lower(btrim(coalesce(v_data#>>'{customer,email}','')));
  v_product_slug:=v_data#>>'{metadata,product_slug}';
  BEGIN
    v_paid_at:=coalesce(nullif(v_data->>'paid_at','')::timestamptz,now());
  EXCEPTION WHEN OTHERS THEN
    v_paid_at:=now();
  END;

  v_payload_hash:=encode(extensions.digest(v_raw_body,'sha256'),'hex');

  SELECT * INTO v_existing
  FROM private.paystack_webhook_events
  WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id
  FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'http_status',200,'received',true,
      'processed',v_existing.outcome IN ('processed','duplicate'),
      'already_processed',v_existing.outcome IN ('processed','duplicate'),
      'reason',coalesce(v_existing.reason,'duplicate_event')
    );
  END IF;

  IF v_order_id IS NULL THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_missing_order_id',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_missing_order_id');
  END IF;

  SELECT o.id,o.user_id,o.customer_email,o.amount_kobo,o.currency_code,o.paystack_reference,o.status,
         p.slug AS product_slug,p.product_type
  INTO v_order
  FROM public.store_orders AS o
  JOIN public.store_products AS p ON p.id=o.product_id
  WHERE o.id=v_order_id AND o.paystack_reference=v_reference
  FOR UPDATE OF o;

  IF NOT FOUND THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_not_found',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_not_found');
  END IF;

  IF lower(btrim(v_order.customer_email)) IS DISTINCT FROM v_customer_email
     OR v_order.amount_kobo IS DISTINCT FROM v_amount_minor
     OR v_order.currency_code IS DISTINCT FROM v_currency
     OR v_order.product_slug IS DISTINCT FROM v_product_slug THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_fields_mismatch',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_fields_mismatch');
  END IF;

  IF v_order.status='paid' THEN
    IF EXISTS (
      SELECT 1 FROM public.global_revenue_ledger AS l
      WHERE l.store_order_id=v_order.id
        AND l.entry_type='receipt'
        AND l.status='verified'
        AND l.payment_reference=v_reference
        AND l.amount=(v_amount_minor::numeric/100)
        AND l.currency_code=v_currency
        AND pg_input_is_valid(l.evidence_notes,'jsonb')
        AND (l.evidence_notes::jsonb->>'transaction_id')=v_transaction_id
    ) THEN
      INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
      VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'duplicate','order_already_reconciled',now())
      ON CONFLICT DO NOTHING;
      RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'already_processed',true);
    END IF;

    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','paid_order_missing_matching_receipt',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','paid_order_missing_matching_receipt');
  END IF;

  IF v_order.status<>'pending' THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','order_not_pending',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','order_not_pending');
  END IF;

  INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome)
  VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'processed')
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_event_id;

  IF v_event_id IS NULL THEN
    SELECT * INTO v_existing FROM private.paystack_webhook_events
    WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',coalesce(v_existing.outcome='processed',false),'already_processed',coalesce(v_existing.outcome='processed',false));
  END IF;

  UPDATE public.store_orders
  SET status='paid',paid_at=v_paid_at,updated_at=now()
  WHERE id=v_order.id AND status='pending';

  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'Store order paid transition did not update exactly one pending order.';
  END IF;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,
    event_date,payment_reference,evidence_notes,verified_at,verified_by,updated_at
  )
  VALUES(
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,v_order.id,'receipt','Velora Store order payment',
    v_amount_minor::numeric/100,v_currency,'verified',v_paid_at::date,v_reference,
    jsonb_build_object(
      'provider','Paystack',
      'verification','paystack_webhook_signature',
      'paystack_domain','live',
      'transaction_id',v_transaction_id,
      'channel',v_data->>'channel',
      'paid_at',v_paid_at,
      'signature_timestamp',to_timestamp(v_timestamp),
      'payload_sha256',v_payload_hash
    )::text,
    v_paid_at,NULL,now()
  )
  ON CONFLICT (organization_id,store_order_id) DO NOTHING;

  IF NOT EXISTS (
    SELECT 1 FROM public.global_revenue_ledger AS l
    WHERE l.store_order_id=v_order.id
      AND l.entry_type='receipt'
      AND l.status='verified'
      AND l.payment_reference=v_reference
      AND l.amount=(v_amount_minor::numeric/100)
      AND l.currency_code=v_currency
      AND pg_input_is_valid(l.evidence_notes,'jsonb')
      AND (l.evidence_notes::jsonb->>'transaction_id')=v_transaction_id
  ) THEN
    RAISE EXCEPTION 'Verified Paystack receipt could not be reconciled to the store order.';
  END IF;

  INSERT INTO public.store_order_fulfilments(
    order_id,user_id,fulfilment_type,delivery_status,delivery_summary,updated_at
  )
  VALUES(
    v_order.id,v_order.user_id,
    CASE WHEN v_order.product_type='digital' THEN 'digital' ELSE 'service' END,
    'not_started','Payment confirmed by Paystack signed webhook. Awaiting manual fulfilment.',now()
  )
  ON CONFLICT (order_id) DO NOTHING;

  UPDATE private.paystack_webhook_events
  SET processed_at=now(),outcome='processed'
  WHERE id=v_event_id;

  RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'paid',true,'reference',v_reference);
END;
$function$;

ALTER FUNCTION private.velora_process_paystack_webhook_core(text,text) OWNER TO velora_paystack_verifier;
REVOKE CREATE ON SCHEMA private FROM velora_paystack_verifier;

GRANT SELECT ON public.store_orders,public.store_products,public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT UPDATE(status,paid_at,updated_at) ON public.store_orders TO velora_paystack_verifier;
GRANT INSERT ON public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.hmac(bytea,bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.digest(bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION auth.role() TO velora_paystack_verifier;
GRANT USAGE ON SCHEMA private TO service_role;

REVOKE ALL ON FUNCTION private.velora_process_paystack_webhook_core(text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.velora_process_paystack_webhook_core(text,text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.velora_process_paystack_webhook(
  p_raw_body_base64 text,
  p_signature text,
  p_legacy_signature text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path=''
AS $function$
  SELECT private.velora_process_paystack_webhook_core(p_raw_body_base64,p_signature,p_legacy_signature);
$function$;

REVOKE ALL ON FUNCTION public.velora_process_paystack_webhook(text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_process_paystack_webhook(text,text,text) TO service_role;

-- Only the database verifier role can write verified receipts or mark orders paid.
REVOKE UPDATE ON public.store_orders FROM authenticated;
-- service_role retains its existing order update privilege for pending->failed initialization
-- failures; the trigger above blocks paid transitions and all updates to paid orders.

COMMIT;
 THEN
          v_signatures:=array_append(v_signatures,v_sig_hex);
        END IF;
      END IF;
    END IF;
  END LOOP;

  IF v_timestamp_text IS NULL OR cardinality(v_signatures)=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_missing');
  END IF;

  v_timestamp:=v_timestamp_text::bigint;
  IF abs(extract(epoch FROM clock_timestamp())::bigint-v_timestamp)>300 THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_timestamp_out_of_window');
  END IF;

  SELECT count(*) INTO v_secret_count
  FROM private.velora_paystack_live_webhook_secrets;
  IF v_secret_count=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',503,'code','webhook_signing_secret_not_configured');
  END IF;

  FOR v_secret IN
    SELECT decrypted_secret FROM private.velora_paystack_live_webhook_secrets
  LOOP
    v_expected:=extensions.hmac(
      convert_to(v_timestamp_text||'.','UTF8')||v_raw_body,
      convert_to(v_secret,'UTF8'),
      'sha512'
    );
    FOREACH v_sig_hex IN ARRAY v_signatures LOOP
      v_received:=decode(v_sig_hex,'hex');
      IF private.constant_time_bytea_equal(v_expected,v_received) THEN
        v_signature_valid:=true;
        EXIT;
      END IF;
    END LOOP;
    IF v_signature_valid THEN EXIT; END IF;
  END LOOP;

  IF NOT v_signature_valid THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_signature');
  END IF;

  v_event:=v_payload->>'event';
  IF v_event IS DISTINCT FROM 'charge.success' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'ignored',true,'reason','unsupported_event');
  END IF;

  v_data:=v_payload->'data';
  v_reference:=v_data->>'reference';
  v_transaction_id:=v_data->>'id';
  IF v_reference IS NULL OR v_reference !~ '^VELORA-[A-F0-9]{32}$'
     OR v_transaction_id IS NULL OR v_transaction_id !~ '^[0-9]+$'
     OR coalesce(v_data->>'status','')<>'success'
     OR coalesce(v_data->>'domain','')<>'live'
     OR coalesce(v_data->>'currency','')<>'NGN'
     OR coalesce(v_data->>'amount','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_not_eligible_for_live_revenue');
  END IF;

  v_amount_minor:=(v_data->>'amount')::bigint;
  v_currency:=v_data->>'currency';
  BEGIN
    v_order_id:=(v_data#>>'{metadata,order_id}')::uuid;
  EXCEPTION WHEN OTHERS THEN
    v_order_id:=NULL;
  END;
  v_customer_email:=lower(btrim(coalesce(v_data#>>'{customer,email}','')));
  v_product_slug:=v_data#>>'{metadata,product_slug}';
  BEGIN
    v_paid_at:=coalesce(nullif(v_data->>'paid_at','')::timestamptz,now());
  EXCEPTION WHEN OTHERS THEN
    v_paid_at:=now();
  END;

  v_payload_hash:=encode(extensions.digest(v_raw_body,'sha256'),'hex');

  IF v_order_id IS NULL THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_missing_order_id',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_missing_order_id');
  END IF;

  SELECT o.id,o.user_id,o.customer_email,o.amount_kobo,o.currency_code,o.paystack_reference,o.status,
         p.slug AS product_slug,p.product_type
  INTO v_order
  FROM public.store_orders AS o
  JOIN public.store_products AS p ON p.id=o.product_id
  WHERE o.id=v_order_id AND o.paystack_reference=v_reference
  FOR UPDATE OF o;

  IF NOT FOUND THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_not_found',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_not_found');
  END IF;

  IF lower(btrim(v_order.customer_email)) IS DISTINCT FROM v_customer_email
     OR v_order.amount_kobo IS DISTINCT FROM v_amount_minor
     OR v_order.currency_code IS DISTINCT FROM v_currency
     OR v_order.product_slug IS DISTINCT FROM v_product_slug THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_fields_mismatch',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_fields_mismatch');
  END IF;

  SELECT * INTO v_existing
  FROM private.paystack_webhook_events
  WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id
  FOR UPDATE;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'http_status',200,'received',true,
      'processed',v_existing.outcome='processed',
      'already_processed',v_existing.outcome='processed',
      'reason',coalesce(v_existing.reason,'duplicate_event')
    );
  END IF;

  IF v_order.status='paid' THEN
    IF EXISTS (
      SELECT 1 FROM public.global_revenue_ledger AS l
      WHERE l.store_order_id=v_order.id
        AND l.entry_type='receipt'
        AND l.status='verified'
        AND l.payment_reference=v_reference
        AND l.amount=(v_amount_minor::numeric/100)
        AND l.currency_code=v_currency
    ) THEN
      INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
      VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'duplicate','order_already_reconciled',now())
      ON CONFLICT DO NOTHING;
      RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'already_processed',true);
    END IF;

    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','paid_order_missing_matching_receipt',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','paid_order_missing_matching_receipt');
  END IF;

  IF v_order.status<>'pending' THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','order_not_pending',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','order_not_pending');
  END IF;

  INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome)
  VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'processed')
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_event_id;

  IF v_event_id IS NULL THEN
    SELECT * INTO v_existing FROM private.paystack_webhook_events
    WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',coalesce(v_existing.outcome='processed',false),'already_processed',coalesce(v_existing.outcome='processed',false));
  END IF;

  UPDATE public.store_orders
  SET status='paid',paid_at=v_paid_at,updated_at=now()
  WHERE id=v_order.id AND status='pending';

  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'Store order paid transition did not update exactly one pending order.';
  END IF;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,
    event_date,payment_reference,evidence_notes,verified_at,verified_by,updated_at
  )
  VALUES(
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,v_order.id,'receipt','Velora Store order payment',
    v_amount_minor::numeric/100,v_currency,'verified',v_paid_at::date,v_reference,
    jsonb_build_object(
      'provider','Paystack',
      'verification','paystack_webhook_signature',
      'paystack_domain','live',
      'transaction_id',v_transaction_id,
      'channel',v_data->>'channel',
      'paid_at',v_paid_at,
      'signature_timestamp',to_timestamp(v_timestamp),
      'payload_sha256',v_payload_hash
    )::text,
    v_paid_at,NULL,now()
  )
  ON CONFLICT (organization_id,store_order_id) DO NOTHING;

  IF NOT EXISTS (
    SELECT 1 FROM public.global_revenue_ledger AS l
    WHERE l.store_order_id=v_order.id
      AND l.entry_type='receipt'
      AND l.status='verified'
      AND l.payment_reference=v_reference
      AND l.amount=(v_amount_minor::numeric/100)
      AND l.currency_code=v_currency
  ) THEN
    RAISE EXCEPTION 'Verified Paystack receipt could not be reconciled to the store order.';
  END IF;

  INSERT INTO public.store_order_fulfilments(
    order_id,user_id,fulfilment_type,delivery_status,delivery_summary,updated_at
  )
  VALUES(
    v_order.id,v_order.user_id,
    CASE WHEN v_order.product_type='digital' THEN 'digital' ELSE 'service' END,
    'not_started','Payment confirmed by Paystack signed webhook. Awaiting manual fulfilment.',now()
  )
  ON CONFLICT (order_id) DO NOTHING;

  UPDATE private.paystack_webhook_events
  SET processed_at=now(),outcome='processed'
  WHERE id=v_event_id;

  RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'paid',true,'reference',v_reference);
END;
$function$;

ALTER FUNCTION private.velora_process_paystack_webhook_core(text,text) OWNER TO velora_paystack_verifier;
REVOKE CREATE ON SCHEMA private FROM velora_paystack_verifier;

GRANT SELECT ON public.store_orders,public.store_products,public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT UPDATE(status,paid_at,updated_at) ON public.store_orders TO velora_paystack_verifier;
GRANT INSERT ON public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.hmac(bytea,bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.digest(bytea,text) TO velora_paystack_verifier;

REVOKE ALL ON FUNCTION private.velora_process_paystack_webhook_core(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.velora_process_paystack_webhook_core(text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.velora_process_paystack_webhook(
  p_raw_body_base64 text,
  p_signature text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path=''
AS $function$
  SELECT private.velora_process_paystack_webhook_core(p_raw_body_base64,p_signature);
$function$;

REVOKE ALL ON FUNCTION public.velora_process_paystack_webhook(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_process_paystack_webhook(text,text) TO service_role;

-- Only the database verifier role can write verified receipts or mark orders paid.
REVOKE UPDATE ON public.store_orders FROM authenticated;
-- service_role retains its existing order update privilege for pending->failed initialization
-- failures; the trigger above blocks paid transitions and all updates to paid orders.

COMMIT;
 THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_legacy_signature');
  END IF;

  IF cardinality(v_signatures)=0 AND p_legacy_signature IS NULL THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_missing');
  END IF;

  IF cardinality(v_signatures)>0 THEN
    IF v_timestamp_text IS NULL THEN
      RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_timestamp_missing');
    END IF;
    v_timestamp:=v_timestamp_text::bigint;
    IF abs(extract(epoch FROM clock_timestamp())::bigint-v_timestamp)>300 THEN
      RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_timestamp_out_of_window');
    END IF;
  END IF;

  SELECT count(*) INTO v_secret_count
  FROM private.velora_paystack_live_webhook_secrets;
  IF v_secret_count=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',503,'code','webhook_signing_secret_not_configured');
  END IF;

  FOR v_secret IN
    SELECT decrypted_secret FROM private.velora_paystack_live_webhook_secrets
  LOOP
    v_expected:=extensions.hmac(
      convert_to(v_timestamp_text||'.','UTF8')||v_raw_body,
      convert_to(v_secret,'UTF8'),
      'sha512'
    );
    FOREACH v_sig_hex IN ARRAY v_signatures LOOP
      v_received:=decode(lower(v_sig_hex),'hex');
      IF private.constant_time_bytea_equal(v_expected,v_received) THEN
        v_signature_valid:=true;
        EXIT;
      END IF;
    END LOOP;
    IF v_signature_valid THEN EXIT; END IF;
  END LOOP;

  IF NOT v_signature_valid THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_signature');
  END IF;

  v_event:=v_payload->>'event';
  IF v_event IS DISTINCT FROM 'charge.success' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'ignored',true,'reason','unsupported_event');
  END IF;

  v_data:=v_payload->'data';
  v_reference:=v_data->>'reference';
  v_transaction_id:=v_data->>'id';
  IF v_reference IS NULL OR v_reference !~ '^VELORA-[A-F0-9]{32}$'
     OR v_transaction_id IS NULL OR v_transaction_id !~ '^[0-9]+$'
     OR coalesce(v_data->>'status','')<>'success'
     OR coalesce(v_data->>'domain','')<>'live'
     OR coalesce(v_data->>'currency','')<>'NGN'
     OR coalesce(v_data->>'amount','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_not_eligible_for_live_revenue');
  END IF;

  v_amount_minor:=(v_data->>'amount')::bigint;
  v_currency:=v_data->>'currency';
  BEGIN
    v_order_id:=(v_data#>>'{metadata,order_id}')::uuid;
  EXCEPTION WHEN OTHERS THEN
    v_order_id:=NULL;
  END;
  v_customer_email:=lower(btrim(coalesce(v_data#>>'{customer,email}','')));
  v_product_slug:=v_data#>>'{metadata,product_slug}';
  BEGIN
    v_paid_at:=coalesce(nullif(v_data->>'paid_at','')::timestamptz,now());
  EXCEPTION WHEN OTHERS THEN
    v_paid_at:=now();
  END;

  v_payload_hash:=encode(extensions.digest(v_raw_body,'sha256'),'hex');

  SELECT * INTO v_existing
  FROM private.paystack_webhook_events
  WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id
  FOR UPDATE;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'http_status',200,'received',true,
      'processed',v_existing.outcome IN ('processed','duplicate'),
      'already_processed',v_existing.outcome IN ('processed','duplicate'),
      'reason',coalesce(v_existing.reason,'duplicate_event')
    );
  END IF;

  IF v_order_id IS NULL THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_missing_order_id',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_missing_order_id');
  END IF;

  SELECT o.id,o.user_id,o.customer_email,o.amount_kobo,o.currency_code,o.paystack_reference,o.status,
         p.slug AS product_slug,p.product_type
  INTO v_order
  FROM public.store_orders AS o
  JOIN public.store_products AS p ON p.id=o.product_id
  WHERE o.id=v_order_id AND o.paystack_reference=v_reference
  FOR UPDATE OF o;

  IF NOT FOUND THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_not_found',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_not_found');
  END IF;

  IF lower(btrim(v_order.customer_email)) IS DISTINCT FROM v_customer_email
     OR v_order.amount_kobo IS DISTINCT FROM v_amount_minor
     OR v_order.currency_code IS DISTINCT FROM v_currency
     OR v_order.product_slug IS DISTINCT FROM v_product_slug THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_fields_mismatch',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_fields_mismatch');
  END IF;

  IF v_order.status='paid' THEN
    IF EXISTS (
      SELECT 1 FROM public.global_revenue_ledger AS l
      WHERE l.store_order_id=v_order.id
        AND l.entry_type='receipt'
        AND l.status='verified'
        AND l.payment_reference=v_reference
        AND l.amount=(v_amount_minor::numeric/100)
        AND l.currency_code=v_currency
        AND pg_input_is_valid(l.evidence_notes,'jsonb')
        AND (l.evidence_notes::jsonb->>'transaction_id')=v_transaction_id
    ) THEN
      INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
      VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'duplicate','order_already_reconciled',now())
      ON CONFLICT DO NOTHING;
      RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'already_processed',true);
    END IF;

    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','paid_order_missing_matching_receipt',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','paid_order_missing_matching_receipt');
  END IF;

  IF v_order.status<>'pending' THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','order_not_pending',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','order_not_pending');
  END IF;

  INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome)
  VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'processed')
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_event_id;

  IF v_event_id IS NULL THEN
    SELECT * INTO v_existing FROM private.paystack_webhook_events
    WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',coalesce(v_existing.outcome='processed',false),'already_processed',coalesce(v_existing.outcome='processed',false));
  END IF;

  UPDATE public.store_orders
  SET status='paid',paid_at=v_paid_at,updated_at=now()
  WHERE id=v_order.id AND status='pending';

  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'Store order paid transition did not update exactly one pending order.';
  END IF;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,
    event_date,payment_reference,evidence_notes,verified_at,verified_by,updated_at
  )
  VALUES(
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,v_order.id,'receipt','Velora Store order payment',
    v_amount_minor::numeric/100,v_currency,'verified',v_paid_at::date,v_reference,
    jsonb_build_object(
      'provider','Paystack',
      'verification','paystack_webhook_signature',
      'paystack_domain','live',
      'transaction_id',v_transaction_id,
      'channel',v_data->>'channel',
      'paid_at',v_paid_at,
      'signature_timestamp',to_timestamp(v_timestamp),
      'payload_sha256',v_payload_hash
    )::text,
    v_paid_at,NULL,now()
  )
  ON CONFLICT (organization_id,store_order_id) DO NOTHING;

  IF NOT EXISTS (
    SELECT 1 FROM public.global_revenue_ledger AS l
    WHERE l.store_order_id=v_order.id
      AND l.entry_type='receipt'
      AND l.status='verified'
      AND l.payment_reference=v_reference
      AND l.amount=(v_amount_minor::numeric/100)
      AND l.currency_code=v_currency
      AND pg_input_is_valid(l.evidence_notes,'jsonb')
      AND (l.evidence_notes::jsonb->>'transaction_id')=v_transaction_id
  ) THEN
    RAISE EXCEPTION 'Verified Paystack receipt could not be reconciled to the store order.';
  END IF;

  INSERT INTO public.store_order_fulfilments(
    order_id,user_id,fulfilment_type,delivery_status,delivery_summary,updated_at
  )
  VALUES(
    v_order.id,v_order.user_id,
    CASE WHEN v_order.product_type='digital' THEN 'digital' ELSE 'service' END,
    'not_started','Payment confirmed by Paystack signed webhook. Awaiting manual fulfilment.',now()
  )
  ON CONFLICT (order_id) DO NOTHING;

  UPDATE private.paystack_webhook_events
  SET processed_at=now(),outcome='processed'
  WHERE id=v_event_id;

  RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'paid',true,'reference',v_reference);
END;
$function$;

ALTER FUNCTION private.velora_process_paystack_webhook_core(text,text) OWNER TO velora_paystack_verifier;
REVOKE CREATE ON SCHEMA private FROM velora_paystack_verifier;

GRANT SELECT ON public.store_orders,public.store_products,public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT UPDATE(status,paid_at,updated_at) ON public.store_orders TO velora_paystack_verifier;
GRANT INSERT ON public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.hmac(bytea,bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.digest(bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION auth.role() TO velora_paystack_verifier;
GRANT USAGE ON SCHEMA private TO service_role;

REVOKE ALL ON FUNCTION private.velora_process_paystack_webhook_core(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.velora_process_paystack_webhook_core(text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.velora_process_paystack_webhook(
  p_raw_body_base64 text,
  p_signature text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path=''
AS $function$
  SELECT private.velora_process_paystack_webhook_core(p_raw_body_base64,p_signature);
$function$;

REVOKE ALL ON FUNCTION public.velora_process_paystack_webhook(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_process_paystack_webhook(text,text) TO service_role;

-- Only the database verifier role can write verified receipts or mark orders paid.
REVOKE UPDATE ON public.store_orders FROM authenticated;
-- service_role retains its existing order update privilege for pending->failed initialization
-- failures; the trigger above blocks paid transitions and all updates to paid orders.

COMMIT;
 THEN
          v_signatures:=array_append(v_signatures,v_sig_hex);
        END IF;
      END IF;
    END IF;
  END LOOP;

  IF v_timestamp_text IS NULL OR cardinality(v_signatures)=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_missing');
  END IF;

  v_timestamp:=v_timestamp_text::bigint;
  IF abs(extract(epoch FROM clock_timestamp())::bigint-v_timestamp)>300 THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','signature_timestamp_out_of_window');
  END IF;

  SELECT count(*) INTO v_secret_count
  FROM private.velora_paystack_live_webhook_secrets;
  IF v_secret_count=0 THEN
    RETURN jsonb_build_object('ok',false,'http_status',503,'code','webhook_signing_secret_not_configured');
  END IF;

  FOR v_secret IN
    SELECT decrypted_secret FROM private.velora_paystack_live_webhook_secrets
  LOOP
    v_expected:=extensions.hmac(
      convert_to(v_timestamp_text||'.','UTF8')||v_raw_body,
      convert_to(v_secret,'UTF8'),
      'sha512'
    );
    FOREACH v_sig_hex IN ARRAY v_signatures LOOP
      v_received:=decode(v_sig_hex,'hex');
      IF private.constant_time_bytea_equal(v_expected,v_received) THEN
        v_signature_valid:=true;
        EXIT;
      END IF;
    END LOOP;
    IF v_signature_valid THEN EXIT; END IF;
  END LOOP;

  IF NOT v_signature_valid THEN
    RETURN jsonb_build_object('ok',false,'http_status',401,'code','invalid_signature');
  END IF;

  v_event:=v_payload->>'event';
  IF v_event IS DISTINCT FROM 'charge.success' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'ignored',true,'reason','unsupported_event');
  END IF;

  v_data:=v_payload->'data';
  v_reference:=v_data->>'reference';
  v_transaction_id:=v_data->>'id';
  IF v_reference IS NULL OR v_reference !~ '^VELORA-[A-F0-9]{32}$'
     OR v_transaction_id IS NULL OR v_transaction_id !~ '^[0-9]+$'
     OR coalesce(v_data->>'status','')<>'success'
     OR coalesce(v_data->>'domain','')<>'live'
     OR coalesce(v_data->>'currency','')<>'NGN'
     OR coalesce(v_data->>'amount','') !~ '^[0-9]+$' THEN
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_not_eligible_for_live_revenue');
  END IF;

  v_amount_minor:=(v_data->>'amount')::bigint;
  v_currency:=v_data->>'currency';
  BEGIN
    v_order_id:=(v_data#>>'{metadata,order_id}')::uuid;
  EXCEPTION WHEN OTHERS THEN
    v_order_id:=NULL;
  END;
  v_customer_email:=lower(btrim(coalesce(v_data#>>'{customer,email}','')));
  v_product_slug:=v_data#>>'{metadata,product_slug}';
  BEGIN
    v_paid_at:=coalesce(nullif(v_data->>'paid_at','')::timestamptz,now());
  EXCEPTION WHEN OTHERS THEN
    v_paid_at:=now();
  END;

  v_payload_hash:=encode(extensions.digest(v_raw_body,'sha256'),'hex');

  IF v_order_id IS NULL THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_missing_order_id',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_missing_order_id');
  END IF;

  SELECT o.id,o.user_id,o.customer_email,o.amount_kobo,o.currency_code,o.paystack_reference,o.status,
         p.slug AS product_slug,p.product_type
  INTO v_order
  FROM public.store_orders AS o
  JOIN public.store_products AS p ON p.id=o.product_id
  WHERE o.id=v_order_id AND o.paystack_reference=v_reference
  FOR UPDATE OF o;

  IF NOT FOUND THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order_id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_not_found',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_not_found');
  END IF;

  IF lower(btrim(v_order.customer_email)) IS DISTINCT FROM v_customer_email
     OR v_order.amount_kobo IS DISTINCT FROM v_amount_minor
     OR v_order.currency_code IS DISTINCT FROM v_currency
     OR v_order.product_slug IS DISTINCT FROM v_product_slug THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','signed_event_order_fields_mismatch',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','signed_event_order_fields_mismatch');
  END IF;

  SELECT * INTO v_existing
  FROM private.paystack_webhook_events
  WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id
  FOR UPDATE;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok',true,'http_status',200,'received',true,
      'processed',v_existing.outcome='processed',
      'already_processed',v_existing.outcome='processed',
      'reason',coalesce(v_existing.reason,'duplicate_event')
    );
  END IF;

  IF v_order.status='paid' THEN
    IF EXISTS (
      SELECT 1 FROM public.global_revenue_ledger AS l
      WHERE l.store_order_id=v_order.id
        AND l.entry_type='receipt'
        AND l.status='verified'
        AND l.payment_reference=v_reference
        AND l.amount=(v_amount_minor::numeric/100)
        AND l.currency_code=v_currency
    ) THEN
      INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
      VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'duplicate','order_already_reconciled',now())
      ON CONFLICT DO NOTHING;
      RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'already_processed',true);
    END IF;

    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','paid_order_missing_matching_receipt',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','paid_order_missing_matching_receipt');
  END IF;

  IF v_order.status<>'pending' THEN
    INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome,reason,processed_at)
    VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'manual_review','order_not_pending',now())
    ON CONFLICT DO NOTHING;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',false,'reason','order_not_pending');
  END IF;

  INSERT INTO private.paystack_webhook_events(payload_sha256,transaction_id,order_id,reference,amount_minor,currency_code,signature_timestamp,outcome)
  VALUES(v_payload_hash,v_transaction_id,v_order.id,v_reference,v_amount_minor,v_currency,to_timestamp(v_timestamp),'processed')
  ON CONFLICT DO NOTHING
  RETURNING id INTO v_event_id;

  IF v_event_id IS NULL THEN
    SELECT * INTO v_existing FROM private.paystack_webhook_events
    WHERE payload_sha256=v_payload_hash OR transaction_id=v_transaction_id;
    RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',coalesce(v_existing.outcome='processed',false),'already_processed',coalesce(v_existing.outcome='processed',false));
  END IF;

  UPDATE public.store_orders
  SET status='paid',paid_at=v_paid_at,updated_at=now()
  WHERE id=v_order.id AND status='pending';

  GET DIAGNOSTICS v_rows=ROW_COUNT;
  IF v_rows<>1 THEN
    RAISE EXCEPTION 'Store order paid transition did not update exactly one pending order.';
  END IF;

  INSERT INTO public.global_revenue_ledger(
    organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,
    event_date,payment_reference,evidence_notes,verified_at,verified_by,updated_at
  )
  VALUES(
    'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid,
    v_order.user_id,v_order.id,'receipt','Velora Store order payment',
    v_amount_minor::numeric/100,v_currency,'verified',v_paid_at::date,v_reference,
    jsonb_build_object(
      'provider','Paystack',
      'verification','paystack_webhook_signature',
      'paystack_domain','live',
      'transaction_id',v_transaction_id,
      'channel',v_data->>'channel',
      'paid_at',v_paid_at,
      'signature_timestamp',to_timestamp(v_timestamp),
      'payload_sha256',v_payload_hash
    )::text,
    v_paid_at,NULL,now()
  )
  ON CONFLICT (organization_id,store_order_id) DO NOTHING;

  IF NOT EXISTS (
    SELECT 1 FROM public.global_revenue_ledger AS l
    WHERE l.store_order_id=v_order.id
      AND l.entry_type='receipt'
      AND l.status='verified'
      AND l.payment_reference=v_reference
      AND l.amount=(v_amount_minor::numeric/100)
      AND l.currency_code=v_currency
  ) THEN
    RAISE EXCEPTION 'Verified Paystack receipt could not be reconciled to the store order.';
  END IF;

  INSERT INTO public.store_order_fulfilments(
    order_id,user_id,fulfilment_type,delivery_status,delivery_summary,updated_at
  )
  VALUES(
    v_order.id,v_order.user_id,
    CASE WHEN v_order.product_type='digital' THEN 'digital' ELSE 'service' END,
    'not_started','Payment confirmed by Paystack signed webhook. Awaiting manual fulfilment.',now()
  )
  ON CONFLICT (order_id) DO NOTHING;

  UPDATE private.paystack_webhook_events
  SET processed_at=now(),outcome='processed'
  WHERE id=v_event_id;

  RETURN jsonb_build_object('ok',true,'http_status',200,'received',true,'processed',true,'paid',true,'reference',v_reference);
END;
$function$;

ALTER FUNCTION private.velora_process_paystack_webhook_core(text,text) OWNER TO velora_paystack_verifier;
REVOKE CREATE ON SCHEMA private FROM velora_paystack_verifier;

GRANT SELECT ON public.store_orders,public.store_products,public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT UPDATE(status,paid_at,updated_at) ON public.store_orders TO velora_paystack_verifier;
GRANT INSERT ON public.global_revenue_ledger,public.store_order_fulfilments TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.hmac(bytea,bytea,text) TO velora_paystack_verifier;
GRANT EXECUTE ON FUNCTION extensions.digest(bytea,text) TO velora_paystack_verifier;

REVOKE ALL ON FUNCTION private.velora_process_paystack_webhook_core(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.velora_process_paystack_webhook_core(text,text) TO service_role;

CREATE OR REPLACE FUNCTION public.velora_process_paystack_webhook(
  p_raw_body_base64 text,
  p_signature text
)
RETURNS jsonb
LANGUAGE sql
SECURITY INVOKER
SET search_path=''
AS $function$
  SELECT private.velora_process_paystack_webhook_core(p_raw_body_base64,p_signature);
$function$;

REVOKE ALL ON FUNCTION public.velora_process_paystack_webhook(text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.velora_process_paystack_webhook(text,text) TO service_role;

-- Only the database verifier role can write verified receipts or mark orders paid.
REVOKE UPDATE ON public.store_orders FROM authenticated;
-- service_role retains its existing order update privilege for pending->failed initialization
-- failures; the trigger above blocks paid transitions and all updates to paid orders.

COMMIT;
