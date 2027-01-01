#!/usr/bin/env bash
set -euo pipefail

: "${PGPASSWORD:?PGPASSWORD must be set by the CI job}"
export PGHOST="${PGHOST:-127.0.0.1}"
export PGPORT="${PGPORT:-5432}"
export PGUSER="${PGUSER:-postgres}"
export PGDATABASE="${PGDATABASE:-postgres}"

# This runs only in the disposable PostgreSQL 17 CI database created by the
# migration workflow. Slow the Vault create stub to make the race reproducible.
psql -X -v ON_ERROR_STOP=1 <<'SQL'
create or replace function vault.create_secret(text, text, text, uuid default null)
returns uuid
language plpgsql
as $$
declare
  v_id uuid := gen_random_uuid();
begin
  perform pg_sleep(1.5);
  insert into vault.secrets(id, secret, name, description)
  values (v_id, $1, $2, $3);
  return v_id;
end;
$$;

insert into private.commerce_oauth_states(
  id, organization_id, user_id, provider, shop_domain, requested_scopes,
  state_hash, redirect_uri, expires_at, consumed_at
) values
(
  '99999999-9999-4999-8999-999999999996',
  '77777777-7777-4777-8777-777777777777',
  '88888888-8888-4888-8888-888888888888',
  'shopify', 'velora-race.myshopify.com',
  array['read_products','read_inventory'], md5('velora-shopify-race-state-a') || md5('velora-shopify-race-state-a-2'),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes', now()
),
(
  '99999999-9999-4999-8999-999999999997',
  '77777777-7777-4777-8777-777777777777',
  '88888888-8888-4888-8888-888888888888',
  'shopify', 'velora-race.myshopify.com',
  array['read_products','read_inventory'], md5('velora-shopify-race-state-b') || md5('velora-shopify-race-state-b-2'),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes', now()
);
SQL

# Two simultaneous callback attempts using the same state must not both win.
psql -X -v ON_ERROR_STOP=1 <<'SQL'
insert into private.commerce_oauth_states(
  id, organization_id, user_id, provider, shop_domain, requested_scopes,
  state_hash, redirect_uri, expires_at, consumed_at
) values (
  '99999999-9999-4999-8999-999999999998',
  '77777777-7777-4777-8777-777777777777',
  '88888888-8888-4888-8888-888888888888',
  'shopify', 'velora-consume-race.myshopify.com',
  array['read_products','read_inventory'], md5('velora-shopify-consume-race-state') || md5('velora-shopify-consume-race-state-2'),
  'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback',
  now() + interval '10 minutes', null
);
SQL

call_consumer() {
  psql -X -A -t -q -v ON_ERROR_STOP=1 -c "
    begin;
    set local request.jwt.claims = '{\"role\":\"service_role\"}';
    select id from public.velora_consume_shopify_oauth_state(
      md5('velora-shopify-consume-race-state') || md5('velora-shopify-consume-race-state-2'),
      'velora-consume-race.myshopify.com',
      'https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/commerce-connection-callback'
    );
    commit;
  "
}
call_consumer > /tmp/shopify-consume-a.txt &
consume_pid_a=$!
call_consumer > /tmp/shopify-consume-b.txt &
consume_pid_b=$!
wait "$consume_pid_a"
wait "$consume_pid_b"
consume_winners="$(cat /tmp/shopify-consume-a.txt /tmp/shopify-consume-b.txt | sed '/^[[:space:]]*$/d' | wc -l | tr -d ' ')"
if [[ "$consume_winners" != "1" ]]; then
  echo "FAIL: expected exactly one concurrent OAuth state consumer, found $consume_winners" >&2
  cat /tmp/shopify-consume-a.txt /tmp/shopify-consume-b.txt >&2
  exit 1
fi
echo "PASS: concurrent OAuth state consumption allowed exactly one callback"

call_finalizer() {
  local state_id="$1"
  local token="$2"
  psql -X -A -t -q -v ON_ERROR_STOP=1 -c "
    begin;
    set local request.jwt.claims = '{\"role\":\"service_role\"}';
    select public.velora_finalize_shopify_oauth(
      '$state_id',
      'velora-race.myshopify.com',
      array['read_products','read_inventory'],
      '{\"access_token\":\"$token\",\"provider\":\"shopify\"}',
      now() + interval '1 hour',
      now() + interval '30 days'
    );
    commit;
  "
}

call_finalizer '99999999-9999-4999-8999-999999999996' 'parallel-token-a' > /tmp/shopify-finalize-a.txt &
pid_a=$!
call_finalizer '99999999-9999-4999-8999-999999999997' 'parallel-token-b' > /tmp/shopify-finalize-b.txt &
pid_b=$!

wait "$pid_a"
wait "$pid_b"

connection_a="$(tr -d '[:space:]' < /tmp/shopify-finalize-a.txt)"
connection_b="$(tr -d '[:space:]' < /tmp/shopify-finalize-b.txt)"
if [[ -z "$connection_a" || "$connection_a" != "$connection_b" ]]; then
  echo "FAIL: concurrent finalizers did not return the same connection id" >&2
  echo "A=$connection_a B=$connection_b" >&2
  exit 1
fi

psql -X -v ON_ERROR_STOP=1 <<'SQL'
do $$
declare
  v_secrets integer;
  v_connections integer;
  v_audits integer;
  v_linked integer;
begin
  select count(*) into v_secrets
  from vault.secrets
  where name = 'velora-shopify-77777777-7777-4777-8777-777777777777-velora-race.myshopify.com';

  select count(*) into v_connections
  from private.commerce_provider_connections
  where organization_id = '77777777-7777-4777-8777-777777777777'
    and provider = 'shopify'
    and external_account_ref = 'velora-race.myshopify.com';

  select count(*) into v_linked
  from private.commerce_provider_connections c
  join vault.secrets s on s.id = c.token_secret_id
  where c.organization_id = '77777777-7777-4777-8777-777777777777'
    and c.provider = 'shopify'
    and c.external_account_ref = 'velora-race.myshopify.com';

  select count(*) into v_audits
  from private.commerce_integration_audit
  where organization_id = '77777777-7777-4777-8777-777777777777'
    and event_type = 'authorization_completed'
    and details->>'shop_domain' = 'velora-race.myshopify.com';

  if v_secrets <> 1 then
    raise exception 'Concurrent finalization left % Vault secrets; expected exactly one', v_secrets;
  end if;
  if v_connections <> 1 or v_linked <> 1 then
    raise exception 'Concurrent finalization left connection/link counts %, %; expected one each', v_connections, v_linked;
  end if;
  if v_audits <> 2 then
    raise exception 'Expected two successful authorization audit events, found %', v_audits;
  end if;
  raise notice 'PASS: two concurrent finalizers serialized; one connection, one linked Vault secret, and two audit events';
end;
$$;
SQL

echo "PASS: concurrent Shopify finalization returned the same connection id ($connection_a)"
