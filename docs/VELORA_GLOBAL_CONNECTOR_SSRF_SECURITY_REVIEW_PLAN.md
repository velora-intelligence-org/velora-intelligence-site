# Global Source Connector SSRF Security Review Plan

Status: **BLOCKED — candidate DNS-pinned transport implemented on the draft PR; runtime integration and independent security review are still required. No production deployment or activation is authorized.**

Scope: `supabase/functions/velora-global-source-connector-engine/index.ts` on the CanadaBuys alignment branch. The current implementation resolves a hostname, checks returned A/AAAA strings with ad-hoc predicates, then calls ordinary `fetch(url)`. The DNS result checked by the application is therefore not cryptographically or transport-bound to the address used by the HTTP connection. This leaves a DNS-rebinding / time-of-check-to-time-of-use gap.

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

This is **not yet a complete, automatically synchronized registry policy** and does not prove that every address outside the denylist is globally allocated or reachable. CI has not yet been observed for the new commit. Most importantly, the connector still calls ordinary `fetch(url)` after DNS validation, so DNS rebinding / TOCTOU remains unresolved. The helper is only a partial mitigation; the connector must remain blocked.

## Release gates

- Add parser and transport unit tests with deterministic injected resolver/socket fixtures.
- Add an integration test running the function in the actual Supabase Edge Runtime, with controlled DNS and HTTPS test endpoints.
- Demonstrate that a rebinding test cannot connect to a private test listener after a public validation answer.
- Obtain independent security review of the parser, transport, HTTP framing, redirect policy, and tests.
- Run the full repository CI on the final PR head.
- Keep the scheduled connector unapproved and do not deploy, activate, import, or alter production cron until every gate is satisfied.

## Explicit non-claims

This document does not implement DNS pinning, prove Supabase Edge Runtime socket permissions, establish complete IP-range coverage, or authorize production changes. The current connector remains vulnerable until a reviewed transport implementation and its runtime tests land.


## Candidate pinned transport implementation (2026-12-27)

A candidate transport now exists in `supabase/functions/_shared/pinned-https-transport.ts`, and the generic connector calls it instead of ordinary `fetch(url)`.

- DNS A and AAAA lookups are bounded; a missing address family is tolerated only when Deno reports `Deno.errors.NotFound`. Resolver timeouts and other errors fail closed.
- Every returned address is validated by the shared destination policy. Empty, malformed, or mixed public/private answer sets are rejected.
- The selected normalized numeric IP is passed directly to `Deno.connect`; the hostname is not passed to the socket connector.
- `Deno.startTls` receives the original URL hostname, preserving SNI and certificate identity verification.
- Redirects are not followed. The caller receives 3xx responses for manual review.
- Connect, TLS, DNS, response-idle and total deadlines are bounded. Responses are capped at 1 MB plus a 32 KB header allowance.
- HTTP/1.1 response parsing rejects duplicate headers, obsolete folded headers, ambiguous Transfer-Encoding/Content-Length, unsupported transfer/content encodings, malformed or truncated chunk framing, invalid Content-Length, oversized bodies, and non-UTF-8 source bodies.

The parser has focused Deno regression tests. A first full validation run on commit `1eba6728d7bf3562851b106a3438d7b8d0a67812` passed all six CI jobs, including the transport type-check and six HTTP framing tests. A subsequent DNS fail-closed change and expanded runtime harness are on newer commits and still require fresh CI.

The Edge Runtime harness is being expanded to invoke the actual candidate transport using injected DNS/socket fixtures. It is designed to assert that the transport selects only the validated numeric address, retains the original TLS hostname, rejects a mismatched certificate, blocks mixed public/private DNS answers before connection, and fails closed on resolver errors. The fixture connector maps the validated test IP to a local TLS listener; therefore this test validates transport control flow and TLS behavior, not a live production DNS resolver or a real external socket route.

## Supabase Edge Runtime TCP/TLS probe (2026-12-27)

An isolated integration probe has been added under `supabase/tests/edge-runtime-tcp-probe/`. Its CI harness starts the official Supabase Edge Runtime container, runs the probe as a user worker, and connects to a loopback TLS test server by numeric IP while verifying the certificate for the original DNS hostname (`source.test`) and checking the HTTP Host header. The test CA and server certificate are generated ephemerally by the harness; no production secrets or services are used.

The probe is deliberately a **runtime capability test**, not the production transport implementation. It does not yet test DNS answer pinning end-to-end, production destination-policy integration, redirect handling, complete HTTP framing, timeout/size enforcement, or DNS-rebinding resistance. The CI result must be observed before claiming runtime compatibility. Passing this probe would justify continuing with the transport implementation, not approve deployment or source activation.
