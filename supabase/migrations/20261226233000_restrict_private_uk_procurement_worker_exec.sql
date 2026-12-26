-- These SECURITY INVOKER worker routines are executed by postgres-owned pg_cron jobs.
-- They operate on backend-only queue and HTTP response tables; no API role needs EXECUTE.
-- The tables remain without direct grants to anon/authenticated/service_role. This
-- migration narrows routine invocation only; it deliberately does not enable RLS
-- without a separately reviewed policy design.
revoke all on function private.velora_queue_uk_procurement_fetch()
  from public, anon, authenticated, service_role;
revoke all on function private.velora_process_uk_procurement_responses()
  from public, anon, authenticated, service_role;

comment on function private.velora_queue_uk_procurement_fetch() is
  'Backend-only UK procurement fetch queue producer. Executed by postgres-owned pg_cron; no API role has EXECUTE permission.';
comment on function private.velora_process_uk_procurement_responses() is
  'Backend-only UK procurement response processor. Executed by postgres-owned pg_cron; no API role has EXECUTE permission.';
