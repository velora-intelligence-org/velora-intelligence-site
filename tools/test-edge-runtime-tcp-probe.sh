#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
TLS_PORT=19443
RUNTIME_PORT=19000
TLS_PID=""
RUNTIME_ID=""
PROBE_PASSED=0
cleanup() {
  if [[ -n "$RUNTIME_ID" ]]; then
    if [[ "$PROBE_PASSED" != "1" ]]; then
      echo "=== Supabase Edge Runtime container logs ===" >&2
      docker logs "$RUNTIME_ID" >&2 || true
      echo "=== TLS test server logs ===" >&2
      cat "$TMP/tls.log" >&2 || true
    fi
    docker rm -f "$RUNTIME_ID" >/dev/null 2>&1 || true
  fi
  if [[ -n "$TLS_PID" ]]; then kill "$TLS_PID" >/dev/null 2>&1 || true; fi
  rm -rf "$TMP"
}
trap cleanup EXIT
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/ca.key" -out "$TMP/ca.crt" -days 1 -subj "/CN=Velora Runtime Probe CA" >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -keyout "$TMP/server.key" -out "$TMP/server.csr" -subj "/CN=source.example.com" >/dev/null 2>&1
printf "subjectAltName=DNS:source.example.com\nextendedKeyUsage=serverAuth\n" > "$TMP/ext.cnf"
openssl x509 -req -in "$TMP/server.csr" -CA "$TMP/ca.crt" -CAkey "$TMP/ca.key" -CAcreateserial -out "$TMP/server.crt" -days 1 -extfile "$TMP/ext.cnf" >/dev/null 2>&1
TLS_KEY="$TMP/server.key" TLS_CERT="$TMP/server.crt" TLS_PORT="$TLS_PORT" node "$ROOT/supabase/tests/edge-runtime-tcp-probe/tls-server.mjs" >"$TMP/tls.log" 2>&1 &
TLS_PID=$!
for _ in $(seq 1 50); do
  grep -q TLS_PROBE_READY "$TMP/tls.log" && break
  sleep 0.1
done
grep -q TLS_PROBE_READY "$TMP/tls.log"
RUNTIME_ID="velora-edge-runtime-tcp-probe-$RANDOM"
# Use Supabase's official Docker Hub publication. The equivalent ECR Public
# registry returned "Data limit exceeded" in GitHub Actions before the probe ran.
docker run -d --rm --name "$RUNTIME_ID" --network host \
  -v "$ROOT/supabase/tests/edge-runtime-tcp-probe:/probe:ro" \
  -v "$ROOT/supabase/functions:/functions:ro" \
  supabase/edge-runtime:v1.84.1 start --main-service /probe/main --port "$RUNTIME_PORT" >/dev/null
READY=0
for _ in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:$RUNTIME_PORT/" || true)
  if [[ "$code" == "405" ]]; then READY=1; break; fi
  sleep 1
done
if [[ "$READY" != "1" ]]; then
  echo "Supabase Edge Runtime did not become ready on port $RUNTIME_PORT" >&2
  exit 1
fi
node --input-type=module - "$RUNTIME_PORT" "$TLS_PORT" "$TMP/ca.crt" <<'NODE'
import fs from "node:fs";
const [runtimePort, tlsPort, caPath] = process.argv.slice(2);
const base = `http://127.0.0.1:${runtimePort}/`;
const caCert = fs.readFileSync(caPath, "utf8");
async function probe(tlsHostname, mode = "direct", dnsMode = "normal") {
  const response = await fetch(base, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ port: Number(tlsPort), caCert, tlsHostname, mode, dnsMode }),
  });
  const body = await response.text();
  let data;
  try { data = JSON.parse(body); } catch {
    throw new Error(`Supabase Edge Runtime returned non-JSON HTTP ${response.status}: ${body.slice(0, 2000)}`);
  }
  return { response, data };
}
const positive = await probe("source.example.com");
if (!positive.response.ok || positive.data.ok !== true || positive.data.tlsHostname !== "source.example.com") {
  throw new Error("Supabase Edge Runtime valid TLS hostname probe failed: " + JSON.stringify(positive.data));
}
const negative = await probe("wrong.example.com");
const pinnedPositive = await probe("source.example.com", "pinned-transport");
if (!pinnedPositive.response.ok || pinnedPositive.data.ok !== true ||
    pinnedPositive.data.connectionTargets?.[0] !== "8.8.8.8:443" ||
    pinnedPositive.data.resolverCalls?.join(",") !== "A,AAAA") {
  throw new Error("Pinned HTTPS transport failed in Supabase Edge Runtime: " + JSON.stringify(pinnedPositive.data));
}
const pinnedNegative = await probe("wrong.example.com", "pinned-transport");
if (pinnedNegative.response.status !== 500 || pinnedNegative.data.ok !== false ||
    !/certificate|hostname|name|peer/i.test(String(pinnedNegative.data.error ?? ""))) {
  throw new Error("Pinned HTTPS transport did not reject TLS hostname mismatch: " + JSON.stringify(pinnedNegative.data));
}
const mixedDns = await probe("source.example.com", "pinned-transport", "mixed");
if (mixedDns.response.status !== 500 || mixedDns.data.blockedBeforeConnect !== true) {
  throw new Error("Pinned HTTPS transport did not block mixed public/private DNS answers: " + JSON.stringify(mixedDns.data));
}
const resolverFailure = await probe("source.example.com", "pinned-transport", "resolver-error");
if (resolverFailure.response.status !== 500 || resolverFailure.data.blockedBeforeConnect !== true) {
  throw new Error("Pinned HTTPS transport did not fail closed on DNS resolver error: " + JSON.stringify(resolverFailure.data));
}
if (negative.response.status !== 500 || negative.data.ok !== false ||
    !/certificate|hostname|name|peer/i.test(String(negative.data.error ?? ""))) {
  throw new Error("Supabase Edge Runtime did not clearly reject TLS hostname mismatch: " + JSON.stringify(negative.data));
}
console.log("SUPABASE_EDGE_RUNTIME_PINNED_HTTPS_PROBES_PASSED", JSON.stringify({
  validHostname: positive.data,
  mismatchedHostnameRejected: negative.data.error,
  pinnedTransport: pinnedPositive.data,
  pinnedHostnameMismatchRejected: pinnedNegative.data.error,
  mixedDnsBlocked: mixedDns.data.blockedBeforeConnect,
  resolverFailureBlocked: resolverFailure.data.blockedBeforeConnect,
}));
NODE
PROBE_PASSED=1
