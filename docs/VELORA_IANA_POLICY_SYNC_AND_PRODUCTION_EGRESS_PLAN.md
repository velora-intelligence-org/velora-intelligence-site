# IANA destination-policy synchronization and production verification plan

## Authoritative inputs

Use the IANA-maintained machine-readable registries, not copied mirrors:

- IPv4 special-purpose registry CSV: https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry-1.csv
- IPv6 special-purpose registry CSV: https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry-1.csv
- IPv6 global-unicast assignment CSV: https://www.iana.org/assignments/ipv6-unicast-address-assignments/ipv6-unicast-address-assignments-1.csv
- Registry directory: https://www.iana.org/numbers/registries

The IPv4 special-purpose registry reports an update date of 2026-12-08. The IPv6 global-unicast assignment registry reports 2025-10-10; the top-level IPv6 address-space registry reports 2025-10-23. The current code comments should be treated as snapshot metadata, not proof that the policy is synchronized.

## Required synchronization design

1. Add a scheduled CI drift check (weekly, plus manual dispatch) that downloads the three CSV files directly from IANA over HTTPS.
2. Parse CSV using a standards-compliant parser and validate required columns, registry metadata, CIDR syntax, duplicate prefixes and overlapping-prefix behavior.
3. Compare the live registry rows with versioned repository snapshots. Do not silently rewrite the runtime allow/deny policy from remote data.
4. Fail CI and open/update a review task when registry content changes. A maintainer must inspect additions, removals, reachability flags and overlapping prefixes, then commit reviewed snapshot and policy changes.
5. Add fixture tests for nested prefixes, IANA Global Reachable values, IPv6 allocation reservations, malformed CSV and upstream schema changes.
6. Record source URLs, retrieval timestamp, registry Last Updated values, content hashes, reviewer and policy commit in the generated review report.
7. Keep conservative exclusions for private, loopback, link-local, shared, documentation, multicast, transition and other non-public destinations even if a registry entry has nuanced reachability flags. The policy must remain an SSRF-specific destination policy, not a naive copy of IANA's Global Reachable column.

## Review findings from current policy

- The IPv4 and IPv6 special-purpose registries are separate sources and must both be monitored.
- The IPv6 global-unicast assignment registry is a third distinct source; address space within 2000::/3 that is not listed is reserved for future allocation.
- IANA explicitly cautions that special-purpose prefixes are not guaranteed routable in every local or global context. A positive IANA reachability flag is not sufficient to permit outbound access.
- The policy's current manually maintained arrays must not be replaced automatically by a registry feed without security review of CIDR containment and transition/translation edge cases.

## Production resolver and egress verification

Production verification is a separate, explicitly authorized activity. Before any production request, obtain written approval for a narrow test hostname, controlled destination IP, allowed port, request method/path, time window, request budget, logging and rollback/stop condition. Confirm the actual Supabase Edge Runtime's resolver behavior for A and AAAA records, all-answer validation, numeric-IP socket destination, TLS SNI/certificate hostname, redirect non-following, egress policy and timeout/cleanup behavior. Use a controlled endpoint owned by Velora or an approved test operator; do not probe arbitrary public hosts or production source providers.

Until that authorization and independent security review exist, do not run production egress probes, activate the connector, deploy, or change production source configuration.

## Current implementation status

The engineering branch `feat/iana-registry-drift-monitor` adds a weekly/manual GitHub Actions check that fetches these three IANA pages and CSVs, validates required headers, CIDR syntax, duplicate prefixes and row shape, records SHA-256 digests, and fails when a registry Last Updated date changes. The check never writes to the runtime destination policy. Fixture tests cover quoted multiline CSV, multiple prefixes in one field, duplicate/malformed prefixes, IPv4/IPv6 family bounds, and schema drift.

Important limitation: the initial monitor pins registry Last Updated dates and reports content hashes, but does not yet compare those hashes to a committed digest baseline. A content-only change without a Last Updated change will be visible in the run report but will not independently fail the check. After the first successful authoritative fetch, commit reviewed digest baselines and make digest mismatch a review-required failure. This implementation is not a complete replacement for the planned snapshot review process.

Production resolver/egress verification remains unperformed and requires explicit authorization plus independent security review.