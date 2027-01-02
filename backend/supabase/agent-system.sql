-- Velora AI Agent v1: authenticated, creator-scoped run history
create table if not exists public.agent_runs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete restrict,
  task text not null check (length(trim(task)) between 10 and 12000),
  output text,
  status text not null default 'completed' check (status in ('completed','failed')),
  model text,
  created_at timestamptz not null default now()
);
create index if not exists agent_runs_org_created_idx on public.agent_runs(organization_id, created_at desc);
alter table public.agent_runs enable row level security;
drop policy if exists agent_runs_select_member on public.agent_runs;
create policy agent_runs_select_member on public.agent_runs for select to authenticated
using (user_id = (select auth.uid()) and private.is_org_member(organization_id));
drop policy if exists agent_runs_insert_self on public.agent_runs;
create policy agent_runs_insert_self on public.agent_runs for insert to authenticated
with check (user_id = (select auth.uid()) and private.is_org_member(organization_id));
grant select, insert on public.agent_runs to authenticated;
