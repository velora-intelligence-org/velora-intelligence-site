-- Preserve the existing workspace and ownership rules while allowing the
-- planner to evaluate auth.uid() once per statement instead of once per row.
drop policy if exists commercial_proposals_select_member on public.commercial_proposals;
drop policy if exists commercial_proposals_insert_member on public.commercial_proposals;
drop policy if exists commercial_proposals_update_own_drafts on public.commercial_proposals;

create policy commercial_proposals_select_member
on public.commercial_proposals for select to authenticated
using (
  exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = (select auth.uid())
  )
);

create policy commercial_proposals_insert_member
on public.commercial_proposals for insert to authenticated
with check (
  created_by = (select auth.uid())
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = (select auth.uid())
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
  created_by = (select auth.uid())
  and status = 'draft'
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = (select auth.uid())
  )
)
with check (
  created_by = (select auth.uid())
  and status = 'draft'
  and exists (
    select 1 from public.organization_members om
    where om.organization_id = commercial_proposals.organization_id
      and om.user_id = (select auth.uid())
  )
);
