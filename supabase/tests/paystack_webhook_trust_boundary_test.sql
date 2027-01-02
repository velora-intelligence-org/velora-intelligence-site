-- Runs only against an ephemeral Supabase Postgres 17 container.
\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
GRANT USAGE ON SCHEMA extensions TO anon, authenticated, service_role;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

CREATE OR REPLACE FUNCTION auth.role()
RETURNS text LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.role',true),'') $$;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;

CREATE TABLE public.organizations (
  id uuid PRIMARY KEY,
  owner_id uuid NOT NULL,
  name text NOT NULL
);
CREATE TABLE public.organization_members (
  organization_id uuid NOT NULL,
  user_id uuid NOT NULL,
  role text NOT NULL
);
CREATE TABLE public.store_products (
  id uuid PRIMARY KEY,
  slug text NOT NULL,
  product_type text NOT NULL
);
CREATE TABLE public.store_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  product_id uuid NOT NULL REFERENCES public.store_products(id),
  customer_email text NOT NULL,
  amount_kobo bigint NOT NULL,
  currency_code text NOT NULL,
  paystack_reference text NOT NULL UNIQUE,
  status text NOT NULL,
  paid_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.global_revenue_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  created_by uuid,
  store_order_id uuid NOT NULL,
  entry_type text NOT NULL,
  title text NOT NULL,
  amount numeric NOT NULL,
  currency_code text NOT NULL,
  status text NOT NULL,
  event_date date NOT NULL,
  payment_reference text NOT NULL,
  evidence_notes text,
  verified_at timestamptz,
  verified_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(organization_id,store_order_id)
);
CREATE TABLE public.store_order_fulfilments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE,
  user_id uuid NOT NULL,
  fulfilment_type text NOT NULL,
  delivery_status text NOT NULL,
  delivery_summary text,
  delivery_url text,
  tracking_reference text,
  due_at timestamptz,
  delivered_at timestamptz,
  accepted_at timestamptz,
  internal_notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
GRANT EXECUTE ON FUNCTION public.velora_record_verified_paystack_receipt(
  uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz
) TO service_role;

CREATE OR REPLACE FUNCTION private.is_org_member(p_org uuid,p_roles text[])
RETURNS boolean LANGUAGE sql STABLE
AS $$ SELECT false $$;

INSERT INTO public.organizations(id,owner_id,name)
VALUES ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','VELORA INTELLIGENCE');
INSERT INTO public.organization_members(organization_id,user_id,role)
VALUES ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','owner');
INSERT INTO public.store_products(id,slug,product_type)
VALUES ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','velora-starter','digital');

-- Recreate the risky API-role grants in this disposable fixture before
-- applying the migration. Include DELETE on orders and inherited/explicit
-- TRUNCATE + TRIGGER privileges so the revocation assertions prove the
-- migration removes real bypasses rather than passing on an unprivileged fixture.
GRANT SELECT,INSERT,UPDATE,DELETE ON public.store_orders TO service_role;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.global_revenue_ledger TO service_role;
GRANT SELECT ON public.store_orders TO authenticated;
GRANT SELECT ON public.global_revenue_ledger TO authenticated;
GRANT DELETE,TRUNCATE,TRIGGER ON public.store_orders TO PUBLIC,anon,authenticated,service_role;
GRANT INSERT,UPDATE,DELETE ON public.global_revenue_ledger TO PUBLIC,anon,authenticated,service_role;
GRANT INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER ON public.store_order_fulfilments
  TO PUBLIC,anon,authenticated,service_role;
GRANT TRUNCATE,TRIGGER ON public.global_revenue_ledger TO PUBLIC,anon,authenticated,service_role;

\ir ../migrations/20270101030000_paystack_database_verified_webhook.sql

