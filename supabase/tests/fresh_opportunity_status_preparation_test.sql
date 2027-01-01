\set ON_ERROR_STOP on

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then execute 'create role anon nologin'; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then execute 'create role authenticated nologin'; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then execute 'create role service_role nologin bypassrls'; end if;
end
$roles$;

create table public.sector_opportunities (
  id uuid primary key,
  organization_id uuid not null,
  source_name text not null,
  source_verified boolean not null default false,
  current_status_verification text not null default 'unverified',
  current_status_checked_at timestamptz,
  deadline_at timestamptz,
  eligibility_status text not null default 'unassessed',
  source_url text,
  title text not null,
  evidence_excerpt text,
  eligibility_summary text,
  buyer_or_counterparty text,
  country text,
  published_at timestamptz,
  source_record_id text
);

create table public.automation_jobs (
  id uuid primary key,
  organization_id uuid not null,
  source_opportunity_id uuid not null references public.sector_opportunities(id),
  task_family text not null,
  status text not null,
  input_refs jsonb not null,
  instructions text not null,
  available_at timestamptz not null,
  last_error text,
  updated_at timestamptz not null default now()
);

create table public.job_applications (
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid not null,
  status text not null,
  source_opportunity_id uuid not null references public.sector_opportunities(id)
);

create table public.application_preparation_jobs (
  id uuid primary key,
  application_id uuid not null references public.job_applications(id),
  organization_id uuid not null,
  status text not null,
  available_at timestamptz not null,
  last_error text,
  updated_at timestamptz not null default now()
);

\ir ../migrations/20270101021000_require_fresh_verified_open_status_for_preparation.sql

DO $execution_boundary$
BEGIN
  IF has_function_privilege('anon','public.velora_refresh_canadabuys_triage_tasks()','EXECUTE')
     OR has_function_privilege('authenticated','public.velora_refresh_canadabuys_triage_tasks()','EXECUTE')
     OR NOT has_function_privilege('service_role','public.velora_refresh_canadabuys_triage_tasks()','EXECUTE') THEN
    RAISE EXCEPTION 'CanadaBuys triage refresh must be service-role only';
  END IF;
  IF has_function_privilege('anon','public.velora_requeue_verified_application_preparation_jobs()','EXECUTE')
     OR has_function_privilege('authenticated','public.velora_requeue_verified_application_preparation_jobs()','EXECUTE')
     OR NOT has_function_privilege('service_role','public.velora_requeue_verified_application_preparation_jobs()','EXECUTE') THEN
    RAISE EXCEPTION 'verified application requeue must be service-role only';
  END IF;
END
$execution_boundary$;

insert into public.sector_opportunities(
 id,organization_id,source_name,source_verified,current_status_verification,current_status_checked_at,
 deadline_at,eligibility_status,source_url,title,evidence_excerpt,eligibility_summary,buyer_or_counterparty,country,published_at,source_record_id
) values
 ('10000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV',true,'verified_open',now()-interval '1 hour',now()+interval '10 days','unassessed','https://canadabuys.canada.ca/notices/1','Fresh official tender','Official CSV evidence','Not assessed','Buyer A','Canada',now()-interval '2 days','REF-1'),
 ('20000000-0000-4000-8000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV',true,'verified_open',now()-interval '25 hours',now()+interval '10 days','unassessed','https://canadabuys.canada.ca/notices/2','Stale official tender','Official CSV evidence','Not assessed','Buyer B','Canada',now()-interval '2 days','REF-2'),
 ('30000000-0000-4000-8000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV',true,'verified_open',now()+interval '1 hour',now()+interval '10 days','unassessed','https://canadabuys.canada.ca/notices/3','Future-dated official tender','Official CSV evidence','Not assessed','Buyer C','Canada',now()-interval '2 days','REF-3'),
 ('40000000-0000-4000-8000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','CanadaBuys — Open Tender Notices CSV',true,'verified_open',null,now()+interval '10 days','unassessed','https://canadabuys.canada.ca/notices/4','Missing-check official tender','Official CSV evidence','Not assessed','Buyer D','Canada',now()-interval '2 days','REF-4');

insert into public.automation_jobs(
 id,organization_id,source_opportunity_id,task_family,status,input_refs,instructions,available_at,last_error
) values
 ('a0000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','10000000-0000-4000-8000-000000000001','source_opportunity_triage','queued','[{"source_verified":true,"current_status_verification":"verified_open"}]','Review source_verified value (false).','2099-12-31T23:59:59Z','WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS: current tender status is not verified open.'),
 ('a0000000-0000-4000-8000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','20000000-0000-4000-8000-000000000002','source_opportunity_triage','queued','[{"source_verified":true,"current_status_verification":"verified_open"}]','Review source_verified value (true).',now(),null),
 ('a0000000-0000-4000-8000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','30000000-0000-4000-8000-000000000003','source_opportunity_triage','queued','[{"source_verified":true,"current_status_verification":"verified_open"}]','Review source_verified value (true).',now(),null),
 ('a0000000-0000-4000-8000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','40000000-0000-4000-8000-000000000004','source_opportunity_triage','queued','[{"source_verified":true,"current_status_verification":"verified_open"}]','Review source_verified value (true).',now(),null);

