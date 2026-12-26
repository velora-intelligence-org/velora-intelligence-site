-- Discovery run history is an audit trail, not an editable workspace record.
-- Keep member and trusted-worker INSERT/SELECT; deny mutation and truncation.
drop policy if exists discovery_runs_update_member
  on public.global_discovery_run_history;
drop policy if exists discovery_runs_delete_admin
  on public.global_discovery_run_history;

revoke update, delete, truncate, references, trigger, maintain
  on table public.global_discovery_run_history
  from public, anon, authenticated, service_role;

grant select, insert on table public.global_discovery_run_history
  to authenticated, service_role;
