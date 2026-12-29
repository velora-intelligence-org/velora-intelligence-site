-- DRAFT ONLY — do not apply until the World Bank Edge Function update is reviewed.
-- Replaces the ID-only provenance assertion with a bounded API-response comparison.
-- Deployment ordering: apply this migration first (old importer RPC calls fail closed),
-- then deploy the updated velora-scheduled-worldbank-discovery function.

create or replace function public.mark_worldbank_source_verified(p_notices jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_count integer;
  v_updated integer := 0;
begin
  if p_notices is null or pg_catalog.jsonb_typeof(p_notices) <> 'array' then
    raise exception 'p_notices must be a JSON array' using errcode = '22023';
  end if;

  v_count := pg_catalog.jsonb_array_length(p_notices);
  if v_count > 15000 then
    raise exception 'Too many World Bank notice evidence records in one batch' using errcode = '22023';
  end if;

  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(p_notices) as e(value)
    where pg_catalog.jsonb_typeof(e.value) <> 'object'
       or pg_catalog.btrim(coalesce(e.value ->> 'id', '')) = ''
       or pg_catalog.btrim(coalesce(e.value ->> 'title', '')) = ''
       or pg_catalog.btrim(coalesce(e.value ->> 'source_url', '')) = ''
       or (e.value ->> 'source_url') not like 'https://projects.worldbank.org/%'
  ) then
    raise exception 'Every World Bank evidence item must include id, title and an official HTTPS notice URL' using errcode = '22023';
  end if;

  if (
    select pg_catalog.count(*)
    from pg_catalog.jsonb_array_elements(p_notices) as e(value)
  ) <> (
    select pg_catalog.count(distinct e.value ->> 'id')
    from pg_catalog.jsonb_array_elements(p_notices) as e(value)
  ) then
    raise exception 'Duplicate World Bank notice IDs are not allowed in one batch' using errcode = '22023';
  end if;

  with supplied as (
    select
      e.value ->> 'id' as notice_id,
      pg_catalog.left(pg_catalog.btrim(e.value ->> 'title'), 240) as notice_title,
      pg_catalog.btrim(e.value ->> 'source_url') as notice_url
    from pg_catalog.jsonb_array_elements(p_notices) as e(value)
  )
  update public.sector_opportunities as so
  set source_verified = true,
      match_explanation = pg_catalog.jsonb_set(
        case
          when pg_catalog.jsonb_typeof(so.match_explanation) = 'object' then so.match_explanation
          else '{}'::jsonb
        end,
        '{source_verification}',
        pg_catalog.jsonb_build_object(
          'checked_at', pg_catalog.clock_timestamp(),
          'method', 'official_world_bank_procurement_dataset_api',
          'outcome', 'official_dataset_notice_record_confirmed',
          'source_name', so.source_name,
          'source_record_id', so.source_record_id,
          'source_url', so.source_url,
          'title_match', true,
          'source_url_match', true,
          'definition', 'The official World Bank API response included this notice ID, a normalized title matching the stored title, and the exact stored official notice URL. This confirms dataset provenance only; it does not prove current open status, deadline validity, eligibility or bidder qualification.'
        ),
        true
      ),
      updated_at = pg_catalog.clock_timestamp()
  from supplied
  where so.organization_id = 'fe577b61-ce5a-4a47-9663-32cf9a19b2d7'::uuid
    and so.source_name = 'World Bank Group Procurement Notice dataset'
    and so.source_record_id = supplied.notice_id
    and so.source_url = supplied.notice_url
    and so.source_url like 'https://projects.worldbank.org/%'
    and pg_catalog.lower(pg_catalog.regexp_replace(pg_catalog.btrim(so.title), '[[:space:]]+', ' ', 'g'))
        = pg_catalog.lower(pg_catalog.regexp_replace(pg_catalog.btrim(supplied.notice_title), '[[:space:]]+', ' ', 'g'))
    and so.source_verified = false;

  get diagnostics v_updated = row_count;
  return v_updated;
end;
$function$;

-- Retire the legacy ID-only RPC so a stale importer cannot assert provenance
-- without passing the publisher-returned title and canonical URL.
revoke execute on function public.mark_worldbank_source_verified(text[], timestamp with time zone)
  from public, anon, authenticated, service_role;

revoke execute on function public.mark_worldbank_source_verified(jsonb)
  from public, anon, authenticated;

grant execute on function public.mark_worldbank_source_verified(jsonb) to service_role;

comment on function public.mark_worldbank_source_verified(jsonb) is
  'Service-role-only World Bank provenance check. Marks a row verified only when notice ID, normalized publisher-returned title, and exact official URL match. Does not validate deadline, current open status, or bidder eligibility.';
