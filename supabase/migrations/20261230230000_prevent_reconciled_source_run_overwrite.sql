-- A reconciled stale run is terminal: a worker that resumes after its lease
-- was reclaimed must not overwrite the audit outcome using an ID-only update.
create or replace function public.velora_prevent_reconciled_source_run_mutation()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if coalesce(old.result_summary, '{}'::jsonb) ? 'stale_run_reconciliation' then
    raise exception using
      errcode = '55000',
      message = 'Source run was reconciled as stale; the former worker no longer owns this run';
  end if;
  return new;
end;
$function$;

revoke all on function public.velora_prevent_reconciled_source_run_mutation()
  from public, anon, authenticated, service_role;

drop trigger if exists prevent_reconciled_source_run_mutation
  on public.sector_source_runs;

create trigger prevent_reconciled_source_run_mutation
before update on public.sector_source_runs
for each row
execute function public.velora_prevent_reconciled_source_run_mutation();

comment on function public.velora_prevent_reconciled_source_run_mutation() is
  'Prevents any former importer worker from mutating a source-run row after the stale-run reconciler has committed its terminal audit marker. This protects legacy ID-only terminal updates without relying on every importer to adopt a new claim token first.';
