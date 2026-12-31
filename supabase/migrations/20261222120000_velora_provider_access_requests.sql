-- Provider API/developer access request tracking.
-- Secrets are never stored in this table; credential_secret_ref may contain only a Vault secret name.

create table if not exists public.velora_provider_access_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  provider_key text not null,
  request_kind text not null default 'api_access',
  status text not null default 'draft',
  official_request_url text not null,
  developer_docs_url text,
  requested_scopes text[] not null default '{}',
  request_subject text,
  request_body text not null,
  provider_requirements jsonb not null default '{}'::jsonb,
  owner_approval_required boolean not null default true,
  owner_approved_by uuid references auth.users(id) on delete set null,
  owner_approved_at timestamptz,
  submitted_at timestamptz,
  provider_reference text,
  response_status text not null default 'not_requested',
  approved_scopes text[] not null default '{}',
  credential_secret_ref text,
  rejection_reason text,
  notes text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint velora_provider_access_requests_kind_check check (request_kind in ('api_access','oauth_app','developer_program','partnership')),
  constraint velora_provider_access_requests_status_check check (status in ('draft','ready_for_review','approved_to_submit','submitted_by_owner','awaiting_response','approved','rejected','not_eligible','cancelled')),
  constraint velora_provider_access_requests_response_check check (response_status in ('not_requested','pending','approved','rejected','more_information','not_eligible')),
  constraint velora_provider_access_requests_urls_check check (official_request_url like 'https://%' and (developer_docs_url is null or developer_docs_url like 'https://%')),
  constraint velora_provider_access_requests_metadata_check check (jsonb_typeof(metadata)='object' and jsonb_typeof(provider_requirements)='object'),
  constraint velora_provider_access_requests_vault_ref_check check (
    credential_secret_ref is null or credential_secret_ref ~ '^vault:[A-Za-z0-9_.-]{1,120}$'
  ),
  constraint velora_provider_access_requests_approval_check check (
    status not in ('approved_to_submit','submitted_by_owner','awaiting_response','approved','rejected')
    or (owner_approved_by is not null and owner_approved_at is not null)
  ),
  constraint velora_provider_access_requests_submission_check check (
    status not in ('submitted_by_owner','awaiting_response','approved','rejected')
    or submitted_at is not null
  )
);

create index if not exists velora_provider_access_requests_org_status_idx
  on public.velora_provider_access_requests(organization_id,status,updated_at desc);
create index if not exists velora_provider_access_requests_provider_idx
  on public.velora_provider_access_requests(organization_id,provider_key,created_at desc);

alter table public.velora_provider_access_requests enable row level security;

drop policy if exists "workspace members read provider access requests" on public.velora_provider_access_requests;
create policy "workspace members read provider access requests" on public.velora_provider_access_requests
for select to authenticated using (
  exists (select 1 from public.organizations o where o.id=organization_id and o.owner_id=auth.uid())
  or exists (select 1 from public.organization_members m where m.organization_id=organization_id and m.user_id=auth.uid())
);

drop policy if exists "workspace owner creates provider access drafts" on public.velora_provider_access_requests;
create policy "workspace owner creates provider access drafts" on public.velora_provider_access_requests
for insert to authenticated with check (
  created_by=auth.uid() and owner_approval_required=true
  and exists (select 1 from public.organizations o where o.id=organization_id and o.owner_id=auth.uid())
);

drop policy if exists "workspace owner manages provider access requests" on public.velora_provider_access_requests;
create policy "workspace owner manages provider access requests" on public.velora_provider_access_requests
for update to authenticated using (
  exists (select 1 from public.organizations o where o.id=organization_id and o.owner_id=auth.uid())
) with check (
  exists (select 1 from public.organizations o where o.id=organization_id and o.owner_id=auth.uid())
);

revoke all on public.velora_provider_access_requests from anon;
grant select,insert,update on public.velora_provider_access_requests to authenticated;

comment on table public.velora_provider_access_requests is
'Provider API/developer access request tracker. Credentials are never stored here; credential_secret_ref may contain only a Vault secret name. External submission requires owner approval and a provider receipt/reference.';
