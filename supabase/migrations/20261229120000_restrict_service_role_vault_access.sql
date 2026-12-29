-- Keep the shared Edge Function service_role out of Vault itself.
--
-- Sensitive application code may still use Vault through narrowly scoped
-- SECURITY DEFINER database routines owned by postgres/supabase_admin. Those
-- routines must validate their own caller and inputs. The shared service_role
-- must not be able to read, create, update, or delete arbitrary Vault secrets.
--
-- This is deliberately limited to Vault privileges; it does not change
-- application RPC grants or the private OAuth token-vault routines.
begin;

revoke all on schema vault from public, anon, authenticated, service_role;
revoke all on all tables in schema vault from public, anon, authenticated, service_role;
revoke all on all sequences in schema vault from public, anon, authenticated, service_role;
revoke all on all functions in schema vault from public, anon, authenticated, service_role;

commit;
