-- Source-run evidence must only be recorded by trusted server-side importers.
-- No repository caller was found for authenticated client execution of this RPC.
REVOKE ALL ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) TO service_role;
