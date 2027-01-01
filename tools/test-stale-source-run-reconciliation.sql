\set ON_ERROR_STOP on

do $roles$
begin
  if not exists(select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_roles where rolname='service_role') then create role service_role nologin bypassrls; end if;
end
$roles$;

create schema auth;
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role',true),'')
$$;
grant usage on schema auth to authenticated,service_role;
grant execute on function auth.role() to authenticated,service_role;

create table public.sector_source_runs(
  id uuid primary key,
  organization_id uuid not null,
  source_registry_id uuid,
  source_name text not null,
  importer_key text not null,
  trigger_type text not null default 'manual',
  status text not null default 'queued',
  idempotency_key text,
  lease_token uuid,
  heartbeat_at timestamptz,
  attempt_number integer not null default 1,
  fetched_count integer not null default 0,
  candidate_count integer not null default 0,
  inserted_count integer not null default 0,
  duplicate_count integer not null default 0,
  rejected_count integer not null default 0,
  error_count integer not null default 0,
  error_summary text,
  result_summary jsonb not null default '{}'::jsonb,
  started_at timestamptz,
  completed_at timestamptz,
  next_retry_at timestamptz,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

\ir ../supabase/migrations/20261230210000_reconcile_stale_source_runs.sql
\ir ../supabase/migrations/20261230230000_prevent_reconciled_source_run_overwrite.sql
\ir ../supabase/migrations/20261231010000_add_source_run_lease_heartbeats.sql

insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status,started_at,created_at,updated_at,next_retry_at)
values
 ('10000000-0000-4000-8000-000000000001','11111111-1111-4111-8111-111111111111','Old source A','import-a','running',now()-interval '30 hours',now()-interval '30 hours',now()-interval '30 hours',now()+interval '1 hour'),
 ('10000000-0000-4000-8000-000000000002','11111111-1111-4111-8111-111111111111','Old source B','import-b','running',now()-interval '26 hours',now()-interval '26 hours',now()-interval '26 hours',now()+interval '1 hour'),
 ('10000000-0000-4000-8000-000000000003','11111111-1111-4111-8111-111111111111','Recent source','import-c','running',now()-interval '2 hours',now()-interval '2 hours',now()-interval '2 hours',null),
 ('10000000-0000-4000-8000-000000000004','11111111-1111-4111-8111-111111111111','Finished source','import-d','succeeded',now()-interval '3 days',now()-interval '3 days',now()-interval '3 days',null),
 ('10000000-0000-4000-8000-000000000005','11111111-1111-4111-8111-111111111111','Old but active source','import-e','running',now()-interval '30 hours',now()-interval '30 hours',now()-interval '30 hours',null);

insert into public.sector_source_runs(id,organization_id,source_name,importer_key,status,idempotency_key,lease_token,heartbeat_at,started_at,created_at,updated_at)
values ('10000000-0000-4000-8000-000000000006','11111111-1111-4111-8111-111111111111','Heartbeat-owned source','import-f','running','lease-test','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',now()-interval '30 hours',now()-interval '30 hours',now()-interval '30 hours',now()-interval '30 hours');

update public.sector_source_runs set heartbeat_at=now()-interval '10 minutes' where id='10000000-0000-4000-8000-000000000005';

select set_config('request.jwt.claim.role','authenticated',false);
do $denied$
begin
  begin
    perform public.velora_reconcile_stale_source_runs(1440,10);
    raise exception 'FAIL: authenticated role reconciled source runs';
  exception when insufficient_privilege then null;
  end;
end
$denied$;

select set_config('request.jwt.claim.role','service_role',false);

-- A valid heartbeat refreshes only the row owned by the exact lease token.
select 1 / ((not public.velora_heartbeat_source_run('10000000-0000-4000-8000-000000000006','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'))::int);
select 1 / ((public.velora_heartbeat_source_run('10000000-0000-4000-8000-000000000006','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'))::int);
do $heartbeat$
begin
 if not exists(select 1 from public.sector_source_runs where id='10000000-0000-4000-8000-000000000006'
   and heartbeat_at > now()-interval '15 minutes' and status='running') then
   raise exception 'FAIL: valid lease heartbeat did not refresh the running row';
 end if;
