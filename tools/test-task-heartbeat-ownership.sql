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
returns uuid
language sql
stable
as $fn$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$fn$;

create table public.organization_members (
  organization_id uuid not null,
  user_id uuid not null,
  primary key (organization_id, user_id)
);

create table public.automation_jobs (
  id uuid primary key,
  organization_id uuid not null,
  created_by uuid not null,
  task_family text not null,
  status text not null,
  locked_by text not null,
  locked_at timestamptz not null,
  updated_at timestamptz not null
);

\ir ../supabase/migrations/20261228200000_bind_worker_heartbeats_to_task_owner.sql

insert into public.organization_members(organization_id, user_id) values
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111'),
 ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','22222222-2222-2222-2222-222222222222');

insert into public.automation_jobs(
 id, organization_id, created_by, task_family, status, locked_by, locked_at, updated_at
) values
 ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','application_submission','running','worker-user-one',now()-interval '10 minutes',now()-interval '10 minutes'),
 ('cccccccc-cccc-cccc-cccc-cccccccccccc','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa','11111111-1111-1111-1111-111111111111','submission_execution','running','worker-user-one',now()-interval '10 minutes',now()-interval '10 minutes');

-- Same-workspace user cannot extend the first user's browser lease, even with
-- the exact job and worker identifiers.
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222',false);
do $negative_browser$
begin
  begin
    perform public.velora_heartbeat_browser_application_task(
      'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','worker-user-one'
    );
    raise exception 'FAIL: another workspace member refreshed the browser lease';
  exception when insufficient_privilege then
    if sqlerrm not like '%Active task lease not found%' then raise; end if;
  end;
end
$negative_browser$;

do $unchanged_browser$
begin
  if (select locked_at > now()-interval '2 minutes' from public.automation_jobs
      where id='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb') then
    raise exception 'FAIL: unauthorized browser heartbeat changed locked_at';
  end if;
end
$unchanged_browser$;

-- Same-workspace user cannot extend the first user's submission lease.
do $negative_submission$
begin
  begin
    perform public.velora_heartbeat_submission_task(
      'cccccccc-cccc-cccc-cccc-cccccccccccc','worker-user-one'
    );
    raise exception 'FAIL: another workspace member refreshed the submission lease';
  exception when insufficient_privilege then
    if sqlerrm not like '%Active submission lease not found%' then raise; end if;
  end;
end
$negative_submission$;

-- The task creator can still heartbeat both task families.
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111',false);
select public.velora_heartbeat_browser_application_task(
 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb','worker-user-one'
);
select public.velora_heartbeat_submission_task(
 'cccccccc-cccc-cccc-cccc-cccccccccccc','worker-user-one'
);

do $positive$
begin
  if (select count(*) from public.automation_jobs
      where id in (
        'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
        'cccccccc-cccc-cccc-cccc-cccccccccccc'
      ) and locked_at > now()-interval '1 minute') <> 2 then
    raise exception 'FAIL: task creator could not refresh both leases';
  end if;
end
$positive$;

select 'task heartbeat ownership regression test passed' as result;
