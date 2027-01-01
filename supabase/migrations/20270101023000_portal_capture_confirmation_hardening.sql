-- Make portal-question capture replay-safe and answer confirmation attributable.

alter table public.velora_application_portal_questions
  add column if not exists capture_idempotency_key text,
  add column if not exists capture_payload_hash text,
  add column if not exists confirmed_by uuid,
  add column if not exists confirmed_at timestamptz,
  add column if not exists confirmed_answer_hash text;

create unique index if not exists velora_application_portal_questions_capture_replay_idx
  on public.velora_application_portal_questions(handoff_id, capture_idempotency_key)
  where capture_idempotency_key is not null;

revoke update (
  answer_status,
  confidence,
  confirmed_by,
  confirmed_at,
  confirmed_answer_hash
) on public.velora_application_portal_questions
  from authenticated, anon, service_role;

create or replace function public.velora_capture_portal_questions(
  p_handoff_id uuid,
  p_idempotency_key text,
  p_payload_hash text,
  p_questions jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_handoff public.velora_application_portal_handoffs%rowtype;
  v_key text := nullif(btrim(coalesce(p_idempotency_key,'')), '');
  v_hash text := lower(nullif(btrim(coalesce(p_payload_hash,'')), ''));
  v_item jsonb;
  v_prompt text;
  v_field text;
  v_options text[];
  v_existing text;
  v_saved jsonb;
  v_count integer := 0;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;
  if p_handoff_id is null or v_key is null or char_length(v_key) > 128
     or v_hash is null or v_hash !~ '^[0-9a-f]{64}$'
     or p_questions is null or jsonb_typeof(p_questions) <> 'array'
     or jsonb_array_length(p_questions) < 1 or jsonb_array_length(p_questions) > 15 then
    raise invalid_parameter_value using message = 'Valid handoff, idempotency key, payload hash and 1-15 questions are required';
  end if;

  select h.* into v_handoff
  from public.velora_application_portal_handoffs h
  where h.id = p_handoff_id and h.initiated_by = v_user
  for update;
  if not found then
    raise insufficient_privilege using message = 'Only the handoff initiator may capture questions';
  end if;
  if v_handoff.state not in ('prepared','awaiting_user','opened') then
    raise check_violation using message = 'Portal handoff is not active';
  end if;
  if v_handoff.expires_at is not null and v_handoff.expires_at <= now() then
    raise check_violation using message = 'Portal handoff expired';
  end if;
  if not exists (
    select 1 from public.organization_members om
    where om.organization_id = v_handoff.organization_id and om.user_id = v_user
  ) then
    raise insufficient_privilege using message = 'Current organization membership is required';
  end if;

  select capture_payload_hash into v_existing
  from public.velora_application_portal_questions
  where handoff_id = p_handoff_id and capture_idempotency_key = v_key
  limit 1;
  if found then
    if v_existing <> v_hash then
      raise exception using errcode = '22000', message = 'Idempotency key already belongs to a distinct question batch';
    end if;
    select jsonb_agg(jsonb_build_object(
      'id', q.id,
      'prompt', q.prompt,
      'field_type', q.field_type,
      'is_required', q.is_required,
      'answer_status', q.answer_status
    ) order by q.created_at, q.id)
    into v_saved
    from public.velora_application_portal_questions q
    where q.handoff_id = p_handoff_id and q.capture_idempotency_key = v_key;
    return jsonb_build_object(
      'ok', true,
      'idempotent', true,
      'saved_count', coalesce(jsonb_array_length(v_saved),0),
      'questions', v_saved
    );
  end if;

  for v_item in select value from jsonb_array_elements(p_questions) loop
    v_prompt := btrim(coalesce(v_item->>'prompt',''));
    if v_prompt = '' or char_length(v_prompt) > 2000 then
      raise invalid_parameter_value using message = 'Every question requires a non-empty prompt of at most 2000 characters';
    end if;
    v_field := coalesce(v_item->>'field_type','unknown');
    if v_field not in ('text','textarea','email','tel','number','date','select','radio','checkbox','file','url','unknown') then
      v_field := 'unknown';
    end if;
    if jsonb_typeof(coalesce(v_item->'options','[]'::jsonb)) is distinct from 'array' then
      raise invalid_parameter_value using message = 'Question options must be an array';
    end if;
    if jsonb_array_length(coalesce(v_item->'options','[]'::jsonb)) > 30 then
      raise invalid_parameter_value using message = 'Question options must contain at most 30 values';
    end if;
    select array_agg(value order by ordinality)
    into v_options
    from jsonb_array_elements_text(coalesce(v_item->'options','[]'::jsonb)) with ordinality as options(value, ordinality);
    v_options := coalesce(v_options, array[]::text[]);

    insert into public.velora_application_portal_questions(
      handoff_id, organization_id, field_key, prompt, field_type, is_required,
      options, draft_answer, evidence_refs, confidence, answer_status,
      portal_field_snapshot, capture_idempotency_key, capture_payload_hash
    )
    values(
      p_handoff_id, v_handoff.organization_id,
      nullif(left(btrim(coalesce(v_item->>'field_key','')),200),''),
      v_prompt, v_field,
      coalesce((v_item->>'is_required')::boolean,false),
      v_options, null, array[]::text[], null, 'needs_user_input',
      jsonb_build_object('captured_by',v_user,'capture_method','manual_paste','captured_at',now()),
      v_key, v_hash
    );
    v_count := v_count + 1;
  end loop;

  select jsonb_agg(jsonb_build_object(
    'id', q.id,
    'prompt', q.prompt,
    'field_type', q.field_type,
    'is_required', q.is_required,
    'answer_status', q.answer_status
  ) order by q.created_at, q.id)
  into v_saved
  from public.velora_application_portal_questions q
  where q.handoff_id = p_handoff_id and q.capture_idempotency_key = v_key;

  update public.velora_application_portal_handoffs h
  set state = 'opened',
      opened_at = coalesce(h.opened_at,now()),
      question_snapshot = v_saved,
      updated_at = now()
  where h.id = p_handoff_id and h.initiated_by = v_user;

  return jsonb_build_object(
    'ok', true,
    'idempotent', false,
    'saved_count', v_count,
    'questions', v_saved
  );
end;
$$;

revoke all on function public.velora_capture_portal_questions(uuid,text,text,jsonb) from public, anon, service_role;
grant execute on function public.velora_capture_portal_questions(uuid,text,text,jsonb) to authenticated;

create or replace function public.velora_save_portal_answer_draft(
  p_question_id uuid,
  p_handoff_id uuid,
  p_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_answer text := btrim(coalesce(p_answer,''));
  v_handoff public.velora_application_portal_handoffs%rowtype;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;
  select h.* into v_handoff
  from public.velora_application_portal_handoffs h
  where h.id = p_handoff_id and h.initiated_by = v_user
  for update;
  if not found then
    raise insufficient_privilege using message = 'Only the handoff initiator may edit answers';
  end if;
  if v_handoff.state not in ('prepared','awaiting_user','opened')
     or (v_handoff.expires_at is not null and v_handoff.expires_at <= now()) then
    raise check_violation using message = 'Portal handoff is not active';
  end if;

  update public.velora_application_portal_questions q
  set draft_answer = nullif(v_answer,''),
      answer_status = case when v_answer = '' then 'needs_user_input' else 'drafted' end,
      confidence = null,
      confirmed_by = null,
      confirmed_at = null,
      confirmed_answer_hash = null,
      updated_at = now()
  where q.id = p_question_id
    and q.handoff_id = p_handoff_id
    and q.organization_id = v_handoff.organization_id;
  if not found then
    raise insufficient_privilege using message = 'Portal question not found';
  end if;
  return jsonb_build_object('ok',true,'question_id',p_question_id,'answer_status',case when v_answer='' then 'needs_user_input' else 'drafted' end);
end;
$$;

revoke all on function public.velora_save_portal_answer_draft(uuid,uuid,text) from public, anon, service_role;
grant execute on function public.velora_save_portal_answer_draft(uuid,uuid,text) to authenticated;

create or replace function public.velora_confirm_portal_answer(
  p_question_id uuid,
  p_handoff_id uuid,
  p_answer text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_answer text := btrim(coalesce(p_answer,''));
  v_hash text;
  v_handoff public.velora_application_portal_handoffs%rowtype;
begin
  if v_user is null then
    raise insufficient_privilege using message = 'Sign-in required';
  end if;
  if v_answer = '' or char_length(v_answer) > 10000 then
    raise invalid_parameter_value using message = 'A reviewed answer is required';
  end if;
  select h.* into v_handoff
  from public.velora_application_portal_handoffs h
  where h.id = p_handoff_id and h.initiated_by = v_user
  for update;
  if not found then
    raise insufficient_privilege using message = 'Only the handoff initiator may confirm answers';
  end if;
  if v_handoff.state not in ('prepared','awaiting_user','opened')
     or (v_handoff.expires_at is not null and v_handoff.expires_at <= now()) then
    raise check_violation using message = 'Portal handoff is not active';
  end if;
  if not exists (
    select 1 from public.organization_members om
    where om.organization_id = v_handoff.organization_id and om.user_id = v_user
  ) then
    raise insufficient_privilege using message = 'Current organization membership is required';
  end if;

  v_hash := encode(extensions.digest(convert_to(v_answer,'UTF8'),'sha256'),'hex');
  update public.velora_application_portal_questions q
  set draft_answer = v_answer,
      answer_status = 'user_confirmed',
      confidence = 1,
      confirmed_by = v_user,
      confirmed_at = now(),
      confirmed_answer_hash = v_hash,
      updated_at = now()
  where q.id = p_question_id
    and q.handoff_id = p_handoff_id
    and q.organization_id = v_handoff.organization_id;
  if not found then
    raise insufficient_privilege using message = 'Portal question not found';
  end if;
  return jsonb_build_object(
    'ok',true,
    'question_id',p_question_id,
    'confirmed_by',v_user,
    'answer_status','user_confirmed',
    'confirmed_answer_hash',v_hash
  );
end;
$$;

revoke all on function public.velora_confirm_portal_answer(uuid,uuid,text) from public, anon, service_role;
grant execute on function public.velora_confirm_portal_answer(uuid,uuid,text) to authenticated;

create or replace function public.velora_guard_portal_answer_confirmation()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_handoff public.velora_application_portal_handoffs%rowtype;
begin
  if tg_op = 'UPDATE'
     and old.answer_status = 'user_confirmed'
     and old.draft_answer is distinct from new.draft_answer then
    new.answer_status := case when nullif(btrim(coalesce(new.draft_answer,'')), '') is null
                              then 'needs_user_input' else 'drafted' end;
    new.confirmed_by := null;
    new.confirmed_at := null;
    new.confirmed_answer_hash := null;
    new.confidence := null;
  elsif new.answer_status = 'user_confirmed' then
    select h.* into v_handoff
    from public.velora_application_portal_handoffs h
    where h.id = new.handoff_id;
    if not found or v_handoff.initiated_by <> auth.uid()
       or new.confirmed_by is distinct from auth.uid()
       or new.confirmed_at is null
       or new.confirmed_answer_hash is null
       or new.confirmed_answer_hash !~ '^[0-9a-f]{64}$'
       or new.confirmed_answer_hash <> encode(extensions.digest(convert_to(coalesce(new.draft_answer,''),'UTF8'),'sha256'),'hex') then
      raise insufficient_privilege using message = 'Portal answer confirmation requires the trusted confirmation RPC';
    end if;
  elsif new.confirmed_by is not null
        or new.confirmed_at is not null
        or new.confirmed_answer_hash is not null then
    raise insufficient_privilege using message = 'Confirmation metadata cannot be set directly';
  end if;
  return new;
end;
$$;

revoke all on function public.velora_guard_portal_answer_confirmation()
  from public, anon, authenticated, service_role;
drop trigger if exists guard_portal_answer_confirmation on public.velora_application_portal_questions;
create trigger guard_portal_answer_confirmation
before insert or update on public.velora_application_portal_questions
for each row execute function public.velora_guard_portal_answer_confirmation();

create index if not exists velora_application_portal_questions_answer_confirm_idx
  on public.velora_application_portal_questions(handoff_id, answer_status, confirmed_by);
