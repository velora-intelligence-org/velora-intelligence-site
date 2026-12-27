\\set ON_ERROR_STOP on
-- Fixture-only PostgreSQL 17 contract test. This reproduces the current
-- heartbeat authorization predicate and a claimant-bound candidate guard.
-- It does not connect to Supabase or modify production objects.
begin;

do $roles$
begin
  if not exists(select 1 from pg_roles where rolname='authenticated') then
    create role authenticated nologin;
  end if;
end
$roles$;

create schema auth;
grant usage on schema auth to authenticated;
create function auth.uid() returns uuid
language sql stable
set search_path=pg_catalog
as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant execute on function auth.uid() to authenticated;

create table public.organization_members(
  organization_id uuid not null,
  user_id uuid not null,
  primary key(organization_id,user_id)
);
create table public.automation_jobs(
  id uuid primary key,
  organization_id uuid not null,
  task_family text not null,
  status text not null,
  locked_by text not null,
  locked_at timestamptz not null,
  output jsonb not null default '{}'::jsonb
);
alter table public.automation_jobs enable row level security;
create policy automation_jobs_select_member on public.automation_jobs
  for select to authenticated
  using(exists(select 1 from public.organization_members m
    where m.organization_id=automation_jobs.organization_id
      and m.user_id=auth.uid()));
grant usage on schema public to authenticated;
grant select on public.automation_jobs to authenticated;

create function public.heartbeat_current(p_job_id uuid,p_worker_id text)
returns boolean language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=auth.uid(); v_count integer;
begin
  if v_user is null then raise insufficient_privilege; end if;
  update public.automation_jobs j set locked_at=now()
  where j.id=p_job_id and j.task_family='submission_execution'
    and j.status='running' and j.locked_by=p_worker_id
    and j.organization_id in(
      select m.organization_id from public.organization_members m
      where m.user_id=v_user
    );
  get diagnostics v_count=row_count;
  return v_count=1;
end
$fn$;

create function public.heartbeat_claimant_bound(p_job_id uuid,p_worker_id text)
returns boolean language plpgsql security definer set search_path=''
as $fn$
declare v_user uuid:=auth.uid(); v_count integer;
begin
  if v_user is null then raise insufficient_privilege; end if;
  update public.automation_jobs j set locked_at=now()
  where j.id=p_job_id and j.task_family='submission_execution'
    and j.status='running' and j.locked_by=p_worker_id
    and j.organization_id in(
      select m.organization_id from public.organization_members m
      where m.user_id=v_user
    )
    and j.output->>'claimed_by_user'=v_user::text;
  get diagnostics v_count=row_count;
  return v_count=1;
end
$fn$;
grant execute on function public.heartbeat_current(uuid,text) to authenticated;
grant execute on function public.heartbeat_claimant_bound(uuid,text) to authenticated;

insert into public.organization_members values
 ('11111111-1111-4111-8111-111111111111','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
 ('11111111-1111-4111-8111-111111111111','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.automation_jobs(id,organization_id,task_family,status,locked_by,locked_at,output)
values('cccccccc-cccc-4ccc-8ccc-cccccccccccc',
 '11111111-1111-4111-8111-111111111111','submission_execution','running',
 'worker-user-a','2000-01-01 00:00:00+00',
 '{"claimed_by_user":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"}');

-- User B is a legitimate member of the same workspace and can read the
-- row under the current member SELECT policy, including its worker ID.
set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',true);
do $visibility$
declare v_worker text;
begin
  select locked_by into v_worker from public.automation_jobs
  where id='cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if v_worker is distinct from 'worker-user-a' then
    raise exception 'FAIL: same-organization member could not see fixture worker ID';
  end if;
end
$visibility$;

-- The current production predicate accepts B's heartbeat for A's task.
select case when public.heartbeat_current(
 'cccccccc-cccc-4ccc-8ccc-cccccccccccc','worker-user-a'
) then 'PASS: reproduced cross-member heartbeat on current predicate'
else raise_exception('FAIL: expected current predicate to permit reproduced heartbeat') end;

-- The claimant-bound predicate must reject B and accept A.
select case when not public.heartbeat_claimant_bound(
 'cccccccc-cccc-4ccc-8ccc-cccccccccccc','worker-user-a'
) then 'PASS: claimant-bound predicate rejects other workspace member'
else raise_exception('FAIL: claimant-bound predicate accepted other member') end;

select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',true);
select case when public.heartbeat_claimant_bound(
 'cccccccc-cccc-4ccc-8ccc-cccccccccccc','worker-user-a'
) then 'PASS: claimant-bound predicate accepts actual claimant'
else raise_exception('FAIL: claimant-bound predicate rejected claimant') end;

reset role;
rollback;

select 'PASS: isolated SECURITY DEFINER heartbeat ownership fixture' as result;
