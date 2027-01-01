\set ON_ERROR_STOP on
do $roles$
begin
  if not exists(select 1 from pg_catalog.pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists(select 1 from pg_catalog.pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists(select 1 from pg_catalog.pg_roles where rolname='service_role') then create role service_role nologin; end if;
end
$roles$;
create schema if not exists private;
create or replace function private.velora_queue_uk_procurement_fetch()
returns jsonb language sql as $$ select '{}'::jsonb $$;
create or replace function private.velora_process_uk_procurement_responses()
returns jsonb language sql as $$ select '{}'::jsonb $$;
grant execute on function private.velora_queue_uk_procurement_fetch() to public,anon,authenticated,service_role;
grant execute on function private.velora_process_uk_procurement_responses() to public,anon,authenticated,service_role;

begin;
\ir ../migrations/20261226233000_restrict_private_uk_procurement_worker_exec.sql

do $assert$
declare
  v_name text;
  v_oid oid;
begin
  foreach v_name in array array[
    'private.velora_queue_uk_procurement_fetch()',
    'private.velora_process_uk_procurement_responses()'
  ] loop
    v_oid := v_name::regprocedure;
    if pg_catalog.has_function_privilege('anon',v_oid,'EXECUTE') then
      raise exception 'anon can still execute %',v_name;
    end if;
    if pg_catalog.has_function_privilege('authenticated',v_oid,'EXECUTE') then
      raise exception 'authenticated can still execute %',v_name;
    end if;
    if pg_catalog.has_function_privilege('service_role',v_oid,'EXECUTE') then
      raise exception 'service_role can still execute %',v_name;
    end if;
    if pg_catalog.pg_get_userbyid((select p.proowner from pg_catalog.pg_proc p where p.oid=v_oid)) <> 'postgres' then
      raise exception 'Unexpected function owner for %',v_name;
    end if;
  end loop;
end
$assert$;
rollback;
