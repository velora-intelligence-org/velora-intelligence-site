create table if not exists public.commercial_proposals (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id),
  prospect_id uuid references public.global_sales_prospects(id) on delete set null,
  deal_id uuid references public.commercial_deals(id) on delete set null,
  proposal_reference text,
  seller_name text,
  client_name text not null,
  contact_name text,
  project_title text not null,
  currency_code text not null default 'USD' check (currency_code ~ '^[A-Z]{3}$'),
  quoted_amount numeric(14,2) check (quoted_amount is null or quoted_amount >= 0),
  valid_until date,
  delivery_period text,
  start_condition text,
  objective text,
  scope text,
  milestones text,
  assumptions text,
  exclusions text,
  acceptance_terms text,
  proposal_text text not null,
  source_url text,
  status text not null default 'draft' check (status in ('draft','approved_to_send','sent','accepted','declined','expired','cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists commercial_proposals_org_created_idx
  on public.commercial_proposals (organization_id, created_at desc);
create index if not exists commercial_proposals_prospect_idx
  on public.commercial_proposals (prospect_id) where prospect_id is not null;
create index if not exists commercial_proposals_deal_idx
  on public.commercial_proposals (deal_id) where deal_id is not null;

alter table public.commercial_proposals enable row level security;
grant select, insert, update on public.commercial_proposals to authenticated;

create policy commercial_proposals_select_member
on public.commercial_proposals for select to authenticated
using (
  exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = auth.uid()
  )
);

create policy commercial_proposals_insert_member
on public.commercial_proposals for insert to authenticated
with check (
  created_by = auth.uid()
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = auth.uid()
  )
  and (
    prospect_id is null
    or exists (
      select 1 from public.global_sales_prospects p
      where p.id = commercial_proposals.prospect_id
        and p.organization_id = commercial_proposals.organization_id
    )
  )
  and (
    deal_id is null
    or exists (
      select 1 from public.commercial_deals d
      where d.id = commercial_proposals.deal_id
        and d.organization_id = commercial_proposals.organization_id
    )
  )
);

create policy commercial_proposals_update_own_drafts
on public.commercial_proposals for update to authenticated
using (
  created_by = auth.uid()
  and status = 'draft'
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = auth.uid()
  )
)
with check (
  created_by = auth.uid()
  and status = 'draft'
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = auth.uid()
  )
);

comment on table public.commercial_proposals is
  'Workspace-scoped commercial proposal drafts linked optionally to a sales prospect or deal. Draft persistence only; no sending, signing or payment execution.';
