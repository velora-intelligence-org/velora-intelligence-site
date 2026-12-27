# Independent Security Review Package — Velora Pinned HTTPS Transport

**Review status: NOT REVIEWED.** This package is a reviewer handoff, not an approval, certification, or release decision.

**PR:** https://github.com/velora-intelligence-org/velora-intelligence-site/pull/128  
**Repository:** `velora-intelligence-org/velora-intelligence-site`  
**Review target:** review the current PR #128 head and its complete cumulative diff. Current review target: `162c568105f858e855d943ba552c72d42fbce318`. Re-check the PR head before beginning review; do not rely on an earlier commit SHA.  
**Primary files:**
- `supabase/functions/_shared/pinned-https-transport.ts`
- `supabase/functions/_shared/global-source-destination-policy.ts`
- `supabase/functions/_shared/global-source-destination-policy_test.ts`
- `supabase/functions/velora-global-source-connector-engine/index.ts`
- `supabase/tests/edge-runtime-tcp-probe/index.ts`
- `supabase/tests/edge-runtime-tcp-probe/tls-server.mjs`
- `tools/test-edge-runtime-tcp-probe.sh`
- `.github/workflows/site-validation.yml`

## 1. What the candidate is intended to guarantee

The generic source connector uses a candidate HTTPS transport instead of ordinary `fetch(url)` for the source request. The transport:

1. Parses the URL and permits credential-free HTTPS on the standard port only.
2. Resolves A and AAAA records under bounded deadlines. It tolerates a missing family only when Deno reports `Deno.errors.NotFound`; other resolver errors fail closed.
3. Validates the complete returned answer set with the shared destination policy and rejects empty, malformed, or mixed permitted/non-permitted sets.
4. Selects a normalized numeric address and passes that address—not the hostname—to `Deno.connect`.
5. Starts TLS using the original URL hostname, preserving SNI and certificate hostname verification.
6. Does not follow redirects. A 3xx is returned to the caller.
7. Bounds connect, TLS, DNS, read-idle and total time; limits response bytes and header bytes; and parses a constrained HTTP/1.1 response format.

These are implementation intentions to verify against code and runtime behavior, not claims that all edge cases have been proven.

## 2. Runtime test evidence and limits

The CI harness runs the candidate transport inside the official Supabase Edge Runtime container, not merely in Node or a standalone local Deno process. The controlled integration fixture covers:
- selection of the validated numeric destination (asserted as `8.8.8.8:443`);
- preservation of the original TLS hostname;
- successful certificate validation for the expected hostname;
- rejection of a hostname/certificate mismatch;
- rejection of a mixed public/private DNS answer set before the injected connector is called; and
- resolver-error fail-closed behavior before connection.

The test connector deliberately maps the asserted validated IP to a local TLS fixture. Therefore, these tests demonstrate transport control flow and TLS behavior inside the Edge Runtime, but **do not** demonstrate production DNS resolver behavior, actual external egress routing, or a real external socket connection to the selected public IP. They are not a production-network test.

Earlier six-job CI runs `52160010584` and `52160124495` passed on earlier source heads. The earlier exact-head CI run `52161438493` ran against the previous merge commit `95b85e10bd33a5c0891f0815c3b5f450d4c4c71b`; five of six jobs passed, while `validate-source` failed because the control-byte regression fixture encoded literal backslash sequences instead of actual control bytes. The fixture was corrected in current source commit `162c568105f858e855d943ba552c72d42fbce318`. No GitHub Actions run has yet been returned for this corrected head, so its CI status is pending and must not be represented as passing. Earlier run `52160442550` passed all six jobs on source head `df8f2dec1ef0152d937ed16259e6f6e01fba24c0`, before subsequent changes. This run includes the IPv4 deny-prefix first/last boundary tests and immediately-outside representative cases, the global destination policy test and explicit type-check, strict HTTP framing and transport lifecycle tests, the production Edge Function type-check, and the Supabase Edge Runtime TCP/TLS fixture. The run is evidence of CI success only; the local-fixture limitation described above remains. Re-check the PR head and CI if the branch advances.

## 3. Address policy: scope and limitations

