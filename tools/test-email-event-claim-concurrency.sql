-- Deterministic two-session contention test for velora_claim_email_events().
-- Runs only against the disposable PostgreSQL 17 CI database.
\set ON_ERROR_STOP on
create extension if not exists dblink;

insert into public.velora_email_events(
  id,organization_id,action_request_id,kind,gmail_message_id,thread_id,
  classification,subject,snippet,processing_status,processing_attempts,
  processing_lease_until,processing_error,processed_at
) values (
  '66666666-6666-4666-8666-666666666666',
  '11111111-1111-4111-8111-111111111111',
  '44444444-4444-4444-8444-444444444444',
  'reply','gmail-concurrent-claim-fixture','thread-concurrent-claim-fixture',
  'interested','Concurrent claim fixture','Fixture body',
  'pending',0,null,null,null
)
on conflict (id) do update set
  processing_status='pending',
  processing_attempts=0,
  processing_lease_until=null,
  processing_error=null,
  processed_at=null;

-- The test controller holds a session advisory lock. The first claimant locks
-- the event row, reaches this trigger, and pauses on that advisory lock. This
-- creates a deterministic interval in which claimant B must SKIP the row.
create or replace function public.velora_test_pause_email_event_claim()
returns trigger
language plpgsql
as $$
begin
  if old.id='66666666-6666-4666-8666-666666666666'
     and old.processing_status='pending'
     and new.processing_status='processing' then
    perform pg_advisory_xact_lock(746210031::bigint);
  end if;
  return new;
end;
$$;

drop trigger if exists velora_test_pause_email_event_claim on public.velora_email_events;
create trigger velora_test_pause_email_event_claim
before update on public.velora_email_events
for each row execute function public.velora_test_pause_email_event_claim();

select pg_advisory_lock(746210031::bigint);
select dblink_connect('event_claim_a','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');
select dblink_connect('event_claim_b','host=localhost port=5432 dbname=velora_test user=postgres password=postgres');
select dblink_exec('event_claim_a', 'set request.jwt.claim.role = service_role');
select dblink_exec('event_claim_b', 'set request.jwt.claim.role = service_role');
select dblink_exec('event_claim_a', 'set application_name = ''velora_claim_test_a''');
select dblink_exec('event_claim_b', 'set application_name = ''velora_claim_test_b''');

-- Start A and wait until PostgreSQL confirms it is blocked inside the trigger.
select dblink_send_query('event_claim_a',
  $$select id from public.velora_claim_email_events(
    '44444444-4444-4444-8444-444444444444',50
  )$$);

do $$
declare observed boolean := false;
begin
  for attempt in 1..200 loop
    select exists(
      select 1 from pg_stat_activity
      where application_name='velora_claim_test_a'
        and wait_event_type='Lock'
        and wait_event='advisory'
    ) into observed;
    exit when observed;
    perform pg_sleep(0.05);
  end loop;
  if not observed then
    raise exception 'FAIL: claimant A did not reach the deterministic lock barrier';
  end if;
end;
$$;

-- A is now holding the event row lock. B must return no row because the claim
-- RPC uses FOR UPDATE SKIP LOCKED. Collect B before releasing A.
select dblink_send_query('event_claim_b',
  $$select id from public.velora_claim_email_events(
    '44444444-4444-4444-8444-444444444444',50
  )$$);

create temporary table event_claim_a_result(id uuid);
create temporary table event_claim_b_result(id uuid);
insert into event_claim_b_result
  select id from dblink_get_result('event_claim_b') as t(id uuid);
select count(*) from dblink_get_result('event_claim_b') as t(id uuid);

do $$
begin
  if (select count(*) from event_claim_b_result) <> 0 then
    raise exception 'FAIL: claimant B did not skip the row locked by claimant A';
  end if;
end;
$$;

-- Release the controller lock. A can finish its update and return the sole win.
select pg_advisory_unlock(746210031::bigint);
insert into event_claim_a_result
  select id from dblink_get_result('event_claim_a') as t(id uuid);
select count(*) from dblink_get_result('event_claim_a') as t(id uuid);

select dblink_disconnect('event_claim_a');
select dblink_disconnect('event_claim_b');
drop trigger velora_test_pause_email_event_claim on public.velora_email_events;
drop function public.velora_test_pause_email_event_claim();

do $$
declare a integer; b integer;
begin
  select count(*) into a from event_claim_a_result;
  select count(*) into b from event_claim_b_result;
  if a <> 1 or b <> 0 or a+b <> 1 then
    raise exception 'FAIL: deterministic concurrent claims returned % winners (A %, B %)',a+b,a,b;
  end if;
  if (select processing_status from public.velora_email_events
      where id='66666666-6666-4666-8666-666666666666') <> 'processing' then
    raise exception 'FAIL: claimed event did not enter processing state';
  end if;
  if (select processing_attempts from public.velora_email_events
      where id='66666666-6666-4666-8666-666666666666') <> 1 then
    raise exception 'FAIL: event was claimed more than once';
  end if;
end $$;

select 'PASS: deterministic two-session contention produced exactly one winner; the competing session skipped the locked event' as result;
