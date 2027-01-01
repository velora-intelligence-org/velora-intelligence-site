-- Real two-session PostgreSQL concurrency test for the same conditional UPDATE
-- used by claimApprovedEmailAction(). Runs only against the disposable CI database.
\set ON_ERROR_STOP on
create extension if not exists dblink;

alter table public.velora_action_requests
  add column if not exists status text not null default 'approved',
  add column if not exists executed_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();

insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,title,status,risk_level,executed_at
) values (
 '33333333-3333-4333-8333-333333333333',
 '11111111-1111-4111-8111-111111111111',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 'email','Manual claim concurrency fixture','approved','normal',null
)
on conflict (id) do update set status='approved',executed_at=null;

select dblink_connect('claim_a','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');
select dblink_connect('claim_b','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');

-- Both sessions issue the same atomic claim before either result is collected.
select dblink_send_query('claim_a',
  $$update public.velora_action_requests
      set status='sending',updated_at=now()
    where id='33333333-3333-4333-8333-333333333333'
      and status='approved' and executed_at is null
    returning id$$);
select dblink_send_query('claim_b',
  $$update public.velora_action_requests
      set status='sending',updated_at=now()
    where id='33333333-3333-4333-8333-333333333333'
      and status='approved' and executed_at is null
    returning id$$);

create temporary table claim_a_result(id uuid);
create temporary table claim_b_result(id uuid);
insert into claim_a_result select id from dblink_get_result('claim_a') as t(id uuid);
insert into claim_b_result select id from dblink_get_result('claim_b') as t(id uuid);
-- Drain each asynchronous connection's final empty result before disconnecting.
select count(*) from dblink_get_result('claim_a') as t(id uuid);
select count(*) from dblink_get_result('claim_b') as t(id uuid);
select dblink_disconnect('claim_a');
select dblink_disconnect('claim_b');

do $$
declare a integer; b integer; total integer;
begin
  select count(*) into a from claim_a_result;
  select count(*) into b from claim_b_result;
  total := a+b;
  if total <> 1 then
    raise exception 'FAIL: concurrent atomic claims returned % successful claims (A %, B %)',total,a,b;
  end if;
  if (select status from public.velora_action_requests
      where id='33333333-3333-4333-8333-333333333333') <> 'sending' then
    raise exception 'FAIL: claimed action did not enter sending state';
  end if;
end $$;

select 'PASS: two concurrent PostgreSQL claims produced exactly one winner' as result;


-- Repeat for the automatic sender's queued -> sending conditional claim.
insert into public.velora_action_requests(
  id,organization_id,created_by,action_type,title,status,risk_level,executed_at
) values (
 '44444444-4444-4444-8444-444444444444',
 '11111111-1111-4111-8111-111111111111',
 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
 'email','Automatic claim concurrency fixture','queued','normal',null
)
on conflict (id) do update set status='queued',executed_at=null;

select dblink_connect('auto_claim_a','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');
select dblink_connect('auto_claim_b','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');
select dblink_send_query('auto_claim_a',
  $$update public.velora_action_requests
      set status='sending',updated_at=now()
    where id='44444444-4444-4444-8444-444444444444'
      and status='queued'
    returning id$$);
select dblink_send_query('auto_claim_b',
  $$update public.velora_action_requests
      set status='sending',updated_at=now()
    where id='44444444-4444-4444-8444-444444444444'
      and status='queued'
    returning id$$);

create temporary table auto_claim_a_result(id uuid);
create temporary table auto_claim_b_result(id uuid);
insert into auto_claim_a_result select id from dblink_get_result('auto_claim_a') as t(id uuid);
insert into auto_claim_b_result select id from dblink_get_result('auto_claim_b') as t(id uuid);
select count(*) from dblink_get_result('auto_claim_a') as t(id uuid);
select count(*) from dblink_get_result('auto_claim_b') as t(id uuid);
select dblink_disconnect('auto_claim_a');
select dblink_disconnect('auto_claim_b');

do $$
declare a integer; b integer;
begin
  select count(*) into a from auto_claim_a_result;
  select count(*) into b from auto_claim_b_result;
  if a+b <> 1 then
    raise exception 'FAIL: concurrent automatic claims returned % successful claims (A %, B %)',a+b,a,b;
  end if;
  if (select status from public.velora_action_requests
      where id='44444444-4444-4444-8444-444444444444') <> 'sending' then
    raise exception 'FAIL: automatically claimed action did not enter sending state';
  end if;
end $$;

select 'PASS: concurrent manual and automatic claims each produced exactly one winner' as result;
