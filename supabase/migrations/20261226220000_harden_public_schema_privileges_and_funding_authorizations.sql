-- Repair public-schema privilege defaults and the funding-authorization tenant check.
-- Apply only after reviewing this migration against the production catalog.
begin;

-- RLS does not protect against TRUNCATE. Application roles also have no need
-- to create triggers or add foreign keys at runtime.
revoke references, trigger, truncate, maintain
  on all tables in schema public
  from anon, authenticated, service_role;

-- Table-level REVOKE does not remove column-level REFERENCES grants.
do $revoke_column_references$
declare
  v_table record;
  v_column record;
begin
  for v_table in
    select table_schema, table_name
    from information_schema.tables
    where table_schema = 'public'
      and table_type = 'BASE TABLE'
  loop
    for v_column in
      select column_name
      from information_schema.columns
      where table_schema = v_table.table_schema
        and table_name = v_table.table_name
    loop
      execute format(
        'revoke references (%I) on table %I.%I from anon, authenticated, service_role',
        v_column.column_name, v_table.table_schema, v_table.table_name
      );
    end loop;
  end loop;
end
$revoke_column_references$;

-- The production catalog showed unsafe defaults configured by both roles.
-- Keep future tables least-privileged regardless of which migration owner
-- creates them. Existing SELECT/INSERT/UPDATE/DELETE grants are unchanged.
alter default privileges for role postgres in schema public
  revoke references, trigger, truncate, maintain on tables
  from anon, authenticated, service_role;
-- The production migration executor is postgres and is not a member of
-- supabase_admin. PostgreSQL does not permit postgres to alter another role's
-- default privileges. The supabase_admin default ACL is therefore an explicit
-- privileged-administration residual; do not claim this migration fixes it.
do $admin_default_acl_notice$
begin
  raise notice 'supabase_admin public-schema default ACL remains unchanged; remediate only through an authorized supabase_admin administrative session.';
end
$admin_default_acl_notice$;

-- The previous policy compared a.organization_id to itself, allowing an
-- application from another workspace to satisfy the EXISTS predicate.
drop policy if exists funding_submission_authorizations_insert_own
  on public.global_funding_submission_authorizations;

create policy funding_submission_authorizations_insert_own
on public.global_funding_submission_authorizations
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and private.is_org_member(organization_id)
  and exists (
    select 1
    from public.global_funding_applications a
    where a.id = global_funding_submission_authorizations.application_id
      and a.user_id = (select auth.uid())
      and a.organization_id = global_funding_submission_authorizations.organization_id
  )
);

commit;