-- The shared Edge service role cannot read Vault or inherit the verifier identity.
SELECT 1 / (NOT has_schema_privilege('service_role','vault','USAGE'))::int;
SELECT 1 / (NOT has_table_privilege('service_role','vault.decrypted_secrets','SELECT'))::int;
SELECT 1 / (NOT pg_has_role('service_role','velora_paystack_verifier','MEMBER'))::int;
SELECT 1 / (NOT EXISTS (SELECT 1 FROM pg_auth_members WHERE member=(SELECT oid FROM pg_roles WHERE rolname='velora_paystack_verifier')))::int;
SELECT 1 / ((SELECT count(*)=1 FROM pg_proc WHERE proowner=(SELECT oid FROM pg_roles WHERE rolname='velora_paystack_verifier') AND prosecdef)::int);
SELECT 1 / ((SELECT NOT rolsuper AND NOT rolcreatedb AND NOT rolcreaterole AND NOT rolreplication AND NOT rolcanlogin AND rolbypassrls FROM pg_roles WHERE rolname='velora_paystack_verifier')::int);
SELECT 1 / (NOT has_function_privilege('service_role','private.velora_process_paystack_webhook_core(text,text)','EXECUTE'))::int;
SELECT 1 / (NOT has_function_privilege('service_role','public.velora_record_verified_paystack_receipt(uuid,text,bigint,bigint,text,timestamptz,text,text,text,timestamptz)','EXECUTE'))::int;
SELECT 1 / (NOT has_column_privilege('velora_fulfilment_admin_executor','public.store_orders','updated_at','UPDATE'))::int;
SET SESSION AUTHORIZATION authenticator;
SET ROLE service_role;
DO $role_escalation$
BEGIN
  BEGIN
    EXECUTE 'SET ROLE velora_paystack_verifier';
    RAISE EXCEPTION 'service_role unexpectedly assumed the Paystack verifier identity';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$role_escalation$;
RESET ROLE;
RESET SESSION AUTHORIZATION;
SELECT 1 / has_function_privilege('service_role','public.velora_process_paystack_webhook(text,text)','EXECUTE')::int;

-- Register ephemeral test secrets through the owner-only interface, not by granting
-- Vault access to authenticated or service_role.
SET ROLE authenticated;
SET request.jwt.claim.role='authenticated';
SET request.jwt.claim.sub='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SELECT public.velora_register_paystack_webhook_secret(
  ('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),
  'whk_test',
  'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET'
);
SELECT public.velora_register_paystack_webhook_secret(
  ('whsec_' || 'test_live_signing_secret_for_ci_rotation_9876543210'),
  'whk_test_next',
  'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_NEXT'
);
RESET ROLE;
RESET request.jwt.claim.role;
RESET request.jwt.claim.sub;

-- A non-owner authenticated user cannot register or retire live webhook secrets.
SET ROLE authenticated;
SET request.jwt.claim.role='authenticated';
SET request.jwt.claim.sub='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
DO $non_owner_secret_admin$
BEGIN
  BEGIN
    PERFORM public.velora_register_paystack_webhook_secret(
      ('whsec_' || 'attacker_supplied_test_secret_value_0123456789'),
      'whk_attacker',
      'VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET_ATTACK'
    );
    RAISE EXCEPTION 'non-owner unexpectedly registered a Paystack secret';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='non-owner unexpectedly registered a Paystack secret' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.velora_retire_paystack_webhook_secret('VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET');
    RAISE EXCEPTION 'non-owner unexpectedly retired a Paystack secret';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='non-owner unexpectedly retired a Paystack secret' THEN RAISE; END IF;
  END;
END
$non_owner_secret_admin$;
RESET ROLE;
RESET request.jwt.claim.role;
RESET request.jwt.claim.sub;
SELECT 1 / ((SELECT count(*)=2 FROM private.paystack_webhook_secret_registry WHERE active=true)::int);

SELECT vault.create_secret('unrelated-test-secret','unrelated-test-secret','Must not be exposed to verifier view',NULL);
SET ROLE velora_paystack_verifier;
SELECT 1 / ((SELECT count(*)=2 FROM private.velora_paystack_live_webhook_secrets)::int);
RESET ROLE;

