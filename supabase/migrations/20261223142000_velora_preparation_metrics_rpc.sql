-- Expose aggregate preparation-queue metrics without granting workspace users
-- direct access to application_preparation_jobs, which intentionally has no
-- row-level SELECT policy because it contains internal job/error details.
create or replace function public.velora_get_preparation_queue_metrics(p_organization_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user uuid := auth.uid();
  v_metrics jsonb;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;

  if p_organization_id is null or not exists (
    select 1
    from public.organization_members om
    where om.organization_id = p_organization_id
      and om.user_id = v_user
  ) then
    raise insufficient_privilege using message = 'Workspace access required';
  end if;

  select jsonb_build_object(
    'total', count(*),
    'queued', count(*) filter (where status = 'queued'),
    'ready', count(*) filter (where status = 'ready'),
    'errors', count(*) filter (where last_error is not null),
    'ready_last_60m', count(*) filter (
      where status = 'ready'
        and updated_at >= now() - interval '60 minutes'
    )
  )
  into v_metrics
  from public.application_preparation_jobs
  where organization_id = p_organization_id;

  return coalesce(v_metrics, jsonb_build_object(
    'total', 0, 'queued', 0, 'ready', 0, 'errors', 0, 'ready_last_60m', 0
  ));
end;
$function$;

comment on function public.velora_get_preparation_queue_metrics(uuid) is
  'Returns aggregate preparation-queue counts for a workspace member. Does not expose application preparation job rows or error contents.';

revoke all on function public.velora_get_preparation_queue_metrics(uuid) from public, anon;
grant execute on function public.velora_get_preparation_queue_metrics(uuid) to authenticated;
