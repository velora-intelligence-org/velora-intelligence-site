\set ON_ERROR_STOP on

-- Run only against an ephemeral Supabase Postgres container with real Vault.
do $$
begin
  if not exists (
    select 1 from pg_extension
    where extname='supabase_vault' and extversion='0.3.2'
  ) then
    raise exception 'Expected Supabase Vault 0.3.2';
  end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then
    raise exception 'Expected Supabase service_role';
  end if;
end
$$;

\ir ../migrations/20261229120000_restrict_service_role_vault_access.sql

do $$
begin
  if has_schema_privilege('service_role','vault','USAGE')
     or has_table_privilege('service_role','vault.secrets','SELECT')
     or has_table_privilege('service_role','vault.decrypted_secrets','SELECT')
     or has_table_privilege('service_role','vault.secrets','DELETE')
     or has_function_privilege('service_role','vault.create_secret(text,text,text,uuid)','EXECUTE')
     or has_function_privilege('service_role','vault.update_secret(uuid,text,text,text,uuid)','EXECUTE') then
    raise exception 'Shared service_role retains direct Vault access';
  end if;
  if has_schema_privilege('anon','vault','USAGE')
     or has_schema_privilege('authenticated','vault','USAGE') then
    raise exception 'Browser role unexpectedly has Vault schema access';
  end if;
  if not has_schema_privilege('supabase_admin','vault','USAGE')
     or not has_function_privilege('supabase_admin','vault.create_secret(text,text,text,uuid)','EXECUTE') then
    raise exception 'Vault owner lost required access';
  end if;
end
$$;

select vault.create_secret(
  'velora-vault-isolation-sentinel',
  'velora-vault-isolation-' || gen_random_uuid()::text,
  'Ephemeral service-role isolation test',
  null
) as sentinel_id \gset

-- A tightly scoped SECURITY DEFINER routine can still read Vault as its owner.
-- This models the intended application pattern without exposing the Vault
-- schema or any secret to the shared service_role credential.
create or replace function public.velora_test_vault_definer_read(p_id uuid)
returns text
language sql
security definer
set search_path = ''
as $function$
  select ds.decrypted_secret
  from vault.decrypted_secrets ds
  where ds.id = p_id
$function$;
revoke all on function public.velora_test_vault_definer_read(uuid) from public, anon, authenticated;
grant execute on function public.velora_test_vault_definer_read(uuid) to service_role;

set role service_role;
select 1 / (
  public.velora_test_vault_definer_read(:'sentinel_id'::uuid)
  = 'velora-vault-isolation-sentinel'
)::int;
reset role;

drop function public.velora_test_vault_definer_read(uuid);
delete from vault.secrets where id = :'sentinel_id'::uuid;

select 'PASS: shared service_role cannot access Vault directly; owner-scoped SECURITY DEFINER access still works' as result;
