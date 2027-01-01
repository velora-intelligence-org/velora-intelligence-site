\set ON_ERROR_STOP on
\i supabase/migrations/20261226220000_harden_public_schema_privileges_and_funding_authorizations.sql
begin;

-- Existing objects: remove dangerous grants without removing authenticated CRUD.
do $assert_existing$
declare
  v_table record;
  v_privilege text;
begin
  for v_table in
    select table_name from information_schema.tables
    where table_schema='public' and table_type='BASE TABLE'
  loop
    foreach v_privilege in array array['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']
    loop
      if has_table_privilege('anon',format('public.%I',v_table.table_name),v_privilege)
         or has_table_privilege('authenticated',format('public.%I',v_table.table_name),v_privilege)
         or has_table_privilege('service_role',format('public.%I',v_table.table_name),v_privilege) then
        raise exception 'unsafe % privilege remains on public.%',v_privilege,v_table.table_name;
      end if;
    end loop;
  end loop;

  if not has_table_privilege('authenticated','public.global_funding_submission_authorizations','INSERT')
     or not has_table_privilege('authenticated','public.global_funding_applications','SELECT') then
    raise exception 'required authenticated application privileges were removed';
  end if;
end
$assert_existing$;

-- Column-level REFERENCES must also be removed.
do $assert_columns$
declare
  v_column record;
begin
  for v_column in
    select table_name,column_name from information_schema.columns
    where table_schema='public'
  loop
    if has_column_privilege('anon',format('public.%I',v_column.table_name),v_column.column_name,'REFERENCES')
       or has_column_privilege('authenticated',format('public.%I',v_column.table_name),v_column.column_name,'REFERENCES')
       or has_column_privilege('service_role',format('public.%I',v_column.table_name),v_column.column_name,'REFERENCES') then
      raise exception 'column-level REFERENCES remains on public.%.%',v_column.table_name,v_column.column_name;
    end if;
  end loop;
end
$assert_columns$;

-- Future tables created by either observed migration owner must not inherit
-- TRUNCATE, TRIGGER, REFERENCES or MAINTAIN for application roles.
set local role postgres;
create table public.future_postgres_probe (id bigint);
reset role;
set local role supabase_admin;
create table public.future_supabase_admin_probe (id bigint);
reset role;

do $assert_defaults$
declare
  v_table text;
  v_privilege text;
begin
  foreach v_table in array array['future_postgres_probe','future_supabase_admin_probe']
  loop
    foreach v_privilege in array array['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']
    loop
      if has_table_privilege('anon',format('public.%I',v_table),v_privilege)
         or has_table_privilege('authenticated',format('public.%I',v_table),v_privilege)
         or has_table_privilege('service_role',format('public.%I',v_table),v_privilege) then
        raise exception 'unsafe default % privilege remains on public.%',v_privilege,v_table;
      end if;
    end loop;
  end loop;
end
$assert_defaults$;

-- The application organization must equal the authorization organization.
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-0000-0000-000000000001',true);
do $assert_tenant$
begin
  begin
    insert into public.global_funding_submission_authorizations
      (user_id,organization_id,application_id)
    values
      ('20000000-0000-0000-0000-000000000001',
       '30000000-0000-0000-0000-000000000001',
       '10000000-0000-0000-0000-000000000002');
    raise exception 'cross-organization authorization insert unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;

  insert into public.global_funding_submission_authorizations
    (user_id,organization_id,application_id)
  values
    ('20000000-0000-0000-0000-000000000001',
     '30000000-0000-0000-0000-000000000002',
     '10000000-0000-0000-0000-000000000002');
end
$assert_tenant$;
reset role;

select 'public schema permission boundary assertions passed' as result;
rollback;