insert into public.job_applications(id,organization_id,created_by,status,source_opportunity_id) values
 ('b0000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','b07f388c-71a4-42d4-9656-71167f21a8fc','Queued','10000000-0000-4000-8000-000000000001'),
 ('b0000000-0000-4000-8000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','b07f388c-71a4-42d4-9656-71167f21a8fc','Queued','20000000-0000-4000-8000-000000000002'),
 ('b0000000-0000-4000-8000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','b07f388c-71a4-42d4-9656-71167f21a8fc','Queued','30000000-0000-4000-8000-000000000003'),
 ('b0000000-0000-4000-8000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','b07f388c-71a4-42d4-9656-71167f21a8fc','Queued','40000000-0000-4000-8000-000000000004');

insert into public.application_preparation_jobs(id,application_id,organization_id,status,available_at,last_error) values
 ('c0000000-0000-4000-8000-000000000001','b0000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','queued','2099-12-31T23:59:59Z','WAITING_FOR_SOURCE_VERIFICATION'),
 ('c0000000-0000-4000-8000-000000000002','b0000000-0000-4000-8000-000000000002','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','queued','2099-12-31T23:59:59Z','WAITING_FOR_SOURCE_VERIFICATION'),
 ('c0000000-0000-4000-8000-000000000003','b0000000-0000-4000-8000-000000000003','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','queued','2099-12-31T23:59:59Z','WAITING_FOR_SOURCE_VERIFICATION'),
 ('c0000000-0000-4000-8000-000000000004','b0000000-0000-4000-8000-000000000004','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','queued','2099-12-31T23:59:59Z','WAITING_FOR_SOURCE_VERIFICATION'),
 ('c0000000-0000-4000-8000-000000000005','b0000000-0000-4000-8000-000000000001','fe577b61-ce5a-4a47-9663-32cf9a19b2d7','queued','2099-12-31T23:59:59Z','WAITING_FOR_USER_CONFIRMATION: owner review required');

set role service_role;
select public.velora_refresh_canadabuys_triage_tasks();
select public.velora_requeue_verified_application_preparation_jobs();
reset role;

do $assert_freshness$
begin
  if not exists(select 1 from public.automation_jobs where id='a0000000-0000-4000-8000-000000000001' and available_at <= now() and last_error is null) then
    raise exception 'FAIL: fresh CanadaBuys triage task was not released';
  end if;
  if not exists(select 1 from public.automation_jobs where id='a0000000-0000-4000-8000-000000000002' and available_at >= '2099-01-01'::timestamptz and last_error like '%stale%') then
    raise exception 'FAIL: stale CanadaBuys triage task was released';
  end if;
  if not exists(select 1 from public.automation_jobs where id='a0000000-0000-4000-8000-000000000003' and available_at >= '2099-01-01'::timestamptz and last_error like '%stale%') then
    raise exception 'FAIL: future-dated CanadaBuys triage task was released';
  end if;
  if not exists(select 1 from public.automation_jobs where id='a0000000-0000-4000-8000-000000000004' and available_at >= '2099-01-01'::timestamptz and last_error like '%missing or stale%') then
    raise exception 'FAIL: CanadaBuys triage task with missing check timestamp was released';
  end if;

  if not exists(select 1 from public.application_preparation_jobs where id='c0000000-0000-4000-8000-000000000001' and available_at <= now() and last_error is null) then
    raise exception 'FAIL: fresh application preparation job was not released';
  end if;
  if not exists(select 1 from public.application_preparation_jobs where id='c0000000-0000-4000-8000-000000000002' and available_at >= '2099-01-01'::timestamptz) then
    raise exception 'FAIL: stale application preparation job was released';
  end if;
  if not exists(select 1 from public.application_preparation_jobs where id='c0000000-0000-4000-8000-000000000003' and available_at >= '2099-01-01'::timestamptz) then
    raise exception 'FAIL: future-dated application preparation job was released';
  end if;
  if not exists(select 1 from public.application_preparation_jobs where id='c0000000-0000-4000-8000-000000000004' and available_at >= '2099-01-01'::timestamptz) then
    raise exception 'FAIL: application preparation job with missing check timestamp was released';
  end if;
  if not exists(select 1 from public.application_preparation_jobs where id='c0000000-0000-4000-8000-000000000005' and available_at >= '2099-01-01'::timestamptz and last_error='WAITING_FOR_USER_CONFIRMATION: owner review required') then
    raise exception 'FAIL: unrelated owner-confirmation hold was released by source verification';
  end if;
end
$assert_freshness$;

select 'PASS: opportunity preparation requires a non-future status check within 24 hours' as result;
