\set ON_ERROR_STOP on

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as
$$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

create role authenticated nologin;
create role anon nologin;
create role service_role nologin;

create table public.organization_members(
  organization_id uuid not null,
  user_id uuid not null,
  primary key(organization_id,user_id)
);

create table public.velora_application_portal_handoffs(
  id uuid primary key,
  organization_id uuid not null,
  initiated_by uuid not null,
  state text not null,
  expires_at timestamptz,
  opened_at timestamptz,
  question_snapshot jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

create table public.velora_application_portal_questions(
  id uuid primary key default gen_random_uuid(),
  handoff_id uuid not null,
  organization_id uuid not null,
  field_key text,
  prompt text not null,
  field_type text not null,
  is_required boolean not null default false,
  options text[] not null default '{}',
  draft_answer text,
  evidence_refs text[] not null default '{}',
  confidence numeric,
  answer_status text not null,
  portal_field_snapshot jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

grant select,insert,update on public.velora_application_portal_handoffs to authenticated;
grant select,insert,update on public.velora_application_portal_questions to authenticated;
grant select on public.organization_members to authenticated;

\ir ../migrations/20270101023000_portal_capture_confirmation_hardening.sql

do $$
declare
  v_user uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  v_other uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  v_org uuid := '11111111-1111-4111-8111-111111111111';
  v_handoff uuid := '22222222-2222-4222-8222-222222222222';
  v_questions jsonb := '[{"field_key":"legal_name","prompt":"Legal name","field_type":"text","is_required":true,"options":[]}]'::jsonb;
  v_hash text := encode(extensions.digest(convert_to(v_questions::text,'UTF8'),'sha256'),'hex');
  v_key text := 'capture-key-1';
  v_result jsonb;
  v_many_options jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_user::text, false);
  select jsonb_agg(to_jsonb('option-' || n)) into v_many_options from generate_series(1,31) n;
  insert into public.organization_members(organization_id,user_id) values(v_org,v_user);
  insert into public.velora_application_portal_handoffs(id,organization_id,initiated_by,state,expires_at)
  values(v_handoff,v_org,v_user,'awaiting_user',now()+interval '1 hour');

  v_result := public.velora_capture_portal_questions(v_handoff,v_key,v_hash,v_questions);
  if coalesce(v_result->>'ok','') <> 'true' or coalesce((v_result->>'saved_count')::integer,0) <> 1 then
    raise exception 'FAIL: first portal capture did not save atomically';
  end if;
  v_result := public.velora_capture_portal_questions(v_handoff,v_key,v_hash,v_questions);
  if coalesce(v_result->>'idempotent','') <> 'true' then
    raise exception 'FAIL: identical replay did not return the original saved batch';
  end if;
  begin
    perform public.velora_capture_portal_questions(
      v_handoff,
      v_key,
      encode(extensions.digest(convert_to('distinct','UTF8'),'sha256'),'hex'),
      '[{"prompt":"Distinct question","field_type":"text","is_required":false,"options":[]}]'::jsonb
    );
    raise exception 'FAIL: distinct replay payload was accepted';
  exception
    when data_exception then null;
  end;

  begin
    perform public.velora_capture_portal_questions(
      v_handoff,
      'too-many-options',
      repeat('b',64),
      jsonb_build_array(jsonb_build_object(
        'prompt','Choose one',
        'field_type','select',
        'options',v_many_options
      ))
    );
    raise exception 'FAIL: portal capture accepted more than 30 options';
  exception
    when invalid_parameter_value then null;
  end;
  begin
    perform public.velora_capture_portal_questions(
      v_handoff,
      'non-array-options',
      repeat('c',64),
      '[{"prompt":"Choose one","field_type":"select","options":{"one":"One"}}]'::jsonb
    );
    raise exception 'FAIL: portal capture accepted a non-array options value';
  exception
    when invalid_parameter_value then null;
  end;

  v_result := public.velora_confirm_portal_answer(
    (select id from public.velora_application_portal_questions where handoff_id=v_handoff limit 1),
    v_handoff,
    'Example Legal Name'
  );
  if coalesce(v_result->>'answer_status','') <> 'user_confirmed'
     or coalesce(v_result->>'confirmed_by','') <> v_user::text then
    raise exception 'FAIL: applicant confirmation did not persist trusted provenance';
  end if;

  perform set_config('request.jwt.claim.sub', v_other::text, false);
  begin
    perform public.velora_confirm_portal_answer(
      (select id from public.velora_application_portal_questions where handoff_id=v_handoff limit 1),
      v_handoff,
      'Forged answer'
    );
    raise exception 'FAIL: non-initiator confirmed a portal answer';
  exception
    when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_user::text, false);

  begin
    update public.velora_application_portal_questions
    set answer_status='user_confirmed',
        confirmed_by=v_user,
        confirmed_at=now(),
        confirmed_answer_hash=repeat('0',64)
    where handoff_id=v_handoff;
    raise exception 'FAIL: direct table update forged answer confirmation';
  exception
    when insufficient_privilege then null;
  end;

  update public.velora_application_portal_questions
  set draft_answer='Changed answer'
  where handoff_id=v_handoff;
  if exists (
    select 1 from public.velora_application_portal_questions
    where handoff_id=v_handoff
      and answer_status='drafted'
      and confirmed_by is null
      and confirmed_at is null
      and confirmed_answer_hash is null
  ) then
    raise notice 'PASS: portal capture, replay, applicant provenance and confirmation invalidation';
  else
    raise exception 'FAIL: answer edit did not invalidate prior confirmation';
  end if;
end $$;
