-- Harden action approval state and audit integrity.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
-- Client-created requests always enter human review. Only the workspace owner
-- can approve/reject through the existing owner-only UPDATE policy. A trigger
-- records those transitions; clients cannot insert or truncate audit history.
-- Trusted service-role workers retain their existing execution permissions.

alter table public.velora_action_requests
  add column if not exists approval_digest text;

-- The scheduled sender uses held for recipient-safety and policy blocks.
-- Keep the production status constraint aligned with the sender's fail-closed states.
alter table public.velora_action_requests
  drop constraint if exists velora_action_requests_status_check;
alter table public.velora_action_requests
  add constraint velora_action_requests_status_check
  check (status = any (array[
    'draft','pending_approval','approved','rejected','executing','completed',
    'failed','cancelled','queued','sending','executed','send_uncertain','held'
  ]::text[]));

create or replace function public.velora_action_content_digest(p_action public.velora_action_requests)
returns text
language sql
immutable
set search_path = ''
as $digest$
  select encode(extensions.digest(convert_to(jsonb_build_object(
    'action_type', p_action.action_type,
    'application_id', p_action.application_id,
    'title', p_action.title,
    'recipient', p_action.recipient,
    'subject', p_action.subject,
    'message_body', p_action.message_body,
    'target_url', p_action.target_url,
    'payload', p_action.payload,
    'risk_level', p_action.risk_level
  )::text, 'UTF8'), 'sha256'), 'hex');
$digest$;

revoke all on function public.velora_action_content_digest(public.velora_action_requests)
  from public, anon, authenticated, service_role;

create or replace function public.velora_guard_action_request_integrity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid;
  v_authenticated boolean := coalesce(auth.role(), '') = 'authenticated';
  v_service boolean := coalesce(auth.role(), '') = 'service_role';
begin
  if v_service then
    if tg_op = 'UPDATE' then
      if old.status = 'pending_approval' and (
        new.status in ('approved', 'rejected')
        or new.approved_by is distinct from old.approved_by
        or new.approved_at is distinct from old.approved_at
        or new.approval_digest is distinct from old.approval_digest
      ) then
        raise insufficient_privilege using message = 'Trusted workers cannot manufacture a human approval';
      end if;
      if old.status in ('approved', 'sending', 'executed', 'completed') and (
        new.action_type is distinct from old.action_type
        or new.application_id is distinct from old.application_id
        or new.title is distinct from old.title
        or new.recipient is distinct from old.recipient
        or new.subject is distinct from old.subject
        or new.message_body is distinct from old.message_body
        or new.target_url is distinct from old.target_url
        or new.payload is distinct from old.payload
        or new.risk_level is distinct from old.risk_level
        or new.approved_by is distinct from old.approved_by
        or new.approved_at is distinct from old.approved_at
        or new.approval_digest is distinct from old.approval_digest
      ) then
        raise insufficient_privilege using message = 'Trusted workers cannot mutate approved action content or approval metadata';
      end if;
    end if;
    return new;
  end if;

  if not v_authenticated or auth.uid() is null then
    raise insufficient_privilege using message = 'Authenticated workspace user required';
  end if;

  if tg_op = 'INSERT' then
    -- Never accept client-supplied approval, queue, execution, or result state.
    new.status := 'pending_approval';
    new.requires_human_approval := true;
    new.approved_by := null;
    new.approved_at := null;
    new.executed_at := null;
    new.result := null;
    return new;
  end if;

  select o.owner_id into v_owner_id
  from public.organizations o
  where o.id = old.organization_id;

  if new.organization_id is distinct from old.organization_id
     or new.created_by is distinct from old.created_by then
    raise insufficient_privilege using message = 'Action ownership cannot be changed';
  end if;

  if new.requires_human_approval is distinct from true then
    raise insufficient_privilege using message = 'Human approval cannot be disabled by a client';
  end if;

  if new.result is distinct from old.result then
    raise insufficient_privilege using message = 'Action results can only be written by trusted server-side workers';
  end if;

  if new.approved_by is distinct from old.approved_by
     or new.approved_at is distinct from old.approved_at
     or new.executed_at is distinct from old.executed_at then
    if not (
      old.status = 'pending_approval'
      and new.status in ('approved', 'rejected')
      and v_owner_id = auth.uid()
    ) then
      raise insufficient_privilege using message = 'Approval and execution metadata can only change during an owner decision';
    end if;
  end if;

  if new.status is distinct from old.status then
    if old.status <> 'pending_approval'
       or new.status not in ('approved', 'rejected')
       or v_owner_id is distinct from auth.uid() then
      raise insufficient_privilege using message = 'Only the workspace owner can approve or reject a pending action';
    end if;

    if new.status = 'approved' then
      if new.action_type is distinct from old.action_type
         or new.application_id is distinct from old.application_id
         or new.title is distinct from old.title
         or new.recipient is distinct from old.recipient
         or new.subject is distinct from old.subject
         or new.message_body is distinct from old.message_body
         or new.target_url is distinct from old.target_url
         or new.payload is distinct from old.payload
         or new.risk_level is distinct from old.risk_level then
        raise insufficient_privilege using message = 'Review and save action content before approving it';
      end if;
      if new.approved_by is distinct from auth.uid() or new.approved_at is null then
        raise check_violation using message = 'Approval must identify the authenticated workspace owner and timestamp';
      end if;
      if new.executed_at is not null then
        raise check_violation using message = 'Approval does not mean execution';
      end if;
      -- Bind the owner's decision to the exact canonical action contents.
      new.approval_digest := public.velora_action_content_digest(new);
    else
      new.approved_by := null;
      new.approved_at := null;
      new.executed_at := null;
      new.approval_digest := null;
    end if;
  elsif old.status in ('approved', 'executing', 'sending', 'executed', 'completed') and (
    new.action_type is distinct from old.action_type
    or new.application_id is distinct from old.application_id
    or new.title is distinct from old.title
    or new.recipient is distinct from old.recipient
    or new.subject is distinct from old.subject
    or new.message_body is distinct from old.message_body
    or new.target_url is distinct from old.target_url
    or new.payload is distinct from old.payload
    or new.risk_level is distinct from old.risk_level
    or new.approval_digest is distinct from old.approval_digest
  ) then
    raise insufficient_privilege using message = 'Approved action content and digest are immutable';
  end if;

  return new;
