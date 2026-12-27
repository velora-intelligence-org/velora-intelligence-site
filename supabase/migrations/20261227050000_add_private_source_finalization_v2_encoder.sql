-- Private V2 canonical JSON and length-prefixed request framing primitives.
-- This migration does not verify signatures, persist evidence, or authorize retries.
begin;

create schema if not exists velora_private;

create or replace function velora_private.canonical_jsonb_v2(p_value jsonb, p_depth integer default 0)
returns text
language plpgsql
immutable
set search_path = ''
as $function$
declare
  v_type text;
  v_result text;
  v_item jsonb;
  v_key text;
  v_number numeric;
begin
  if p_value is null then
    raise exception 'V2 canonical JSON does not accept SQL NULL'
      using errcode = '22023';
  end if;
  if p_depth > 64 then
    raise exception 'V2 canonical JSON nesting exceeds 64 levels'
      using errcode = '22023';
  end if;

  v_type := pg_catalog.jsonb_typeof(p_value);
  if v_type = 'null' then
    return 'null';
  elsif v_type = 'boolean' then
    return p_value::text;
  elsif v_type = 'string' then
    -- PostgreSQL JSONB's scalar serializer uses JSON quoting and preserves
    -- valid non-ASCII UTF-8; PostgreSQL text cannot contain U+0000.
    return pg_catalog.to_jsonb(p_value #>> '{}')::text;
  elsif v_type = 'number' then
    v_number := (p_value #>> '{}')::numeric;
    if v_number <> pg_catalog.trunc(v_number)
       or pg_catalog.abs(v_number) > 9007199254740991::numeric then
      raise exception 'V2 canonical JSON numbers must be safe integers'
        using errcode = '22023';
    end if;
    return pg_catalog.trunc(v_number)::text;
  elsif v_type = 'array' then
    select '[' || coalesce(
      pg_catalog.string_agg(
        velora_private.canonical_jsonb_v2(value, p_depth + 1),
        ',' order by ordinality
      ), ''
    ) || ']'
      into v_result
      from pg_catalog.jsonb_array_elements(p_value) with ordinality as elements(value, ordinality);
    return v_result;
  elsif v_type = 'object' then
    select '{' || coalesce(
      pg_catalog.string_agg(
        pg_catalog.to_jsonb(key)::text || ':' ||
          velora_private.canonical_jsonb_v2(value, p_depth + 1),
        ',' order by pg_catalog.convert_to(key, 'UTF8')
      ), ''
    ) || '}'
      into v_result
      from pg_catalog.jsonb_each(p_value) as members(key, value);
    return v_result;
  end if;

  raise exception 'Unsupported V2 canonical JSON type: %', v_type
    using errcode = '22023';
end;
$function$;

create or replace function velora_private.frame_source_finalization_request_v2(p_fields text[])
returns bytea
language plpgsql
immutable
strict
set search_path = ''
as $function$
declare
  v_field text;
  v_field_bytes bytea;
  v_message bytea := pg_catalog.convert_to(
    'VELORA-SOURCE-FINALIZATION-REQUEST-V2' || pg_catalog.chr(10),
    'UTF8'
  );
begin
  if pg_catalog.array_ndims(p_fields) is distinct from 1
     or pg_catalog.array_lower(p_fields, 1) is distinct from 1
     or pg_catalog.cardinality(p_fields) = 0 then
    raise exception 'V2 finalization request requires a nonempty one-dimensional 1-based field array'
      using errcode = '22023';
  end if;

  foreach v_field in array p_fields loop
    if v_field is null then
      raise exception 'V2 finalization request fields cannot be SQL NULL'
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
revoke all on function velora_private.canonical_jsonb_v2(jsonb, integer)
  from public, anon, authenticated, service_role;
revoke all on function velora_private.frame_source_finalization_request_v2(text[])
  from public, anon, authenticated, service_role;

comment on function velora_private.canonical_jsonb_v2(jsonb, integer) is
  'Private V2 canonical JSONB serializer for safe-integer JSON, UTF-8-byte-sorted object keys and ordered arrays; pure encoder only.';
comment on function velora_private.frame_source_finalization_request_v2(text[]) is
  'Private V2 domain-separated UTF-8 byte framing primitive; pure encoder only, not signature or retry authorization.';

commit;
