-- Explicit per-run ownership and progress heartbeats.
-- Legacy runs have no heartbeat and fall back to their original start/create time.
alter table public.sector_source_runs
  add column if not exists lease_token uuid,
  add column if not exists heartbeat_at timestamptz;

create or replace function public.velora_heartbeat_source_run(
  p_run_id uuid,
  p_lease_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_updated integer := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Source-run heartbeat is service-role only';
  end if;
  if p_run_id is null or p_lease_token is null then
    raise not_null_violation using message = 'Run ID and lease token are required';
  end if;

  update public.sector_source_runs
  set heartbeat_at = clock_timestamp(),
      updated_at = clock_timestamp()
  where id = p_run_id
    and status = 'running'
    and lease_token = p_lease_token
    and not (coalesce(result_summary, '{}'::jsonb) ? 'stale_run_reconciliation');

  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$function$;

create or replace function public.velora_finalize_source_run(
  p_run_id uuid,
  p_lease_token uuid,
  p_status text,
  p_fetched_count integer,
  p_candidate_count integer,
  p_inserted_count integer,
  p_duplicate_count integer,
  p_rejected_count integer,
  p_error_count integer,
  p_error_summary text,
  p_next_retry_at timestamptz,
  p_result_summary jsonb
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_updated integer := 0;
  v_now timestamptz := clock_timestamp();
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Source-run finalization is service-role only';
  end if;
  if p_run_id is null or p_lease_token is null then
    raise not_null_violation using message = 'Run ID and lease token are required';
  end if;
  if p_status not in ('succeeded', 'partial', 'failed') then
    raise check_violation using message = 'Invalid terminal source-run status';
  end if;
  if least(coalesce(p_fetched_count,0),coalesce(p_candidate_count,0),
           coalesce(p_inserted_count,0),coalesce(p_duplicate_count,0),
           coalesce(p_rejected_count,0),coalesce(p_error_count,0)) < 0 then
    raise check_violation using message = 'Source-run counters cannot be negative';
  end if;

  update public.sector_source_runs
  set status = p_status,
      fetched_count = coalesce(p_fetched_count, 0),
      candidate_count = coalesce(p_candidate_count, 0),
      inserted_count = coalesce(p_inserted_count, 0),
      duplicate_count = coalesce(p_duplicate_count, 0),
      rejected_count = coalesce(p_rejected_count, 0),
      error_count = coalesce(p_error_count, 0),
      error_summary = left(p_error_summary, 2000),
      next_retry_at = case when p_status = 'failed' then p_next_retry_at else null end,
      completed_at = v_now,
      heartbeat_at = v_now,
      updated_at = v_now,
      result_summary = coalesce(result_summary, '{}'::jsonb) || coalesce(p_result_summary, '{}'::jsonb)
  where id = p_run_id
    and status = 'running'
    and lease_token = p_lease_token
    and not (coalesce(result_summary, '{}'::jsonb) ? 'stale_run_reconciliation');

  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$function$;

revoke all on function public.velora_heartbeat_source_run(uuid,uuid)
  from public, anon, authenticated, service_role;
revoke all on function public.velora_finalize_source_run(uuid,uuid,text,integer,integer,integer,integer,integer,integer,text,timestamptz,jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.velora_heartbeat_source_run(uuid,uuid) to service_role;
grant execute on function public.velora_finalize_source_run(uuid,uuid,text,integer,integer,integer,integer,integer,integer,text,timestamptz,jsonb) to service_role;

comment on function public.velora_heartbeat_source_run(uuid,uuid) is
  'Service-role-only progress heartbeat. Updates only a running source-run row held by the exact lease token; returns false after ownership is lost.';
comment on function public.velora_finalize_source_run(uuid,uuid,text,integer,integer,integer,integer,integer,integer,text,timestamptz,jsonb) is
  'Service-role-only compare-and-set finalization. Only the exact lease owner can finalize a running source-run row; returns false after reconciliation or ownership loss.';

-- Once heartbeat_at exists, stale reconciliation must use it for new workers.
-- Legacy rows without a heartbeat retain the original start/create timestamp;
-- updated_at is deliberately not treated as proof of importer progress.
create or replace function public.velora_reconcile_stale_source_runs(
  p_stale_after_minutes integer default 1440,
  p_batch_size integer default 50
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_updated integer := 0;
  v_now timestamptz := clock_timestamp();
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Stale source-run reconciliation is service-role only';
  end if;
  if p_stale_after_minutes is null or p_stale_after_minutes < 1440 or p_stale_after_minutes > 43200
     or p_batch_size is null or p_batch_size < 1 or p_batch_size > 100 then
    raise check_violation using message = 'Reconciliation requires a 24-hour to 30-day stale threshold and a batch size from 1 to 100';
  end if;

  with candidates as (
    select r.id
    from public.sector_source_runs r
    where r.status = 'running'
      and coalesce(r.heartbeat_at, r.started_at, r.created_at) <
        v_now - make_interval(mins => p_stale_after_minutes)
    order by coalesce(r.heartbeat_at, r.started_at, r.created_at), r.id
    limit p_batch_size
    for update skip locked
  )
  update public.sector_source_runs r
  set status = 'failed',
      completed_at = v_now,
      updated_at = v_now,
      next_retry_at = null,
      error_count = greatest(r.error_count, 1),
      error_summary = left(concat_ws(' | ', nullif(r.error_summary, ''),
        'stale_run_reconciled: no source-run heartbeat within the configured stale window; no automatic retry'), 2000),
      result_summary = coalesce(r.result_summary, '{}'::jsonb) ||
        jsonb_build_object('stale_run_reconciliation', jsonb_build_object(
          'outcome', 'failed_no_auto_retry',
          'reason', 'no_source_run_heartbeat_within_stale_window',
          'reconciled_at', v_now,
          'stale_after_minutes', p_stale_after_minutes
        ))
  from candidates c
  where r.id = c.id;

  get diagnostics v_updated = row_count;
  return v_updated;
end;
$function$;

revoke all on function public.velora_reconcile_stale_source_runs(integer,integer)
  from public, anon, authenticated, service_role;
grant execute on function public.velora_reconcile_stale_source_runs(integer,integer)
  to service_role;
