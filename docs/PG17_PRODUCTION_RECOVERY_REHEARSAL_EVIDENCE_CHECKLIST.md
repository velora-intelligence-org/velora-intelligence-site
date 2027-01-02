# PostgreSQL 17 production recovery rehearsal evidence checklist

**Status:** Procedure only — no production export or rehearsal has been completed by this document.  
**Reference environment:** Supabase project `gecptrxvdjwdtlktmmry`, PostgreSQL `17.12.0.002`.  
**Observed migration ledger snapshot (2027-01-02):** 154 entries; latest recorded version `20261225002058`.  
**Repository reference:** `main` at the commit used to create this checklist.  
**Safety boundary:** This procedure is not authorization to export production data, restore production data, apply migrations to production, deploy functions, rotate secrets, or enable workers.

## 1. Required inputs — all must be immutable and attributable

Create a release-evidence directory for one rehearsal attempt. Store it in an access-controlled location with encryption at rest and access logging. Do not commit database exports or evidence containing secrets to Git.

Required inputs:

1. **Production schema-only snapshot:** generated through an owner-approved secure database access path from one recorded database snapshot time. Exclude application rows, auth identities, storage object contents, Vault values, credentials, API keys, JWTs, and personal data. Review the export before sharing it with the rehearsal runner.
2. **Migration ledger export:** exact ordered rows from the same snapshot, including version, name, and any available statement/checksum metadata. Record query/export method and snapshot time. A count or latest version alone is insufficient.
3. **Migration source manifest:** exact repository commit SHA, ordered migration paths, file SHA-256 digests, and classification of every SQL artifact. Include only files proven to be migrations for this database history. Do not include setup scripts, consolidated schema dumps, tests, rollback scripts, recovered function definitions, or legacy SQL merely because they end in `.sql`.
4. **Historical reconciliation map:** each applied ledger version must map to its original migration source and digest, or be explicitly marked unresolved with evidence and owner. Descriptive filename similarity is not proof of equivalence.
5. **Runtime contract:** PostgreSQL exact major/minor/patch, Supabase-required roles, extensions and versions, schemas, auth/storage dependencies, locale/collation settings, and relevant server settings. Record values; do not copy production secrets.
6. **Test and policy manifest:** expected tables, columns, constraints, indexes, triggers, routines, grants/default privileges, RLS and FORCE RLS flags, policies, sequences, storage policies, and security assertions required by the release.

If any input is unavailable, incomplete, from a different snapshot, or cannot be authenticated, mark the rehearsal **BLOCKED**. Do not infer missing definitions from table counts, repository filenames, generated schema files, or a different environment.

## 2. Snapshot identity and chain of custody

Record these fields in a machine-readable manifest and a human-readable report:

- rehearsal ID and UTC start/end times;
- production project reference (identifier only) and database engine version;
- exact snapshot timestamp and export tool/version/command;
- migration ledger row count, ordered version list, and SHA-256 of the canonical ledger export;
- schema-only archive SHA-256 and byte size;
- repository URL, commit SHA, tree SHA, and migration manifest SHA-256;
- operator identity/role, access approval reference, storage location classification, and access log reference;
- exclusions and any redaction performed;
- signatures or trusted attestations for the manifest and artifacts, where available.

Never place connection strings, passwords, tokens, private keys, or secret values in the manifest or logs.

## 3. Disposable PostgreSQL 17.12 rehearsal

Use an isolated, disposable PostgreSQL 17.12-compatible environment. It must not share credentials, network access, storage, or write permissions with production.

1. Verify the schema archive and every manifest digest before restore.
2. Restore the schema-only snapshot into a clean disposable database using the documented restore procedure.
3. Verify baseline object inventory and security state against the snapshot manifest before applying anything.
4. Reconcile the 154-row observed migration ledger (or the newly captured same-snapshot ledger) with the exact historical source manifest. Do not replay a migration whose applied state or original contents are unresolved.
5. Apply only the explicitly ordered, verified post-baseline migrations to the disposable database. Record each command, exit code, duration, migration version, source digest, and resulting ledger row.
6. Stop on the first error. Do not skip, reorder, edit, or manually mark a migration as applied to force progress.
7. Run the repository's clean-install fixture separately, from the same commit and dependency lockfiles.
8. Compare the upgraded snapshot and clean-install schema. Differences must be classified as intentional, data-dependent, extension/runtime-dependent, or unexplained. Unexplained differences block release.
9. Repeat the restore and upgrade from the same immutable inputs to prove reproducibility. The second run must yield the same normalized schema/security manifest and migration ledger result.

