-- Atomic finalization for scheduled TED and World Bank importers.
-- This transaction covers finalization only; opportunity ingestion and evidence append remain earlier stages.

create or replace function public.finalize_ted_import_run(
  p_run_id uuid,
  p_state_id uuid,
  p_lease_updated_at timestamptz,
  p_iteration_next_token text,
  p_pages_fetched integer,
  p_notices_fetched bigint,
  p_first_total_notice_count bigint,
  p_iteration_status text,
  p_iteration_completed_at timestamptz,
  p_fetched_count integer,
  p_candidate_count integer,
  p_inserted_count integer,
  p_duplicate_count integer,
  p_rejected_count integer,
  p_result_summary jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_run public.sector_source_runs%rowtype;
  v_state public.ted_iteration_state%rowtype;
  v_registry_id uuid;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_key text;
begin
  if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
    raise exception 'service_role is required' using errcode = '42501';
  end if;
  if p_run_id is null or p_state_id is null or p_lease_updated_at is null
     or p_iteration_status is null or p_iteration_status not in ('running','completed')
     or p_pages_fetched is null or p_pages_fetched < 0
     or p_notices_fetched is null or p_notices_fetched < 0
     or p_fetched_count is null or p_fetched_count < 0
     or p_candidate_count is null or p_candidate_count < 0
     or p_inserted_count is null or p_inserted_count < 0
     or p_duplicate_count is null or p_duplicate_count < 0
     or p_rejected_count is null or p_rejected_count < 0
     or p_result_summary is null or pg_catalog.jsonb_typeof(p_result_summary) <> 'object' then
    raise exception 'Invalid TED finalization arguments' using errcode = '22023';
  end if;

  v_key := 'ted:' || p_state_id::text || ':' || p_lease_updated_at::text;
  select * into v_run from public.sector_source_runs where id = p_run_id for update;
  if not found then raise exception 'TED run does not exist' using errcode = 'P0002'; end if;

  if v_run.status = 'succeeded' then
    if v_run.result_summary ->> 'finalization_key' = v_key then
      return pg_catalog.jsonb_build_object('idempotent', true, 'run_id', p_run_id);
    end if;
    raise exception 'TED run already finalized with a different key' using errcode = '55000';
  end if;
  if v_run.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
     or v_run.source_name <> 'TED Europe public procurement Search API'
     or v_run.importer_key <> 'ted' or v_run.status <> 'running' then
    raise exception 'TED run identity or status precondition failed' using errcode = '55000';
  end if;

  select * into v_state from public.ted_iteration_state
   where id = p_state_id for update;
  if not found or v_state.organization_id <> v_run.organization_id
     or v_state.source_name <> v_run.source_name or v_state.status <> 'running'
     or v_state.updated_at <> p_lease_updated_at then
    raise exception 'TED iteration lease is missing, stale, or no longer running' using errcode = '55000';
  end if;

  update public.sector_source_registry
     set health_status = 'healthy', last_checked_at = v_now,
         last_success_at = v_now, last_error = null
   where organization_id = v_run.organization_id
     and source_name = v_run.source_name
     and source_url = 'https://api.ted.europa.eu/v3/notices/search'
     and enabled = true and rights_status = 'open_data'
   returning id into v_registry_id;
  if v_registry_id is null then
    raise exception 'TED registry permission gate changed before finalization' using errcode = '55000';
  end if;

  update public.ted_iteration_state
     set iteration_next_token = p_iteration_next_token,
         pages_fetched = p_pages_fetched,
         notices_fetched = p_notices_fetched,
         first_total_notice_count = p_first_total_notice_count,
         status = p_iteration_status,
         updated_at = v_now,
         completed_at = case when p_iteration_status = 'completed' then coalesce(p_iteration_completed_at, v_now) else null end,
         last_error = null
   where id = p_state_id;

  update public.sector_source_runs
     set status = 'succeeded', fetched_count = p_fetched_count,
         candidate_count = p_candidate_count, inserted_count = p_inserted_count,
         duplicate_count = p_duplicate_count, rejected_count = p_rejected_count,
         completed_at = v_now,
         result_summary = p_result_summary || pg_catalog.jsonb_build_object('finalization_key', v_key)
   where id = p_run_id;

  return pg_catalog.jsonb_build_object('idempotent', false, 'run_id', p_run_id, 'registry_id', v_registry_id);
end;
$function$;

create or replace function public.finalize_worldbank_import_run(
  p_run_id uuid,
  p_notices jsonb,
  p_fetched_count integer,
  p_candidate_count integer,
  p_inserted_count integer,
  p_duplicate_count integer,
  p_rejected_count integer,
  p_result_summary jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_run public.sector_source_runs%rowtype;
  v_registry_id uuid;
  v_verified_count integer;
  v_key text;
begin
  if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
    raise exception 'service_role is required' using errcode = '42501';
  end if;
  if p_run_id is null or p_notices is null
     or p_fetched_count is null or p_fetched_count < 0
     or p_candidate_count is null or p_candidate_count < 0
     or p_inserted_count is null or p_inserted_count < 0
     or p_duplicate_count is null or p_duplicate_count < 0
     or p_rejected_count is null or p_rejected_count < 0
     or p_result_summary is null or pg_catalog.jsonb_typeof(p_result_summary) <> 'object' then
    raise exception 'Invalid World Bank finalization arguments' using errcode = '22023';
  end if;

  v_key := 'worldbank:' || p_run_id::text;
  select * into v_run from public.sector_source_runs where id = p_run_id for update;
  if not found then raise exception 'World Bank run does not exist' using errcode = 'P0002'; end if;
  if v_run.status = 'succeeded' then
    if v_run.result_summary ->> 'finalization_key' = v_key then
      return pg_catalog.jsonb_build_object(
        'idempotent', true, 'run_id', p_run_id,
        'source_verified_count', coalesce((v_run.result_summary ->> 'source_verified_count')::integer, 0)
      );
    end if;
    raise exception 'World Bank run already finalized with a different key' using errcode = '55000';
  end if;
  if v_run.organization_id <> 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
     or v_run.source_name <> 'World Bank Group Procurement Notice dataset'
     or v_run.importer_key <> 'worldbank' or v_run.status <> 'running' then
    raise exception 'World Bank run identity or status precondition failed' using errcode = '55000';
  end if;

  -- Hold the trusted registry row stable while provenance and run success commit.
  select r.id into v_registry_id
    from public.sector_source_registry as r
   where r.organization_id = v_run.organization_id
     and r.source_name = v_run.source_name
     and r.source_url = 'https://search.worldbank.org/api/v2/procnotices'
     and r.enabled is true
     and r.rights_status = 'open_data'
   for update;
  if v_registry_id is null then
    raise exception 'World Bank registry permission gate is disabled, restricted, or mismatched' using errcode = '55000';
  end if;

  -- A successful publisher fetch is the recovery signal for a previously degraded
  -- enabled source. Commit health with provenance and run success in this transaction.
  update public.sector_source_registry
     set health_status = 'healthy',
         last_checked_at = pg_catalog.clock_timestamp(),
         last_success_at = pg_catalog.clock_timestamp(),
         last_error = null
   where id = v_registry_id;

  v_verified_count := public.mark_worldbank_source_verified(p_notices);

  update public.sector_source_runs
     set status = 'succeeded', fetched_count = p_fetched_count,
         candidate_count = p_candidate_count, inserted_count = p_inserted_count,
         duplicate_count = p_duplicate_count, rejected_count = p_rejected_count,
         completed_at = pg_catalog.clock_timestamp(),
         result_summary = p_result_summary || pg_catalog.jsonb_build_object(
           'finalization_key', v_key, 'source_verified_count', v_verified_count
         )
   where id = p_run_id;

  return pg_catalog.jsonb_build_object(
    'idempotent', false, 'run_id', p_run_id, 'source_verified_count', v_verified_count
  );
end;
$function$;

revoke all on function public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) from public, anon, authenticated;
revoke all on function public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb) from public, anon, authenticated;
grant execute on function public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) to service_role;
grant execute on function public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb) to service_role;

comment on function public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) is
  'Atomically commits TED registry health, fenced iteration cursor, and run success. Service-role only; does not change source permission or eligibility.';
comment on function public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb) is
  'Atomically commits World Bank provenance and run success. Service-role only; does not assert current status or bidder eligibility.';
