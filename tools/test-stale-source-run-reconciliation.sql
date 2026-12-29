-- Disposable PostgreSQL regression test. CI runs this in a dedicated database.
-- Build only the minimum schema required by the maintenance function.
do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end;
$roles$;

create table public.sector_source_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  source_name text not null,
  importer_key text not null,
  trigger_type text not null,
  status text not null check (status in ('queued','running','succeeded','partial','failed','skipped')),
  idempotency_key text,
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
  updated_at timestamptz not null default now(),
  unique (organization_id, idempotency_key)
);

\ir ../supabase/migrations/20261229210000_reconcile_stale_sector_source_runs.sql

-- Local/staging regression fixture. Run inside a disposable database with the Velora schema.
-- The transaction rolls back all synthetic ledger rows.
begin;

do $setup$
declare
  v_org uuid := 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7';
  v_stale uuid;
  v_recent uuid;
  v_terminal uuid;
  v_unsupported_rejected boolean := false;
  v_age_rejected boolean := false;
  v_limit_rejected boolean := false;
begin
  insert into public.sector_source_runs (
    organization_id, source_name, importer_key, trigger_type, status,
    idempotency_key, attempt_number, started_at, created_by
  ) values (
    v_org, 'Test Grants.gov detail run', 'grantsgov-details', 'scheduled', 'running',
    'test-stale-reconcile:' || gen_random_uuid()::text, 1, now() - interval '3 hours', null
  ) returning id into v_stale;

  insert into public.sector_source_runs (
    organization_id, source_name, importer_key, trigger_type, status,
    idempotency_key, attempt_number, started_at, created_by
  ) values (
    v_org, 'Recent Grants.gov run', 'grantsgov', 'scheduled', 'running',
    'test-recent-reconcile:' || gen_random_uuid()::text, 1, now() - interval '29 minutes', null
  ) returning id into v_recent;

  insert into public.sector_source_runs (
    organization_id, source_name, importer_key, trigger_type, status,
    idempotency_key, attempt_number, started_at, completed_at, created_by
  ) values (
    v_org, 'Already completed Grants.gov run', 'grantsgov', 'scheduled', 'succeeded',
    'test-terminal-reconcile:' || gen_random_uuid()::text, 1,
    now() - interval '4 hours', now() - interval '3 hours', null
  ) returning id into v_terminal;

  begin
    perform * from private.velora_reconcile_stale_sector_source_runs(array['not-allowlisted'], interval '2 hours', 10);
  exception when others then
    v_unsupported_rejected := true;
  end;
  if not v_unsupported_rejected then raise exception 'Unsupported importer was not rejected'; end if;

  begin
    perform * from private.velora_reconcile_stale_sector_source_runs(array['grantsgov'], interval '29 minutes', 10);
  exception when others then
    v_age_rejected := true;
  end;
  if not v_age_rejected then raise exception 'Age below minimum was not rejected'; end if;

  begin
    perform * from private.velora_reconcile_stale_sector_source_runs(array['grantsgov'], interval '2 hours', 501);
  exception when others then
    v_limit_rejected := true;
  end;
  if not v_limit_rejected then raise exception 'Excessive batch size was not rejected'; end if;

  -- Invoke the maintenance function before asserting its effects.
  perform * from private.velora_reconcile_stale_sector_source_runs(
    array['grantsgov-details'], interval '2 hours', 10
  );

  if not exists (
    select 1 from public.sector_source_runs
    where id = v_stale and status = 'failed' and completed_at is not null
      and error_summary like '%execution outcome unknown%'
      and result_summary->>'automatic_retry' = 'false'
  ) then raise exception 'Stale run was not reconciled with no-retry evidence'; end if;

  if not exists (
    select 1 from public.sector_source_runs
    where id = v_recent and status = 'running' and completed_at is null
  ) then raise exception 'Recent running row was changed'; end if;

  if not exists (
    select 1 from public.sector_source_runs
    where id = v_terminal and status = 'succeeded'
  ) then raise exception 'Terminal row was changed'; end if;

  if not has_function_privilege('service_role', 'private.velora_reconcile_stale_sector_source_runs(text[],interval,integer)', 'EXECUTE') then
    raise exception 'service_role cannot execute reconciliation function';
  end if;
  if has_function_privilege('anon', 'private.velora_reconcile_stale_sector_source_runs(text[],interval,integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'private.velora_reconcile_stale_sector_source_runs(text[],interval,integer)', 'EXECUTE') then
    raise exception 'Untrusted role can execute reconciliation function';
  end if;
end;
$setup$;

-- Verify the granted role can invoke the function through its intended privilege boundary.
set role service_role;
select count(*) from private.velora_reconcile_stale_sector_source_runs(array['grantsgov'], interval '2 hours', 10);
reset role;

rollback;
