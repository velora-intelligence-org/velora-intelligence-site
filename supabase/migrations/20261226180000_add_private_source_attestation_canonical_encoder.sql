-- SQL-side canonical byte encoder for V1 source-run attestations.
-- This is a private primitive only: it does not read keys, verify signatures,
-- write evidence, or authorize importer finalization.
begin;

create schema if not exists velora_private;

create or replace function velora_private.canonical_source_run_manifest(p_fields text[])
returns bytea
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_field text;
  v_message bytea := pg_catalog.convert_to(
    'VELORA-SOURCE-RUN-ATTESTATION-V1' || pg_catalog.chr(10),
    'UTF8'
  );
  v_field_bytes bytea;
begin
  if pg_catalog.array_ndims(p_fields) is distinct from 1
     or pg_catalog.cardinality(p_fields) <> 21 then
    raise exception 'V1 source-run manifest requires exactly 21 ordered fields'
      using errcode = '22023';
  end if;

  foreach v_field in array p_fields loop
    if v_field is null then
      raise exception 'V1 source-run manifest fields cannot be null'
        using errcode = '22023';
    end if;
    v_field_bytes := pg_catalog.convert_to(v_field, 'UTF8');
    v_message := v_message
      || pg_catalog.convert_to(pg_catalog.octet_length(v_field_bytes)::text || ':', 'UTF8')
      || v_field_bytes
      || pg_catalog.decode('0a', 'hex');
  end loop;

  return v_message;
end;
$function$;

revoke all on schema velora_private from public, anon, authenticated, service_role;
revoke all on function velora_private.canonical_source_run_manifest(text[])
  from public, anon, authenticated, service_role;

comment on function velora_private.canonical_source_run_manifest(text[]) is
  'Private V1 canonical UTF-8/LF encoder. Pure byte-format primitive only; no key access, signature verification, evidence write, or signing operation.';

commit;
