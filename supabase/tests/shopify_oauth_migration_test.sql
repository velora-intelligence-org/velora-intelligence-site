\set ON_ERROR_STOP on

-- Disposable PostgreSQL harness for the Shopify OAuth migration.
-- Reproduces the live commerce table columns, constraints, RLS and grants needed by this migration.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;

create schema auth;
create schema private;
create schema vault;

create table auth.users (id uuid primary key);
create table public.organizations (id uuid primary key);

create or replace function auth.jwt()
returns jsonb
language sql
stable
as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
$$;

create table private.commerce_oauth_states (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  user_id uuid not null,
  provider text not null,
  shop_domain text not null,
  requested_scopes text[] not null default '{}'::text[],
  state_hash text not null,
  redirect_uri text not null,
  expires_at timestamptz not null,
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint commerce_oauth_states_state_hash_key unique (state_hash),
  constraint commerce_oauth_states_provider_check check (provider = 'shopify'),
  constraint commerce_oauth_states_organization_id_fkey foreign key (organization_id) references public.organizations(id) on delete cascade,
  constraint commerce_oauth_states_user_id_fkey foreign key (user_id) references auth.users(id) on delete cascade
);

create table private.commerce_provider_connections (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  provider text not null,
  display_name text not null,
  external_account_ref text,
  connection_status text not null,
  granted_scopes text[] not null,
  token_secret_id uuid,
  provider_region text,
  last_sync_at timestamptz,
  created_by uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_error_code text,
  last_error_at timestamptz,
  constraint commerce_provider_connections_account_unique unique (organization_id, provider, external_account_ref),
  constraint commerce_provider_connections_organization_id_fkey foreign key (organization_id) references public.organizations(id) on delete cascade,
  constraint commerce_provider_connections_created_by_fkey foreign key (created_by) references auth.users(id) on delete set null,
  constraint commerce_provider_connections_provider_check check (provider in ('amazon_sp_api','shopify','alibaba_com','aliexpress','ebay','walmart_marketplace','woocommerce','tiktok_shop','etsy','bigcommerce','jumia','mercado_libre')),
  constraint commerce_provider_connections_connection_status_check check (connection_status in ('pending_authorization','authorized','paused','revoked','error')),
  constraint commerce_provider_connections_metadata_object check (jsonb_typeof(metadata) = 'object')
);

create sequence private.commerce_integration_audit_id_seq;

create table private.commerce_integration_audit (
  id bigint primary key,
  organization_id uuid not null,
  connection_id uuid,
  actor_user_id uuid,
  event_type text not null,
  outcome text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint commerce_integration_audit_organization_id_fkey foreign key (organization_id) references public.organizations(id) on delete cascade,
  constraint commerce_integration_audit_connection_id_fkey foreign key (connection_id) references private.commerce_provider_connections(id) on delete set null,
  constraint commerce_integration_audit_actor_user_id_fkey foreign key (actor_user_id) references auth.users(id) on delete set null,
  constraint commerce_integration_audit_outcome_check check (outcome in ('success','denied','failed','pending')),
  constraint commerce_integration_audit_details_object check (jsonb_typeof(details) = 'object')
);

alter sequence private.commerce_integration_audit_id_seq
  owned by private.commerce_integration_audit.id;

-- Match the production indexes that support state expiry, tenant lookups,
-- provider-account uniqueness, and audit drill-downs.
create index commerce_oauth_states_expiry_idx
  on private.commerce_oauth_states (expires_at) where consumed_at is null;
create index commerce_oauth_states_organization_id_idx
  on private.commerce_oauth_states (organization_id);
create index commerce_oauth_states_user_id_idx
  on private.commerce_oauth_states (user_id);
create index commerce_connections_org_provider_idx
  on private.commerce_provider_connections (organization_id, provider, connection_status);
create index commerce_provider_connections_created_by_idx
  on private.commerce_provider_connections (created_by);