end;
$$;

revoke all on function public.velora_guard_action_request_integrity() from public, anon, authenticated;

drop trigger if exists trg_velora_guard_action_request_integrity on public.velora_action_requests;
create trigger trg_velora_guard_action_request_integrity
before insert or update on public.velora_action_requests
for each row execute function public.velora_guard_action_request_integrity();

create or replace function public.velora_record_action_request_audit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_id uuid;
  v_event_type text;
  v_changed_fields text[] := array[]::text[];
begin
  if coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    v_actor_id := coalesce(auth.uid(), new.created_by);
    v_event_type := 'action_requested';
  else
    v_actor_id := coalesce(auth.uid(), new.approved_by, new.created_by);

    if new.status is distinct from old.status then
      v_event_type := case new.status
        when 'approved' then 'human_approved'
        when 'rejected' then 'human_rejected'
        else null
      end;
    elsif old.status = 'pending_approval' then
      if new.action_type is distinct from old.action_type then v_changed_fields := array_append(v_changed_fields, 'action_type'); end if;
      if new.application_id is distinct from old.application_id then v_changed_fields := array_append(v_changed_fields, 'application_id'); end if;
      if new.title is distinct from old.title then v_changed_fields := array_append(v_changed_fields, 'title'); end if;
      if new.recipient is distinct from old.recipient then v_changed_fields := array_append(v_changed_fields, 'recipient'); end if;
      if new.subject is distinct from old.subject then v_changed_fields := array_append(v_changed_fields, 'subject'); end if;
      if new.message_body is distinct from old.message_body then v_changed_fields := array_append(v_changed_fields, 'message_body'); end if;
      if new.target_url is distinct from old.target_url then v_changed_fields := array_append(v_changed_fields, 'target_url'); end if;
      if new.payload is distinct from old.payload then v_changed_fields := array_append(v_changed_fields, 'payload'); end if;
      if new.risk_level is distinct from old.risk_level then v_changed_fields := array_append(v_changed_fields, 'risk_level'); end if;
      if cardinality(v_changed_fields) > 0 then v_event_type := 'action_content_updated'; end if;
    end if;

    if v_event_type is null then
      return new;
    end if;
  end if;

  insert into public.velora_action_audit
    (organization_id, action_request_id, actor_id, event_type, details)
  values
    (new.organization_id, new.id, v_actor_id, v_event_type,
     case when v_event_type = 'action_content_updated' then
       jsonb_build_object('changed_fields', to_jsonb(v_changed_fields), 'status', new.status)
     else
       jsonb_build_object(
         'action_type', new.action_type,
         'title', new.title,
         'status', new.status,
         'requires_human_approval', new.requires_human_approval,
         'approval_digest', new.approval_digest
       )
     end);

  return new;
