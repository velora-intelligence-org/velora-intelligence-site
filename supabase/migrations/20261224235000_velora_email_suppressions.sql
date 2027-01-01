-- Private, service-role-only suppression register for all outbound email routes.
create table if not exists public.velora_email_suppressions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  email_normalized text not null
    check (email_normalized = lower(btrim(email_normalized))),
  reason text not null
    check (reason in ('hard_bounce','complaint','unsubscribe','manual_do_not_contact')),
  status text not null default 'active'
    check (status in ('active','cleared')),
  hold_until timestamptz,
  source text,
  source_message_id text,
  source_thread_id text,
  evidence jsonb not null default '{}'::jsonb,
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  cleared_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint velora_email_suppressions_no_hold_check
    check (hold_until is null)
);

create unique index if not exists velora_email_suppressions_one_active_reason
  on public.velora_email_suppressions (organization_id, email_normalized, reason)
  where status = 'active';

create index if not exists velora_email_suppressions_lookup_idx
  on public.velora_email_suppressions (organization_id, email_normalized, status, hold_until);

alter table public.velora_email_suppressions enable row level security;
revoke all on table public.velora_email_suppressions from public, anon, authenticated;
grant select, insert, update, delete on table public.velora_email_suppressions to service_role;

comment on table public.velora_email_suppressions is
  'Private outbound email suppression register for confirmed permanent or explicit opt-out signals. Temporary delivery delays are review-only and are not suppressions. Access is service-role only; no client policies are defined.';

-- Browser-side prospect status fields are workflow hints, not trusted proof.
-- Only the workspace owner (or server-side service role) may approve or alter
-- contact-critical fields on a verified/approved prospect.
create or replace function public.enforce_sales_prospect_approval()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  workspace_owner uuid;
  protected_change boolean := false;
begin
  if tg_op = 'UPDATE' and old.organization_id is distinct from new.organization_id
     and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Prospect organization cannot be changed by a client.';
  end if;

  if tg_op = 'INSERT' then
    protected_change := new.verification_status = 'verified'
      or new.lead_status = 'approved_to_contact';
  else
    protected_change :=
      old.organization_id is distinct from new.organization_id
      or old.email is distinct from new.email
      or old.verification_status is distinct from new.verification_status
      or old.lead_status is distinct from new.lead_status
      or old.contact_basis is distinct from new.contact_basis
      or old.source_url is distinct from new.source_url;

    protected_change := protected_change and (
      old.verification_status = 'verified'
      or old.lead_status = 'approved_to_contact'
      or new.verification_status = 'verified'
      or new.lead_status = 'approved_to_contact'
    );
  end if;

  if protected_change then
    select o.owner_id into workspace_owner
    from public.organizations o
    where o.id = case when tg_op = 'UPDATE' then old.organization_id else new.organization_id end;

    if coalesce(auth.role(), '') <> 'service_role' and auth.uid() is distinct from workspace_owner then
      raise exception 'Only the workspace owner may approve or change contact-critical fields on a verified prospect.';
    end if;
  end if;

  if new.lead_status = 'approved_to_contact' and (
    new.verification_status is distinct from 'verified'
    or new.contact_basis is distinct from 'public_business_contact'
    or coalesce(new.source_url, '') !~* '^https://([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?([/?#][^[:space:]]*)?$'
  ) then
    raise exception 'Contact approval requires a verified prospect, public business contact basis, and valid HTTPS evidence URL with a host.';
  end if;

  if tg_op = 'UPDATE' and old.lead_status = 'do_not_contact'
     and new.lead_status <> 'do_not_contact' then
    raise exception 'Do Not Contact is locked; create a separately reviewed prospect record if lawful contact basis changes.';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_enforce_sales_prospect_approval on public.global_sales_prospects;
create trigger trg_enforce_sales_prospect_approval
before insert or update of organization_id, email, verification_status, lead_status, contact_basis, source_url
on public.global_sales_prospects
for each row execute function public.enforce_sales_prospect_approval();

revoke all on function public.enforce_sales_prospect_approval() from public, anon, authenticated;

-- Idempotent service-side insertion/update for active suppression reasons.
create or replace function public.velora_record_email_suppression(
  p_organization_id uuid,
  p_email text,
  p_reason text,
  p_source text default null,
  p_source_message_id text default null,
  p_source_thread_id text default null,
  p_evidence jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  suppression_id uuid;
  normalized_email text := lower(btrim(coalesce(p_email, '')));
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required';
  end if;
  if normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'Invalid suppression email';
  end if;
  if p_reason not in ('hard_bounce','complaint','unsubscribe','manual_do_not_contact') then
    raise exception 'Invalid suppression reason';
  end if;
  insert into public.velora_email_suppressions(
    organization_id,email_normalized,reason,status,hold_until,source,
    source_message_id,source_thread_id,evidence,last_seen_at,updated_at
  ) values (
    p_organization_id,normalized_email,p_reason,'active',null,p_source,
    p_source_message_id,p_source_thread_id,coalesce(p_evidence,'{}'::jsonb),now(),now()
  )
  on conflict (organization_id,email_normalized,reason) where status = 'active'
  do update set last_seen_at=now(),updated_at=now(),
    source=coalesce(excluded.source,public.velora_email_suppressions.source),
    source_message_id=coalesce(excluded.source_message_id,public.velora_email_suppressions.source_message_id),
    source_thread_id=coalesce(excluded.source_thread_id,public.velora_email_suppressions.source_thread_id),
    evidence=public.velora_email_suppressions.evidence || excluded.evidence
  returning id into suppression_id;
  return suppression_id;
end;
$$;
revoke all on function public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.velora_record_email_suppression(uuid,text,text,text,text,text,jsonb) to service_role;


-- Unmatched delivery notifications are review candidates, never automatic suppressions.
create table if not exists public.velora_email_delivery_review (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  mailbox_email text not null,
  gmail_message_id text not null,
  gmail_thread_id text,
  action_request_id uuid references public.velora_action_requests(id) on delete set null,
  recipient_email text,
  notification_kind text not null
    check (notification_kind in ('hard_bounce_candidate','temporary_delay','mailbox_full','policy_block','ambiguous_failure')),
  diagnostic_code text,
  source_sender text,
  subject text,
  evidence_excerpt text,
  received_at timestamptz,
  review_status text not null default 'pending'
    check (review_status in ('pending','linked','reviewed','dismissed')),
  evidence jsonb not null default '{}'::jsonb,
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, mailbox_email, gmail_message_id)
);
create index if not exists velora_email_delivery_review_pending_idx
  on public.velora_email_delivery_review (organization_id, review_status, received_at desc);
alter table public.velora_email_delivery_review enable row level security;
revoke all on table public.velora_email_delivery_review from public, anon, authenticated;
grant select, insert, update, delete on table public.velora_email_delivery_review to service_role;
comment on table public.velora_email_delivery_review is
  'Service-role-only inbox delivery-notification review queue. Entries never suppress a recipient automatically.';