The shared policy uses pinned `ipaddr.js@2.5.0`. The current IPv6 allocation list was compared with the IANA IPv6 Global Unicast Address Space registry (last updated 2025-10-10); the policy's listed allocation prefixes match the allocated blocks, while `2001::/23` is deliberately rejected by the special-purpose deny rule. The IANA IPv6 special-purpose registry snapshot is dated 2025-10-09, and the IPv4 special-purpose registry is dated 2026-12-08. This is a manual reconciliation, not an automated registry-sync mechanism.
- IPv4: strict four-part decimal syntax plus a manually maintained denylist of private, shared, loopback, link-local, documentation, benchmarking, multicast, reserved and broadcast ranges.
- IPv6: allowlist of selected allocated global-unicast prefixes from a dated IANA allocation snapshot, followed by exclusions for special-purpose, transition, documentation, ULA, link-local, site-local, multicast and other explicitly listed ranges.
- IPv4-mapped IPv6, dotted IPv4 tails, zone identifiers and several translation/transition forms are rejected.

The policy is **not** a continuously synchronized IANA registry implementation. The IPv4 denylist is not a complete positive allocation allowlist, and an address outside it is not thereby proven allocated, globally reachable, or reachable from the production runtime. The IPv6 allocation list is also a dated snapshot and requires review against current IANA data. Conservative rejection of some special-purpose/anycast exceptions is intentional but should be assessed for correctness and operational impact.

Reviewers should independently compare every prefix and boundary with the current IANA IPv4 special-purpose registry, IPv6 special-purpose registry and IPv6 address-space registry; check missing, newly allocated, reclassified and overlapping ranges; and verify mapped/translated/embedded representations cannot bypass policy. Do not infer policy completeness from passing unit tests.

Registry references:
- https://www.iana.org/assignments/iana-ipv4-special-registry
- https://www.iana.org/assignments/iana-ipv6-special-registry
- https://www.iana.org/assignments/ipv6-address-space

## 4. Required independent review questions

Please review the code, tests and assumptions—not only this summary—and record findings with severity, affected file/line, exploitability, and required remediation.

### A. DNS, pinning and URL authority
- Are all A and AAAA answers obtained and validated before any socket operation? Is treating only `NotFound` as an absent family correct for the Edge Runtime resolver?
- Can URL parsing, IPv6 literals, trailing dots, IDNs, unusual numeric host forms, ports, or Host-header serialization create a mismatch between the authority validated, the IP connected, SNI, certificate identity and HTTP Host?
- Can DNS timeouts or resolver promises that outlive a timeout cause resource leaks or unexpected behavior? Confirm no late DNS result can initiate a connection.
- Is selecting the first normalized answer acceptable, and is answer ordering attacker-influenceable in a way that changes security or availability?
- Is there any hidden hostname resolution after validation in the production socket path?

### B. TCP/TLS lifecycle and cancellation
- Verify connect timeout cleanup, including a socket that resolves after the timeout.
- Verify TLS-handshake timeout closes the underlying socket and does not leave an operation or resource alive.
- The current interface accepts an optional `AbortSignal` and propagates it through DNS, connect, TLS, writes and reads. Verify cancellation at each phase and determine whether every production caller actually supplies a signal where appropriate.
- Deterministic tests now cover late connect completion after timeout, connect cancellation, late TLS completion after cancellation, TLS setup failure cleanup, TLS handshake timeout/late TLS cleanup, TLS write timeout cleanup, and response-read idle timeout cleanup. Re-run and independently assess these tests; they are not exhaustive race proofs.
- Test deadline behavior under slow DNS, partial writes, repeated zero-byte reads, total-deadline expiry and races at deadline boundaries.
- Confirm every failure path closes both TLS and raw sockets exactly once and does not leave background work running.

### C. HTTP parser and response limits
- Fuzz status lines, header names/values, duplicate headers, whitespace/folding, CR/LF injection, header terminators, Content-Length, Transfer-Encoding, chunk extensions, chunk boundaries, trailers, truncated bodies, extra trailing bytes, and close-delimited bodies.
- Review HTTP semantics for 1xx, 204, 304, HEAD-like responses (the transport sends GET), 3xx, and unusual but valid header forms.
- Check whether the total byte cap is enforced before allocations/concatenation and whether parser intermediates can exceed memory limits.
- Check UTF-8 decoding behavior and whether rejecting non-UTF-8 source bodies is appropriate for all supported sources.
- Assess whether rejecting duplicate headers is safely conservative or rejects valid upstream behavior in a way that could cause fragile source ingestion.
- Verify request header construction cannot inject CR/LF through URL components or the caller-provided Accept value.

### D. IP policy and registry correctness
- Reconcile every prefix with current IANA registries, including boundaries and overlapping assignments.
- Confirm IPv4 reserved/special ranges not covered by the denylist cannot route to internal or non-global destinations in the production network.
- Verify all IPv6 mapped, compatible, translation, transition, documentation, benchmarking, discard-only, protocol assignment, ULA, link-local, site-local and multicast forms are either rejected or safely normalized.
- Confirm the policy does not accidentally treat an unallocated or reserved prefix as globally routable.

