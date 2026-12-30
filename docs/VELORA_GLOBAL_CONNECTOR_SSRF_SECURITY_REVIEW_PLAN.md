# Global Source Connector SSRF Security Review Plan

Status: **BLOCKED — candidate DNS-pinned transport and controlled Supabase Edge Runtime integration tests are implemented and passing CI; independent security review and further production-specific validation remain required. No production deployment or activation is authorized.**

Scope: `supabase/functions/velora-global-source-connector-engine/index.ts` and `supabase/functions/_shared/pinned-https-transport.ts` on the CanadaBuys alignment branch. The connector now calls a candidate transport that resolves A/AAAA records, validates the complete returned set, chooses a validated numeric address, opens TCP to that numeric address, and starts TLS with the original URL hostname for SNI and certificate verification. It does not call ordinary `fetch(url)` for source requests. The candidate remains blocked pending independent security review, production resolver/egress validation, and staged operational verification.

## Required security properties

1. **Strict destination parsing.** Parse IPv4 and IPv6 literals with a well-tested parser. Reject malformed, ambiguous, zone-scoped, mapped, compatible, multicast, unspecified, loopback, link-local, private, documentation, benchmarking, discard-only, reserved, and otherwise non-global destinations. Do not use string-prefix checks as an IP parser.
2. **Fail closed on DNS.** Resolve A and AAAA. Require at least one usable address; reject the hostname if any returned address is not permitted (including mixed public/private answer sets). Normalize and validate every answer. Do not fall back to a fresh unpinned resolution.
3. **Pin the actual connection.** Connect the TCP socket to one of the validated numeric IP addresses. Preserve the original DNS hostname for TLS SNI and certificate hostname verification. The transport must not resolve the hostname again when opening the socket.
4. **No unsafe redirects.** Keep redirects disabled. If redirect support is ever added, parse and validate each Location independently, repeat DNS validation and connection pinning for every hop, and enforce a strict hop limit.
5. **Bound resource use.** Enforce connect, TLS handshake, header, body, and total deadlines; maximum response bytes; cancellation on overflow; and safe parsing of HTTP framing. Do not accept ambiguous or malformed response framing.
6. **Runtime proof.** Exercise the chosen transport inside the actual Supabase Edge Runtime, not only Node or a local Deno process. If raw TCP/TLS is unavailable or the HTTP implementation cannot safely use an already-connected stream, use an approved egress proxy with destination enforcement rather than reverting to ordinary `fetch()`.

## Address-policy basis

Use the IANA special-purpose registries as maintained policy inputs, not a hand-maintained incomplete blacklist:

- IPv4: https://www.iana.org/assignments/iana-ipv4-special-registry
- IPv6: https://www.iana.org/assignments/iana-ipv6-special-registry
- IPv6 allocation space: https://www.iana.org/assignments/ipv6-address-space

The IPv4/IPv6 special-purpose registries expose a `Globally Reachable` attribute; a special-purpose prefix is not automatically globally reachable. IPv6 should additionally be constrained to the currently allocated global-unicast space, with special-purpose exceptions denied unless independently reviewed. IPv4-mapped IPv6 must not bypass IPv4 policy: safest default is to reject mapped/translation forms unless a reviewed normalization policy explicitly handles them.

## Required regression matrix

### Address parser and policy
- IPv4 public unicast control case.
- IPv4: 0/8, 10/8, 100.64/10, 127/8, 169.254/16, 172.16/12, 192.0.0.0/24 special assignments, 192.0.2/24, 192.168/16, 198.18/15, 198.51.100/24, 203.0.113/24, multicast 224/4, reserved 240/4, limited broadcast.
- IPv6: ::, ::1, ::ffff:0:0/96, 64:ff9b:1::/48, 100::/64, 2001:db8::/32, ULA fc00::/7, link-local fe80::/10, deprecated site-local fec0::/10, multicast ff00::/8, and addresses outside 2000::/3.
- Reject malformed, abbreviated, octal-like, hexadecimal, integer-form, zone-ID, embedded-IPv4, and whitespace-padded inputs unless the parser's documented canonical syntax explicitly supports and normalizes them safely.
- Include boundaries immediately inside and outside each denied prefix.

### DNS and transport
- Mixed public/private A and AAAA answers fail closed.
- Empty answers, resolver errors, malformed answer strings, and changing answers fail closed.
- Assert socket destination equals a validated numeric address and no second hostname resolution occurs.
- Assert TLS SNI and certificate verification use the original hostname.
- Reject redirect responses; if future redirects are supported, test cross-host, downgrade, loopback, private-IP, and rebinding destinations at every hop.
- Test connect/TLS/headers/body/total timeouts, cancellation, oversized bodies, chunked framing, content-length mismatch, truncated responses, and malformed headers.
- Verify request Host header remains the original hostname and no credentials/cookies are forwarded across origins.

