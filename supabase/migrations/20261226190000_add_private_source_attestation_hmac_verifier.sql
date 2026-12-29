-- Private HMAC-SHA-256 verifier and key-store boundary for V1 source-run attestations.
-- Key material is provisioned only by an out-of-band database owner operation.
-- API roles, including service_role, cannot read or mutate key rows.
begin;

create schema if not exists velora_private;

create table if not exists velora_private.source_attestation_keys (
  key_id text primary key,
  key_material bytea not null,
  enabled boolean not null default false,
  not_before timestamptz not null,
  not_after timestamptz,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  revoked_at timestamptz,
  constraint source_attestation_key_id_format check (key_id ~ '^[A-Za-z0-9._-]{1,96}$'),
  constraint source_attestation_key_minimum_length check (pg_catalog.octet_length(key_material) >= 32),
  constraint source_attestation_key_validity check (not_after is null or not_after > not_before),
  constraint source_attestation_key_revocation check (revoked_at is null or revoked_at >= created_at)
);

alter table velora_private.source_attestation_keys enable row level security;
alter table velora_private.source_attestation_keys force row level security;
revoke all on schema velora_private from public, anon, authenticated, service_role;
revoke all on table velora_private.source_attestation_keys from public, anon, authenticated, service_role;

create or replace function velora_private.verify_source_run_attestation(
  p_key_id text,
  p_fields text[],
  p_signature_hex text
)
returns boolean
language plpgsql
security definer
stable
set search_path = ''
as $function$
declare
  v_key bytea;
  v_expected bytea;
  v_supplied bytea;
  v_message bytea;
  v_diff integer := 0;
  v_index integer;
begin
  if p_key_id is null or p_key_id !~ '^[A-Za-z0-9._-]{1,96}$'
     or p_signature_hex is null or p_signature_hex !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  select k.key_material into v_key
    from velora_private.source_attestation_keys as k
   where k.key_id = p_key_id
     and k.enabled is true
     and k.revoked_at is null
     and k.not_before <= pg_catalog.statement_timestamp()
     and (k.not_after is null or k.not_after > pg_catalog.statement_timestamp());

  if v_key is null then
    return false;
  end if;

  v_message := velora_private.canonical_source_run_manifest(p_fields);
  v_expected := extensions.hmac(v_message, v_key, 'sha256');
  v_supplied := pg_catalog.decode(p_signature_hex, 'hex');

  -- Fixed-length XOR accumulation avoids an early-exit bytea equality check.
  if pg_catalog.octet_length(v_expected) <> 32
     or pg_catalog.octet_length(v_supplied) <> 32 then
    return false;
  end if;
  for v_index in 0..31 loop
    v_diff := v_diff | (pg_catalog.get_byte(v_expected, v_index) # pg_catalog.get_byte(v_supplied, v_index));
  end loop;
  return v_diff = 0;
exception
  when invalid_parameter_value then
    return false;
end;
$function$;

revoke all on function velora_private.verify_source_run_attestation(text,text[],text)
  from public, anon, authenticated, service_role;
grant usage on schema velora_private to service_role;
grant execute on function velora_private.verify_source_run_attestation(text,text[],text)
  to service_role;

comment on table velora_private.source_attestation_keys is
  'Private HMAC key registry. Key material must be provisioned out-of-band by a database owner; never expose rows through API roles.';
comment on function velora_private.verify_source_run_attestation(text,text[],text) is
  'Service-role-callable SECURITY DEFINER HMAC-SHA-256 verifier. Reads private key material internally and returns only a boolean; it never returns or signs with key material.';

commit;
