-- Server-side fail-closed gate for scheduled public-feed ingestion.
-- This function is read-only: it never grants rights, activates sources, or changes health.
create or replace function public.velora_assert_source_ingestion_allowed(
  p_organization_id uuid,
  p_source_name text,
  p_source_url text,
  p_required_fields text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $source_gate$
declare
  v_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Scheduled source preflight is service-role only';
  end if;

  if p_organization_id is null
     or nullif(trim(p_source_name), '') is null
     or nullif(trim(p_source_url), '') is null
     or p_required_fields is null
     or cardinality(p_required_fields) = 0
     or array_position(p_required_fields, null) is not null
     or exists (select 1 from unnest(p_required_fields) f where nullif(trim(f), '') is null) then
    raise check_violation using message = 'A source identity and explicit non-empty required field list are mandatory';
  end if;

  select s.id
    into v_id
  from public.sector_source_registry s
  where s.organization_id = p_organization_id
    and s.source_name = p_source_name
    and s.source_url = p_source_url
    and s.enabled is true
    and s.rights_status in ('open_data', 'permission_granted', 'licensed')
    and s.access_mode = 'public_no_key'
    and s.health_status = 'healthy'
    and cardinality(s.permitted_fields) > 0
    and s.permitted_fields @> p_required_fields
  limit 1;

  if v_id is null then
    raise insufficient_privilege using message = 'Source is not approved, enabled, healthy, public-no-key, and permitted for every requested field';
  end if;

  return v_id;
end;
$source_gate$;

revoke all on function public.velora_assert_source_ingestion_allowed(uuid,text,text,text[])
  from public, anon, authenticated, service_role;
grant execute on function public.velora_assert_source_ingestion_allowed(uuid,text,text,text[])
  to service_role;

comment on function public.velora_assert_source_ingestion_allowed(uuid,text,text,text[]) is
  'Read-only service-role preflight for scheduled public-feed ingestion. Requires exact registry identity, explicit approved rights, public_no_key access, enabled healthy state, and all requested fields in permitted_fields. Never changes registry state.';