## 4. Required security and behavioral assertions

At minimum, test the following against the upgraded disposable database and record exact SQL/test identifiers and results:

- **Roles and grants:** no unintended API-role privileges, including TRUNCATE/TRIGGER/REFERENCES or EXECUTE on sensitive routines; validate object grants and default privileges.
- **RLS:** RLS and FORCE RLS state; policy predicates; owner, member, non-member, creator, and cross-creator isolation; anon/authenticated/service-role behavior.
- **SECURITY DEFINER routines:** owner, fixed search path, EXECUTE grants, input validation, tenant scoping, and privilege escalation resistance.
- **Source-run accounting:** lease ownership, heartbeat, compare-and-set finalization, stale-run reconciliation, retry behavior, and immutability after reconciliation.
- **Provider authorization:** issuer trust, signed/versioned evidence or immutable evidence-package digest, provider/account identity, exact host/method/path/operation/environment scope, adapter build and test digests, expiry/revocation, and claim-time binding. An append-only row or arbitrary JSON evidence is not proof of provider permission.
- **Revenue and receipts:** only independently verified payment-provider events can produce verified revenue; user-entered references/evidence URLs are not payment verification.
- **Application submissions:** route/adapter/provider authorization, user standing opt-in, exact scope, human-required legal declarations/signatures/consent, duplicate prevention, uncertain-send reconciliation, and immutable provider receipt evidence.
- **Storage:** bucket privacy, object policies, upload limits, path ownership, and signed URL behavior. Do not copy production objects into the fixture.
- **Secrets:** verify only secret names/configuration references and expected presence in the fixture; never copy or print secret values.

## 5. Edge Function compatibility and release manifest

For each function proposed for release, record:

- repository commit and exact source file list/digests;
- deterministic build/runtime inputs and pinned Deno/Edge Runtime compatibility;
- deployed function name, current version, current bundle digest, JWT verification setting;
- required migration versions and database objects/ACLs;
- configuration/secret names and version identifiers only;
- exact contract/unit/integration test run IDs;
- rollback artifact digest and tested rollback procedure.

Run the function contract suite against the upgraded disposable database and pinned runtime. A passing TypeScript check or unit test alone does not prove deployed compatibility. Do not compare Git blob SHA values directly with deployed bundle SHA-256 values.

## 6. Evidence package and acceptance criteria

The rehearsal is **PASS** only when the package contains all of the following:

- authenticated, same-snapshot schema archive and migration ledger;
- complete migration source/checksum crosswalk with no unresolved applied migration;
- two reproducible PostgreSQL 17.12 restore-and-upgrade runs;
- successful clean-install comparison and explained schema/security diffs;
- passing grants, RLS, routine, source-run, provider-authorization, revenue, submission, and storage assertions;
- function/runtime contract results for every release candidate;
- independent security review of the exact migration and function commit set;
- rollback/recovery rehearsal evidence and named release owner;
- signed or otherwise integrity-protected final manifest and report.

A skipped test, missing staging credential, timeout, incomplete catalog query, unresolved migration, unverified function source, or unreviewed security boundary is **NOT PASS**. Record it as BLOCKED or INCOMPLETE; never convert it to success by inference.

## 7. Current known blockers at the reference snapshot

The 2027-01-02 repository/production assessment recorded:

- production migration ledger: 154 entries, latest `20261225002058`;
- repository migration filenames and production ledger do not form a proven one-to-one mapping;
- the exact original source for many applied production migrations has not been recovered;
- the available inventory is not a complete schema-only export and does not contain every function body, grant, default privilege, policy, index, sequence, or storage definition;
- several current-main migrations are absent from the observed production ledger;
- production source-run lease/heartbeat columns and provider-attestation tables were not present in the observed inventory;
- deployed Edge Functions have material source drift from current `main`.

These are evidence gaps, not permission to replay current migrations selectively. Re-capture the live state before any future rehearsal because the reference snapshot is time-bound.

## 8. Explicit non-actions

This checklist does not authorize or perform production SQL writes, migration replay, restore, function deployment, secret changes, scheduler changes, payment tests, external provider traffic, email/outreach, application submissions, or automation activation. All remain separately gated by owner authorization, provider rules, tested recovery, and independent review.
