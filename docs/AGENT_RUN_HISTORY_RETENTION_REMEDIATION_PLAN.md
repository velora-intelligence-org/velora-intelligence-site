# Agent run-history retention and privacy remediation plan

**Status:** operational plan only. No production data, policy, migration, backup, or retention setting is changed by this document.

## Known production exposure

The 2027-01-02 read-only audit found 25 rows in `public.agent_runs`. All 25 had a non-empty `task` value and a non-NULL `output` value. Production still had the broad organization-member SELECT policy at that time. The creator-scoped policy and the metadata-only writer are present in repository history but have not been deployed to production.

Treat these findings as a dated audit snapshot, not a live count. Re-query production read-only immediately before any remediation.

## Required order of operations

1. **Contain future collection first.** Deploy only through the normal reviewed release process. Verify the production writer stores a generic private-run label and NULL output, and verify the history reader selects metadata fields only. Do not enable new prompt/output persistence.
2. **Constrain access.** Apply the reviewed creator-scoped RLS migration through the approved production migration process. Verify with two real authenticated test identities in a disposable/staging environment first, then run production catalog checks for RLS, policies, grants, table ownership, and function access. Confirm that one member cannot read another member's rows and that non-members cannot read rows.
3. **Preserve evidence before cleanup.** Before modifying historical rows, obtain an approved, encrypted, access-restricted backup or export. Record the backup identifier, timestamp, row count, checksum, storage location, retention expiry, and restore-test result in the change record. Do not place task/output contents in tickets, logs, pull requests, or ordinary audit comments.
4. **Determine retention authority.** Establish the applicable privacy notice, contractual/legal retention requirements, user deletion requests, incident/legal holds, and the minimum operational need for each field. A technical implementation must not invent a retention period or assume that all rows can be deleted.
5. **Choose the least-retentive approved action.** Options may include deleting expired records, nulling historical `task` and `output` while retaining minimal run metadata, or retaining a restricted encrypted archive for a documented period. Select only after the retention owner approves the exact scope and period.
6. **Test the exact remediation.** Use a disposable PostgreSQL 17 fixture with representative rows. Assert row counts, metadata preservation, task/output removal where approved, RLS behavior, rollback behavior, and that no application/API path can re-expose removed content.
7. **Execute as a separately approved change.** Require a reviewed forward-only migration or controlled, auditable data operation, a verified backup, a restore procedure, a named operator, and a rollback/stop condition. Do not combine historical data cleanup with an unrelated schema deployment.
8. **Verify and close.** Re-query counts and policy definitions, test access with two users, confirm application responses and logs contain no historical content, and record the evidence without copying private content.

## Stop conditions

Stop without modifying historical rows if the backup cannot be restored, retention authority is unclear, a legal/incident hold is unresolved, the affected row set changes unexpectedly, RLS or grants differ from the reviewed baseline, or the remediation would affect unrelated tenants.

## Explicit prohibitions

- Do not backfill historical prompts or outputs into any attestation or trusted evidence table.
- Do not copy private task/output values into GitHub, logs, analytics, support tickets, or test fixtures.
- Do not perform a production delete, redact, truncate, policy change, or migration solely because this plan exists.
- Do not treat a successful CI test as proof that production has been remediated.
- Do not claim completion until production access and retention outcomes are independently verified.

## Completion evidence

A remediation is complete only when the change record contains: approved retention basis and scope; verified backup and restore evidence; exact migration/data-operation revision; independent review; production execution record; post-change row counts; RLS/grant verification; two-user access-test evidence; and confirmation that application responses no longer expose private historical content.