### E. Connector integration and operational behavior
- Confirm every source-fetch path in the target connector uses this transport; inspect redirects and any secondary fetches.
- Confirm no caller automatically follows a 3xx or retries to a different unvalidated destination.
- Verify source registry permissions and source-specific rights checks remain enforced before fetch.
- Assess rate limits, concurrency, DNS load, socket exhaustion, and observability without logging secrets or sensitive source data.

## 5. Additional tests required before release consideration

The present test evidence is not exhaustive. Deterministic injected-dependency tests now cover cancellation during connect and late connect/TLS completion cleanup, TLS setup failure, TLS handshake timeout, TLS write timeout, and response-read idle timeout. The destination-policy test suite asserts first/last addresses of every allowlisted IPv6 allocation prefix and representative unallocated gaps. It now also asserts first/last addresses of every configured IPv4 deny prefix and representative addresses immediately outside those ranges. These prefix-boundary tests were committed in `7cecff48d4c0bdcc70af596e0cb6696e842eec94`; the fixture correction for `2410::/12` was committed in `e6a8cc0793f47cd9dacd20d2882133e76ffe7fad`, and the `/23` upper-bound corrections were committed in `666d1a21d492086d5b370b2624d3dae270a8a75e`. The test file now also has an explicit CI type-check added in `ebf5df324d6a64f5494eaff089b2c4282b09c0a8`. CI runs `52160010584` and `52160124495` passed all six jobs on earlier heads. Run `52161438493` on the previous merge commit had five of six jobs pass; its one test-fixture failure was corrected in `162c568105f858e855d943ba552c72d42fbce318`. Fresh exact-head CI is pending. Additional tests still required include:
- explicit cancellation at DNS, TLS, write and read phases (where the runtime contract supports it);
- DNS, partial-write, repeated-zero-read and total-deadline races;
- socket-close ordering and exactly-once cleanup under simultaneous timeout/cancellation/completion;
- malformed and adversarial HTTP status/header/framing combinations;
- chunk-size overflow, very long chunk extensions/trailers, and allocation/size-limit boundaries;
- malformed UTF-8, truncated response, excessive headers and body exactly at/over configured limits;
- URL edge cases (IPv6, IDN, trailing-dot hostname, encoded path/query, unusual host syntax);
- all IPv4/IPv6 policy boundaries and generated/property-based cases.

Record the exact test command, runtime image/version, commit SHA, and output. Do not treat test fixtures as proof of live production egress.

## 6. Production DNS and external egress validation — still outstanding

Before any deployment or activation, a separately approved staged test must establish:
- which DNS resolver implementation and network path the deployed Supabase Edge Runtime actually uses;
- whether A/AAAA results and resolver error semantics match the tested assumptions;
- whether numeric-IP TCP connections are permitted and route as expected from the deployed Edge Runtime;
- whether TLS SNI and certificate verification work against controlled external HTTPS endpoints;
- that a DNS rebinding attempt cannot redirect a connection to a private, loopback, link-local, metadata, or otherwise prohibited target;
- that redirects are not followed to unvalidated destinations;
- appropriate egress restrictions, observability, rate/concurrency limits and rollback controls.

Use controlled infrastructure and explicit authorization. Do not probe arbitrary third-party hosts, internal networks, metadata endpoints, or production systems without approved scope. If raw TCP/TLS is unsupported or cannot be safely validated in the deployed environment, stop and evaluate an approved egress proxy with destination enforcement; do not fall back to ordinary hostname-based `fetch()` as a workaround.

## 7. Release decision and current boundary

**Current decision: BLOCKED / NOT PRODUCTION READY.**

Outstanding:
- independent security review has not been submitted;
- production DNS and external egress validation have not been completed;
- exhaustive deadline-race, cancellation-phase, HTTP-parser fuzzing, URL-edge-case and IP-policy boundary testing remains incomplete;
- staged operational verification and final-head CI/release gates remain.

PR #128 must remain draft and unmerged until findings are resolved and an independent reviewer records a decision. The current source head at this package refresh is `162c568105f858e855d943ba552c72d42fbce318`; fresh exact-head CI is pending and no independent review is recorded as of this handoff refresh. No production deployment, source activation, cron change, production SQL, or paid upgrade is authorized by this package. Passing CI is necessary evidence, not release approval.
