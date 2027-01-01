-- Runs only against an ephemeral Supabase Postgres container in GitHub Actions.
-- This exercises the actual supabase_vault extension, not the Vault mock used by
-- shopify_oauth_migration_test.sql and shopify_oauth_rollback_test.sql.

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_extension
    WHERE extname = 'supabase_vault' AND extversion = '0.3.2'
  ) THEN
    RAISE EXCEPTION 'Expected Supabase Vault 0.3.2 in the isolated runtime';
  END IF;
END
$$;

-- A Vault create performed inside a transaction must disappear on rollback.
BEGIN;
SELECT vault.create_secret(
  'velora-create-rollback-sentinel',
  'velora-test-create-' || gen_random_uuid()::text,
  'Ephemeral rollback test',
  NULL
) AS created_id \gset
SELECT 1 / (
  EXISTS (
    SELECT 1 FROM vault.decrypted_secrets
    WHERE id = :'created_id'::uuid
      AND decrypted_secret = 'velora-create-rollback-sentinel'
  )
)::int;
ROLLBACK;
SELECT 1 / (
  NOT EXISTS (
    SELECT 1 FROM vault.decrypted_secrets
    WHERE id = :'created_id'::uuid
  )
)::int;

-- A Vault update performed inside a transaction must restore the prior value.
SELECT vault.create_secret(
  'velora-update-before',
  'velora-test-update-' || gen_random_uuid()::text,
  'Ephemeral rollback test',
  NULL
) AS updated_id \gset
BEGIN;
SELECT vault.update_secret(
  :'updated_id'::uuid,
  'velora-update-after',
  'velora-test-update',
  'Ephemeral rollback test',
  NULL
);
SELECT 1 / (
  EXISTS (
    SELECT 1 FROM vault.decrypted_secrets
    WHERE id = :'updated_id'::uuid
      AND decrypted_secret = 'velora-update-after'
  )
)::int;
ROLLBACK;
SELECT 1 / (
  EXISTS (
    SELECT 1 FROM vault.decrypted_secrets
    WHERE id = :'updated_id'::uuid
      AND decrypted_secret = 'velora-update-before'
  )
)::int;

-- The container is discarded after this job; no production credentials or data
-- are used, and no secret is copied outside the isolated database.