-- Modern Paystack-Signature: timestamp + dot + exact raw body, HMAC-SHA512.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-11111111111111111111111111111111','pending')
RETURNING id AS modern_order_id \gset

WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650001,'status','success','domain','live',
    'reference','VELORA-11111111111111111111111111111111',
    'amount',250000,'currency','NGN',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'modern_order_id','product_slug','velora-starter'),
    'paid_at','2026-12-29T08:00:00Z'
  ))::text AS raw,
  extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS modern_body_b64,
       't='||ts||',v1=whk_test:'||
       encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex')||
       ',v1=whk_test_next:'||
       encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_rotation_9876543210'),'UTF8'),'sha512'),'hex') AS modern_signature
FROM p \gset

SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'modern_body_b64',:'modern_signature')->>'paid')::boolean AS modern_paid \gset
SELECT 1 / (:'modern_paid'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;

SELECT 1 / ((SELECT status='paid' FROM public.store_orders WHERE id=:'modern_order_id')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE store_order_id=:'modern_order_id' AND status='verified' AND verified_by IS NULL AND created_by='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.store_order_fulfilments WHERE order_id=:'modern_order_id')::int);

-- Workspace owner fulfilment updates continue through the isolated authenticated RPC.
SET ROLE authenticated;
SET request.jwt.claim.role='authenticated';
SET request.jwt.claim.sub='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SELECT (public.velora_update_store_order_fulfilment(
  :'modern_order_id'::uuid,'digital','ready_for_delivery',
  'Digital product ready','https://downloads.example.test/order/1',
  'FULFILMENT-TEST-1',NULL,'Owner fulfilment test'
)->>'delivery_status') AS owner_fulfilment_status \gset
SELECT 1 / (:'owner_fulfilment_status'='ready_for_delivery')::int;
RESET ROLE;
RESET request.jwt.claim.role;
RESET request.jwt.claim.sub;

-- A non-owner cannot use the same RPC, even with a valid paid order ID.
SET ROLE authenticated;
SET request.jwt.claim.role='authenticated';
SET request.jwt.claim.sub='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
SELECT set_config('test.modern_order_id',:'modern_order_id',false);
DO $non_owner_fulfilment$
BEGIN
  BEGIN
    PERFORM public.velora_update_store_order_fulfilment(
      current_setting('test.modern_order_id')::uuid,'digital','delivered','Forged delivery',
      'https://attacker.example.test/','FORGED',NULL,'Not authorized'
    );
    RAISE EXCEPTION 'non-owner unexpectedly updated fulfilment';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$non_owner_fulfilment$;
RESET ROLE;
RESET request.jwt.claim.role;
RESET request.jwt.claim.sub;

-- Generic service_role remains unable to write fulfilment evidence directly.
SELECT 1 / (NOT has_table_privilege('service_role','public.store_order_fulfilments','INSERT'))::int;
SELECT 1 / (NOT has_table_privilege('service_role','public.store_order_fulfilments','UPDATE'))::int;

-- An oversized timestamp is rejected before bigint conversion.
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'modern_body_b64','t=999999999999999999999999,v1=whk_test:'||repeat('0',128))->>'http_status')::int AS oversized_timestamp_status \gset
SELECT 1 / (:'oversized_timestamp_status'::int=401)::int;
RESET ROLE;
RESET request.jwt.claim.role;

-- A correct HMAC paired with the wrong provider key ID is not accepted.
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'modern_body_b64',replace(replace(:'modern_signature','whk_test','whk_wrong'),'whk_test_next','whk_wrong_next'))->>'http_status')::int AS mismatched_key_id_status \gset
SELECT 1 / (:'mismatched_key_id_status'::int=401)::int;
RESET ROLE;
RESET request.jwt.claim.role;

