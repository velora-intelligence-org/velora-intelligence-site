# Deployed Edge Function source drift — 2 January 2027

## Scope and method

Read-only comparison of the deployed Edge Function source returned by Supabase Management API with the corresponding files on repository `main` at base commit `0b68dfd3f1c7d0332fdf44ec3a29a5f1d790fb3c`.

Project: `gecptrxvdjwdtlktmmry` (eu-west-1). No function was invoked, deployed, disabled, or modified. No database write, secret change, schedule change, payment, or external communication was performed.

The Management API returned these deployed function versions and source digests:

| Function | Deployed version | Deployed source SHA-256 |
|---|---:|---|
| `velora-sector-opportunity-source-verifier` | 22 | `da85ce30040b43bcdf8be99ece631b72f93dcee27e80081727f05149b8a50dab` |
| `paystack-webhook` | 18 | `99b0a24a1d26a9a4164bca5a89f64c0f1e7e88b0ea483a3387481c850642ce1f` |
| `velora-referral-revenue-engine` | 2 | `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` |

The digest values identify the deployed bundles as reported by Supabase. They are not a claim that the code was independently built or reproduced.

## Findings

### 1. Opportunity source verifier — deployed v22 is behind repository main

The deployed v22 source does not contain the current repository implementation's imports or markers for:

- `assertScheduledSourceAllowed` source-rights preflight;
- `classifySectorOpportunityCurrentStatus` and current-status evidence classification;
- the compare-and-set conflict result `concurrent_verification_changed`.

The deployed update path only predicates on opportunity ID, organization ID, and `source_verified = false`; it does not predicate on the prior current-status verification/check timestamp state used by the repository implementation.

**Impact:** the deployed verifier does not provide the current main branch's stale-write/CAS protection or current-status classification/source-rights checks. A deployment is not authorized by this report; first stage and test the full function plus dependencies, then obtain independent review and a separately approved release window.

### 2. Referral revenue engine — deployed v2 can mark an unverified receipt as verified

The deployed v2 source accepts a receipt type when a payment reference and HTTPS evidence URL are supplied, then sets:

- `status = "verified"`;
- `verified_at = now()`;
- `verified_by = actor.id`.

The inspected receipt path does not perform a Paystack transaction verification request or validate a provider-signed payment event before writing that verified ledger row. The function's owner authentication proves who submitted the claim; it does not prove that money was received.

**Impact:** records written through this path must not be treated as collected or verified revenue merely because they have a reference and evidence URL. Keep the existing production revenue ledger at zero verified receipts unless independently reconciled against provider-side transaction evidence. The safer repository implementation must remain the release candidate; do not enable or rely on this deployed path.

### 3. Paystack webhook — deployed v18 is not the repository release candidate

The deployed v18 source includes compatibility handling for the legacy `X-Paystack-Signature` header in addition to `Paystack-Signature`. It does perform a Paystack transaction verification request and checks the transaction against the stored order before writing payment state.

The repository implementation is shorter and has a different signature/secret handling contract. This source comparison establishes drift, not that the deployed webhook is currently exploitable or that the repository implementation is ready to deploy. Do not rotate secrets, switch webhook configuration, or deploy based only on this document.

## Required release gates

1. Preserve the production no-change posture while preparing a reproducible, isolated test plan.
2. Review the exact deployed source and current main implementation, including shared dependencies, JWT settings, database RPCs, and secret names.
3. Test webhook valid, invalid, stale, duplicate, mismatched-order, and key-rotation cases against isolated test credentials.
4. Remove the ability to create a verified referral receipt without independent provider-side payment verification; reconcile any historical rows before counting revenue.
5. Test the verifier's current-status, source-rights, stale-write, and two-worker behavior end to end, not only the database CAS primitive.
6. Obtain independent security review and explicit production authorization before any migration, secret change, function deployment, or endpoint activation.

## Decision

**NOT PRODUCTION READY.** This is a read-only drift finding, not a deployment instruction. Keep payment/revenue claims, opportunity verification, application automation, and external side effects fail-closed until the release gates above are met.
