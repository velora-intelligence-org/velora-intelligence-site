-- Discovery run history is an audit trail, not an editable workspace record.
-- Keep member and trusted-worker INSERT/SELECT; deny mutation and truncation.
drop policy if exists discovery_runs_update_member
  on public.global_discovery_run_history;
drop policy if exists discovery_runs_delete_admin
  on public.global_discovery_run_history;

revoke update, delete, truncate, references, trigger, maintain
  on table public.global_discovery_run_history
  from public, anon, authenticated, service_role;

grant select, insert on table public.global_discovery_run_history
  to authenticated, service_role;

-- The existing sector_source_runs trigger fires on INSERT and UPDATE. Its
-- previous ON CONFLICT DO UPDATE would violate the append-only grant above
-- whenever a completed run is updated again. Preserve the first terminal
-- snapshot instead; subsequent updates to the source-run row do not rewrite
-- historical evidence.
create or replace function public.sync_sector_source_run_to_global_history()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  normalized_status text;
  elapsed_ms integer;
begin
  normalized_status := case new.status
    when 'succeeded' then 'success'
    when 'partial' then 'partial'
    when 'failed' then 'failed'
    else null
  end;
  if normalized_status is null then return new; end if;

  elapsed_ms := case
    when new.started_at is not null and new.completed_at is not null
      then greatest(0, floor(extract(epoch from (new.completed_at - new.started_at)) * 1000)::integer)
    else null
  end;

  insert into public.global_discovery_run_history (
    id, organization_id, source_id, created_by, source_code, query_text,
    country_filter, run_status, result_count, duplicate_count, duration_ms,
    error_message, retrieved_at, created_at
  ) values (
    new.id, new.organization_id, null, new.created_by,
    coalesce(new.importer_key, new.source_name, 'unknown'),
    coalesce(new.source_name, new.importer_key, 'scheduled discovery'),
    null, normalized_status,
    greatest(coalesce(new.candidate_count, new.fetched_count, 0), 0),
    greatest(coalesce(new.duplicate_count, 0), 0),
    elapsed_ms,
    nullif(new.error_summary, ''),
    coalesce(new.completed_at, new.started_at, new.created_at, now()),
    coalesce(new.created_at, now())
  )
  on conflict (id) do nothing;

  return new;
end;
$$;
