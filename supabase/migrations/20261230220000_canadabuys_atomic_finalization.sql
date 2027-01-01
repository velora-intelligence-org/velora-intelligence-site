-- Atomically commit the source registry, run ledger, and terminal intake state.
-- If any write or the lease CAS fails, PostgreSQL rolls back all three changes.
create or replace function public.velora_finalize_canadabuys_csv_run(
  p_organization_id uuid,
  p_source_id uuid,
  p_registry_id uuid,
  p_expected_lease timestamptz,
  p_started_at timestamptz,
  p_completed_at timestamptz,
  p_http_status integer,
  p_content_type text,
  p_probe_bytes integer,
  p_import_count integer,
  p_adapter_config jsonb,
  p_metadata jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_rows integer;
  v_next_check_at timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'CanadaBuys finalization is service-role only';
  end if;
  if p_organization_id is null or p_source_id is null or p_registry_id is null
     or p_expected_lease is null or p_started_at is null or p_completed_at is null
     or p_completed_at < p_started_at or p_http_status is null
     or p_probe_bytes is null or p_probe_bytes < 0
     or p_import_count is null or p_import_count < 0
     or p_metadata is null or jsonb_typeof(p_metadata) <> 'object' then
    raise check_violation using message = 'CanadaBuys finalization requires valid source, lease, timing, and run metadata';
  end if;

  update public.sector_source_registry
  set last_checked_at = p_started_at,
      last_success_at = p_completed_at,
      updated_at = p_completed_at
  where id = p_registry_id
    and organization_id = p_organization_id
    and source_name = 'CanadaBuys federal tender opportunities'
    and source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv';
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise serialization_failure using message = 'CanadaBuys source registry row missing or changed during finalization';
  end if;

  insert into public.velora_source_connector_runs(
    organization_id, source_id, run_kind, integration_method, outcome,
    http_status, content_type, probe_bytes, error_message,
    started_at, completed_at, metadata
  ) values (
    p_organization_id, p_source_id, 'csv_import_reconcile', 'csv', 'connected',
    p_http_status, p_content_type, p_probe_bytes, null,
    p_started_at, p_completed_at, p_metadata
  );

  update public.velora_global_source_intake
  set status = 'connected',
      connector_state = 'connected',
      detected_integration_method = 'csv',
      last_checked_at = p_started_at,
      last_success_at = p_completed_at,
      last_http_status = p_http_status,
      last_content_type = p_content_type,
      last_probe_bytes = p_probe_bytes,
      last_error = null,
      consecutive_failures = 0,
      adapter_tested_at = p_completed_at,
      last_import_at = p_completed_at,
      last_import_count = p_import_count,
      next_check_at = p_completed_at + make_interval(mins => greatest(refresh_interval_minutes, 1440)),
      updated_at = p_completed_at,
      adapter_config = coalesce(p_adapter_config, '{}'::jsonb)
  where id = p_source_id
    and organization_id = p_organization_id
    and source_name = 'CanadaBuys — Open Tender Notices CSV'
    and source_url = 'https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv'
    and connector_state = 'running'
    and next_check_at = p_expected_lease
  returning next_check_at into v_next_check_at;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise serialization_failure using message = 'CanadaBuys claim lease was lost before atomic finalization';
  end if;

  return jsonb_build_object(
    'ok', true,
    'outcome', 'connected',
    'source_id', p_source_id,
    'registry_id', p_registry_id,
    'next_check_at', v_next_check_at
  );
end;
$function$;

revoke all on function public.velora_finalize_canadabuys_csv_run(
  uuid,uuid,uuid,timestamptz,timestamptz,timestamptz,integer,text,integer,integer,jsonb,jsonb
) from public, anon, authenticated, service_role;
grant execute on function public.velora_finalize_canadabuys_csv_run(
  uuid,uuid,uuid,timestamptz,timestamptz,timestamptz,integer,text,integer,integer,jsonb,jsonb
) to service_role;

comment on function public.velora_finalize_canadabuys_csv_run(
  uuid,uuid,uuid,timestamptz,timestamptz,timestamptz,integer,text,integer,integer,jsonb,jsonb
) is
  'Atomically updates CanadaBuys registry success, inserts the source-run audit row, and commits the source-intake terminal connected state using the exact running lease CAS. Any failure rolls back all three writes.';
