-- Restrict AI agent run history to its creator.
-- The agent_runs table is provisioned by the optional AI Agent SQL setup on some
-- installations, so this migration is intentionally safe when that table is absent.
do $$
begin
  if to_regclass('public.agent_runs') is not null then
    alter table public.agent_runs enable row level security;
    drop policy if exists agent_runs_select_member on public.agent_runs;
    create policy agent_runs_select_member
      on public.agent_runs for select to authenticated
      using (user_id = (select auth.uid()) and private.is_org_member(organization_id));
    drop policy if exists agent_runs_insert_self on public.agent_runs;
    create policy agent_runs_insert_self
      on public.agent_runs for insert to authenticated
      with check (user_id = (select auth.uid()) and private.is_org_member(organization_id));
  end if;
end
$$;
