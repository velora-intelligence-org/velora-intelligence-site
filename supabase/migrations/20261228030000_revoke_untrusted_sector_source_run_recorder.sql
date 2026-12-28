-- This RPC accepts caller-supplied run outcomes and counters. It is not a trusted
-- importer receipt and must not be callable by workspace members. Current
-- importers write run rows through their server-side service-role clients.
revoke all on function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) from public, anon, authenticated, service_role;

comment on function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) is
  'Deprecated untrusted recorder: EXECUTE is revoked from API roles because caller-supplied run status and counts are not trusted importer evidence. Use server-side importer writers; do not grant to authenticated clients.';