create index commerce_integration_audit_actor_user_id_idx
  on private.commerce_integration_audit (actor_user_id);
create index commerce_integration_audit_connection_id_idx
  on private.commerce_integration_audit (connection_id);
create index commerce_integration_audit_org_created_idx
  on private.commerce_integration_audit (organization_id, created_at desc);

-- Match the live Supabase access boundary: private tables have RLS enabled,
-- no browser policies, no anon/authenticated table grants, and backend-only
-- service_role privileges. service_role bypasses RLS as in Supabase.
alter table private.commerce_oauth_states enable row level security;
alter table private.commerce_provider_connections enable row level security;
alter table private.commerce_integration_audit enable row level security;

grant usage on schema private to authenticated, service_role;
revoke all on table private.commerce_oauth_states,
  private.commerce_provider_connections,
  private.commerce_integration_audit from public, anon, authenticated;
grant select, insert, update, delete on table private.commerce_oauth_states to service_role;
grant select, insert, update, delete on table private.commerce_provider_connections to service_role;
grant select, insert on table private.commerce_integration_audit to service_role;
grant usage, select on sequence private.commerce_integration_audit_id_seq to service_role;

do $check$
begin
  if not (select relrowsecurity from pg_class where oid='private.commerce_oauth_states'::regclass)
     or not (select relrowsecurity from pg_class where oid='private.commerce_provider_connections'::regclass)
     or not (select relrowsecurity from pg_class where oid='private.commerce_integration_audit'::regclass) then
    raise exception 'Production parity failure: RLS must be enabled on all commerce private tables';
  end if;
  if has_schema_privilege('anon','private','USAGE')
     or not has_schema_privilege('authenticated','private','USAGE')
     or not has_schema_privilege('service_role','private','USAGE') then
    raise exception 'Production parity failure: private schema usage grants differ';
  end if;
  if has_table_privilege('anon','private.commerce_oauth_states','SELECT')
     or has_table_privilege('authenticated','private.commerce_oauth_states','SELECT')
     or has_table_privilege('anon','private.commerce_provider_connections','SELECT')
     or has_table_privilege('authenticated','private.commerce_provider_connections','SELECT')
     or has_table_privilege('anon','private.commerce_integration_audit','SELECT')
     or has_table_privilege('authenticated','private.commerce_integration_audit','SELECT') then
    raise exception 'Browser role unexpectedly has direct commerce table access';
  end if;
  if not has_table_privilege('service_role','private.commerce_oauth_states','SELECT')
     or not has_table_privilege('service_role','private.commerce_provider_connections','INSERT')
     or not has_table_privilege('service_role','private.commerce_integration_audit','INSERT')
     or not (select rolbypassrls from pg_roles where rolname='service_role') then
    raise exception 'service_role commerce privileges or BYPASSRLS do not match production';
  end if;
  if exists (
    select 1 from pg_policies
    where schemaname='private'
      and tablename in ('commerce_oauth_states','commerce_provider_connections','commerce_integration_audit')
  ) then
    raise exception 'Unexpected browser-facing policy exists on private commerce tables';
  end if;
end;
$check$;

insert into public.organizations(id)
values ('22222222-2222-4222-8222-222222222222'),
       ('77777777-7777-4777-8777-777777777777');

insert into auth.users(id)
values ('33333333-3333-4333-8333-333333333333'),
       ('88888888-8888-4888-8888-888888888888');

create table vault.secrets (
  id uuid primary key,
  name text not null,
  description text,
  secret text not null
);

create or replace function vault.create_secret(text, text, text, uuid default null)
returns uuid
language plpgsql
as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into vault.secrets(id, secret, name, description)
  values (v_id, $1, $2, $3);
  return v_id;
end;
$$;

create or replace view vault.decrypted_secrets as
select id, secret as decrypted_secret from vault.secrets;