-- Rotation: reject the first v1 signature but accept the valid second key's v1 signature.
-- The event is already processed, so success is observable only as an idempotent duplicate.
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(
  :'modern_body_b64',
  regexp_replace(:'modern_signature','v1=whk_test:[0-9a-f]{128}','v1=whk_test:'||repeat('0',128))
)->>'already_processed')::boolean AS rotation_second_signature_accepted \gset
SELECT 1 / (:'rotation_second_signature_accepted'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;

-- Duplicate delivery must remain idempotent.
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'modern_body_b64',:'modern_signature')->>'already_processed')::boolean AS duplicate_paid \gset
SELECT 1 / (:'duplicate_paid'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;

-- Reusing an already-processed Paystack transaction ID for a different Velora
-- order/reference is an integrity conflict, never an idempotent success.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-55555555555555555555555555555555','pending')
RETURNING id AS reused_transaction_order_id \gset

WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650001,'status','success','domain','live',
    'reference','VELORA-55555555555555555555555555555555',
    'amount',250000,'currency','NGN',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'reused_transaction_order_id','product_slug','velora-starter'),
    'paid_at','2026-12-29T08:02:00Z'
  ))::text AS raw,
  extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS reused_transaction_body_b64,
       't='||ts||',v1=whk_test:'||
       encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS reused_transaction_signature
FROM p \gset

SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT public.velora_process_paystack_webhook(
  :'reused_transaction_body_b64',:'reused_transaction_signature'
)->>'reason' AS reused_transaction_reason \gset
SELECT 1 / (:'reused_transaction_reason'='transaction_id_reused_for_different_payment')::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='pending' FROM public.store_orders WHERE id=:'reused_transaction_order_id')::int);
SELECT 1 / ((SELECT count(*)=0 FROM public.global_revenue_ledger WHERE store_order_id=:'reused_transaction_order_id')::int);
SELECT 1 / ((SELECT count(*)=1 FROM private.paystack_webhook_events
  WHERE order_id=:'reused_transaction_order_id'
    AND outcome='manual_review'
    AND reason='transaction_id_reused_for_different_payment'
    AND transaction_id IS NULL)::int);

