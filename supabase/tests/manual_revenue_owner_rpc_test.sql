\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.uid() RETURNS uuid
LANGUAGE sql STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub',true),'')::uuid
$$;

CREATE TABLE public.organizations (
  id uuid PRIMARY KEY,
  owner_id uuid NOT NULL
);
CREATE TABLE public.global_revenue_ledger (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  created_by uuid NOT NULL,
  entry_type text NOT NULL,
  title text NOT NULL,
  counterparty_name text,
  amount numeric NOT NULL,
  currency_code text NOT NULL,
  commission_rate numeric,
  status text NOT NULL DEFAULT 'forecast',
  event_date date NOT NULL DEFAULT current_date,
  due_date date,
  invoice_reference text,
  payment_reference text,
  evidence_url text,
  evidence_notes text,
  notes text,
  verified_at timestamptz,
  verified_by uuid,
  store_order_id uuid
);
CREATE TABLE public.store_orders (
  id uuid PRIMARY KEY,
  status text NOT NULL,
  paystack_reference text NOT NULL,
  amount_kobo bigint NOT NULL,
  currency_code text NOT NULL,
  paid_at timestamptz
);
REVOKE ALL ON public.global_revenue_ledger FROM service_role,authenticated,anon;
ALTER TABLE public.global_revenue_ledger ENABLE ROW LEVEL SECURITY;
INSERT INTO public.organizations(id,owner_id)
VALUES
 ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111'),
 ('22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333');

INSERT INTO public.store_orders(id,status,paystack_reference,amount_kobo,currency_code,paid_at)
VALUES
 ('44444444-4444-4444-8444-444444444444','paid','PAY-SIGNED-A',25000,'NGN','2026-12-30T07:00:00Z'),
 ('55555555-5555-4555-8555-555555555555','paid','PAY-SIGNED-B',7500,'USD','2026-12-30T07:05:00Z');

\i supabase/migrations/20261229210000_manual_revenue_owner_rpc.sql
\i supabase/migrations/20261229220000_verified_receipt_read_completeness.sql

SELECT 1 / has_function_privilege('authenticated',
  'public.velora_record_manual_revenue(uuid,text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE')::int;
SELECT 1 / (NOT has_function_privilege('anon',
  'public.velora_record_manual_revenue(uuid,text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE'))::int;
SELECT 1 / (NOT has_function_privilege('service_role',
  'public.velora_record_manual_revenue(uuid,text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE'))::int;
SELECT 1 / (NOT has_table_privilege('service_role','public.global_revenue_ledger','INSERT'))::int;
SELECT 1 / (NOT pg_has_role('service_role','velora_manual_revenue_executor','MEMBER'))::int;
SELECT 1 / ((SELECT NOT rolsuper AND NOT rolcanlogin AND rolbypassrls FROM pg_roles WHERE rolname='velora_manual_revenue_executor')::int);
SELECT 1 / has_column_privilege('velora_manual_revenue_executor','public.global_revenue_ledger','entry_type','INSERT')::int;
SELECT 1 / (NOT has_column_privilege('velora_manual_revenue_executor','public.global_revenue_ledger','payment_reference','INSERT'))::int;
SELECT 1 / (NOT has_column_privilege('velora_manual_revenue_executor','public.global_revenue_ledger','verified_at','INSERT'))::int;
SELECT 1 / (NOT has_column_privilege('velora_manual_revenue_executor','public.global_revenue_ledger','store_order_id','INSERT'))::int;
SELECT 1 / has_function_privilege('authenticated','public.velora_list_verified_revenue_receipts(uuid)','EXECUTE')::int;
SELECT 1 / (NOT has_function_privilege('service_role','public.velora_list_verified_revenue_receipts(uuid)','EXECUTE'))::int;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT public.velora_record_manual_revenue(
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','expected_commission','Forecast',125.50,'USD',NULL,10,current_date,NULL,NULL,'Test forecast'
);
SELECT public.velora_record_manual_revenue(
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','commission_agreement','Agreement',200,'USD',NULL,15,current_date,NULL,NULL,'Test agreement'
);
SELECT public.velora_record_manual_revenue(
  'fe577b61-ce5a-4a47-9663-32cf9a19b2d7','invoice','Invoice',300,'NGN',NULL,NULL,current_date,NULL,'INV-TEST-1','Test invoice'
);

-- Seed one verified receipt per workspace and one reported receipt to exercise workspace-scoped reads.
RESET ROLE;
INSERT INTO public.global_revenue_ledger(
  organization_id,created_by,entry_type,title,amount,currency_code,status,event_date,
  payment_reference,evidence_url,verified_at,verified_by
) VALUES
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Verified payment',250,'NGN','verified',current_date,'PAY-VERIFIED',
   'https://payments.example.test/verified',now(),NULL),
  ('22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333',
   'receipt','Workspace B payment',75,'USD','verified',current_date,'PAY-B-VERIFIED',
   'https://payments.example.test/workspace-b',now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Reported payment',125,'NGN','reported',current_date,'PAY-REPORTED',
   'https://payments.example.test/reported',NULL,NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Missing payment reference',10,'NGN','verified',current_date,NULL,
   'https://payments.example.test/missing-reference',now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Missing evidence URL',11,'NGN','verified',current_date,'PAY-MISSING-URL',
   NULL,now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Missing verification time',12,'NGN','verified',current_date,'PAY-MISSING-TIME',
   'https://payments.example.test/missing-time',NULL,NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Malformed evidence URL',13,'NGN','verified',current_date,'PAY-BAD-URL',
   'javascript:alert(1)',now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Duplicate reference A',14,'NGN','verified',current_date,'PAY-DUPLICATE',
   'https://payments.example.test/duplicate-a',now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Duplicate reference B',15,'NGN','verified',current_date,'PAY-DUPLICATE',
   'https://payments.example.test/duplicate-b',now(),NULL),
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   'receipt','Duplicate reference C normalized',16,'NGN','verified',current_date,' pay-duplicate ',
   'https://payments.example.test/duplicate-c',now(),NULL);

