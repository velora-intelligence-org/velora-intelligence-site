# Recovered deployed Edge Function source archive — 2026-12-31

This directory preserves source returned by the Supabase Management API for deployed functions that had no matching directory in the repository at the time of the read-only inventory.

**Purpose:** source recovery and forensic comparison only. These files are not deployable release candidates and must not be copied into `supabase/functions/` or deployed without review.

## Scope

- Supabase project: `gecptrxvdjwdtlktmmry`
- Retrieval date: 2026-12-31
- 22 deployed-only functions retrieved from the live project.
- Each `index.ts` is archived as returned by the function-source API. The deployed version, JWT setting and API-reported source fingerprint are recorded in the inventory below.
- No deployed function, secret, database object, scheduler or production setting was changed.

## Required next steps

1. Compare each archived source to its intended repository implementation and current security policy.
2. Identify functions with hard-coded owner, organization, origin, callback or provider assumptions.
3. Reconcile each deployed version with migration provenance, database dependencies, cron callers, secrets and frontend call sites.
4. Add maintainable source under `supabase/functions/` only after semantic/security review and tests.
5. Deploy only individually approved functions with exact-head checks and post-deployment smoke tests. Do not bulk deploy this archive.

## Inventory

| Function | Deployed version | verify_jwt | API-reported source SHA-256 |
|---|---:|:---:|---|
| `commerce-operations` | 7 | true | `00e64dc2029be0b370e719f0a5ee12c15e1d97c37a976b763a1dbd7f742ea315` |
| `paystack-verify-` | 9 | true | `34675eb7ad2a883e3b1ac1b160e06bfdaf9a4b3ce78e15a52507fa834ac3466e` |
| `scheduled-opportunity-discovery` | 11 | false | `49a8dbafbdd491520f9dd588797ffe26a788fb175839897cac72d3289f876730` |
| `velora-agent-` | 13 | true | `0a04546d01a6126f52ba1daebb8ee9d4a2c2b4adf71c8909b9ddbcd37cebcdb8` |
| `velora-canadabuys-csv-connector` | 5 | false | `be056e9cd859183051592dd5fd984b9c42cfadcff3636d429614993b1bb74aa6` |
| `velora-capture-portal-questions` | 3 | true | `0dd6de9ec301c403127889b7d06ca60c4fea5b6f9b83be4d8d3e31b423fbc363` |
| `velora-global-source-connector-engine` | 5 | false | `19d130924e870a8cc2a464b3d7dff4e71435c0e24e46ddcd86b7620fc4b07f5a` |
| `velora-grantsgov-eligibility-retry` | 1 | false | `614ddcdee5da470e337e562c5b014752230e12b8e7f5a408266d662a0f4e149e` |
| `velora-grantsgov-status-reconciler` | 6 | false | `caf9ef4308a95d664faca63c78e861ebba0b47adceeff355d144fcf0ea868e16` |
| `velora-nigeria-open-contracting-discovery` | 12 | false | `12ee642f2a7438d42e06fef641a904da046ccadf4f450824af84e61c1ea84a63` |
| `velora-nocopo-ocds-import` | 7 | true | `4e5265bb5ef2d42b5bd3ee29514d7e451a5e84576ab8722186cd9d5e60323b8b` |
| `velora-platform-connection` | 2 | false | `f0aac9f5de5b81ddcdfc56f41f272c70a397de074a75ec32a25391c46d337161` |
| `velora-portal-handoff` | 4 | true | `4e569c3056383f897674eff6ea144992b8f8e0b100afc658bae8fcdca1689d1f` |
| `velora-proposal-generator` | 4 | false | `217cd31018b445cf8ca1cc648c33c49320b96848f551f537304a688d1db66f20` |
| `velora-referral-revenue-engine` | 2 | false | `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` |
| `velora-route-finder` | 2 | false | `d1e4b40c9e461781d8a55d3b6e9a4ac8425ea39c6caf56a7ea0079b73f446e99` |
| `velora-scheduled-freetender-discovery` | 6 | false | `d5f02df1364f03a089b5b46edd6c2ed25926410d162c0546071edfe0dd85be42` |
| `velora-shopify-sync` | 3 | true | `0017fa3fd08410754e12bf726389bad18ca4d7a951c99f3880eee2aec665be2e` |
| `velora-source-shape-inspector` | 9 | true | `e33b802390471f759b4dd700f41c86521cf20e66ba914f26c409314a5cdb9ca3` |
| `velora-south-africa-etenders-discovery` | 2 | false | `683801c9ab4fdb00fb091c7e014c91d941f70580ecaf9dff60b43442d7fceba9` |
| `velora-taraba-ocds-import` | 7 | true | `539c599afd521d853a9776a3c7c3ff180bcb1f6cb2953463545e9333fcb6e901` |
| `velora-uk-procurement-discovery` | 2 | false | `cb6a0252affd697d02ca3ab5eaee7aeab4e28018c55d6dcbfc7c06c17914c005` |

