-- Isolated PostgreSQL 17 regression test for CanadaBuys reconciliation.
-- This file is run only in a disposable CI database; it does not touch production.
DO $cb$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END;
$cb$;

CREATE TABLE public.sector_opportunities (
  id uuid PRIMARY KEY,
  organization_id uuid NOT NULL,
  source_name text NOT NULL,
  source_record_id text,
  source_reference_id text,
  title text NOT NULL,
  source_verified boolean NOT NULL DEFAULT false,
  current_status_verification text,
  current_status_checked_at timestamptz,
  deadline_at timestamptz,
  match_explanation jsonb,
  updated_at timestamptz
);

\i supabase/migrations/20261225130000_preserve_unknown_canadabuys_status.sql
\i supabase/migrations/20270101130000_canadabuys_notice_url_evidence.sql

INSERT INTO public.sector_opportunities
  (id, organization_id, source_name, source_record_id, title, current_status_verification, current_status_checked_at, deadline_at)
VALUES
  ('00000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF-NULL','Missing date','verified_open','2026-12-20T12:00:00Z','2027-02-01T18:00:00Z'),
  ('00000000-0000-4000-8000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF-BAD','Malformed date','verified_open','2026-12-20T12:00:00Z','2027-02-02T18:00:00Z'),
  ('00000000-0000-4000-8000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF-EXP','Expired date',NULL,NULL,'2027-02-03T18:00:00Z'),
  ('00000000-0000-4000-8000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF-OPEN','Explicit open',NULL,NULL,'2027-02-04T18:00:00Z'),
  ('00000000-0000-4000-8000-000000000005','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF-CLOSED','Explicit closed',NULL,NULL,'2027-02-05T18:00:00Z'),
  ('00000000-0000-4000-8000-000000000006','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV','REF   SPACE','Spacing   test',NULL,NULL,NULL);

SELECT public.velora_reconcile_canadabuys_records(
  '[
    {"opportunity_id":"00000000-0000-4000-8000-000000000001","matched_reference":"REF-NULL","title":"Missing date","deadline_at":null,"is_open":null},
    {"opportunity_id":"00000000-0000-4000-8000-000000000002","matched_reference":"REF-BAD","title":"Malformed date","deadline_at":null,"is_open":null},
    {"opportunity_id":"00000000-0000-4000-8000-000000000003","matched_reference":"REF-EXP","title":"Expired date","deadline_at":"2026-12-01T18:00:00Z","is_open":false},
    {"opportunity_id":"00000000-0000-4000-8000-000000000004","matched_reference":"REF-OPEN","title":"Explicit open","deadline_at":"2027-01-04T18:00:00Z","is_open":true,"notice_url":"https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-OPEN"},
    {"opportunity_id":"00000000-0000-4000-8000-000000000005","matched_reference":"REF-CLOSED","title":"Explicit closed","deadline_at":null,"is_open":false,"notice_url":"https://canadabuys.canada.ca.evil.example/notice"},
    {"opportunity_id":"00000000-0000-4000-8000-000000000006","matched_reference":"REF SPACE","title":"Spacing test","deadline_at":"2027-03-01T18:00:00Z","is_open":true}
  ]'::jsonb,
  200,
  'text/csv'
);

DO $cb$
DECLARE r record;
BEGIN
  SELECT deadline_at, current_status_verification, current_status_checked_at,
         match_explanation->'source_verification'->>'outcome' AS attempt_outcome
  INTO r FROM public.sector_opportunities WHERE source_record_id = 'REF-NULL';
  IF r.deadline_at IS DISTINCT FROM '2027-02-01T18:00:00Z'::timestamptz
     OR r.current_status_verification <> 'verified_open'
     OR r.current_status_checked_at IS DISTINCT FROM '2026-12-20T12:00:00Z'::timestamptz
     OR r.attempt_outcome <> 'unverified' THEN
    RAISE EXCEPTION 'FAIL: null-date inconclusive attempt changed prior status/freshness or failed to record attempt';
  END IF;

  SELECT deadline_at, current_status_verification, current_status_checked_at
  INTO r FROM public.sector_opportunities WHERE source_record_id = 'REF-BAD';
  IF r.deadline_at IS DISTINCT FROM '2027-02-02T18:00:00Z'::timestamptz
     OR r.current_status_verification <> 'verified_open'
     OR r.current_status_checked_at IS DISTINCT FROM '2026-12-20T12:00:00Z'::timestamptz THEN
    RAISE EXCEPTION 'FAIL: malformed-date inconclusive attempt erased deadline or refreshed/downgraded prior status';
  END IF;

  SELECT deadline_at, current_status_verification INTO r
  FROM public.sector_opportunities WHERE source_record_id = 'REF-EXP';
  IF r.deadline_at IS DISTINCT FROM '2026-12-01T18:00:00Z'::timestamptz OR r.current_status_verification <> 'verified_not_open' THEN
    RAISE EXCEPTION 'FAIL: expired date was not retained/classified closed';
  END IF;

  SELECT deadline_at, current_status_verification INTO r
  FROM public.sector_opportunities WHERE source_record_id = 'REF-OPEN';
  IF r.deadline_at IS DISTINCT FROM '2027-01-04T18:00:00Z'::timestamptz OR r.current_status_verification <> 'verified_open' THEN
    RAISE EXCEPTION 'FAIL: explicitly open future tender was not classified open';
  END IF;

  SELECT deadline_at, current_status_verification INTO r
  FROM public.sector_opportunities WHERE source_record_id = 'REF-CLOSED';
  IF r.deadline_at IS DISTINCT FROM '2027-02-05T18:00:00Z'::timestamptz OR r.current_status_verification <> 'verified_not_open' THEN
    RAISE EXCEPTION 'FAIL: explicitly closed tender did not preserve its prior valid deadline';
  END IF;
  IF (SELECT canada_buys_notice_url FROM public.sector_opportunities WHERE source_record_id='REF-OPEN') IS DISTINCT FROM 'https://canadabuys.canada.ca/en/tender-opportunities/tender-notice/REF-OPEN' THEN
    RAISE EXCEPTION 'FAIL: exact official tender notice URL was not stored for the matched record';
  END IF;
  IF (SELECT canada_buys_notice_url FROM public.sector_opportunities WHERE source_record_id='REF-CLOSED') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: deceptive CanadaBuys hostname was stored as tender notice evidence';
  END IF;
END;
$cb$;

DO $cb$
DECLARE r record;
BEGIN
  SELECT deadline_at, current_status_verification
  INTO r FROM public.sector_opportunities WHERE source_record_id = 'REF   SPACE';
  IF r.deadline_at IS DISTINCT FROM '2027-03-01T18:00:00Z'::timestamptz
     OR r.current_status_verification <> 'verified_open' THEN
    RAISE EXCEPTION 'FAIL: whitespace-normalized reference/title match did not reconcile the CanadaBuys record';
  END IF;
END;
$cb$;

SELECT 'PASS: CanadaBuys deadline preservation, tri-state status, and inconclusive freshness regression' AS result;
