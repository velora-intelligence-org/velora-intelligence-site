# Pinned HTTPS transport — verification limits

Status: isolated current-main candidate in PR #149; not wired into active global source connectors or production. The older PR #128 stack still contains a duplicate copy pending consolidation.

## Deterministic transport tests

The shared transport test suite now includes injected resolver/socket cases for:

- Private DNS answers and mixed public/private A/AAAA answers: the request must reject before the connector is invoked.
- Aggregate response-byte limits enforced during socket reads.
- Idle-read timeout cleanup of the TLS connection.
- TCP connect timeout cleanup, including closing a socket that resolves after the timeout.
- TLS handshake timeout cleanup of the underlying TCP connection.
- Redirect responses: return the 3xx response and do not follow the Location target.

These are deterministic dependency-injected tests. They do not replace independent security review or testing against the deployed Supabase Edge Runtime and production network path. An older exact-head GitHub Actions run `52160442550` passed all six jobs on source head `df8f2dec1ef0152d937ed16259e6f6e01fba24c0`, including deterministic IPv4 boundary tests. PR #149 adds the transport and Edge Runtime probes to current-main CI so the new exact head can be verified. CI evidence is not independent review or production-network validation.

## Edge Runtime integration limitation

The CI Edge Runtime probe exercises Deno TCP/TLS in the Supabase Edge Runtime and the pinned transport's resolver, policy and TLS-hostname behavior. In `pinned-transport` mode, however, the injected connector records the validated destination (currently `8.8.8.8:443`) and maps that destination to a local loopback TLS fixture. Therefore this probe does **not** exercise the production connector's direct `Deno.connect({ hostname: validatedIp, port: 443 })` against the validated public address. It is not evidence of production DNS pinning, public egress reachability, or production resolver behavior.

## Destination policy limitation

The IPv4/IPv6 special-use and global-routability policy is a dated, manually maintained snapshot. It is not automatically synchronized with IANA registries. Changes to IANA special-purpose registries, transition mechanisms, or provider network behavior may make the snapshot stale. Independent review must verify the complete policy and its update process.

## Release gates

Before enabling the connector in production:

1. Obtain independent security review of the destination policy, DNS pinning, TLS identity, HTTP parser, timeouts, resource cleanup and redirect behavior.
2. Verify resolver behavior and outbound egress from the actual Supabase production Edge Runtime using an approved, controlled test plan.
3. Reconcile the manual address snapshot against current authoritative IANA registries and define an owned update/review cadence.
4. Obtain exact-head CI results for the candidate and resolve every failure.
5. Keep production source activation, migrations, deployments and external requests disabled until explicitly authorized.

The Edge Runtime probe uses a local TLS fixture and a dependency-injected validated-IP connector. It does not contact public publishers or exercise production public egress. No production changes, deployments, migrations, source activation or live external source requests are performed by this test addition.
