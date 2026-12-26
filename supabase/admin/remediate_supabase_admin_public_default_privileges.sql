-- Privileged follow-up: run only in an explicitly authorized supabase_admin session.
-- This is intentionally separate from the postgres-owned production migration.
-- It changes only future public-table defaults; it does not rewrite existing grants.
begin;

do $guard$
begin
  if current_user <> 'supabase_admin' then
    raise exception 'This script must run with current_user = supabase_admin; current_user is %', current_user;
  end if;
end
$guard$;

alter default privileges for role supabase_admin in schema public
  revoke references, trigger, truncate, maintain on tables
  from anon, authenticated, service_role;

commit;