-- Workspace owners cannot delete a provider-verified receipt; corrections require a reversal.
SET ROLE authenticated;
SET request.jwt.claim.role='authenticated';
SET request.jwt.claim.sub='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
SELECT set_config('test.modern_order_id',:'modern_order_id',false);
SELECT 1 / (NOT has_table_privilege('authenticated','public.global_revenue_ledger','DELETE'))::int;
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE store_order_id=current_setting('test.modern_order_id')::uuid AND entry_type='receipt' AND status='verified')::int);
DO $delete_guard$
BEGIN
  BEGIN
    EXECUTE 'DELETE FROM public.global_revenue_ledger
      WHERE store_order_id='||quote_literal(current_setting('test.modern_order_id')::uuid::text)||'
      AND entry_type=''receipt'' AND status=''verified''';
  EXCEPTION
    WHEN raise_exception THEN NULL;
    WHEN insufficient_privilege THEN NULL;
  END;
END
$delete_guard$;
RESET ROLE;
RESET request.jwt.claim.role;
RESET request.jwt.claim.sub;
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger
  WHERE store_order_id=:'modern_order_id' AND entry_type='receipt' AND status='verified')::int);

-- A provider-signed successful charge can safely recover a checkout marked failed.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-22222222222222222222222222222222','failed')
RETURNING id AS recovered_order_id \gset

WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650002,'status','success','domain','live',
    'reference','VELORA-22222222222222222222222222222222',
    'amount',250000,'currency','NGN',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'recovered_order_id','product_slug','velora-starter'),
    'paid_at','2026-12-29T08:01:00Z'
  ))::text AS raw,
  extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS recovered_body_b64,
       't='||ts||',v1=whk_test:'||
       encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS recovered_signature
FROM p \gset

SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'recovered_body_b64',:'recovered_signature')->>'paid')::boolean AS recovered_paid \gset
SELECT 1 / (:'recovered_paid'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='paid' FROM public.store_orders WHERE id=:'recovered_order_id')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE store_order_id=:'recovered_order_id' AND status='verified')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.store_order_fulfilments WHERE order_id=:'recovered_order_id')::int);

-- An invalid HMAC cannot change a pending order.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-33333333333333333333333333333333','pending')
RETURNING id AS blocked_order_id \gset

-- Pending order identity is immutable too; a service-role caller cannot swap the
-- amount/reference/customer/product before a genuine provider webhook arrives.
SELECT set_config('velora.test_blocked_order_id', :'blocked_order_id', false);
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
DO $pending_identity$
BEGIN
  BEGIN
    UPDATE public.store_orders SET amount_kobo=1
    WHERE id=current_setting('velora.test_blocked_order_id')::uuid;
    RAISE EXCEPTION 'pending order payment identity unexpectedly mutable';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='pending order payment identity unexpectedly mutable' THEN RAISE; END IF;
  END;
END
$pending_identity$;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT amount_kobo=250000 AND status='pending' FROM public.store_orders WHERE id=:'blocked_order_id')::int);

WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650003,'status','success','domain','live',
    'reference','VELORA-33333333333333333333333333333333',
    'amount',250000,'currency','NGN',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'blocked_order_id','product_slug','velora-starter')
  ))::text AS raw,
  extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS blocked_body_b64,
       't='||ts||',v1=whk_test:'||repeat('0',128) AS invalid_signature
FROM p \gset
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'blocked_body_b64',:'invalid_signature')->>'http_status')::int AS invalid_status \gset
SELECT 1 / (:'invalid_status'::int=401)::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='pending' FROM public.store_orders WHERE id=:'blocked_order_id')::int);

-- A valid HMAC with an expired timestamp is rejected as a replay.
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(
  :'modern_body_b64',
  't=1,v1=whk_test:'||encode(extensions.hmac(
    convert_to('1.','UTF8')||decode(:'modern_body_b64','base64'),
    convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),
    'sha512'
  ),'hex')
)->>'http_status')::int AS stale_timestamp_status \gset
SELECT 1 / (:'stale_timestamp_status'::int=401)::int;
RESET ROLE;
RESET request.jwt.claim.role;

-- Missing provider paid_at must be acknowledged for manual review, never synthesized.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-88888888888888888888888888888888','pending')
RETURNING id AS missing_paid_at_order_id \gset
WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650008,'status','success','domain','live','reference','VELORA-88888888888888888888888888888888',
    'amount',250000,'currency','NGN','customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'missing_paid_at_order_id','product_slug','velora-starter')
  ))::text AS raw, extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS missing_paid_at_body,
       't='||ts||',v1=whk_test:'||encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS missing_paid_at_signature
FROM p \gset
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT public.velora_process_paystack_webhook(:'missing_paid_at_body',:'missing_paid_at_signature')->>'reason' AS missing_paid_at_reason \gset
SELECT 1 / (:'missing_paid_at_reason'='provider_paid_at_missing')::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='pending' FROM public.store_orders WHERE id=:'missing_paid_at_order_id')::int);
SELECT 1 / ((SELECT count(*)=0 FROM public.global_revenue_ledger WHERE store_order_id=:'missing_paid_at_order_id')::int);

-- A malformed paid_at is rejected and retained for manual review.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-66666666666666666666666666666666','pending')
RETURNING id AS invalid_paid_at_order_id \gset
WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650006,'status','success','domain','live','reference','VELORA-66666666666666666666666666666666',
    'amount',250000,'currency','NGN','paid_at','not-a-provider-timestamp',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'invalid_paid_at_order_id','product_slug','velora-starter')
  ))::text AS raw, extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS invalid_paid_at_body,
       't='||ts||',v1=whk_test:'||encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS invalid_paid_at_signature
FROM p \gset
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT public.velora_process_paystack_webhook(:'invalid_paid_at_body',:'invalid_paid_at_signature')->>'reason' AS invalid_paid_at_reason \gset
SELECT 1 / (:'invalid_paid_at_reason'='provider_paid_at_invalid')::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='pending' FROM public.store_orders WHERE id=:'invalid_paid_at_order_id')::int);
SELECT 1 / ((SELECT count(*)=0 FROM public.global_revenue_ledger WHERE store_order_id=:'invalid_paid_at_order_id')::int);

-- The stored order currency is authoritative; USD is not rejected by an NGN-only rule.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',12345,'USD','VELORA-77777777777777777777777777777777','pending')
RETURNING id AS usd_order_id \gset
WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650007,'status','success','domain','live','reference','VELORA-77777777777777777777777777777777',
    'amount',12345,'currency','USD','paid_at','2026-12-29T08:00:00Z',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'usd_order_id','product_slug','velora-starter')
  ))::text AS raw, extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS usd_body,
       't='||ts||',v1=whk_test:'||encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS usd_signature
FROM p \gset
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'usd_body',:'usd_signature')->>'processed')::boolean AS usd_processed \gset
SELECT 1 / (:'usd_processed'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='paid' AND currency_code='USD' FROM public.store_orders WHERE id=:'usd_order_id')::int);
SELECT 1 / ((SELECT count(*)=1 AND min(currency_code)='USD' AND min(amount)=123.45 FROM public.global_revenue_ledger WHERE store_order_id=:'usd_order_id')::int);

-- A correctly signed test-mode event must never credit a live order.
INSERT INTO public.store_orders(user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status)
VALUES ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'buyer@example.com',250000,'NGN','VELORA-44444444444444444444444444444444','pending')
RETURNING id AS test_mode_order_id \gset
WITH p AS (
  SELECT jsonb_build_object('event','charge.success','data',jsonb_build_object(
    'id',987650004,'status','success','domain','test',
    'reference','VELORA-44444444444444444444444444444444',
    'amount',250000,'currency','NGN',
    'customer',jsonb_build_object('email','buyer@example.com'),
    'metadata',jsonb_build_object('order_id',:'test_mode_order_id','product_slug','velora-starter')
  ))::text AS raw,
  extract(epoch FROM clock_timestamp())::bigint AS ts
)
SELECT encode(convert_to(raw,'UTF8'),'base64') AS test_mode_body_b64,
       't='||ts||',v1=whk_test:'||
       encode(extensions.hmac(convert_to(ts::text||'.','UTF8')||convert_to(raw,'UTF8'),
       convert_to(('whsec_' || 'test_live_signing_secret_for_ci_only_0123456789'),'UTF8'),'sha512'),'hex') AS test_mode_signature
FROM p \gset
SET ROLE service_role;
SET request.jwt.claim.role='service_role';
SELECT (public.velora_process_paystack_webhook(:'test_mode_body_b64',:'test_mode_signature')->>'processed')::boolean AS test_mode_processed \gset
SELECT 1 / (NOT :'test_mode_processed'::boolean)::int;
RESET ROLE;
RESET request.jwt.claim.role;
SELECT 1 / ((SELECT status='pending' FROM public.store_orders WHERE id=:'test_mode_order_id')::int);
SELECT 1 / ((SELECT count(*)=0 FROM public.global_revenue_ledger WHERE store_order_id=:'test_mode_order_id')::int);

-- A generic service_role caller cannot promote an order or write a verified receipt.
SELECT set_config('test.blocked_order_id',:'blocked_order_id',false);
SELECT set_config('test.paid_order_id',:'modern_order_id',false);
SET ROLE service_role;
DO $negative$
DECLARE
  v_blocked_order_id uuid := current_setting('test.blocked_order_id')::uuid;
  v_paid_order_id uuid := current_setting('test.paid_order_id')::uuid;
BEGIN
  BEGIN
    UPDATE public.store_orders SET status='paid' WHERE id=v_blocked_order_id;
    RAISE EXCEPTION 'service_role unexpectedly marked an order paid';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='service_role unexpectedly marked an order paid' THEN RAISE; END IF;
  END;
  BEGIN
    UPDATE public.store_orders SET amount_kobo=amount_kobo+1 WHERE id=v_paid_order_id;
    RAISE EXCEPTION 'service_role unexpectedly changed a paid order payment identity';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='service_role unexpectedly changed a paid order payment identity' THEN RAISE; END IF;
  END;
  BEGIN
    INSERT INTO public.store_orders(
      user_id,product_id,customer_email,amount_kobo,currency_code,paystack_reference,status
    ) SELECT user_id,product_id,customer_email,amount_kobo,currency_code,
             'FORGED-'||substr(gen_random_uuid()::text,1,20),'paid'
      FROM public.store_orders WHERE id=v_paid_order_id;
    RAISE EXCEPTION 'service_role unexpectedly created an order as paid';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM='service_role unexpectedly created an order as paid' THEN RAISE; END IF;
  END;
  BEGIN
    INSERT INTO public.global_revenue_ledger(
      organization_id,store_order_id,entry_type,title,amount,currency_code,status,
      event_date,payment_reference
    ) VALUES (
      'fe577b61-ce5a-4a47-9663-32cf9a19b2d7',v_blocked_order_id,'receipt',
      'forged receipt',2500,'NGN','verified',current_date,
      'VELORA-33333333333333333333333333333333'
    );
    RAISE EXCEPTION 'service_role unexpectedly inserted a verified receipt';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  BEGIN
    PERFORM private.velora_process_paystack_webhook_core('e30=','');
    RAISE EXCEPTION 'service_role unexpectedly executed the private verifier core';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
END
$negative$;
RESET ROLE;

-- Shared API roles must not mutate fulfilment evidence or bypass row guards by truncating payment tables/creating triggers.
DO $privilege_matrix$
DECLARE
  v_role text;
  v_privilege text;
BEGIN
  FOREACH v_role IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    FOREACH v_privilege IN ARRAY ARRAY['DELETE','TRUNCATE','TRIGGER'] LOOP
      IF has_table_privilege(v_role,'public.store_orders',v_privilege) THEN
        RAISE EXCEPTION 'FAIL: % retains % on store_orders after payment-boundary migration',
          v_role,v_privilege;
      END IF;
    END LOOP;
    FOREACH v_privilege IN ARRAY ARRAY['TRUNCATE','TRIGGER'] LOOP
      IF has_table_privilege(v_role,'public.global_revenue_ledger',v_privilege) THEN
        RAISE EXCEPTION 'FAIL: % retains % on global_revenue_ledger after payment-boundary migration',
          v_role,v_privilege;
      END IF;
    END LOOP;
    FOREACH v_privilege IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER'] LOOP
      IF has_table_privilege(v_role,'public.store_order_fulfilments',v_privilege) THEN
        RAISE EXCEPTION 'FAIL: % retains % on store_order_fulfilments after payment-boundary migration',
          v_role,v_privilege;
      END IF;
    END LOOP;
  END LOOP;

  IF has_table_privilege('service_role','public.global_revenue_ledger','INSERT')
     OR has_table_privilege('service_role','public.global_revenue_ledger','UPDATE')
     OR has_table_privilege('service_role','public.global_revenue_ledger','DELETE') THEN
    RAISE EXCEPTION 'FAIL: service_role retains direct write privileges on global_revenue_ledger';
  END IF;
END
$privilege_matrix$;

-- The service role cannot read the filtered secret view either.
SELECT 1 / (NOT has_table_privilege('service_role','private.velora_paystack_live_webhook_secrets','SELECT'))::int;

-- No test secret or test payment is copied outside this ephemeral database.
