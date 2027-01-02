#!/usr/bin/env bash
set -euo pipefail

: "${PGHOST:?PGHOST must be set}"
: "${PGUSER:?PGUSER must be set}"
: "${PGDATABASE:?PGDATABASE must be set}"

tmp_dir="$(mktemp -d)"
a_pid=""
cleanup() {
  if [[ -n "$a_pid" ]] && kill -0 "$a_pid" 2>/dev/null; then
    wait "$a_pid" || true
  fi
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

psql -v ON_ERROR_STOP=1 -q <<'SQL'
drop table if exists public.opportunity_verifier_cas_test;
create table public.opportunity_verifier_cas_test (
  id text primary key,
  organization_id text not null,
  source_verified boolean not null,
  current_status_verification text not null,
  current_status_checked_at timestamptz
);
insert into public.opportunity_verifier_cas_test
  (id, organization_id, source_verified, current_status_verification, current_status_checked_at)
values
  ('opportunity-1', 'organization-1', false, 'unverified', null);
SQL

# Session A wins the compare-and-set and holds its row lock long enough for
# Session B to issue a competing update from the same stale snapshot.
psql -v ON_ERROR_STOP=1 -At -c "
  begin;
  update public.opportunity_verifier_cas_test
  set source_verified = true,
      current_status_verification = 'verified_open',
      current_status_checked_at = now()
  where id = 'opportunity-1'
    and organization_id = 'organization-1'
    and source_verified = false
    and current_status_verification = 'unverified'
    and current_status_checked_at is null;
  select 'CAS_SESSION_A_LOCKED';
  select pg_sleep(5);
  commit;
" >"$tmp_dir/session-a.log" 2>&1 &
a_pid=$!

for attempt in $(seq 1 100); do
  if grep -q 'CAS_SESSION_A_LOCKED' "$tmp_dir/session-a.log"; then
    break
  fi
  if ! kill -0 "$a_pid" 2>/dev/null; then
    cat "$tmp_dir/session-a.log"
    echo "Session A exited before acquiring the row lock"
    exit 1
  fi
  sleep 0.1
done

if ! grep -q 'CAS_SESSION_A_LOCKED' "$tmp_dir/session-a.log"; then
  cat "$tmp_dir/session-a.log"
  echo "Timed out waiting for Session A to hold the opportunity row lock"
  exit 1
fi

# Session B uses the exact old-state predicates from the verifier's CAS.
# PostgreSQL READ COMMITTED rechecks them after waiting for Session A.
started_at="$(date +%s)"
b_result="$(psql -v ON_ERROR_STOP=1 -At -c "
  with changed as (
    update public.opportunity_verifier_cas_test
    set source_verified = true,
        current_status_verification = 'verified_closed',
        current_status_checked_at = now()
    where id = 'opportunity-1'
      and organization_id = 'organization-1'
      and source_verified = false
      and current_status_verification = 'unverified'
      and current_status_checked_at is null
    returning id
  )
  select count(*) from changed;
")"
finished_at="$(date +%s)"
elapsed_seconds=$((finished_at - started_at))

wait "$a_pid"
a_pid=""

if [[ "$b_result" != "0" ]]; then
  echo "Expected stale Session B CAS to update zero rows; got: $b_result"
  exit 1
fi

if (( elapsed_seconds < 3 )); then
  echo "Expected Session B to block behind Session A; elapsed seconds: $elapsed_seconds"
  exit 1
fi

final_state="$(psql -v ON_ERROR_STOP=1 -At -c "
  select source_verified::text || '|' ||
         current_status_verification || '|' ||
         (current_status_checked_at is not null)::text
  from public.opportunity_verifier_cas_test
  where id = 'opportunity-1';
")"

if [[ "$final_state" != "true|verified_open|true" ]]; then
  echo "Unexpected final opportunity state: $final_state"
  exit 1
fi

echo "TWO_SESSION_OPPORTUNITY_CAS_PASSED"
echo "Session B waited ${elapsed_seconds}s and updated zero rows; Session A's verified_open result remained intact."
