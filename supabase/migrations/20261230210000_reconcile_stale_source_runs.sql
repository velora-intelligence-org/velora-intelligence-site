-- Reconcile abandoned source-run leases in small, auditable batches.
-- This never retries ingestion; it marks stale runs failed for human/operator review.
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
    order by coalesce(r.updated_at, r.started_at, r.created_at), r.id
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
        'stale_run_reconciled: no source-run row update within the configured stale window; no automatic retry'), 2000),
      result_summary = coalesce(r.result_summary, '{}'::jsonb) ||
        jsonb_build_object('stale_run_reconciliation', jsonb_build_object(
          'outcome', 'failed_no_auto_retry',
          'reason', 'no_source_run_update_within_stale_window',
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

comment on function public.velora_reconcile_stale_source_runs(integer,integer) is
  'Service-role-only bounded reconciliation of source runs with no source-run row update for at least 24 hours. Marks failed with an audit reason, clears retry scheduling, and never retries or rewrites recent/non-running rows.';
