-- Historical migration restored from the production Supabase migration ledger.
-- Production already records version 20261224232900; do not reapply this file there.
-- The follow-up migration 20261229100000_revoke_authenticated_source_run_recorder.sql
-- closes the authenticated caller-forgery path while preserving service-role importer writes.

create or replace function public.record_sector_source_run(
  p_organization_id uuid,
  p_source_name text,
  p_importer_key text,
  p_trigger_type text,
  p_status text,
  p_idempotency_key text,
  p_fetched_count integer,
  p_candidate_count integer,
  p_inserted_count integer,
  p_duplicate_count integer,
  p_rejected_count integer,
  p_error_count integer,
  p_error_summary text,
  p_result_summary jsonb,
  p_started_at timestamptz,
  p_completed_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
  v_user_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  if not private.is_org_member(p_organization_id) then
    raise exception 'Workspace membership required' using errcode = '42501';
  end if;

  if nullif(btrim(p_source_name), '') is null
     or nullif(btrim(p_importer_key), '') is null
     or nullif(btrim(p_idempotency_key), '') is null then
    raise exception 'Source, importer and idempotency key are required' using errcode = '22023';
  end if;

  if p_trigger_type not in ('manual', 'scheduled', 'retry', 'backfill', 'system') then
    raise exception 'Invalid trigger type' using errcode = '22023';
  end if;

  if p_status not in ('succeeded', 'partial', 'failed') then
    raise exception 'Invalid terminal run status' using errcode = '22023';
  end if;

  if coalesce(p_fetched_count, -1) < 0
     or coalesce(p_candidate_count, -1) < 0
     or coalesce(p_inserted_count, -1) < 0
     or coalesce(p_duplicate_count, -1) < 0
     or coalesce(p_rejected_count, -1) < 0
     or coalesce(p_error_count, -1) < 0 then
    raise exception 'Run counts must be non-negative' using errcode = '22023';
  end if;

  if p_started_at is not null and p_completed_at is not null and p_completed_at < p_started_at then
    raise exception 'Completion cannot precede start' using errcode = '22023';
  end if;

  insert into public.sector_source_runs (
    organization_id, source_name, importer_key, trigger_type, status,
    idempotency_key, fetched_count, candidate_count, inserted_count,
    duplicate_count, rejected_count, error_count, error_summary,
    result_summary, started_at, completed_at, created_by
  ) values (
    p_organization_id, btrim(p_source_name), btrim(p_importer_key), p_trigger_type, p_status,
    p_idempotency_key, p_fetched_count, p_candidate_count, p_inserted_count,
    p_duplicate_count, p_rejected_count, p_error_count, nullif(left(coalesce(p_error_summary, ''), 4000), ''),
    coalesce(p_result_summary, '{}'::jsonb), p_started_at, p_completed_at, v_user_id
  )
  on conflict (organization_id, idempotency_key) do nothing
  returning id into v_id;

  if v_id is null then
    select id into v_id
    from public.sector_source_runs
    where organization_id = p_organization_id
      and idempotency_key = p_idempotency_key;
  end if;

  return v_id;
end;
$function$;

revoke all on function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) from public, anon;
grant execute on function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) to authenticated;
