\set ON_ERROR_STOP on

create schema if not exists auth;
do $roles$
begin
  create role anon nologin;
exception when duplicate_object then null;
end
$roles$;
do $roles$
begin
  create role authenticated nologin;
exception when duplicate_object then null;
end
$roles$;

create or replace function auth.uid()
returns uuid language sql stable
as $fn$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $fn$;

create table public.organization_members (
  organization_id uuid not null,
  user_id uuid not null,
  primary key(organization_id,user_id)
);

create table public.automation_jobs (
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid not null,
  task_family text not null,
  status text not null,
  locked_by text,
  locked_at timestamptz,
  completed_at timestamptz,
  output jsonb not null default '{}'::jsonb,
  input_refs jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create table public.job_applications (
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid not null,
  execution_state text not null default 'not_queued',
  execution_last_report jsonb not null default '{}'::jsonb,
  execution_last_error text,
  submission_reference text,
  submission_evidence_url text,
  updated_at timestamptz not null default now()
);

create table public.velora_submission_cases (
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid not null,
  application_type text not null,
  source_table text not null,
  source_record_id uuid not null,
  status text not null default 'draft',
  execution_report jsonb not null default '{}'::jsonb,
  execution_error text,
  submitted_at timestamptz,
  submission_reference text,
  submission_evidence_url text,
  updated_at timestamptz not null default now(),
  constraint velora_submission_cases_status_check check(status in (
    'draft','ready_for_review','queued','claimed','filled_waiting_review',
    'human_checkpoint','submission_unknown','receipt_detected','submitted','withdrawn'
  ))
);
alter table public.velora_submission_cases enable row level security;
create policy velora_submission_cases_insert_own on public.velora_submission_cases
  for insert to authenticated with check(created_by=auth.uid());
create policy velora_submission_cases_update_own on public.velora_submission_cases
  for update to authenticated using(created_by=auth.uid()) with check(created_by=auth.uid());
grant select,insert,update on public.velora_submission_cases to authenticated;

create table public.automation_job_events (
  id bigint generated always as identity primary key,
  organization_id uuid not null,
  job_id uuid not null,
  actor_id uuid,
  event_type text not null,
  message text not null,
  details jsonb not null default '{}'::jsonb
);

\ir ../supabase/migrations/20261228220000_keep_worker_receipts_unverified.sql

insert into public.organization_members values
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111'),
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222');

insert into public.job_applications(id,organization_id,created_by)
values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111');

insert into public.velora_submission_cases(
 id,organization_id,created_by,application_type,source_table,source_record_id,status
) values
 ('cccccccc-cccc-cccc-cccc-cccccccccccc','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','job','job_applications','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','ready_for_review'),
 ('dddddddd-dddd-dddd-dddd-dddddddddddd','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','grant','global_funding_applications','eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee','ready_for_review');

insert into public.automation_jobs(
 id,organization_id,created_by,task_family,status,locked_by,locked_at,input_refs
) values
 ('ffffffff-ffff-ffff-ffff-ffffffffffff','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','application_submission','running','worker-owner-01',now(),
  '[{"entity_type":"job_application","entity_id":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}]'::jsonb),
 ('99999999-9999-9999-9999-999999999999','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','submission_execution','running','worker-owner-02',now(),
  '[{"entity_type":"submission_case","entity_id":"dddddddd-dddd-dddd-dddd-dddddddddddd"}]'::jsonb);

-- A same-workspace member cannot report against another user's task lease.
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
do $cross_user$
begin
  begin
    perform public.velora_report_browser_application_task(
      'ffffffff-ffff-ffff-ffff-ffffffffffff','worker-owner-01',
      '{"confirmation_reference":"FAKE-123"}'::jsonb,'receipt_detected'
    );
    raise exception 'FAIL: cross-user browser receipt report was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%Active task lease%' then raise; end if;
  end;
  begin
    perform public.velora_report_submission_task(
      '99999999-9999-9999-9999-999999999999','worker-owner-02','receipt_detected',
      '{"confirmation_url":"https://attacker.example/fake"}'::jsonb
    );
    raise exception 'FAIL: cross-user submission receipt report was accepted';
  exception when insufficient_privilege then
    if sqlerrm not like '%Active execution lease%' then raise; end if;
  end;
end
$cross_user$;

-- The task creator may report a candidate, but it remains pending and cannot
-- complete the job or populate confirmed submission fields.
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select public.velora_report_browser_application_task(
 'ffffffff-ffff-ffff-ffff-ffffffffffff','worker-owner-01',
 '{"confirmation_reference":"FAKE-BROWSER-123"}'::jsonb,'receipt_detected'
);
select public.velora_report_submission_task(
 '99999999-9999-9999-9999-999999999999','worker-owner-02','receipt_detected',
 '{"confirmation_url":"https://attacker.example/fake"}'::jsonb
);

do $pending$
begin
  if (select execution_state from public.job_applications
      where id='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') <> 'receipt_claimed' then
    raise exception 'FAIL: browser receipt candidate was not left pending';
  end if;
  if (select submission_reference is not null or submission_evidence_url is not null
      from public.job_applications where id='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') then
    raise exception 'FAIL: browser candidate was written as confirmed evidence';
  end if;
  if (select status from public.velora_submission_cases
      where id='cccccccc-cccc-cccc-cccc-cccccccccccc') <> 'receipt_claimed' then
    raise exception 'FAIL: linked normalized case was not left pending';
  end if;
  if (select status from public.velora_submission_cases
      where id='dddddddd-dddd-dddd-dddd-dddddddddddd') <> 'receipt_claimed' then
    raise exception 'FAIL: submission case was not left pending';
  end if;
  if (select status from public.automation_jobs
      where id='ffffffff-ffff-ffff-ffff-ffffffffffff') <> 'waiting_human' then
    raise exception 'FAIL: browser task was incorrectly completed';
  end if;
  if (select status from public.automation_jobs
      where id='99999999-9999-9999-9999-999999999999') <> 'waiting_human' then
    raise exception 'FAIL: submission task was incorrectly completed';
  end if;
  if (select completed_at is not null from public.automation_jobs
      where id in ('ffffffff-ffff-ffff-ffff-ffffffffffff','99999999-9999-9999-9999-999999999999')
      limit 1) then
    raise exception 'FAIL: receipt candidate completed a task';
  end if;
  if exists(select 1 from public.automation_jobs
      where id in ('ffffffff-ffff-ffff-ffff-ffffffffffff','99999999-9999-9999-9999-999999999999')
        and output->>'automatic_retry_blocked' <> 'true') then
    raise exception 'FAIL: receipt candidate did not block automatic retry';
  end if;
  if exists(select 1 from public.velora_submission_cases
      where status='receipt_claimed'
        and (submission_reference is not null or submission_evidence_url is not null)) then
    raise exception 'FAIL: normalized receipt candidate populated confirmed fields';
  end if;
end
$pending$;

-- Direct authenticated table updates cannot promote a receipt candidate to submitted.
set role authenticated;
do $direct_promotion$
begin
  begin
    update public.velora_submission_cases
      set status='submitted'
      where id='dddddddd-dddd-dddd-dddd-dddddddddddd';
    raise exception 'FAIL: direct authenticated update promoted an unverified receipt';
  exception when insufficient_privilege then
    null;
  end;
end
$direct_promotion$;
reset role;

do $final$
begin
  if (select status from public.velora_submission_cases
      where id='dddddddd-dddd-dddd-dddd-dddddddddddd') <> 'receipt_claimed' then
    raise exception 'FAIL: direct update changed the receipt candidate state';
  end if;
  if not exists(select 1 from public.automation_job_events
      where event_type='submission_agent_receipt_claimed') then
    raise exception 'FAIL: receipt candidate audit event missing';
  end if;
end
$final$;

select 'worker receipt candidate integrity regression passed' as result;
