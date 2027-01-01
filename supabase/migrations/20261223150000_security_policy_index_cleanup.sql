-- Remove duplicate SELECT policies: each table already has an ALL policy
-- with the exact same workspace-membership predicate, so SELECT access is unchanged.
drop policy if exists "org members can view revenue channels" on public.global_revenue_channels;
drop policy if exists "org members can view revenue pipeline" on public.global_revenue_pipeline;
drop policy if exists "org members can view service offers" on public.global_service_offers;

-- Keep the migration-managed partial unique index; remove the identical
-- manually-added duplicate index. The surviving index preserves duplicate protection.
drop index if exists public.job_applications_org_source_opportunity_uidx;

-- Cover high-value foreign keys used by preparation queue joins and proposal ownership.
create index if not exists application_preparation_jobs_application_id_idx
  on public.application_preparation_jobs (application_id);

create index if not exists commercial_proposals_created_by_idx
  on public.commercial_proposals (created_by);
