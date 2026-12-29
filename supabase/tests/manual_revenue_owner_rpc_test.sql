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
REVOKE ALL ON public.global_revenue_ledger FROM service_role,authenticated,anon;
INSERT INTO public.organizations(id,owner_id)
VALUES ('fe577b61-ce5a-4a47-9663-32cf9a19b2d7','11111111-1111-4111-8111-111111111111');

\i supabase/migrations/20261229210000_manual_revenue_owner_rpc.sql

SELECT 1 / has_function_privilege('authenticated',
  'public.velora_record_manual_revenue(text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE')::int;
SELECT 1 / (NOT has_function_privilege('anon',
  'public.velora_record_manual_revenue(text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE'))::int;
SELECT 1 / (NOT has_function_privilege('service_role',
  'public.velora_record_manual_revenue(text,text,numeric,text,text,numeric,date,date,text,text)',
  'EXECUTE'))::int;
SELECT 1 / (NOT has_table_privilege('service_role','public.global_revenue_ledger','INSERT'))::int;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
SELECT public.velora_record_manual_revenue(
  'expected_commission','Forecast',125.50,'USD',NULL,10,current_date,NULL,NULL,'Test forecast'
);
SELECT public.velora_record_manual_revenue(
  'commission_agreement','Agreement',200,'USD',NULL,15,current_date,NULL,NULL,'Test agreement'
);
SELECT public.velora_record_manual_revenue(
  'invoice','Invoice',300,'NGN',NULL,NULL,current_date,NULL,'INV-TEST-1','Test invoice'
);

DO $owner_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','22222222-2222-4222-8222-222222222222',false);
  BEGIN
    PERFORM public.velora_record_manual_revenue('invoice','Wrong owner',1,'USD');
    RAISE EXCEPTION 'non-owner unexpectedly recorded revenue';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$owner_denied$;

DO $receipt_denied$
BEGIN
  PERFORM set_config('request.jwt.claim.sub','11111111-1111-4111-8111-111111111111',false);
  BEGIN
    PERFORM public.velora_record_manual_revenue('receipt','Forged receipt',1,'USD');
    RAISE EXCEPTION 'manual RPC unexpectedly accepted a receipt';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END
$receipt_denied$;
RESET ROLE;

SELECT 1 / ((SELECT count(*)=3 FROM public.global_revenue_ledger)::int);
SELECT 1 / ((SELECT count(*)=3 AND bool_and(payment_reference IS NULL AND evidence_url IS NULL AND verified_at IS NULL AND verified_by IS NULL AND store_order_id IS NULL) FROM public.global_revenue_ledger)::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE entry_type='expected_commission' AND status='forecast')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE entry_type='commission_agreement' AND status='agreed')::int);
SELECT 1 / ((SELECT count(*)=1 FROM public.global_revenue_ledger WHERE entry_type='invoice' AND status='issued')::int);
