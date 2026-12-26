# Importer Authentication and Database Client Audit

**Audit date:** 2026-12-26  
**Project:** `gecptrxvdjwdtlktmmry`  
**Scope:** Read-only inspection of deployed Edge Function source for authentication wrappers, database client construction, and source-registry/source-run write paths. No writes, deployments, migrations, or source requests were made.

## Executive result

Seven inspected scheduled/health functions use the Supabase Edge Function server wrapper with `auth: "secret:velora_scheduler"` and access the database through `ctx.supabaseAdmin`. This establishes a consistent scheduler-secret gate at the function wrapper and an admin database client in the deployed source code. It does **not** establish that their run rows are immutable attestations: the importer itself still decides what to write, and the registry and run tables remain mutable database objects.

The NOCOPO/OCDS importer is materially different: it verifies a signed-in user's bearer token, uses the public/anon key with that Authorization header, resolves the user's organization membership, and writes through the user-scoped client. It should not be classified as a scheduler/service-role trusted writer.

## Function-by-function source findings

The versions and SHA-256 values below are from the Supabase deployed-function metadata returned during this audit.

| Function | Version | `verify_jwt` | Authentication and DB client observed |
|---|---:|---|---|
| `velora-scheduled-ted-discovery` | 14 | false | `withSupabase({auth:"secret:velora_scheduler"}, ...)`; `ctx.supabaseAdmin`. |
| `velora-scheduled-worldbank-discovery` | 17 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`. |
| `velora-scheduled-remote-work-discovery` | 24 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`. |
| `velora-scheduled-grantsgov-discovery` | 9 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`. |
| `velora-scheduled-ustda-discovery` | 8 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`. |
| `velora-source-registry-health-check` | 8 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`; probes registry URLs and updates health. |
| `velora-global-source-connector-engine` | 5 | false | Same scheduler-secret wrapper; `ctx.supabaseAdmin`; writes the separate global-intake/connector-run tables. |
| `velora-nocopo-ocds-import` | 7 | true | Requires a Bearer session, calls `db.auth.getUser`, resolves membership, creates a client with the anon/publishable key plus the user's Authorization header; no service-role client observed. |

### Deployed source hashes

- TED v14: `94237a5a71c06f53ef65eacdf3153466cfef89734f845ef2e2071669e14955d8`
- World Bank v17: `8ae0063c4e966758e6c9ee2642175e3bbf3c3c33459fc65a6fcb229ecddfe6ea`
- Remote-work v24: `389cbc2656e9c39a48bbd376588690cbede8dfb8213e09c3df3fcb3eb604cfa4`
- Grants.gov v9: `c02840025643feda5a4798516db12464ce4eace78086b0fabf52fba9888e0408`
- USTDA v8: `e311c2c0f857a09e5ffcdd58c84fcdf53098c317c8b266641edec3d240f40180`
- Health check v8: `a514a09452cd98c0dab2c1e06fe0366a9dd2587681b08fc45a60ffeb23d7c5e1`
- Global connector v5: `19d130924e870a8cc2a464b3d7dff4e71435c0e24e46ddcd86b7620fc4b07f5a`
- NOCOPO/OCDS v7: `4e5265bb5ef2d42b5bd3ee29514d7e451a5e84576ab8722186cd9d5e60323b8b`

## Important implementation implications

1. **Scheduler-secret functions are viable candidate trusted writers, with conditions.** Their wrapper enforces the configured scheduler secret and their DB client is admin-scoped. A trusted evidence insert must still happen only after that function performs and validates its own fetch, parse and persistence work. The secret must remain server-side and must not be exposed to clients or logs.
2. **Do not infer trust from `verify_jwt=false` alone.** In these inspected functions the source code explicitly declares the scheduler-secret wrapper. Gateway metadata and source code must both be considered; do not copy this configuration without the wrapper.
3. **NOCOPO/OCDS is user-context, not scheduler-context.** Its importer checks a signed-in user's membership and writes with the anon key plus the user JWT. It can provide user-attributed run telemetry, but should not be granted the same trusted-writer authority as the scheduler functions. If it is ever to produce trusted evidence, route evidence creation through a separately authenticated server-side process after independently validating the fetch result.
4. **Admin access is broad.** `ctx.supabaseAdmin` bypasses ordinary RLS protections. Keep evidence insertion code narrow and server-only, bind to an exact registry ID and organization, validate the approved endpoint and adapter, and prevent arbitrary caller-supplied evidence payloads.
5. **Existing direct registry writes remain a concern.** TED, Grants.gov and USTDA directly update source health/success timestamps; other importers record run telemetry. The lifecycle guard must not rely on those mutable fields.
6. **The global connector engine is a different source family.** It records `velora_source_connector_runs` and updates `velora_global_source_intake`; it is not currently writing the sector-source evidence ledger. Do not conflate its outcomes with sector registry verification.

## Recommended next engineering step

Use the seven scheduler-secret functions as the initial candidate writer set, but do not immediately add a generic RPC. First inspect each complete importer and identify the precise point after:
- response status and content-type checks;
- payload shape/schema validation;
- source-specific parser validation;
- deduplication and successful database persistence;
- run ledger finalization.

Then design a narrow private evidence writer called only from those server-side paths. Evidence should include the function slug and deployed version, source registry UUID, exact endpoint, fetch timestamps, HTTP result, parser/schema result, persisted-record count, content digest, and run correlation ID. The NOCOPO/OCDS importer remains excluded from the trusted-writer set until a server-side attestation path exists.

## Limits

- Source inspection is not a runtime penetration test or proof of secret rotation/configuration.
- The audit did not retrieve or reveal any secret values.
- No secrets, auth settings, database grants, RLS policies, records, Edge Functions, or deployments were changed.
- No claim is made that the current importer runs are fresh or that any source is `live_verified`.
