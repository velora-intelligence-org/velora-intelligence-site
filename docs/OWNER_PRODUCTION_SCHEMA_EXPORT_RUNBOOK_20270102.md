# Owner-Run Production Schema Export Runbook — 2027-01-02

## Purpose

Recover a consistent, schema-only snapshot of production so the team can reconstruct and rehearse the actual PostgreSQL 17.12 schema before proposing any remediation. This runbook is deliberately read-only against production.

Target Supabase project: `gecptrxvdjwdtlktmmry` (region `eu-west-1`).

## Security boundary

- Run only from an owner-controlled, trusted workstation or CI runner with approved Supabase project access.
- Do not paste Supabase Personal Access Tokens, database passwords, connection strings, JWT secrets, OAuth secrets, or service-role keys into chat, GitHub issues, pull requests, or logs.
- Store the raw schema export in encrypted, access-restricted storage. Schema files can disclose internal function logic, policy logic, object names, and security design even though they contain no table rows.
- Do not commit the raw production schema dump to a public repository. If the repository is private, still use a restricted artifact location and review its access list before sharing.
- Do not run any migration repair, migration push, migration pull, apply migration, SQL DDL, function invocation, or configuration update as part of this procedure.
- This procedure does not authorize production remediation or a deployment.

## 1. Prepare a clean workspace

Use a fresh checkout of the repository at the exact main commit being reconciled. Record the commit SHA before starting.

Install a current Supabase CLI version and a Docker-compatible runtime. The Supabase CLI uses a containerized `pg_dump` for its database dump command. Verify versions:

```bash
git rev-parse HEAD
supabase --version
docker version
```

Use a clean, dedicated directory for artifacts. Do not overwrite a previous export.

## 2. Authenticate and link the exact project

Authenticate interactively so the token is stored by the CLI locally:

```bash
supabase login
supabase link --project-ref gecptrxvdjwdtlktmmry
```

The link command may prompt for the database password. Enter it only in the CLI prompt; do not place it in shell history or command arguments.

Before any export, verify the target project reference in the CLI output and in the Supabase Dashboard. If there is any mismatch, stop.

## 3. Capture the live migration ledger (read-only)

Capture the CLI's remote/local migration comparison:

```bash
supabase migration list --remote | tee migration-list-remote.txt
```

Also capture the project migration list through the Supabase Dashboard/API if available, preserving the exact UTC version values and migration names. Compare this output with the existing 154-entry ledger snapshot and record the UTC timestamp.

Do not use `supabase migration repair`. Do not mark any version applied or reverted.

## 4. Export the remote schema without rows

Run the standard Supabase schema dump:

```bash
supabase db dump --remote > production-schema.sql
```

The CLI documentation states that `db dump` runs `pg_dump` with Supabase-specific exclusions for platform-managed schemas and extension-created schemas. Its default dump contains no table data and no custom roles. The command prints its resolved target to stderr and does not ask for confirmation; check that target line carefully.

For a per-object schema tree, if the project is using the `pg-delta` diff engine, also run:

```bash
supabase db schema declarative generate --remote
```

This writes object-level SQL under `supabase/schemas/` and does not create a migration or alter remote migration history. This command requires `pg-delta`; it is unavailable on the legacy `migra` engine. Check `supabase/config.toml` and environment overrides first. Do not switch diff engines as part of this export.

If the declarative export is unavailable, keep the standard schema dump as the primary artifact. Do not substitute `supabase db pull --remote`: that command creates a migration baseline and can offer to write to the remote migration history. Do not accept any prompt to mutate remote migration history.

## 5. Record environment metadata (read-only)

From the Dashboard and read-only catalog queries, record:
- Project reference, region, PostgreSQL version, and export timestamp (UTC).
- Exact migration ledger versions and names.
- Installed extensions and versions.
- Custom schemas and object counts.
- Tables, columns, primary/foreign/unique/check constraints, indexes, views, materialized views.
- RLS enabled/forced flags, policy definitions, table/sequence/function grants, and default privileges.
- Function signatures, language, owner, SECURITY DEFINER/INVOKER setting, ACL, and definitions.
- Triggers and trigger-function dependencies.
- Publications and replication-related objects, if any.
- Storage bucket metadata and object policies only if separately authorized; the standard schema dump does not contain storage bucket rows.
- pg_cron job definitions and Vault configuration only through separately authorized, secret-safe metadata procedures. Do not export secret values.

The standard dump excludes Supabase-managed schemas such as `auth` and `storage`, and may not capture platform configuration, secrets, Edge Function source, storage bucket rows, or every extension-managed object. Inventory those separately without exporting secrets or user data. Do not assume one SQL dump is a complete backup of the entire Supabase platform project.

## 6. Verify and seal the artifact

Record file size and SHA-256 hashes:

```bash
wc -c production-schema.sql
sha256sum production-schema.sql migration-list-remote.txt
```

If a declarative schema tree was generated, hash a deterministic archive of that tree and preserve the archive's file listing. Do not modify generated files before hashing.

Keep the following provenance record alongside the protected artifact:
- repository commit SHA;
- Supabase CLI version and Docker version;
- project ref and region;
- exact export UTC time;
- migration ledger output and latest version;
- schema dump SHA-256 and byte count;
- declarative export SHA-256 (if generated);
- operator identity/role and approval reference;
- confirmation that no data dump or secrets were included.

## 7. Deliver for engineering reconciliation

Do not upload raw schema artifacts to a public GitHub PR. Transfer them through an approved restricted channel to the designated engineering/security reviewers. The review team can then compare the production schema with:
1. all 154 live ledger entries and their original SQL bodies/checksums;
2. the current-main 62 migration files;
3. the historical 28-file migration tree recovered from commit `f151cc7bd40ae28aa0263a0a882a204b6d165d11`;
4. the exact 13 filename-name matches and 4 exact timestamp matches documented in `docs/PRODUCTION_SECURITY_RECHECK_20270102.md`.

The engineering team must reconstruct and rehearse the complete, ordered migration history on disposable PostgreSQL 17.12 with compatible Supabase roles/extensions before proposing any production change.

## 8. Stop conditions

Stop and preserve the logs without proceeding if:
- the CLI resolves to a different project;
- the project cannot be authenticated without sharing credentials;
- the command requests a migration-history change, schema push, reset, or DDL;
- the export attempts to include table rows or secrets;
- the output omits required schemas or catalog objects without a documented explanation;
- the export is incomplete, non-repeatable, or has inconsistent ledger timestamps.

## Official references

- [Supabase CLI: db dump](https://supabase.com/docs/reference/cli/supabase-db-dump)
- [Supabase CLI workflows: move an existing project to local development](https://supabase.com/docs/guides/local-development/cli-workflows)
- [Declarative database schemas](https://supabase.com/docs/guides/local-development/declarative-database-schemas)
- [Supabase CLI: migration repair](https://supabase.com/docs/reference/cli/supabase-migration-repair) — reference only; do not run during this procedure.

## Release gate

**No production migration or permission remediation is authorized by this runbook.** The export is a prerequisite for source-of-truth reconstruction, PostgreSQL 17.12 rehearsal, independent security review, rollback rehearsal, and a separate explicit production authorization.
