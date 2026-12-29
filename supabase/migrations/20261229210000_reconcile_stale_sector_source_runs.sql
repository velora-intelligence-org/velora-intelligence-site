-- Reconcile abandoned source-run ledger rows without replaying importers or mutating opportunities.
-- This is an internal maintenance primitive; callers must separately correlate invocation evidence.
create schema if not exists private;

create or replace function private.velora_reconcile_stale_sector_source_runs(
  p_importer_keys text[] default array['grantsgov', 'grantsgov-details']::text[],
  p_min_age interval default interval '2 hours',
  p_limit integer default 100
)
returns table (
  reconciled_run_id uuid,
  reconciled_importer_key text,
  original_started_at timestamptz,
  reconciled_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz := clock_timestamp();
  v_allowed constant text[] := array['grantsgov', 'grantsgov-details']::text[];
begin
  if p_importer_keys is null
     or cardinality(p_importer_keys) = 0
     or exists (select 1 from unnest(p_importer_keys) as requested(key)
                where requested.key is null or not (requested.key = any(v_allowed))) then
    raise exception 'Unsupported importer allowlist';
  end if;

  if p_min_age is null or p_min_age < interval '30 minutes'
     or p_min_age > interval '30 days' then
    raise exception 'p_min_age must be between 30 minutes and 30 days';
  end if;

  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise exception 'p_limit must be between 1 and 500';
  end if;

  return query
  with candidates as (
    select r.id
    from public.sector_source_runs as r
    where r.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
      and r.importer_key = any(p_importer_keys)
      and r.status = 'running'
      and r.completed_at is null
      and r.started_at is not null
      and r.started_at <= v_now - p_min_age
    order by r.started_at asc, r.id asc
    for update skip locked
    limit p_limit
  )
  update public.sector_source_runs as r
  set status = 'failed',
      next_retry_at = null,
      updated_at = v_now,
      completed_at = greatest(v_now, r.started_at),
      error_summary = left(
        concat_ws(E'\n', nullif(r.error_summary, ''),
          'STALE_RUN_RECONCILED: execution outcome unknown after configured age threshold; no retry was initiated.'),
        1500
      ),
      result_summary = coalesce(r.result_summary, '{}'::jsonb)
        || jsonb_build_object(
          'stale_run_reconciled_at', v_now,
          'stale_run_reconciliation_reason', 'running beyond configured age threshold; execution outcome unknown',
          'automatic_retry', false
        )
  from candidates as c
  where r.id = c.id
    and r.status = 'running'
    and r.completed_at is null
  returning r.id, r.importer_key, r.started_at, r.completed_at;
end;
$function$;

revoke all on function private.velora_reconcile_stale_sector_source_runs(text[], interval, integer)
  from public, anon, authenticated;
grant usage on schema private to service_role;
grant execute on function private.velora_reconcile_stale_sector_source_runs(text[], interval, integer)
  to service_role;
