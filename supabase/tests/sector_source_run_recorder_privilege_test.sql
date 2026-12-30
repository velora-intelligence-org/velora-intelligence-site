\set ON_ERROR_STOP on
-- Isolated privilege regression: model the existing RPC and API roles, then
-- apply the candidate revocation migration and inspect the actual function ACL.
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

\ir ../migrations/20261228030000_revoke_untrusted_sector_source_run_recorder.sql

do $$
declare
  v_function_oid oid := to_regprocedure(
    'public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamp with time zone,timestamp with time zone)'
  );
  v_owner oid;
  v_acl aclitem[];
  v_owner_has_execute boolean;
begin
  if v_function_oid is null then
    raise exception 'source-run recorder function is missing';
  end if;

  select p.proowner, p.proacl
    into v_owner, v_acl
    from pg_proc p
   where p.oid = v_function_oid;

  if v_owner is null or not exists (select 1 from pg_roles where oid=v_owner) then
    raise exception 'source-run recorder has no valid catalog owner';
  end if;

  -- Inspect the real ACL, not has_function_privilege(owner), which is
  -- vacuous for a superuser and can hide a missing owner ACL entry.
  select exists (
    select 1
      from aclexplode(coalesce(v_acl, acldefault('f', v_owner))) a
     where a.grantee = v_owner
       and a.privilege_type = 'EXECUTE'
  ) into v_owner_has_execute;

  if not v_owner_has_execute then
    raise exception 'function owner must retain a direct EXECUTE ACL entry (owner=%)',
      pg_get_userbyid(v_owner);
  end if;

  if has_function_privilege('anon', v_function_oid, 'EXECUTE') then
    raise exception 'anon must not execute untrusted source-run recorder';
  end if;
  if has_function_privilege('authenticated', v_function_oid, 'EXECUTE') then
    raise exception 'authenticated must not execute untrusted source-run recorder';
  end if;
  if has_function_privilege('service_role', v_function_oid, 'EXECUTE') then
    raise exception 'service_role must not execute auth.uid()-bound untrusted recorder';
  end if;
  if has_function_privilege('velora_source_run_probe', v_function_oid, 'EXECUTE') then
    raise exception 'PUBLIC execute privilege must be revoked';
  end if;
end
$$;

select 'SOURCE_RUN_RECORDER_PRIVILEGE_REVOCATION_TEST_PASSED' as result;