end;
$$;

revoke all on function public.velora_record_action_request_audit() from public, anon, authenticated;

drop trigger if exists trg_velora_record_action_request_audit on public.velora_action_requests;
create trigger trg_velora_record_action_request_audit
after insert or update on public.velora_action_requests
for each row execute function public.velora_record_action_request_audit();

-- Only a fixed, owner-authored communication-policy event is accepted from
-- the browser. Approval/request events are written by database triggers.
create or replace function public.velora_record_policy_audit(p_organization_id uuid, p_details jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_policy public.velora_communication_policies%rowtype;
begin
  if v_user_id is null or coalesce(auth.role(), '') <> 'authenticated' then
    raise insufficient_privilege using message = 'Authenticated workspace owner required';
  end if;

  if not exists (
    select 1 from public.organizations o
    where o.id = p_organization_id and o.owner_id = v_user_id
  ) then
    raise insufficient_privilege using message = 'Workspace owner record not found';
  end if;

  -- Never trust browser-supplied audit details. Snapshot the persisted policy
  -- under a row lock so the event cannot claim settings that were not saved.
  select p.* into v_policy
  from public.velora_communication_policies p
  where p.organization_id = p_organization_id
  for share;
  if not found then
    raise no_data_found using message = 'Communication policy not found';
  end if;

  insert into public.velora_action_audit
    (organization_id, action_request_id, actor_id, event_type, details)
  values
    (p_organization_id, null, v_user_id, 'communication_policy_updated',
     jsonb_build_object(
       'email_enabled', v_policy.email_enabled,
       'auto_send_enabled', v_policy.auto_send_enabled,
       'auto_negotiate_enabled', v_policy.auto_negotiate_enabled,
       'approval_required_for_external_messages', v_policy.approval_required_for_external_messages,
       'approval_required_for_price_or_terms', v_policy.approval_required_for_price_or_terms,
       'approval_required_for_contracts', v_policy.approval_required_for_contracts,
       'max_auto_emails_per_day', v_policy.max_auto_emails_per_day,
       'max_negotiation_value', v_policy.max_negotiation_value
     ));
end;
$$;

revoke all on function public.velora_record_policy_audit(uuid,jsonb) from public, anon;
grant execute on function public.velora_record_policy_audit(uuid,jsonb) to authenticated;

-- RLS does not protect TRUNCATE. Remove all client-side audit mutation rights.
drop policy if exists "members create action audit" on public.velora_action_audit;
revoke all on table public.velora_action_audit from public, anon, authenticated;
grant select on table public.velora_action_audit to authenticated;

-- The audit stream is append-only even for the privileged application role.
-- Service workers may read and append, but cannot rewrite or erase history.
revoke update, delete, truncate, references, trigger on table public.velora_action_audit
  from service_role;
grant select, insert on table public.velora_action_audit to service_role;

create or replace function public.velora_reject_action_audit_mutation()
returns trigger
language plpgsql
set search_path = ''
as $audit$
begin
  raise insufficient_privilege using message = 'Action audit is append-only';
end;
$audit$;
revoke all on function public.velora_reject_action_audit_mutation()
  from public, anon, authenticated, service_role;

drop trigger if exists trg_velora_action_audit_no_row_mutation on public.velora_action_audit;
create trigger trg_velora_action_audit_no_row_mutation
before update or delete on public.velora_action_audit
for each row execute function public.velora_reject_action_audit_mutation();

drop trigger if exists trg_velora_action_audit_no_truncate on public.velora_action_audit;
create trigger trg_velora_action_audit_no_truncate
before truncate on public.velora_action_audit
for each statement execute function public.velora_reject_action_audit_mutation();

-- Keep existing action-request SELECT/INSERT/UPDATE behavior, but remove
-- non-RLS privileges that are not needed by the browser.
revoke truncate, references, trigger on table public.velora_action_requests
  from public, anon, authenticated;
revoke all on table public.velora_action_requests from anon;

comment on function public.velora_guard_action_request_integrity() is
  'Forces client-created actions into human review and protects owner approval metadata and approved content.';
comment on function public.velora_record_action_request_audit() is
  'Writes immutable request and owner-decision audit events from trusted database triggers.';
comment on function public.velora_record_policy_audit(uuid,jsonb) is
  'Records the fixed communication_policy_updated event for the authenticated workspace owner only.';


-- Finalize a provider-accepted email and its audit event in one transaction.
-- Only the trusted service role may call this after receiving Gmail's message ID.
create or replace function public.velora_finalize_action_email_send(
  p_action_id uuid,
  p_provider_message_id text,
  p_thread_id text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_action public.velora_action_requests%rowtype;
  v_owner_id uuid;
  v_result jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted email dispatcher required';
  end if;
  if p_provider_message_id is null or length(trim(p_provider_message_id)) = 0 then
    raise check_violation using message = 'Provider message ID is required';
  end if;

  select o.owner_id into v_owner_id
  from public.organizations o
  join public.velora_action_requests a on a.organization_id = o.id
  where a.id = p_action_id;

  if v_owner_id is null or p_actor_id is distinct from v_owner_id then
    raise insufficient_privilege using message = 'Email action actor must be the workspace owner';
  end if;

  v_result := jsonb_build_object(
    'provider', 'gmail',
    'provider_message_id', p_provider_message_id,
    'thread_id', p_thread_id,
    'note', 'Gmail confirmed message acceptance.'
  );

  update public.velora_action_requests
  set status = 'executed',
      executed_at = now(),
      result = v_result,
      updated_at = now()
  where id = p_action_id
    and status = 'sending'
    and executed_at is null
  returning * into v_action;

  if not found then
    raise serialization_failure using message = 'Email action is not in the expected sending state';
  end if;

  insert into public.velora_action_audit
    (organization_id, action_request_id, actor_id, event_type, details)
  values
    (v_action.organization_id, v_action.id, p_actor_id, 'email_sent', v_result);

  return v_result;
end;
$function$;

revoke all on function public.velora_finalize_action_email_send(uuid,text,text,uuid)
  from public, anon, authenticated;
grant execute on function public.velora_finalize_action_email_send(uuid,text,text,uuid)
  to service_role;

comment on function public.velora_finalize_action_email_send(uuid,text,text,uuid) is
  'Atomically records Gmail acceptance and the matching email_sent audit event; service-role dispatcher only.';

-- Rollback (only after restoring the prior UI and accepting the prior risk):
-- drop trigger if exists trg_velora_guard_action_request_integrity on public.velora_action_requests;
-- drop trigger if exists trg_velora_record_action_request_audit on public.velora_action_requests;
-- drop function if exists public.velora_guard_action_request_integrity();
-- drop function if exists public.velora_record_action_request_audit();
-- drop function if exists public.velora_record_policy_audit(uuid,jsonb);
-- Recreate the prior client audit INSERT policy and restore the previous grants.


-- Approval verification is server-side and binds the recorded decision to
-- the current canonical action content. A matching event without a matching
-- digest is not sufficient authorization.
create or replace function public.velora_verify_action_approval(p_action_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $verify$
declare
  v_action public.velora_action_requests%rowtype;
  v_owner_id uuid;
  v_event_digest text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted dispatcher required';
  end if;
  select a.* into v_action
  from public.velora_action_requests a where a.id = p_action_id;
  if not found then return false; end if;
  select o.owner_id into v_owner_id
  from public.organizations o where o.id = v_action.organization_id;
  if v_action.status <> 'approved'
     or v_action.approved_by is distinct from v_owner_id
     or v_action.approved_at is null
     or v_action.approval_digest is null
     or v_action.approval_digest <> public.velora_action_content_digest(v_action) then
    return false;
  end if;
  select a.details->>'approval_digest' into v_event_digest
  from public.velora_action_audit a
  where a.organization_id = v_action.organization_id
    and a.action_request_id = v_action.id
    and a.actor_id = v_owner_id
    and a.event_type = 'human_approved'
  order by a.created_at desc limit 1;
  return v_event_digest is not null and v_event_digest = v_action.approval_digest;
end;
$verify$;
revoke all on function public.velora_verify_action_approval(uuid) from public, anon, authenticated;
grant execute on function public.velora_verify_action_approval(uuid) to service_role;

-- The final claim repeats digest and audit validation while holding the action
-- row lock, closing the verify-then-claim time-of-check/time-of-use window.
create or replace function public.velora_claim_approved_email_action(p_action_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $approved_claim$
declare
  v_action public.velora_action_requests%rowtype;
  v_owner_id uuid;
  v_event_digest text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted dispatcher required';
  end if;
  select a.* into v_action
  from public.velora_action_requests a
  where a.id = p_action_id
  for update;
  if not found then return false; end if;
  select o.owner_id into v_owner_id
  from public.organizations o where o.id = v_action.organization_id;
  if v_action.status <> 'approved'
     or v_action.approved_by is distinct from v_owner_id
     or v_action.approved_at is null
     or v_action.approval_digest is null
     or v_action.approval_digest <> public.velora_action_content_digest(v_action) then
    return false;
  end if;
  select a.details->>'approval_digest' into v_event_digest
  from public.velora_action_audit a
  where a.organization_id = v_action.organization_id
    and a.action_request_id = v_action.id
    and a.actor_id = v_owner_id
    and a.event_type = 'human_approved'
  order by a.created_at desc limit 1;
  if v_event_digest is null or v_event_digest <> v_action.approval_digest then
    return false;
  end if;
  update public.velora_action_requests
    set status = 'sending', updated_at = now()
    where id = p_action_id and status = 'approved' and executed_at is null;
  return found;
end;
$approved_claim$;
revoke all on function public.velora_claim_approved_email_action(uuid) from public, anon, authenticated;
grant execute on function public.velora_claim_approved_email_action(uuid) to service_role;

-- Server-issued authorization records are separate from client-created queue
-- rows. The sender cannot mint its own authorization while processing a queue.
create table if not exists public.velora_auto_email_authorizations (
  action_request_id uuid primary key references public.velora_action_requests(id) on delete restrict,
  organization_id uuid not null references public.organizations(id) on delete restrict,
  category text not null check (category = 'business_outreach'),
  content_digest text not null,
  authorized_by uuid not null,
  authorized_at timestamptz not null default now()
);
alter table public.velora_auto_email_authorizations enable row level security;
revoke all on table public.velora_auto_email_authorizations from public, anon, authenticated, service_role;
drop trigger if exists trg_velora_auto_email_authorization_no_mutation on public.velora_auto_email_authorizations;
create trigger trg_velora_auto_email_authorization_no_mutation
before update or delete on public.velora_auto_email_authorizations
for each row execute function public.velora_reject_action_audit_mutation();
drop trigger if exists trg_velora_auto_email_authorization_no_truncate on public.velora_auto_email_authorizations;
create trigger trg_velora_auto_email_authorization_no_truncate
before truncate on public.velora_auto_email_authorizations
for each statement execute function public.velora_reject_action_audit_mutation();

-- Called only by a trusted enqueue worker after it creates a queued action.
-- No browser or sender code may manufacture this authorization.
create or replace function public.velora_authorize_auto_email_action(p_action_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $authorize$
declare
  v_action public.velora_action_requests%rowtype;
  v_owner_id uuid;
  v_policy public.velora_communication_policies%rowtype;
  v_digest text;
  v_existing public.velora_auto_email_authorizations%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted enqueue worker required';
  end if;
  select a.* into v_action from public.velora_action_requests a where a.id = p_action_id for update;
  if not found then raise no_data_found using message = 'Queued action not found'; end if;
  select o.owner_id into v_owner_id from public.organizations o where o.id = v_action.organization_id;
  select p.* into v_policy from public.velora_communication_policies p where p.organization_id = v_action.organization_id;
  if v_owner_id is null or v_policy.organization_id is null
     or not v_policy.email_enabled or not v_policy.auto_send_enabled
     or v_policy.auto_negotiate_enabled or v_policy.approval_required_for_external_messages
     or coalesce(v_policy.max_auto_emails_per_day, 0) < 1
     or v_action.status <> 'queued' or v_action.action_type <> 'email'
     or v_action.requires_human_approval
     or v_action.application_id is not null
     or v_action.payload->>'auto_send_category' is distinct from 'business_outreach'
     or v_action.risk_level = 'high'
     or coalesce(v_action.payload->>'contains_price_or_terms', 'false') = 'true'
     or coalesce(v_action.payload->>'contract_related', 'false') = 'true'
     or coalesce(v_action.recipient, '') = ''
     or coalesce(v_action.subject, '') = ''
     or coalesce(v_action.message_body, '') = '' then
    raise insufficient_privilege using message = 'Action does not satisfy trusted automatic business-outreach policy';
  end if;
  v_digest := public.velora_action_content_digest(v_action);
  select * into v_existing from public.velora_auto_email_authorizations
  where action_request_id = p_action_id;
  if found then
    if v_existing.content_digest <> v_digest then
      raise check_violation using message = 'Existing automatic authorization content digest mismatch';
    end if;
    return jsonb_build_object('authorized', true, 'already_authorized', true, 'content_digest', v_digest);
  end if;
  insert into public.velora_auto_email_authorizations
    (action_request_id, organization_id, category, content_digest, authorized_by)
  values (v_action.id, v_action.organization_id, 'business_outreach', v_digest, v_owner_id);
  return jsonb_build_object('authorized', true, 'already_authorized', false, 'content_digest', v_digest);
end;
$authorize$;
revoke all on function public.velora_authorize_auto_email_action(uuid) from public, anon, authenticated;
grant execute on function public.velora_authorize_auto_email_action(uuid) to service_role;

-- Atomically enforce the daily cap and claim only a server-authorized,
-- content-bound queue item. Advisory locking serializes concurrent sender runs.
create or replace function public.velora_claim_auto_email_action(p_action_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $claim$
declare
  v_action public.velora_action_requests%rowtype;
  v_auth public.velora_auto_email_authorizations%rowtype;
  v_policy public.velora_communication_policies%rowtype;
  v_digest text;
  v_used bigint;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted email sender required';
  end if;
  select a.* into v_action from public.velora_action_requests a where a.id = p_action_id;
  if not found then return false; end if;
  select * into v_auth from public.velora_auto_email_authorizations
    where action_request_id = p_action_id and organization_id = v_action.organization_id;
  if not found then return false; end if;
  select p.* into v_policy from public.velora_communication_policies p
    where p.organization_id = v_action.organization_id;
  if v_policy.organization_id is null or not v_policy.email_enabled
     or not v_policy.auto_send_enabled or v_policy.auto_negotiate_enabled
     or v_policy.approval_required_for_external_messages
     or coalesce(v_policy.max_auto_emails_per_day, 0) < 1 then return false; end if;
  if v_action.status <> 'queued' or v_action.action_type <> 'email'
     or v_action.requires_human_approval or v_action.application_id is not null
     or v_action.payload->>'auto_send_category' is distinct from 'business_outreach'
     or v_auth.category <> 'business_outreach'
     or v_auth.authorized_by is distinct from (select o.owner_id from public.organizations o where o.id = v_action.organization_id)
     or v_auth.content_digest <> public.velora_action_content_digest(v_action) then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended(v_action.organization_id::text || ':' || current_date::text, 0));
  select
    (select count(*) from public.velora_action_audit a
      where a.organization_id = v_action.organization_id
        and a.event_type = 'email_auto_sent'
        and a.created_at >= date_trunc('day', now()))
    +
    (select count(*) from public.velora_action_requests a
      join public.velora_auto_email_authorizations z on z.action_request_id = a.id
      where a.organization_id = v_action.organization_id
        and a.status in ('sending', 'send_uncertain')
        and a.updated_at >= date_trunc('day', now()))
  into v_used;
  if v_used >= least(greatest(coalesce(v_policy.max_auto_emails_per_day, 0), 0), 50) then
    return false;
  end if;
  update public.velora_action_requests
    set status = 'sending', updated_at = now()
    where id = p_action_id and status = 'queued' and executed_at is null;
  return found;
end;
$claim$;
revoke all on function public.velora_claim_auto_email_action(uuid) from public, anon, authenticated;
grant execute on function public.velora_claim_auto_email_action(uuid) to service_role;

-- Gmail acceptance and its audit event commit together. The event name is the
-- exact one used by the daily-limit counter.
create or replace function public.velora_finalize_auto_email_send(
  p_action_id uuid,
  p_provider_message_id text,
  p_thread_id text,
  p_actor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $auto_finalize$
declare
  v_action public.velora_action_requests%rowtype;
  v_auth public.velora_auto_email_authorizations%rowtype;
  v_owner_id uuid;
  v_result jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise insufficient_privilege using message = 'Trusted email sender required';
  end if;
  if coalesce(trim(p_provider_message_id), '') = '' then
    raise check_violation using message = 'Provider message ID is required';
  end if;
  select a.* into v_action from public.velora_action_requests a where a.id = p_action_id for update;
  if not found then raise no_data_found using message = 'Action not found'; end if;
  select o.owner_id into v_owner_id from public.organizations o where o.id = v_action.organization_id;
  select * into v_auth from public.velora_auto_email_authorizations
    where action_request_id = p_action_id and organization_id = v_action.organization_id;
  if v_owner_id is null or p_actor_id is distinct from v_owner_id
     or not found or v_action.status <> 'sending'
     or v_auth.content_digest <> public.velora_action_content_digest(v_action) then
    raise insufficient_privilege using message = 'Automatic action authorization or content integrity check failed';
  end if;
  v_result := jsonb_build_object(
    'provider', 'gmail', 'provider_message_id', p_provider_message_id,
    'thread_id', p_thread_id, 'provider_status', 'accepted',
    'provider_acceptance_only', true,
    'note', 'Gmail accepted the API request; recipient delivery is not confirmed.'
  );
  update public.velora_action_requests
    set status = 'executed', executed_at = now(), result = v_result, updated_at = now()
    where id = p_action_id and status = 'sending' and executed_at is null
    returning * into v_action;
  if not found then raise serialization_failure using message = 'Action is not in sending state'; end if;
  insert into public.velora_action_audit
    (organization_id, action_request_id, actor_id, event_type, details)
  values (v_action.organization_id, v_action.id, p_actor_id, 'email_auto_sent',
    v_result || jsonb_build_object('content_digest', v_auth.content_digest, 'category', v_auth.category));
  return v_result;
end;
$auto_finalize$;
revoke all on function public.velora_finalize_auto_email_send(uuid,text,text,uuid) from public, anon, authenticated;
grant execute on function public.velora_finalize_auto_email_send(uuid,text,text,uuid) to service_role;

comment on function public.velora_authorize_auto_email_action(uuid) is
  'Trusted enqueue worker only: creates an immutable, content-bound authorization for policy-compliant business outreach.';
comment on function public.velora_claim_auto_email_action(uuid) is
  'Atomically validates trusted queue authorization, content digest, live policy and daily cap before sender claim.';
comment on function public.velora_finalize_auto_email_send(uuid,text,text,uuid) is
  'Atomically finalizes accepted scheduled Gmail sends and records the email_auto_sent daily-limit audit event.';
