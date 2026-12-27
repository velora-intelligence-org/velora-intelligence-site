-- This legacy member-authenticated RPC accepts caller-supplied terminal status and counts.
-- No repository caller was found. Disable it for API roles; trusted importers write
-- source-run evidence through their service-role database clients.
REVOKE ALL ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) FROM PUBLIC, anon, authenticated, service_role;