end
$heartbeat$;

-- Wrong lease tokens cannot finalize; the correct owner can finalize exactly once.
select 1 / ((not public.velora_finalize_source_run(
 '10000000-0000-4000-8000-000000000006','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
 'succeeded',1,1,1,0,0,0,null,null,'{}'::jsonb))::int);
select 1 / ((public.velora_finalize_source_run(
 '10000000-0000-4000-8000-000000000006','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 'succeeded',1,1,1,0,0,0,null,null,'{"test":"lease_cas"}'::jsonb))::int);
select 1 / ((not public.velora_heartbeat_source_run('10000000-0000-4000-8000-000000000006','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'))::int);


select 1 / ((public.velora_reconcile_stale_source_runs(1440,1)=1)::int);
do $bounded$
begin
 if (select count(*) from public.sector_source_runs where status='failed') <> 1 then
   raise exception 'FAIL: reconciliation did not honor batch size one';
 end if;
 if (select count(*) from public.sector_source_runs where status='running') <> 3 then
   raise exception 'FAIL: recent run, heartbeat-fresh run or second stale run changed during bounded reconciliation';
 end if;
 if not exists(select 1 from public.sector_source_runs
   where status='failed' and next_retry_at is null and completed_at is not null
     and error_count >= 1
     and result_summary->'stale_run_reconciliation'->>'outcome'='failed_no_auto_retry') then
   raise exception 'FAIL: stale run lacks explicit no-auto-retry audit outcome';
 end if;
end
$bounded$;

select 1 / ((public.velora_reconcile_stale_source_runs(1440,10)=1)::int);

-- A worker that resumes after reconciliation must not overwrite the terminal
-- failed state, even when it updates by run ID only (legacy importer behavior).
do $stale_worker_cannot_finalize$
declare
 v_reconciled_id uuid;
begin
 select id into v_reconciled_id
 from public.sector_source_runs
 where result_summary ? 'stale_run_reconciliation'
 order by completed_at
 limit 1;

 begin
   update public.sector_source_runs
   set status='succeeded', completed_at=now(), inserted_count=999
   where id=v_reconciled_id;
   raise exception 'FAIL: stale worker overwrote a reconciled run';
 exception when object_not_in_prerequisite_state then
   null;
 end;

 if not exists(select 1 from public.sector_source_runs
   where id=v_reconciled_id and status='failed'
     and inserted_count=0 and next_retry_at is null
     and result_summary->'stale_run_reconciliation'->>'outcome'='failed_no_auto_retry') then
   raise exception 'FAIL: stale worker changed reconciled terminal state or audit evidence';
 end if;
end
$stale_worker_cannot_finalize$;

do $complete$
begin
 if (select count(*) from public.sector_source_runs where status='failed') <> 2 then
   raise exception 'FAIL: second stale run was not reconciled on next bounded pass';
 end if;
 if (select count(*) from public.sector_source_runs where status='running') <> 2 then
   raise exception 'FAIL: recent or heartbeat-fresh running row was incorrectly reconciled';
 end if;
 if not exists(select 1 from public.sector_source_runs
   where id='10000000-0000-4000-8000-000000000005' and status='running'
     and heartbeat_at > now()-interval '15 minutes') then
   raise exception 'FAIL: run with a fresh explicit heartbeat was incorrectly reconciled';
 end if;
 if not exists(select 1 from public.sector_source_runs where id='10000000-0000-4000-8000-000000000004' and status='succeeded') then
   raise exception 'FAIL: pre-existing completed row was modified';
 end if;
 if not exists(select 1 from public.sector_source_runs where id='10000000-0000-4000-8000-000000000006' and status='succeeded'
   and result_summary->>'test'='lease_cas') then
   raise exception 'FAIL: correctly finalized lease-owned row was not preserved';
 end if;
end
$complete$;

select 'PASS: bounded stale source-run reconciliation is service-role-only, auditable and no-retry' as result;
