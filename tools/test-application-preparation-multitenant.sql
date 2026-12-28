\set ON_ERROR_STOP on
BEGIN;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END;
$roles$;

CREATE TABLE public.application_profiles(
  user_id uuid PRIMARY KEY,
  auto_prepare_enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE public.organization_members(
  organization_id uuid NOT NULL,
  user_id uuid NOT NULL,
  role text NOT NULL DEFAULT 'member',
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(organization_id,user_id)
);
CREATE TABLE public.sector_opportunities(
  id uuid PRIMARY KEY,
  organization_id uuid NOT NULL,
  source_verified boolean NOT NULL DEFAULT false,
  current_status_verification text,
  current_status_checked_at timestamptz
);
CREATE TABLE public.job_applications(
  id uuid PRIMARY KEY,
  organization_id uuid NOT NULL,
  created_by uuid NOT NULL,
  source_opportunity_id uuid,
  opportunity_id uuid,
  status text NOT NULL,
  source_url text,
  cv_document_id uuid
);
CREATE TABLE public.application_preparation_jobs(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  application_id uuid NOT NULL,
  status text NOT NULL DEFAULT 'queued',
  attempts integer NOT NULL DEFAULT 0,
  max_attempts integer NOT NULL DEFAULT 3,
  available_at timestamptz NOT NULL DEFAULT now(),
  locked_at timestamptz,
  locked_by text,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT application_preparation_jobs_organization_id_application_id_key UNIQUE(organization_id,application_id)
);

\ir ../supabase/migrations/20261227235500_multitenant_application_preparation_queue.sql
GRANT USAGE ON SCHEMA public TO service_role;

INSERT INTO public.application_profiles(user_id,auto_prepare_enabled) VALUES
('11111111-1111-4111-8111-111111111111',true),
('22222222-2222-4222-8222-222222222222',false),
('33333333-3333-4333-8333-333333333333',true),
('44444444-4444-4444-8444-444444444444',true);

INSERT INTO public.organization_members(organization_id,user_id,role) VALUES
('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','owner'),
('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','owner'),
('cccccccc-cccc-4ccc-8ccc-cccccccccccc','33333333-3333-4333-8333-333333333333','owner');
-- User 4 deliberately has no workspace membership.

INSERT INTO public.sector_opportunities(id,organization_id,source_verified,current_status_verification,current_status_checked_at) VALUES
('a1000000-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,'verified_open',now()),
('b1000000-0000-4000-8000-000000000002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true,'verified_open',now()),
('c1000000-0000-4000-8000-000000000003','cccccccc-cccc-4ccc-8ccc-cccccccccccc',true,'verified_open',now()-interval '8 days'),
('d1000000-0000-4000-8000-000000000004','dddddddd-dddd-4ddd-8ddd-dddddddddddd',false,'unverified',NULL),
('e1000000-0000-4000-8000-000000000005','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',true,'verified_open',now()),
('a1000000-0000-4000-8000-000000000006','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,'verified_open',now()),
('f1000000-0000-4000-8000-000000000007','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true,'verified_open',now()+interval '1 day');

INSERT INTO public.job_applications(id,organization_id,created_by,source_opportunity_id,status,source_url,cv_document_id) VALUES
('a2000000-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','a1000000-0000-4000-8000-000000000001','Queued','https://publisher.example/jobs/1','a3000000-0000-4000-8000-000000000001'),
('b2000000-0000-4000-8000-000000000002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','22222222-2222-4222-8222-222222222222','b1000000-0000-4000-8000-000000000002','Queued','https://publisher.example/jobs/2','b3000000-0000-4000-8000-000000000002'),
('c2000000-0000-4000-8000-000000000003','cccccccc-cccc-4ccc-8ccc-cccccccccccc','33333333-3333-4333-8333-333333333333','c1000000-0000-4000-8000-000000000003','Queued','https://publisher.example/jobs/3','c3000000-0000-4000-8000-000000000003'),
('d2000000-0000-4000-8000-000000000004','dddddddd-dddd-4ddd-8ddd-dddddddddddd','11111111-1111-4111-8111-111111111111','d1000000-0000-4000-8000-000000000004','Queued','https://publisher.example/jobs/4','d3000000-0000-4000-8000-000000000004'),
('e2000000-0000-4000-8000-000000000005','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','44444444-4444-4444-8444-444444444444','e1000000-0000-4000-8000-000000000005','Queued','https://publisher.example/jobs/5','e3000000-0000-4000-8000-000000000005'),
('a2000000-0000-4000-8000-000000000006','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','a1000000-0000-4000-8000-000000000006','Queued','https://publisher.example/jobs/6','a3000000-0000-4000-8000-000000000006'),
('f2000000-0000-4000-8000-000000000007','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','11111111-1111-4111-8111-111111111111','f1000000-0000-4000-8000-000000000007','Queued','https://publisher.example/jobs/7','f3000000-0000-4000-8000-000000000007');

INSERT INTO public.application_preparation_jobs(id,organization_id,application_id,status,available_at) VALUES
('a4000000-0000-4000-8000-000000000001','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','a2000000-0000-4000-8000-000000000001','queued','2099-12-31 23:59:59+00'),
('b4000000-0000-4000-8000-000000000002','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','b2000000-0000-4000-8000-000000000002','queued','2099-12-31 23:59:59+00'),
('c4000000-0000-4000-8000-000000000003','cccccccc-cccc-4ccc-8ccc-cccccccccccc','c2000000-0000-4000-8000-000000000003','queued','2099-12-31 23:59:59+00'),
('d4000000-0000-4000-8000-000000000004','dddddddd-dddd-4ddd-8ddd-dddddddddddd','d2000000-0000-4000-8000-000000000004','queued','2099-12-31 23:59:59+00'),
('e4000000-0000-4000-8000-000000000005','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','e2000000-0000-4000-8000-000000000005','queued','2099-12-31 23:59:59+00');

SET ROLE service_role;
DO $requeue$
DECLARE n integer;
BEGIN
  n := public.velora_requeue_verified_application_preparation_jobs();
  IF n <> 1 THEN RAISE EXCEPTION 'Expected exactly one opted-in, member-owned, fresh-open job to be requeued; got %',n; END IF;
  IF public.velora_application_preparation_is_enabled() IS NOT TRUE THEN
    RAISE EXCEPTION 'Global preparation enablement should be true when one applicant opted in';
  END IF;
END;
$requeue$;

DO $claim$
DECLARE n integer; v_apps uuid[]; v_orgs uuid[];
BEGIN
  SELECT count(*),array_agg(application_id),array_agg(organization_id)
  INTO n,v_apps,v_orgs
  FROM public.velora_claim_application_preparation_jobs(10,'tenant-test-worker');
  IF n <> 2
     OR NOT (v_apps @> ARRAY['a2000000-0000-4000-8000-000000000001'::uuid,'a2000000-0000-4000-8000-000000000006'::uuid])
     OR v_orgs <> ARRAY['aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid,'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'::uuid] THEN
    RAISE EXCEPTION 'Claim crossed opt-in, membership or freshness boundary: n %, apps %, orgs %',n,v_apps,v_orgs;
  END IF;
END;
$claim$;
RESET ROLE;

-- Inspect protected queue rows as the database owner, not service_role.
DO $claim_state$
BEGIN
  IF EXISTS (SELECT 1 FROM public.application_preparation_jobs WHERE id IN (
    'b4000000-0000-4000-8000-000000000002','c4000000-0000-4000-8000-000000000003',
    'd4000000-0000-4000-8000-000000000004','e4000000-0000-4000-8000-000000000005'
  ) AND (available_at < '2099-01-01'::timestamptz OR status='preparing')) THEN
    RAISE EXCEPTION 'Disabled, stale, unverified or non-member application was requeued or claimed';
  END IF;
END;
$claim_state$;

UPDATE public.application_profiles SET auto_prepare_enabled=false;
SET ROLE service_role;
DO $disabled$
BEGIN
  IF public.velora_application_preparation_is_enabled() IS NOT FALSE THEN
    RAISE EXCEPTION 'Preparation should pause when no applicant has opted in';
  END IF;
  IF (SELECT count(*) FROM public.velora_claim_application_preparation_jobs(10,'disabled-worker')) <> 0 THEN
    RAISE EXCEPTION 'Claim function returned jobs after all applicant opt-ins were disabled';
  END IF;
END;
$disabled$;
RESET ROLE;

ROLLBACK;
