\set ON_ERROR_STOP on
begin;

-- Existing postgres-owned objects: remove dangerous grants without removing CRUD.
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

-- Future tables created by the production migration role must be hardened.
set local role postgres;
create table public.future_postgres_probe (id bigint);
reset role;

do $assert_postgres_defaults$
declare
  v_privilege text;
begin
  foreach v_privilege in array array['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']
  loop
    if has_table_privilege('anon','public.future_postgres_probe',v_privilege)
       or has_table_privilege('authenticated','public.future_postgres_probe',v_privilege)
       or has_table_privilege('service_role','public.future_postgres_probe',v_privilege) then
      raise exception 'unsafe postgres default % privilege remains',v_privilege;
    end if;
  end loop;
end
$assert_postgres_defaults$;

-- Explicitly surface the known privileged-role residual. The postgres migration
-- cannot alter supabase_admin's default ACL; a future table created by that role
-- still inherits these grants until an authorized admin session remediates it.
set local role supabase_admin;
create table public.future_supabase_admin_probe (id bigint);
reset role;

do $assert_admin_residual$
declare
  v_privilege text;
begin
  foreach v_privilege in array array['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']
  loop
    if not (
      has_table_privilege('anon','public.future_supabase_admin_probe',v_privilege)
      and has_table_privilege('authenticated','public.future_supabase_admin_probe',v_privilege)
      and has_table_privilege('service_role','public.future_supabase_admin_probe',v_privilege)
    ) then
      raise exception 'expected documented supabase_admin default-ACL residual was not reproduced for %',v_privilege;
    end if;
  end loop;
end
$assert_admin_residual$;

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

select 'postgres migration role hardening and documented supabase_admin residual verified' as result;
rollback;
