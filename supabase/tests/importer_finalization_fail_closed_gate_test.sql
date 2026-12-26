\set ON_ERROR_STOP on
begin;
do $assert_disabled$
begin
  if has_function_privilege('public','public.record_source_verification_evidence(text,text,text,text)','EXECUTE')
    or has_function_privilege('anon','public.record_source_verification_evidence(text,text,text,text)','EXECUTE')
    or has_function_privilege('authenticated','public.record_source_verification_evidence(text,text,text,text)','EXECUTE')
    or has_function_privilege('service_role','public.record_source_verification_evidence(text,text,text,text)','EXECUTE') then
    raise exception 'legacy digest-only evidence writer remains executable';
  end if;
  if has_function_privilege('public','public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('anon','public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('authenticated','public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('service_role','public.finalize_ted_import_run(uuid,uuid,timestamptz,text,integer,bigint,bigint,text,timestamptz,integer,integer,integer,integer,integer,jsonb)','EXECUTE') then
    raise exception 'legacy TED finalizer remains executable';
  end if;
  if has_function_privilege('public','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('anon','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('authenticated','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE')
    or has_function_privilege('service_role','public.finalize_worldbank_import_run(uuid,jsonb,integer,integer,integer,integer,integer,jsonb)','EXECUTE') then
    raise exception 'legacy World Bank finalizer remains executable';
  end if;
end
$assert_disabled$;
rollback;
