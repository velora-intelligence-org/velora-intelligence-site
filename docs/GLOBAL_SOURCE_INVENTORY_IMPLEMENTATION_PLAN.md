# Global source inventory implementation plan and audit snapshot

Audit date: 2026-12-26  
Scope: existing Supabase workspace source registry and platform-account registry.  
Change status: proposed repository migration and dashboard only; no database migration or production write was executed.

## Executive result

Velora already has a source registry and run ledger. This proposal extends that architecture rather than creating a second source inventory.

| Dimension | Observed |
|---|---:|
| Registered source records | 91 |
| Healthy source records (health status only) | 38 |
| Enabled and healthy source records | 12 |
| Degraded | 15 |
| Disabled | 21 |
| Authentication required | 9 |
| Not tested | 8 |
| Source records with country codes | 17 |
| Records marked global | 9 |
| Records with unspecified geography | 64 |
| Distinct internal sector labels | 17 |
| Platform accounts | 25 |
| Connected platform accounts | 1 |
| Disconnected platform accounts | 24 |
| Source-run history rows | 6,450 |

A healthy status is only a source health-check classification. It is not proof that a usable opportunity was ingested, validated, or is current. Enabled AND healthy is the stricter current operational count. Platform account connectivity is separate from source adapter health.

## Existing source examples

| Source | Sector label | Country scope | Access mode |
|---|---|---|---|
| CanadaBuys federal tender opportunities | public_sector | CA | public_no_key |
| South Africa National Treasury eTenders OCDS API | public_sector | ZA | public_no_key |
| UK Contracts Finder OCDS Search API | public_sector | GB | public_no_key |
| UK Find a Tender OCDS Release Package API | public_sector | GB | public_no_key |
| Kaduna State KADPPA OC4IDS Infrastructure Projects | construction | NG | public_no_key |
| Taraba State e-Procurement OCDS 2026 Release Package | public_sector | NG | public_no_key |
| Grants.gov Applicant Search API | public_sector | unspecified | public_no_key |
| FreeTender global public tenders JSON Feed | public_sector | global | public_no_key |
| Himalayas | technology | unspecified | public_no_key |
| Jobicy | technology | unspecified | public_no_key |

These are enabled/healthy registry examples, not independent proof of current data quality, licence scope, or successful opportunity ingestion.

## Existing schema to reuse

- public.sector_source_registry: source identity, sector, URL, access mode, enabled flag, health, last check/success, geographic scope, ISO alpha-2 country codes, languages, rights status, permitted fields, refresh interval and rate-limit policy.
- public.sector_source_runs: per-source run ledger with status, idempotency key, attempts, fetched/candidate/inserted/duplicate/rejected/error counts, timestamps and retry information.
- public.velora_platform_account_registry: platform account identity, category, country scope, official/account URLs, connection method/status, scopes and connection timestamps.
- public.velora_platform_connection_events: connection lifecycle event history.

No parallel source table is proposed.

## Proposed additive metadata

The draft migration adds fields to sector_source_registry:
- platform_family: extensible platform family.
- acquisition_channel: API, open data, OCDS, RSS/Atom, permitted portal, webhook, opt-in email, partner route, human-reviewed import or portal handoff.
- isic_section_codes: zero or more ISIC Rev.4 codes A-U; retain the original sector value.
- country_area_m49_codes: UN M49 country/area codes, distinct from existing ISO alpha-2 country_codes.
- official_documentation_url: canonical technical documentation.
- source_lifecycle_state: discovered, policy_review, documented, approved_for_integration, sandbox_tested, live_verified, degraded, blocked or retired.
- policy_reviewed_at, adapter_version, freshness_sla_hours, last_record_seen_at.

The migration includes positive freshness-SLA and valid ISIC-section checks plus indexes. It is deliberately not applied in this PR. Before production application, review migration history, constraints, grants, RLS policies, trigger behaviour and application compatibility. Keep secrets out of this table.

## Status semantics

- Directory-only / discovered: source identified; no policy or connector claim.
- Policy review / documented: official route and terms are being assessed or documented.
- Approved for integration: permitted route, scope and accountable owner recorded.
- Sandbox tested: adapter passes contract, pagination, rate-limit, security and provenance tests outside production.
- Live verified: deployed adapter successfully fetches and persists source records with provenance; a health check alone is insufficient.
- Degraded / blocked / retired: visible operational states with reasons; never silently counted as live.

A connected platform account does not imply a live source adapter. A healthy adapter does not prove its opportunities are eligible, open, accurate or submitted.

## Dashboard acceptance requirements

The current HTML dashboard is a dated audit snapshot, not a live data browser. A production-connected version must query the authenticated workspace server-side and show:
1. source counts by health, enabled state and lifecycle;
2. country/area counts by M49 and ISO identifiers, with gaps visible;
3. ISIC sections and specialist tags by source and ingested opportunity;
4. platform family and account connection state;
5. acquisition channels and policy state;
6. last successful run, last record seen, freshness SLA and error/rejection counts;
7. opportunity verification and deadline states independently of source health;
8. workspace isolation and RLS tests.

Do not show fabricated country totals, platform totals or global coverage percentages from taxonomy counts.

## Verification and safety

- Read-only Supabase schema and count queries were used for this audit.
- The migration was not run.
- No source was enabled, disabled, reclassified, or connected.
- No API credentials, OAuth tokens or secrets were read or copied.
- No opportunity records, account records or source-run rows were modified.
- No production deployment occurred.

## Next engineering gates

1. Review the additive migration against migration history and existing constraints/policies.
2. Add automated SQL tests for lifecycle states, ISIC codes, freshness SLA and RLS isolation.
3. Build a server-side authenticated query/RPC for the dashboard; never expose service-role credentials in browser code.
4. Backfill source metadata only from reviewed evidence. Leave unknown platform, channel, M49 and ISIC fields empty until confirmed.
5. Verify successful ingestion before setting live_verified.