-- Two authentic-shaped fixtures satisfy the signed-webhook provenance contract and
-- bind to paid orders. Legacy verified rows above intentionally remain excluded.
INSERT INTO public.global_revenue_ledger(
  organization_id,created_by,store_order_id,entry_type,title,amount,currency_code,status,
  event_date,payment_reference,evidence_url,evidence_notes,verified_at,verified_by
) VALUES
  ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111',
   '44444444-4444-4444-8444-444444444444','receipt','Signed Paystack receipt A',250,'NGN','verified',
   current_date,'PAY-SIGNED-A','https://payments.example.test/signed-a',
   '{"provider":"Paystack","verification":"paystack_webhook_signature","paystack_domain":"live","transaction_id":"900001","payload_sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","paid_at":"2026-12-30T07:00:00Z","signature_timestamp":"2026-12-30T07:00:01Z"}',
   now(),NULL),
  ('22222222-2222-4222-8222-222222222222','33333333-3333-4333-8333-333333333333',
   '55555555-5555-4555-8555-555555555555','receipt','Signed Paystack receipt B',75,'USD','verified',
   current_date,'PAY-SIGNED-B','https://payments.example.test/signed-b',
   '{"provider":"Paystack","verification":"paystack_webhook_signature","paystack_domain":"live","transaction_id":"900002","payload_sha256":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb","paid_at":"2026-12-30T07:05:00Z","signature_timestamp":"2026-12-30T07:05:01Z"}',
   now(),NULL);
SET ROLE authenticated;

SELECT set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
SELECT 1 / (jsonb_array_length(public.velora_list_verified_revenue_receipts('22222222-2222-4222-8222-222222222222'))=1)::int;
SELECT 1 / ((public.velora_list_verified_revenue_receipts('22222222-2222-4222-8222-222222222222')->0->>'payment_reference')='PAY-SIGNED-B')::int;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT 1 / (jsonb_array_length(public.velora_list_verified_revenue_receipts('fe577b61-ce5a-4a47-9663-32cf9a19b2d7'))=1)::int;
SELECT 1 / ((public.velora_list_verified_revenue_receipts('fe577b61-ce5a-4a47-9663-32cf9a19b2d7')->0->>'payment_reference')='PAY-SIGNED-A')::int;

DO $dashboard_non_owner_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
  BEGIN
    PERFORM public.velora_list_verified_revenue_receipts('fe577b61-ce5a-4a47-9663-32cf9a19b2d7');
    RAISE EXCEPTION 'non-owner unexpectedly read verified receipts';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
END
$dashboard_non_owner_denied$;

DO $owner_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
  BEGIN
    PERFORM public.velora_record_manual_revenue('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','invoice','Wrong owner',1,'USD');
    RAISE EXCEPTION 'non-owner unexpectedly recorded revenue';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$owner_denied$;

DO $cross_workspace_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
  BEGIN
    PERFORM public.velora_record_manual_revenue('22222222-2222-4222-8222-222222222222','invoice','Cross-workspace',1,'USD');
    RAISE EXCEPTION 'workspace A owner unexpectedly wrote workspace B';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.velora_list_verified_revenue_receipts('22222222-2222-4222-8222-222222222222');
    RAISE EXCEPTION 'workspace A owner unexpectedly read workspace B receipts';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$cross_workspace_denied$;

DO $workspace_b_owner_allowed$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','33333333-3333-4333-8333-333333333333',false);
  PERFORM public.velora_record_manual_revenue('22222222-2222-4222-8222-222222222222','invoice','Workspace B invoice',2,'USD');
  IF jsonb_array_length(public.velora_list_verified_revenue_receipts('22222222-2222-4222-8222-222222222222')) <> 1 THEN
    RAISE EXCEPTION 'workspace B owner could not read own receipt';
  END IF;
END
$workspace_b_owner_allowed$;

DO $receipt_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
  BEGIN
    PERFORM public.velora_record_manual_revenue('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','receipt','Forged receipt',1,'USD');
    RAISE EXCEPTION 'manual RPC unexpectedly accepted a receipt';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END
$receipt_denied$;
RESET ROLE;

SELECT 1 / ((SELECT count(*)=16 FROM public.global_revenue_ledger)::int);
SELECT 1 / ((SELECT count(*)=4 AND bool_and(payment_reference IS NULL AND evidence_url IS NULL AND verified_at IS NULL AND verified_by IS NULL AND store_order_id IS NULL) FROM public.global_revenue_ledger WHERE entry_type<>'receipt')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE entry_type='expected_commission' AND status='forecast')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE entry_type='commission_agreement' AND status='agreed')::int);
SELECT 1 / ((SELECT count(*)=2 FROM public.global_revenue_ledger WHERE entry_type='invoice' AND status='issued')::int);
