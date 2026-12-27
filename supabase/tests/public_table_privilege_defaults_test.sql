\set ON_ERROR_STOP on
-- PostgreSQL 17 isolated semantics test only.
-- This creates disposable roles/schema/tables inside a transaction and rolls
-- everything back. It does not connect to or inspect the Velora Supabase project.
-- It models the postgres-owned default ACL path only; supabase_admin defaults
-- are platform-managed and deliberately excluded.

begin;

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'create role anon nologin';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'create role authenticated nologin';
  end if;
end
$roles$;

create schema velora_privilege_regression;
grant usage on schema velora_privilege_regression to anon, authenticated;

-- Simulate the residual non-RLS privileges found in the postgres-owned
-- default ACL, with automatic table exposure disabled.
alter default privileges in schema velora_privilege_regression
  grant truncate, references, trigger, maintain on tables to anon, authenticated;

create table velora_privilege_regression.before_default_revoke (id bigint primary key);

do $before$
declare
  role_name text;
  privilege_name text;
begin
  foreach role_name in array ARRAY['anon','authenticated'] loop
    foreach privilege_name in array ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN'] loop
      if not has_table_privilege(role_name,
          'velora_privilege_regression.before_default_revoke', privilege_name) then
        raise exception 'FAIL: expected pre-revoke % privilege for %', privilege_name, role_name;
      end if;
    end loop;
  end loop;
end
$before$;

-- Proposed application-owner hardening: remove only the non-RLS privileges.
-- Existing table ACLs must be handled separately; this changes future objects.
alter default privileges in schema velora_privilege_regression
  revoke truncate, references, trigger, maintain on tables from anon, authenticated;

create table velora_privilege_regression.after_default_revoke (id bigint primary key);

-- Preserve intended row access only through explicit per-table grants.
grant select, insert, update, delete
  on velora_privilege_regression.after_default_revoke to authenticated;

do $after$
declare
  role_name text;
  privilege_name text;
begin
  foreach role_name in array ARRAY['anon','authenticated'] loop
    foreach privilege_name in array ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN'] loop
      if has_table_privilege(role_name,
          'velora_privilege_regression.after_default_revoke', privilege_name) then
        raise exception 'FAIL: future table retained % privilege for %', privilege_name, role_name;
      end if;
    end loop;
  end loop;

  foreach privilege_name in array ARRAY['SELECT','INSERT','UPDATE','DELETE'] loop
    if not has_table_privilege('authenticated',
        'velora_privilege_regression.after_default_revoke', privilege_name) then
      raise exception 'FAIL: explicit authenticated row privilege % was not preserved', privilege_name;
    end if;
  end loop;

  foreach role_name in array ARRAY['anon','authenticated'] loop
    foreach privilege_name in array ARRAY['TRUNCATE','REFERENCES','TRIGGER','MAINTAIN'] loop
      if not has_table_privilege(role_name,
          'velora_privilege_regression.before_default_revoke', privilege_name) then
        raise exception 'FAIL: default-ACL change unexpectedly altered existing table % for %',
          privilege_name, role_name;
      end if;
    end loop;
  end loop;
end
$after$;

rollback;

select 'PASS: postgres-owned default ACL revocation semantics (isolated PostgreSQL 17 fixture)' as result;
