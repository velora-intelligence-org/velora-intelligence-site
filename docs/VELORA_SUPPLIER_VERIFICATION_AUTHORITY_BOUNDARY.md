# Supplier verification authority boundary

## Live schema findings (read-only audit, 2026-12-28)

- `supplier_directory` and `supplier_document_records` both have RLS enabled.
- Their current UPDATE policies authorize any authenticated member of the organisation; neither policy restricts verification-status changes to owner/admin roles.
- `supplier_directory.verification_status` supports `unverified`, `evidence_received`, `verified`, and `rejected`.
- `supplier_document_records.review_status` supports `pending`, `under_review`, `verified`, `rejected`, and `expired`.
- Supplier documents have an organisation/supplier-scoped evidence path and an audit activity trigger, but the table has no dedicated reviewer identity/timestamp fields.
- The workspace currently has 5 supplier directory records, all `evidence_received`, 0 marked verified, and 0 supplier document records.

## Immediate UI containment

The Supplier Sourcing & Quotes screen no longer offers direct status mutation controls. It shows stored statuses as claims and labels reviewer authority as unavailable. Document upload remains available and new records remain pending review. Private evidence access remains signed-URL based.

This is a UI containment only. It does not prevent a member from calling the exposed table update endpoint directly. Therefore neither existing supplier nor document status may be used as authoritative tender-readiness evidence until database-side enforcement is deployed.

## Required database remediation before trusted qualification

1. Restrict verification/review status transitions to an explicitly authorized organisation reviewer (at minimum owner/admin) using database-side enforcement, not a client-side confirmation.
2. Add reviewer identity and review timestamp metadata, and write them atomically with each privileged status transition.
3. Prevent ordinary members from changing reviewer metadata or promoting records to `verified`/ `rejected`.
4. Ensure supplier-document evidence paths remain scoped to the same organisation and supplier, and ensure document status cannot be promoted without a recorded evidence object.
5. Add pgTAP tests for member-denied / owner-admin-allowed transitions, cross-organisation isolation, immutable reviewer metadata, and expiry handling.
6. Update the tender-readiness evaluator to require trusted supplier verification and each tender-required document to be verified, in-date, and linked to the correct supplier. Missing requirements must remain blockers.

## Release boundary

No production SQL, policies, records, storage objects, schedules, or deployments were changed by this UI containment. The Supabase CLI is not installed in the current execution environment, so no migration was generated or applied here. A database migration must be created and reviewed in the repository before any production rollout.

## Additional deployed privilege and evidence-integrity findings (read-only audit, 2026-12-30)

The production catalog was rechecked using effective PostgreSQL privilege tests, not only policy inspection:

- `anon` has effective `TRUNCATE` and `TRIGGER` privileges on both `public.supplier_directory` and `public.supplier_document_records`; it has no effective `UPDATE` privilege on either table.
- `authenticated` has effective `TRUNCATE`, `TRIGGER`, and `UPDATE` privileges on both tables.
- The supplier directory UPDATE policy allows any organisation member; the supplier-document UPDATE policy also checks only membership and supplier/org association.
- Any organisation member can delete supplier-document rows under the deployed DELETE policy.
- The `supplier-evidence` Storage policies permit an organisation member to UPDATE or DELETE objects in that organisation's folder. Evidence can therefore be replaced or removed after a review unless storage access is bound to immutable document versions and reviewer decisions.
- The only supplier-document trigger found is the generic activity-capture trigger; it does not provide reviewer authority, immutable evidence binding, or self-approval protection.

These effective TRUNCATE grants are a separate issue from RLS: row-level policies do not constrain TRUNCATE. Treat anonymous TRUNCATE on both supplier tables as an urgent privilege exposure requiring independent security review and a canonical forward migration. Do not attempt ad hoc production SQL or infer that UI containment addresses this.

The remediation design must include:
1. Explicitly revoke unnecessary TRUNCATE and TRIGGER privileges from `anon` and `authenticated`, then grant only the narrowly required table privileges.
2. Revoke ordinary member UPDATE access to reviewer-controlled columns and restrict reviewer transitions to a database-enforced reviewer authority.
3. Remove member DELETE authority over reviewed document records; use append-only review events and controlled retention/deletion.
4. Prevent replacement/deletion of evidence objects referenced by a review, using immutable version/hash binding and restrictive Storage policies.
5. Test effective privileges (`has_table_privilege`) for anon, authenticated, service_role and reviewer roles; test direct SQL/API denial, cross-org denial, stale/replaced evidence denial, replay denial and reviewer success.
6. Inspect ownership, inherited role memberships, default privileges, all table grants, triggers, RLS policies, storage policies and migration history before writing a forward migration.

No production changes were made. Current production counts remain five supplier records, zero supplier-document records and zero supplier-evidence objects; no existing verified evidence should be grandfathered.
