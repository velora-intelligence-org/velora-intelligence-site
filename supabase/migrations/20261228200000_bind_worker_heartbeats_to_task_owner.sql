-- Bind authenticated worker heartbeats to the user who created the task.
-- Workspace membership alone must not allow one member to prolong another member's lease.

create or replace function public.velora_heartbeat_browser_application_task(
  p_job_id uuid,
  p_worker_id text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_count integer;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;

  update public.automation_jobs j
  set locked_at = now(),
      updated_at = now()
  where j.id = p_job_id
    and j.task_family = 'application_submission'
    and j.status = 'running'
    and j.locked_by = p_worker_id
    and j.created_by = v_user
    and j.organization_id in (
      select om.organization_id
      from public.organization_members om
      where om.user_id = v_user
    );

  get diagnostics v_count = row_count;
  if v_count = 0 then
    raise insufficient_privilege using message = 'Active task lease not found for this user and worker';
  end if;

  return jsonb_build_object('ok', true, 'lease_refreshed_at', now());
end;
$function$;

create or replace function public.velora_heartbeat_submission_task(
  p_job_id uuid,
  p_worker_id text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_count integer;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;

  update public.automation_jobs j
  set locked_at = now(),
      updated_at = now()
  where j.id = p_job_id
    and j.task_family = 'submission_execution'
    and j.status = 'running'
    and j.locked_by = p_worker_id
    and j.created_by = v_user
    and j.organization_id in (
      select om.organization_id
      from public.organization_members om
      where om.user_id = v_user
    );

  get diagnostics v_count = row_count;
  if v_count = 0 then
    raise insufficient_privilege using message = 'Active submission lease not found for this user and worker';
  end if;

  return jsonb_build_object('ok', true, 'lease_refreshed_at', now());
end;
$function$;

revoke all on function public.velora_heartbeat_browser_application_task(uuid, text)
  from public, anon;
revoke all on function public.velora_heartbeat_submission_task(uuid, text)
  from public, anon;
grant execute on function public.velora_heartbeat_browser_application_task(uuid, text)
  to authenticated;
grant execute on function public.velora_heartbeat_submission_task(uuid, text)
  to authenticated;

comment on function public.velora_heartbeat_browser_application_task(uuid, text) is
  'Refreshes a running browser task lease only for its authenticated creator and matching worker.';
comment on function public.velora_heartbeat_submission_task(uuid, text) is
  'Refreshes a running submission task lease only for its authenticated creator and matching worker.';
