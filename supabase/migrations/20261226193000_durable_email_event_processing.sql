-- Durable, uniquely claimed inbound-email processing.
-- Existing rows are historical records; only newly ingested events enter the queue.
alter table public.velora_email_events
  add column if not exists processing_status text not null default 'completed'
    check (processing_status in ('pending','processing','completed','review_required')),
  add column if not exists processing_attempts integer not null default 0,
  add column if not exists processing_lease_until timestamptz,
  add column if not exists processing_error text,
  add column if not exists processed_at timestamptz;

-- Previously flagged partial writes are surfaced for explicit recovery.
update public.velora_email_events
set processing_status='review_required',
    processing_error=coalesce(processing_error,'Legacy partial-write marker requires review')
where classification like '%review_required%'
  and processing_status='completed';

create index if not exists velora_email_events_processing_queue_idx
  on public.velora_email_events(action_request_id, detected_at)
  where processing_status='pending';

create or replace function public.velora_claim_email_events(
  p_action_request_id uuid,
  p_limit integer default 50
)
returns setof public.velora_email_events
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role required';
  end if;

  -- An expired lease may have failed after a side effect. Never auto-run it
  -- again: preserve it for explicit reconciliation instead of risking duplicates.
  update public.velora_email_events
  set processing_status='review_required',
      processing_lease_until=null,
      processing_error=coalesce(processing_error,'Worker lease expired; inspect side effects before retry'),
      detected_at=detected_at
  where action_request_id=p_action_request_id
    and processing_status='processing'
    and processing_lease_until < now();

  return query
  with candidates as (
    select e.id
    from public.velora_email_events e
    where e.action_request_id=p_action_request_id
      and e.processing_status='pending'
    order by e.detected_at,e.id
    for update skip locked
    limit greatest(1,least(coalesce(p_limit,50),100))
  )
  update public.velora_email_events e
  set processing_status='processing',
      processing_attempts=e.processing_attempts+1,
      processing_lease_until=now()+interval '5 minutes',
      processing_error=null
  from candidates c
  where e.id=c.id
  returning e.*;
end;
$$;

create or replace function public.velora_finish_email_event(
  p_event_id uuid,
  p_status text,
  p_error text default null
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare changed integer;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'Service role required';
  end if;
  if p_status not in ('completed','review_required') then
    raise exception 'Invalid terminal event status';
  end if;
  update public.velora_email_events
  set processing_status=p_status,
      processing_lease_until=null,
      processing_error=left(p_error,1000),
      processed_at=case when p_status='completed' then now() else processed_at end
  where id=p_event_id and processing_status='processing';
  get diagnostics changed = row_count;
  return changed=1;
end;
$$;

revoke all on function public.velora_claim_email_events(uuid,integer) from public,anon,authenticated;
revoke all on function public.velora_finish_email_event(uuid,text,text) from public,anon,authenticated;
grant execute on function public.velora_claim_email_events(uuid,integer) to service_role;
grant execute on function public.velora_finish_email_event(uuid,text,text) to service_role;

-- Persist Gmail's continuation token so bounded scans resume instead of starving
-- older delivery notices behind the first page.
create table if not exists public.velora_email_delivery_scan_state (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  mailbox_email text not null,
  next_page_token text,
  updated_at timestamptz not null default now(),
  primary key (organization_id,mailbox_email)
);
alter table public.velora_email_delivery_scan_state enable row level security;
revoke all on table public.velora_email_delivery_scan_state from public,anon,authenticated;
grant select,insert,update,delete on table public.velora_email_delivery_scan_state to service_role;
