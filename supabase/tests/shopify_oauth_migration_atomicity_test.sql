\set ON_ERROR_STOP on

-- Runs only in a disposable PostgreSQL database created by GitHub Actions.
-- The candidate migration must install both RPCs and grants inside one
-- transaction; an injected failure then proves none of those changes persist.

do $roles$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin bypassrls;
  end if;
end
$roles$;

create schema if not exists auth;
create or replace function auth.jwt()
returns jsonb
language sql
stable
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

begin;

\ir ../migrations/20261224180000_shopify_oauth_finalize.sql

do $precondition$
begin
  if to_regprocedure('public.velora_consume_shopify_oauth_state(text,text,text)') is null then
    raise exception 'Migration precondition failed: state-consumption RPC is missing';
  end if;
  if to_regprocedure('public.velora_finalize_shopify_oauth(uuid,text,text[],text,timestamptz,timestamptz)') is null then
    raise exception 'Migration precondition failed: finalization RPC is missing';
  end if;
  if not has_function_privilege(
    'service_role',
    'public.velora_consume_shopify_oauth_state(text,text,text)',
    'EXECUTE'
  ) then
    raise exception 'Migration precondition failed: service_role grant is missing';
  end if;
  if has_function_privilege(
    'anon',
    'public.velora_consume_shopify_oauth_state(text,text,text)',
    'EXECUTE'
  ) or has_function_privilege(
    'authenticated',
    'public.velora_consume_shopify_oauth_state(text,text,text)',
    'EXECUTE'
  ) then
    raise exception 'Migration precondition failed: browser role can execute RPC';
  end if;
end
$precondition$;

\echo MIGRATION_ATOMICITY_PRECONDITION_PASSED

-- Deliberately fail after the complete migration and its privilege changes.
-- Keep ON_ERROR_STOP off only for this one expected exception so ROLLBACK runs.
\set ON_ERROR_STOP off
do $injected_failure$
begin
  raise exception using
    errcode = 'P0001',
    message = 'INJECTED_MIGRATION_FAILURE_FOR_ATOMICITY_TEST';
end
$injected_failure$;
\set ON_ERROR_STOP on

rollback;

do $rollback_check$
begin
  if to_regprocedure('public.velora_consume_shopify_oauth_state(text,text,text)') is not null then
    raise exception 'Atomicity failure: state-consumption RPC survived rollback';
  end if;
  if to_regprocedure('public.velora_finalize_shopify_oauth(uuid,text,text[],text,timestamptz,timestamptz)') is not null then
    raise exception 'Atomicity failure: finalization RPC survived rollback';
  end if;
end
$rollback_check$;

\echo MIGRATION_ATOMICITY_ROLLBACK_VERIFIED
