\set ON_ERROR_STOP on

-- Run after shopify_oauth_migration_test.sql in the same disposable PostgreSQL DB.
-- Models separate PostgREST RPC transactions: consumption commits first; each
-- finalizer call is then an atomic database transaction of its own.
set request.jwt.claims = '{"role":"service_role"}';

-- Establish a valid existing connection whose Vault token must survive a
-- failed reauthorization attempt.
insert into private.commerce_oauth_states(
  id, organization_id, user_id, provider, shop_domain, requested_scopes,
  state_hash, redirect_uri, expires_at
) values (
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  '22222222-2222-4222-8222-222222222222',
  '33333333-3333-4333-8333-333333333333',
  'shopify', 'rollback-update.myshopify.com',
  array['read_products','read_inventory'], repeat('9',64),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes'
);
select count(*) = 1 as baseline_state_consumed
from public.velora_consume_shopify_oauth_state(
  repeat('9',64), 'rollback-update.myshopify.com',
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
) \gset
\if :baseline_state_consumed
\else
  \echo 'FAIL: baseline state was not consumed'
  \quit 1
\endif

select public.velora_finalize_shopify_oauth(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1',
  'rollback-update.myshopify.com',
  array['read_products','read_inventory'],
  '{"access_token":"original-stable-token","provider":"shopify"}',
  now() + interval '1 hour',
  now() + interval '30 days'
);

-- Prepare one new connection and one reauthorization state. State consumption
-- is a distinct committed RPC, as it is in the real callback implementation.
insert into private.commerce_oauth_states(
  id, organization_id, user_id, provider, shop_domain, requested_scopes,
  state_hash, redirect_uri, expires_at
) values
(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2',
  '22222222-2222-4222-8222-222222222222',
  '33333333-3333-4333-8333-333333333333',
  'shopify', 'rollback-create.myshopify.com',
  array['read_products','read_inventory'], repeat('8',64),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes'
),
(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3',
  '22222222-2222-4222-8222-222222222222',
  '33333333-3333-4333-8333-333333333333',
  'shopify', 'rollback-update.myshopify.com',
  array['read_products','read_inventory'], repeat('7',64),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes'
);

select count(*) = 2 as test_states_consumed
from (
  select * from public.velora_consume_shopify_oauth_state(
    repeat('8',64), 'rollback-create.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  )
  union all
  select * from public.velora_consume_shopify_oauth_state(
    repeat('7',64), 'rollback-update.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  )
) consumed \gset
\if :test_states_consumed
\else
  \echo 'FAIL: rollback test states were not consumed'
  \quit 1
\endif

-- Inject a failure after Vault mutation and connection upsert, at audit insert.
-- PostgreSQL must roll back the entire finalizer statement, including Vault.
create or replace function public.velora_test_fail_shopify_audit()
returns trigger
language plpgsql
as $$
begin
  if new.details->>'shop_domain' in (
    'rollback-create.myshopify.com',
    'rollback-update.myshopify.com'
  ) then
    raise exception 'test-only audit failure';
  end if;
  return new;
end;
$$;

create trigger velora_test_fail_shopify_audit
before insert on private.commerce_integration_audit
for each row execute function public.velora_test_fail_shopify_audit();

do $$
declare
  v_error text;
  v_secret_id uuid;
  v_secret text;
  v_connection_id uuid;
begin
  -- New authorization: Vault.create_secret and connection upsert happen before
  -- the audit failure. All three writes must roll back.
  begin
    perform public.velora_finalize_shopify_oauth(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2',
      'rollback-create.myshopify.com',
      array['read_products','read_inventory'],
      '{"access_token":"must-rollback-created-token","provider":"shopify"}',
      now() + interval '1 hour',
      now() + interval '30 days'
    );
    raise exception 'expected injected create rollback failure';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'test-only audit failure' then raise; end if;
  end;

  if exists (
    select 1 from private.commerce_provider_connections
    where external_account_ref='rollback-create.myshopify.com'
  ) then
    raise exception 'Create rollback left a provider connection';
  end if;
  if exists (
    select 1 from vault.secrets
    where name like '%rollback-create.myshopify.com'
  ) then
    raise exception 'Create rollback left a Vault secret';
  end if;
  if exists (
    select 1 from private.commerce_integration_audit
    where details->>'shop_domain'='rollback-create.myshopify.com'
  ) then
    raise exception 'Create rollback left an audit event';
  end if;

  -- Reauthorization: update_secret and connection upsert must roll back too.
  select c.id, c.token_secret_id into v_connection_id, v_secret_id
  from private.commerce_provider_connections c
  where c.external_account_ref='rollback-update.myshopify.com'
    and c.provider='shopify';

  select s.secret into v_secret
  from vault.secrets s where s.id=v_secret_id;

  if v_secret is distinct from '{"access_token":"original-stable-token","provider":"shopify"}' then
    raise exception 'Baseline Vault token is missing before reauthorization rollback test';
  end if;

  begin
    perform public.velora_finalize_shopify_oauth(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3',
      'rollback-update.myshopify.com',
      array['read_products','read_inventory'],
      '{"access_token":"must-rollback-rotated-token","provider":"shopify"}',
      now() + interval '2 hours',
      now() + interval '30 days'
    );
    raise exception 'expected injected update rollback failure';
  exception when others then
    get stacked diagnostics v_error = message_text;
    if v_error <> 'test-only audit failure' then raise; end if;
  end;

  if (select count(*) from private.commerce_provider_connections
      where id=v_connection_id and connection_status='authorized'
        and token_secret_id=v_secret_id) <> 1 then
    raise exception 'Update rollback changed the existing provider connection';
  end if;

  select s.secret into v_secret from vault.secrets s where s.id=v_secret_id;
  if v_secret is distinct from '{"access_token":"original-stable-token","provider":"shopify"}' then
    raise exception 'Update rollback did not restore the original Vault token';
  end if;

  if (select count(*) from private.commerce_integration_audit
      where connection_id=v_connection_id
        and details->>'shop_domain'='rollback-update.myshopify.com'
        and outcome='success') <> 1 then
    raise exception 'Update rollback left a second success audit event';
  end if;

  -- The state-consumption RPC is a separate committed transaction. A failed
  -- finalization deliberately leaves state consumed, preventing replay.
  if (select count(*) from private.commerce_oauth_states
      where id in (
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2',
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3'
      ) and consumed_at is not null) <> 2 then
    raise exception 'Failed finalization unexpectedly made consumed OAuth state reusable';
  end if;
end;
$$;

drop trigger velora_test_fail_shopify_audit on private.commerce_integration_audit;
drop function public.velora_test_fail_shopify_audit();

\echo 'PASS: finalizer create/update failures roll back Vault, connection and audit writes; consumed state remains non-replayable'
