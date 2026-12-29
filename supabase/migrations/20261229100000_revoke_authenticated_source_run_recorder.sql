-- Authenticated clients must not self-report importer execution results.
-- Existing scheduled importer Edge Functions write sector_source_runs directly
-- with the server-side service_role client. Keep that compatibility intact;
-- do not grant this RPC to service_role as a substitute for importer attestation.
REVOKE ALL ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) IS
'Disabled for API roles: authenticated callers cannot assert importer execution, status, or counts. Existing server-side importers retain direct service_role table writes. Those writes still share a broad credential and are not independently attested by importer identity; do not interpret their rows as cryptographic proof of execution.';


-- Source-run rows are operational telemetry, not provider permission or current-status evidence.
comment on table public.sector_source_runs is
  'Operational importer telemetry only. A run status or caller-supplied result summary is not provider authorization, evidence that an opportunity is currently open, or an applicant-side submission receipt.';

do $history_telemetry_comment$
begin
  if to_regclass('public.global_discovery_run_history') is not null then
    execute $comment$
      comment on table public.global_discovery_run_history is
        'Mirrored operational discovery telemetry only. Do not use run success as provider permission or as proof that any individual opportunity is currently open or eligible.'
    $comment$;
  end if;
end
$history_telemetry_comment$;
