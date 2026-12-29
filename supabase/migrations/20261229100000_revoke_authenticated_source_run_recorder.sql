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
