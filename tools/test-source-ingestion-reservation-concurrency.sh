#!/usr/bin/env bash
set -euo pipefail

: "${PGHOST:=localhost}"
: "${PGPORT:=5432}"
: "${PGUSER:=postgres}"
: "${PGPASSWORD:=postgres}"
: "${PGDATABASE:=source_reservation_test}"
export PGHOST PGPORT PGUSER PGPASSWORD PGDATABASE

org="fe577b61-ce5a-4a47-9663-32cf9a19b2d7"
source="10000000-0000-0000-0000-000000000001"
name="Test public source"
url="https://example.gov/feed"
tmp1="$(mktemp)"
tmp2="$(mktemp)"
trap 'rm -f "$tmp1" "$tmp2"' EXIT

# Keep the winning transaction open after the RPC returns. The second process
# must wait on the transaction-scoped advisory lock, then observe the committed
# reservation and fail. This exercises the overlapping-call path, not merely
# two sequential calls that happen to return different results.
query="begin; set local request.jwt.claim.role = 'service_role'; select public.velora_reserve_source_ingestion('$org', '$name', '$url', array['title']); select pg_sleep(2); commit;"
psql -v ON_ERROR_STOP=1 -c "$query" >"$tmp1" 2>&1 &
pid1=$!
sleep 0.2
psql -v ON_ERROR_STOP=1 -c "$query" >"$tmp2" 2>&1 &
pid2=$!

status1=0
status2=0
wait "$pid1" || status1=$?
wait "$pid2" || status2=$?

if { [ "$status1" -eq 0 ] && [ "$status2" -eq 0 ]; } || { [ "$status1" -ne 0 ] && [ "$status2" -ne 0 ]; }; then
  cat "$tmp1"
  cat "$tmp2"
  echo "FAIL: overlapping source reservations must have exactly one winner"
  exit 1
fi

if [ "$status1" -eq 0 ]; then
  winner="$tmp1"
  loser="$tmp2"
else
  winner="$tmp2"
  loser="$tmp1"
fi

grep -q "velora_reserve_source_ingestion" "$winner"
grep -Eqi "already reserved|refresh interval" "$loser" || {
  cat "$winner"
  cat "$loser"
  echo "FAIL: losing concurrent reservation did not fail closed for the expected reason"
  exit 1
}

echo "PASS: overlapping source reservation produced exactly one winner"
