-- These worker routines are owned by postgres and invoked by postgres-owned pg_cron jobs.
-- They are SECURITY INVOKER and operate on backend-only queue/HTTP response tables.
-- No browser/API role needs direct EXECUTE permission.
--
-- Keep the RLS-disabled worker tables inaccessible through direct client grants;
-- this migration narrows function invocation only and deliberately does not enable
-- RLS without a reviewed policy design.
do $guard$
declare v_owner text;
begin
  select pg_catalog.pg_get_userbyid(p.proowner) into v_owner
  from pg_catalog.pg_proc p where p.oid='private.velora_queue_uk_procurement_fetch()'::regprocedure;
  if v_owner is distinct from 'postgres' then
    raise exception 'Unexpected owner for private.velora_queue_uk_procurement_fetch(): %',v_owner;
  end if;
  select pg_catalog.pg_get_userbyid(p.proowner) into v_owner
  from pg_catalog.pg_proc p where p.oid='private.velora_process_uk_procurement_responses()'::regprocedure;
  if v_owner is distinct from 'postgres' then
    raise exception 'Unexpected owner for private.velora_process_uk_procurement_responses(): %',v_owner;
  end if;
  if not exists(select 1 from cron.job where jobname='velora-uk-procurement-fetch-30m'
    and username='postgres' and active=true and command ilike '%private.velora_queue_uk_procurement_fetch%') then
    raise exception 'Expected active postgres-owned UK procurement fetch cron job was not found';
  end if;
  if not exists(select 1 from cron.job where jobname='velora-uk-procurement-process-2m'
    and username='postgres' and active=true and command ilike '%private.velora_process_uk_procurement_responses%') then
    raise exception 'Expected active postgres-owned UK procurement process cron job was not found';
  end if;
end
$guard$;
revoke all on function private.velora_queue_uk_procurement_fetch() from public,anon,authenticated,service_role;
revoke all on function private.velora_process_uk_procurement_responses() from public,anon,authenticated,service_role;
comment on function private.velora_queue_uk_procurement_fetch() is
  'Backend-only UK procurement fetch queue producer. Executed by the postgres-owned pg_cron job; no API role has EXECUTE permission.';
comment on function private.velora_process_uk_procurement_responses() is
  'Backend-only UK procurement response processor. Executed by the postgres-owned pg_cron job; no API role has EXECUTE permission.';
