-- Shopify OAuth callback finalization. Service-role-only; never expose provider tokens to browser roles.
create or replace function public.velora_finalize_shopify_oauth(
  p_state_id uuid,
  p_shop_domain text,
  p_granted_scopes text[],
  p_token_secret text,
  p_access_expires_at timestamptz,
  p_refresh_expires_at timestamptz
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_state record;
  v_secret_id uuid;
  v_connection_id uuid;
  v_secret_name text;
  v_stored_secret text;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if p_state_id is null
     or p_shop_domain is null
     or p_shop_domain !~ '^[a-z0-9][a-z0-9-]*[.]myshopify[.]com$'
     or coalesce(cardinality(p_granted_scopes), 0) <> 2
     or not (p_granted_scopes @> array['read_products','read_inventory']::text[]
             and array['read_products','read_inventory']::text[] @> p_granted_scopes)
     or nullif(p_token_secret, '') is null
     or length(p_token_secret) > 20000 then
    raise invalid_parameter_value using message = 'Invalid Shopify OAuth finalization input';
  end if;

  select s.id, s.organization_id, s.user_id, s.provider, s.shop_domain,
         s.requested_scopes, s.expires_at, s.consumed_at
    into v_state
  from private.commerce_oauth_states s
  where s.id = p_state_id
  for update;

  if not found
     or v_state.provider <> 'shopify'
     or v_state.shop_domain <> p_shop_domain
     or v_state.consumed_at is null
     or v_state.consumed_at > v_state.expires_at
     or v_state.expires_at <= now()
     or not (p_granted_scopes @> v_state.requested_scopes
             and v_state.requested_scopes @> p_granted_scopes) then
    raise insufficient_privilege using message = 'OAuth state or granted scopes are invalid';
  end if;

  v_secret_name := 'velora-shopify-' || v_state.organization_id::text || '-' || p_shop_domain;

  -- Serialize finalization for this tenant/provider/account. Without this lock,
  -- two valid OAuth attempts for the same shop could both observe no connection,
  -- create two Vault secrets, and leave one orphan after the upsert conflict.
  perform pg_advisory_xact_lock(
    hashtextextended(v_state.organization_id::text || ':shopify:' || p_shop_domain, 0)
  );

  select c.id, c.token_secret_id
    into v_connection_id, v_secret_id
  from private.commerce_provider_connections c
  where c.organization_id = v_state.organization_id
    and c.provider = 'shopify'
    and c.external_account_ref = p_shop_domain
  for update;

  if v_secret_id is null then
    select vault.create_secret(
      p_token_secret,
      v_secret_name,
      'Velora Shopify offline access credentials; managed only by the server-side commerce connector.',
      null
    ) into v_secret_id;
  else
    perform vault.update_secret(
      v_secret_id,
      p_token_secret,
      v_secret_name,
      'Velora Shopify offline access credentials; managed only by the server-side commerce connector.',
      null
    );
  end if;

  -- Supabase Vault's update_secret() returns void and silently updates zero rows
  -- when the referenced secret id no longer exists. Verify the decrypted value
  -- before marking the merchant connection authorized.
  select ds.decrypted_secret into v_stored_secret
  from vault.decrypted_secrets ds
  where ds.id = v_secret_id;

  if not found or v_stored_secret is distinct from p_token_secret then
    raise exception using errcode = 'P0001', message = 'Vault secret write could not be verified';
  end if;

  insert into private.commerce_provider_connections (
    organization_id, provider, display_name, external_account_ref,
    connection_status, granted_scopes, token_secret_id,
    created_by, metadata, updated_at
  ) values (
    v_state.organization_id, 'shopify', p_shop_domain, p_shop_domain,
    'authorized', p_granted_scopes, v_secret_id,
    v_state.user_id,
    jsonb_build_object(
      'authorization_method', 'oauth',
      'token_type', 'offline',
      'access_expires_at', p_access_expires_at,
      'refresh_expires_at', p_refresh_expires_at,
      'last_authorized_at', now()
    ),
    now()
  )
  on conflict (organization_id, provider, external_account_ref)
  do update set
    display_name = excluded.display_name,
    connection_status = 'authorized',
    granted_scopes = excluded.granted_scopes,
    token_secret_id = excluded.token_secret_id,
    metadata = commerce_provider_connections.metadata || excluded.metadata,
    last_error_code = null,
    last_error_at = null,
    updated_at = now()
  returning id into v_connection_id;

  insert into private.commerce_integration_audit (
    id, organization_id, connection_id, actor_user_id,
    event_type, outcome, details
  ) values (
    nextval(pg_get_serial_sequence('private.commerce_integration_audit', 'id')),
    v_state.organization_id, v_connection_id, v_state.user_id,
    'authorization_completed', 'success',
    jsonb_build_object(
      'provider', 'shopify',
      'shop_domain', p_shop_domain,
      'granted_scopes', p_granted_scopes,
      'access_expires_at', p_access_expires_at,
      'refresh_expires_at', p_refresh_expires_at
    )
  );

  return v_connection_id;
end;
$function$;

revoke all on function public.velora_finalize_shopify_oauth(uuid,text,text[],text,timestamptz,timestamptz) from public, anon, authenticated;
grant execute on function public.velora_finalize_shopify_oauth(uuid,text,text[],text,timestamptz,timestamptz) to service_role;


-- Atomically consume a pending Shopify OAuth state. The callback receives only
-- the minimum state metadata needed to continue; raw state is never persisted.
create or replace function public.velora_consume_shopify_oauth_state(
  p_state_hash text,
  p_shop_domain text,
  p_redirect_uri text
)
returns table (
  id uuid,
  organization_id uuid,
  user_id uuid,
  requested_scopes text[],
  expires_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise insufficient_privilege using message = 'Service role required';
  end if;

  if p_state_hash is null
     or p_shop_domain is null
     or p_redirect_uri is null
     or p_state_hash !~ '^[a-f0-9]{64}$'
     or p_shop_domain !~ '^[a-z0-9][a-z0-9-]*[.]myshopify[.]com$'
     or p_redirect_uri <> 'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback' then
    raise invalid_parameter_value using message = 'Invalid Shopify OAuth state lookup';
  end if;

  return query
  update private.commerce_oauth_states s
     set consumed_at = now()
   where s.state_hash = p_state_hash
     and s.provider = 'shopify'
     and s.shop_domain = p_shop_domain
     and s.redirect_uri = p_redirect_uri
     and cardinality(s.requested_scopes) = 2
     and s.requested_scopes @> array['read_products','read_inventory']::text[]
     and array['read_products','read_inventory']::text[] @> s.requested_scopes
     and s.consumed_at is null
     and s.expires_at > now()
  returning s.id, s.organization_id, s.user_id, s.requested_scopes, s.expires_at;
end;
$function$;

revoke all on function public.velora_consume_shopify_oauth_state(text,text,text) from public, anon, authenticated;
grant execute on function public.velora_consume_shopify_oauth_state(text,text,text) to service_role;
