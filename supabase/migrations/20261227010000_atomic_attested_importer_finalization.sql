-- Atomic HMAC evidence append + existing transactional importer finalization.
-- The wrapper ensures the append-only attestation and succeeded transition commit or roll back together.
begin;
create or replace function public.finalize_ted_import_run_attested(
 p_fields text[], p_signature_hex text, p_run_id uuid, p_state_id uuid,
 p_lease_updated_at timestamptz, p_iteration_next_token text, p_pages_fetched integer,
 p_notices_fetched bigint, p_first_total_notice_count bigint, p_iteration_status text,
 p_iteration_completed_at timestamptz, p_fetched_count integer, p_candidate_count integer,
 p_inserted_count integer, p_duplicate_count integer, p_rejected_count integer, p_result_summary jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
 if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
  raise exception 'service_role is required' using errcode='42501';
 end if;
 if p_fields is null or pg_catalog.array_ndims(p_fields) is distinct from 1
    or pg_catalog.array_lower(p_fields,1) is distinct from 1
    or pg_catalog.cardinality(p_fields) <> 21
    or p_fields[5] is null
    or p_fields[5] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 return public.finalize_ted_import_run(
  p_run_id,p_state_id,p_lease_updated_at,p_iteration_next_token,p_pages_fetched,
  p_notices_fetched,p_first_total_notice_count,p_iteration_status,p_iteration_completed_at,
  p_fetched_count,p_candidate_count,p_inserted_count,p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
create or replace function public.finalize_worldbank_import_run_attested(
 p_fields text[], p_signature_hex text, p_run_id uuid, p_notices jsonb,
 p_fetched_count integer, p_candidate_count integer, p_inserted_count integer,
 p_duplicate_count integer, p_rejected_count integer, p_result_summary jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
 if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
  raise exception 'service_role is required' using errcode='42501';
 end if;
 if p_fields is null or pg_catalog.array_ndims(p_fields) is distinct from 1
    or pg_catalog.array_lower(p_fields,1) is distinct from 1
    or pg_catalog.cardinality(p_fields) <> 21
    or p_fields[5] is null
    or p_fields[5] !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}
 return public.finalize_worldbank_import_run(
  p_run_id,p_notices,p_fetched_count,p_candidate_count,p_inserted_count,
  p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
revoke all on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) to service_role;
grant execute on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) to service_role;
comment on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes the fenced TED iteration. Service-role only.';
comment on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes World Bank provenance. Service-role only.';
commit;

    or p_fields[5]::uuid is distinct from p_run_id then
  raise exception 'attestation manifest run ID must match finalizer run ID' using errcode='22023';
 end if;
 perform public.record_source_run_attestation(p_fields,p_signature_hex);
 return public.finalize_ted_import_run(
  p_run_id,p_state_id,p_lease_updated_at,p_iteration_next_token,p_pages_fetched,
  p_notices_fetched,p_first_total_notice_count,p_iteration_status,p_iteration_completed_at,
  p_fetched_count,p_candidate_count,p_inserted_count,p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
create or replace function public.finalize_worldbank_import_run_attested(
 p_fields text[], p_signature_hex text, p_run_id uuid, p_notices jsonb,
 p_fetched_count integer, p_candidate_count integer, p_inserted_count integer,
 p_duplicate_count integer, p_rejected_count integer, p_result_summary jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
 if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
  raise exception 'service_role is required' using errcode='42501';
 end if;
 perform public.record_source_run_attestation(p_fields,p_signature_hex);
 return public.finalize_worldbank_import_run(
  p_run_id,p_notices,p_fetched_count,p_candidate_count,p_inserted_count,
  p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
revoke all on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) to service_role;
grant execute on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) to service_role;
comment on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes the fenced TED iteration. Service-role only.';
comment on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes World Bank provenance. Service-role only.';
commit;

    or p_fields[5]::uuid is distinct from p_run_id then
  raise exception 'attestation manifest run ID must match finalizer run ID' using errcode='22023';
 end if;
 perform public.record_source_run_attestation(p_fields,p_signature_hex);
 return public.finalize_worldbank_import_run(
  p_run_id,p_notices,p_fetched_count,p_candidate_count,p_inserted_count,
  p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
revoke all on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) to service_role;
grant execute on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) to service_role;
comment on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes the fenced TED iteration. Service-role only.';
comment on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes World Bank provenance. Service-role only.';
commit;

    or p_fields[5]::uuid is distinct from p_run_id then
  raise exception 'attestation manifest run ID must match finalizer run ID' using errcode='22023';
 end if;
 perform public.record_source_run_attestation(p_fields,p_signature_hex);
 return public.finalize_ted_import_run(
  p_run_id,p_state_id,p_lease_updated_at,p_iteration_next_token,p_pages_fetched,
  p_notices_fetched,p_first_total_notice_count,p_iteration_status,p_iteration_completed_at,
  p_fetched_count,p_candidate_count,p_inserted_count,p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
create or replace function public.finalize_worldbank_import_run_attested(
 p_fields text[], p_signature_hex text, p_run_id uuid, p_notices jsonb,
 p_fetched_count integer, p_candidate_count integer, p_inserted_count integer,
 p_duplicate_count integer, p_rejected_count integer, p_result_summary jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
 if pg_catalog.current_setting('request.jwt.claim.role', true) is distinct from 'service_role' then
  raise exception 'service_role is required' using errcode='42501';
 end if;
 perform public.record_source_run_attestation(p_fields,p_signature_hex);
 return public.finalize_worldbank_import_run(
  p_run_id,p_notices,p_fetched_count,p_candidate_count,p_inserted_count,
  p_duplicate_count,p_rejected_count,p_result_summary
 );
end;
$function$;
revoke all on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) to service_role;
grant execute on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) to service_role;
comment on function public.finalize_ted_import_run_attested(text[],text,uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes the fenced TED iteration. Service-role only.';
comment on function public.finalize_worldbank_import_run_attested(text[],text,uuid,jsonb,integer,integer,integer,integer,integer,jsonb) is 'Atomically appends verified HMAC run evidence and finalizes World Bank provenance. Service-role only.';
commit;