## Interim implementation note (2026-12-27)

A shared address-policy helper and focused tests have now been added under `supabase/functions/_shared/global-source-destination-policy.ts` and `global-source-destination-policy_test.ts`, and the generic connector's pre-fetch DNS check now calls that helper. The IPv4 policy currently uses a manually curated denylist derived from the IANA IPv4 special-purpose registry updated 2026-12-08. The IPv6 policy uses an explicit allowlist of allocated global-unicast prefixes from the IANA assignment registry updated 2025-10-10, then excludes special-purpose prefixes from the IANA IPv6 registry updated 2025-10-09. It deliberately rejects several globally reachable anycast/translation exceptions as a conservative choice.

This is **not yet a complete, automatically synchronized registry policy** and does not prove that every address outside the denylist is globally allocated or reachable. The connector now uses the candidate pinned transport, and controlled Edge Runtime integration CI has passed on the code commit. DNS rebinding is mitigated by binding the socket to the validated numeric address, but independent review and production resolver/egress verification are still outstanding; the connector must remain blocked.

## Release gates

- Add parser and transport unit tests with deterministic injected resolver/socket fixtures.
- Add an integration test running the function in the actual Supabase Edge Runtime, with controlled DNS and HTTPS test endpoints.
- Demonstrate that a rebinding test cannot connect to a private test listener after a public validation answer.
- Obtain independent security review of the parser, transport, HTTP framing, redirect policy, and tests.
- Run the full repository CI on the final PR head.
- Keep the scheduled connector unapproved and do not deploy, activate, import, or alter production cron until every gate is satisfied.

## Explicit non-claims

This document does not establish complete IP-range coverage, verify DNS behavior against production resolvers, prove production egress routing to arbitrary external addresses, or authorize production changes. The candidate transport remains blocked until independent security review, complete rebinding/timeout/framing coverage, and staged operational verification are complete.


## Candidate pinned transport implementation (2026-12-27)

A candidate transport now exists in `supabase/functions/_shared/pinned-https-transport.ts`, and the generic connector calls it instead of ordinary `fetch(url)`.

- DNS A and AAAA lookups are bounded; a missing address family is tolerated only when Deno reports `Deno.errors.NotFound`. Resolver timeouts and other errors fail closed.
- Every returned address is validated by the shared destination policy. Empty, malformed, or mixed public/private answer sets are rejected.
- The selected normalized numeric IP is passed directly to `Deno.connect`; the hostname is not passed to the socket connector.
- `Deno.startTls` receives the original URL hostname, preserving SNI and certificate identity verification.
- Redirects are not followed. The caller receives 3xx responses for manual review.
- Connect, TLS, DNS, response-idle and total deadlines are bounded. Responses are capped at 1 MB plus a 32 KB header allowance.
- HTTP/1.1 response parsing rejects duplicate headers, obsolete folded headers, ambiguous Transfer-Encoding/Content-Length, unsupported transfer/content encodings, malformed or truncated chunk framing, invalid Content-Length, oversized bodies, and non-UTF-8 source bodies.

The parser has focused Deno regression tests. The full validation run **#1758** (`52156313354`) passed all six jobs on commit `e7c2e9cb2ef4387d332a42c2456bf5f456e6cec7`. This includes the DNS fail-closed change, transport type-check, six HTTP framing tests, and expanded Supabase Edge Runtime integration harness.

The Edge Runtime harness invokes the candidate transport using injected DNS/socket fixtures. It asserts that the transport selects only the validated numeric address, retains the original TLS hostname, rejects a mismatched certificate, blocks mixed public/private DNS answers before connection, and fails closed on resolver errors. The fixture connector maps the validated test IP to a local TLS listener; therefore this validates transport control flow and TLS behavior inside the Supabase Edge Runtime, not a live production DNS resolver or a real external socket route.

## Supabase Edge Runtime TCP/TLS probe (2026-12-27)

An isolated integration probe under `supabase/tests/edge-runtime-tcp-probe/` starts the official Supabase Edge Runtime container and runs the candidate transport against a local TLS fixture. The harness verifies numeric destination selection, original-hostname certificate verification, Host header handling, mismatch rejection, mixed public/private DNS rejection, and resolver-error fail-closed behavior. The test CA and server certificate are generated ephemerally; no production secrets or services are used.

The probe is deliberately a **controlled integration test**, not a production egress test. Its resolver and connector are injected so it can deterministically test the transport's address selection and TLS identity without contacting external systems. HTTP framing and bounded response handling have separate Deno tests. Deterministic timeout, cancellation, late-connect and late-TLS cleanup cases are now covered by injected-dependency tests. Remaining gaps include real production DNS resolver behavior, live external socket pinning, more exhaustive malformed-response fuzzing and simultaneous race ordering, independent security review, and staged production verification. Passing CI does not approve deployment or source activation.