create or replace function vault.update_secret(uuid, text, text, text, uuid default null)
returns void
language plpgsql
as $$
begin
  -- Match Supabase Vault: update_secret() returns void and does not raise
  -- when the supplied id is missing; the production finalizer must verify it.
  update vault.secrets set secret=$2, name=$3, description=$4 where id=$1;
end;
$$;


-- Match the production Vault privilege boundary: backend service role only.
grant usage on schema vault to service_role;
revoke all on table vault.secrets, vault.decrypted_secrets from public, anon, authenticated;
grant select on table vault.secrets, vault.decrypted_secrets to service_role;
revoke all on function vault.create_secret(text,text,text,uuid) from public, anon, authenticated;
revoke all on function vault.update_secret(uuid,text,text,text,uuid) from public, anon, authenticated;
grant execute on function vault.create_secret(text,text,text,uuid) to service_role;
grant execute on function vault.update_secret(uuid,text,text,text,uuid) to service_role;

-- Apply the candidate migration to this disposable PostgreSQL instance.
\ir ../migrations/20261224180000_shopify_oauth_finalize.sql
\ir ../migrations/20261229120000_restrict_service_role_vault_access.sql

do $$
declare
  v_id uuid;
  v_rows integer;
  v_secret text;
begin
  if has_function_privilege('anon',
       'public.velora_consume_shopify_oauth_state(text,text,text)', 'EXECUTE')
     or has_function_privilege('authenticated',
       'public.velora_consume_shopify_oauth_state(text,text,text)', 'EXECUTE') then
    raise exception 'Browser role unexpectedly has state-consumption execute privilege';
  end if;
  if not has_function_privilege('service_role',
       'public.velora_consume_shopify_oauth_state(text,text,text)', 'EXECUTE') then
    raise exception 'service_role is missing state-consumption execute privilege';
  end if;

  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at
  ) values (
    '11111111-1111-4111-8111-111111111111',
    '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333',
    'shopify', 'velora-demo.myshopify.com',
    array['read_products','read_inventory'],
    repeat('a',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() + interval '10 minutes'
  );

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('a',64), 'velora-demo.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 1 then raise exception 'First state consumption did not return exactly one row'; end if;

  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('a',64), 'velora-demo.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 0 then raise exception 'OAuth state replay was not rejected'; end if;

  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('a',64), 'attacker.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 0 then raise exception 'Wrong-shop state lookup returned a row'; end if;

  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at
  ) values (
    '44444444-4444-4444-8444-444444444444',
    '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333',
    'shopify', 'velora-demo.myshopify.com',
    array['read_products','read_orders'],
    repeat('b',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() + interval '10 minutes'
  );
  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('b',64), 'velora-demo.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 0 then raise exception 'State with non-allowlisted scopes was consumed'; end if;

  select public.velora_finalize_shopify_oauth(
    '11111111-1111-4111-8111-111111111111',
    'velora-demo.myshopify.com',
    array['read_products','read_inventory'],
    '{"access_token":"test-only-token","provider":"shopify"}',
    now() + interval '1 hour',
    now() + interval '30 days'
  ) into v_id;

  if v_id is null then raise exception 'Finalizer returned no connection id'; end if;
  if (select count(*) from private.commerce_provider_connections
      where id=v_id and connection_status='authorized') <> 1 then
    raise exception 'Authorized connection row was not persisted';
  end if;
  if (select count(*) from private.commerce_integration_audit
      where connection_id=v_id and event_type='authorization_completed' and outcome='success') <> 1 then
    raise exception 'Authorization audit row was not persisted';
  end if;
  select s.secret into v_secret
  from vault.secrets s
  join private.commerce_provider_connections c on c.token_secret_id=s.id
  where c.id=v_id;
  if v_secret is null or v_secret not like '%test-only-token%' then
    raise exception 'Vault secret persistence check failed';
  end if;

  -- Reauthorization of the same tenant/shop must reuse the existing Vault
  -- secret rather than creating an orphaned second secret.
  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at
  ) values (
    '55555555-5555-4555-8555-555555555555',
    '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333',
    'shopify', 'velora-demo.myshopify.com',
    array['read_products','read_inventory'],
    repeat('c',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() + interval '10 minutes'
  );
  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('c',64), 'velora-demo.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 1 then raise exception 'Reauthorization state was not consumed'; end if;

  select public.velora_finalize_shopify_oauth(
    '55555555-5555-4555-8555-555555555555',
    'velora-demo.myshopify.com',
    array['read_products','read_inventory'],
    '{"access_token":"rotated-test-token","provider":"shopify"}',
    now() + interval '2 hours',
    now() + interval '30 days'
  ) into v_id;

  if (select count(*) from vault.secrets) <> 1 then
    raise exception 'Reauthorization created an unexpected duplicate Vault secret';
  end if;
  select s.secret into v_secret
  from vault.secrets s
  join private.commerce_provider_connections c on c.token_secret_id=s.id
  where c.id=v_id;
  if v_secret is null or v_secret not like '%rotated-test-token%' then
    raise exception 'Reauthorization did not update the existing Vault secret';
  end if;

  -- A stale Vault reference must never result in a false authorized connection.
  insert into private.commerce_provider_connections (
    organization_id, provider, display_name, external_account_ref,
    connection_status, granted_scopes, token_secret_id, created_by
  ) values (
    '22222222-2222-4222-8222-222222222222', 'shopify',
    'stale-secret.myshopify.com', 'stale-secret.myshopify.com',
    'pending_authorization', array['read_products','read_inventory'],
    '99999999-9999-4999-8999-999999999999',
    '33333333-3333-4333-8333-333333333333'
  );
  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at
  ) values (
    '66666666-6666-4666-8666-666666666666',
    '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333',
    'shopify', 'stale-secret.myshopify.com',
    array['read_products','read_inventory'], repeat('d',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() + interval '10 minutes'
  );
  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('d',64), 'stale-secret.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 1 then raise exception 'Stale-secret test state was not consumed'; end if;

  begin
    perform public.velora_finalize_shopify_oauth(
      '66666666-6666-4666-8666-666666666666',
      'stale-secret.myshopify.com',
      array['read_products','read_inventory'],
      '{"access_token":"must-not-authorize","provider":"shopify"}',
      now() + interval '1 hour', now() + interval '30 days'
    );
    raise exception 'Finalizer accepted a missing Vault secret';
  exception when others then
    if sqlerrm = 'Finalizer accepted a missing Vault secret' then raise; end if;
    if sqlerrm <> 'Vault secret write could not be verified' then raise; end if;
  end;

  if (select count(*) from private.commerce_provider_connections
      where external_account_ref='stale-secret.myshopify.com'
        and connection_status='pending_authorization'
        and token_secret_id='99999999-9999-4999-8999-999999999999') <> 1 then
    raise exception 'Failed Vault verification changed the connection state';
  end if;
  if (select count(*) from private.commerce_integration_audit
      where details->>'shop_domain'='stale-secret.myshopify.com') <> 0 then
    raise exception 'Failed Vault verification wrote a success audit event';
  end if;
  if (select count(*) from vault.secrets) <> 1 then
    raise exception 'Failed Vault verification left a secret behind';
  end if;


  -- Tenant isolation: the same Shopify shop may be connected by two distinct
  -- organizations, but each tenant must receive its own connection and Vault
  -- secret. A state from tenant B must never be able to rewrite tenant A's row.
  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at
  ) values (
    '77777777-7777-4777-8777-777777777771',
    '77777777-7777-4777-8777-777777777777',
    '88888888-8888-4888-8888-888888888888',
    'shopify', 'velora-demo.myshopify.com',
    array['read_products','read_inventory'], repeat('e',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() + interval '10 minutes'
  );

  select count(*) into v_rows
  from public.velora_consume_shopify_oauth_state(
    repeat('e',64), 'velora-demo.myshopify.com',
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
  );
  if v_rows <> 1 then raise exception 'Second tenant OAuth state was not consumed'; end if;

  select public.velora_finalize_shopify_oauth(
    '77777777-7777-4777-8777-777777777771',
    'velora-demo.myshopify.com',
    array['read_products','read_inventory'],
    '{"access_token":"tenant-b-isolated-token","provider":"shopify"}',
    now() + interval '1 hour',
    now() + interval '30 days'
  ) into v_id;

  if (select count(*) from private.commerce_provider_connections
      where organization_id='22222222-2222-4222-8222-222222222222'
        and provider='shopify' and external_account_ref='velora-demo.myshopify.com') <> 1 then
    raise exception 'Tenant A connection was duplicated or overwritten';
  end if;
  if (select count(*) from private.commerce_provider_connections
      where organization_id='77777777-7777-4777-8777-777777777777'
        and provider='shopify' and external_account_ref='velora-demo.myshopify.com'
        and id=v_id) <> 1 then
    raise exception 'Tenant B connection was not isolated to tenant B';
  end if;
  if (select count(distinct token_secret_id) from private.commerce_provider_connections
      where provider='shopify' and external_account_ref='velora-demo.myshopify.com') <> 2 then
    raise exception 'Two tenants unexpectedly share one Vault secret';
  end if;
  if (select count(*) from private.commerce_integration_audit
      where organization_id='77777777-7777-4777-8777-777777777777'
        and connection_id=v_id and outcome='success') <> 1 then
    raise exception 'Tenant B audit event was not tenant-scoped';
  end if;
  select s.secret into v_secret
  from vault.secrets s
  join private.commerce_provider_connections c on c.token_secret_id=s.id
  where c.organization_id='22222222-2222-4222-8222-222222222222'
    and c.external_account_ref='velora-demo.myshopify.com';
  if v_secret is null or v_secret not like '%rotated-test-token%' then
    raise exception 'Tenant B authorization changed tenant A Vault credentials';
  end if;

  -- A consumed state must still be within its expiry window when finalization runs.
  -- This is defense in depth if a service-role caller delays or retries finalization.
  insert into private.commerce_oauth_states(
    id, organization_id, user_id, provider, shop_domain, requested_scopes,
    state_hash, redirect_uri, expires_at, consumed_at
  ) values (
    '99999999-9999-4999-8999-999999999991',
    '22222222-2222-4222-8222-222222222222',
    '33333333-3333-4333-8333-333333333333',
    'shopify', 'expired-state.myshopify.com',
    array['read_products','read_inventory'], repeat('f',64),
    'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
    now() - interval '2 minutes', now() - interval '3 minutes'
  );

  begin
    perform public.velora_finalize_shopify_oauth(
      '99999999-9999-4999-8999-999999999991',
      'expired-state.myshopify.com',
      array['read_products','read_inventory'],
      '{"access_token":"expired-state-must-not-authorize","provider":"shopify"}',
      now() + interval '1 hour', now() + interval '30 days'
    );
    raise exception 'Finalizer accepted an expired OAuth state';
  exception when insufficient_privilege then
    if sqlerrm <> 'OAuth state or granted scopes are invalid' then raise; end if;
  end;

  if exists (select 1 from private.commerce_provider_connections
             where external_account_ref='expired-state.myshopify.com') then
    raise exception 'Expired OAuth state created a connection';
  end if;
  if exists (select 1 from vault.secrets
             where secret like '%expired-state-must-not-authorize%') then
    raise exception 'Expired OAuth state created a Vault secret';
  end if;

  raise notice 'PASS: grants, one-time consumption, wrong-shop rejection, finalization, audit, Vault create/update, reauthorization, and stale-secret fail-closed behavior, cross-tenant same-shop isolation, expired-state finalization rejection';
end;
$$;
