\set ON_ERROR_STOP on
-- Isolated privilege regression: model the existing RPC and API roles, then
-- apply the candidate revocation migration and verify it is no longer callable.
do $$
begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
  if not exists (select 1 from pg_roles where rolname='velora_source_run_probe') then create role velora_source_run_probe nologin; end if;
end
$$;

create or replace function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) returns uuid language sql security definer set search_path='' as $$ select null::uuid $$;

grant execute on function public.record_sector_source_run(
  uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz
) to public, anon, authenticated, service_role;

\ir ../supabase/migrations/20261228030000_revoke_untrusted_sector_source_run_recorder.sql

do $$
begin
  if has_function_privilege('anon','public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'anon must not execute untrusted source-run recorder';
  end if;
  if has_function_privilege('authenticated','public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'authenticated must not execute untrusted source-run recorder';
  end if;
  if has_function_privilege('service_role','public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'service_role must not execute auth.uid()-bound untrusted recorder';
  end if;
  if has_function_privilege('velora_source_run_probe','public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'PUBLIC execute privilege must be revoked';
  end if;
  if not has_function_privilege('postgres','public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)','EXECUTE') then
    raise exception 'function owner must retain administrative execution';
  end if;
end
$$;

select 'SOURCE_RUN_RECORDER_PRIVILEGE_REVOCATION_TEST_PASSED' as result;
