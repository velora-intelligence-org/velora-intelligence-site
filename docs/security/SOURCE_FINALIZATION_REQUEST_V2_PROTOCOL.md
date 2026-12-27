# Velora source-finalization request fingerprint V2

Status: protocol specification for review; not a production authorization mechanism.

## Purpose and boundary

V2 binds the complete argument set of a TED or World Bank finalizer invocation to one deterministic byte string. The SHA-256 digest of those bytes is a request fingerprint. A future signed V2 manifest must include that fingerprint, and PostgreSQL must independently recompute it from the actual finalizer arguments before accepting or replaying evidence.

This document does not authorize retries, replace V1 evidence, or enable production execution. Until the SQL encoder, signed-manifest integration, immutable persistence, cross-runtime vectors, transactional retry tests, and independent security review are complete, callers must not treat a V2 fingerprint as authorization.

## Canonical JSON value model

Only JSON values are accepted: null, booleans, strings, arrays, objects, and numbers that are safe integers in the inclusive range [-9007199254740991, 9007199254740991]. Fractions, exponent-form numeric inputs that are not integral, NaN, infinities, and integers outside this range are rejected. The TypeScript API additionally rejects undefined, bigint, functions, symbols, non-plain objects, accessors, non-enumerable properties, symbol keys, sparse arrays, and arrays with extra own properties.

Strings and object keys must be valid Unicode scalar-value sequences. U+0000 and unpaired UTF-16 surrogates are rejected. No Unicode normalization is performed: canonically equivalent but differently encoded Unicode strings remain distinct values. Valid non-ASCII scalar values are encoded as UTF-8.

Canonical JSON serialization is defined recursively:

- null is the four ASCII bytes `null`; booleans are `true` or `false`.
- Safe integers use base-10 notation with no leading plus sign, no leading zeroes (except zero itself), and no exponent or decimal point.
- Strings use JSON string quoting. The quote and reverse-solidus are escaped; U+0008, U+0009, U+000A, U+000C, and U+000D use `\\b`, `\\t`, `\\n`, `\\f`, and `\\r`. Other U+0001–U+001F controls use lowercase `\\u00xx`. All other valid scalar values are emitted literally as UTF-8; solidus, non-ASCII characters, U+2028, and U+2029 are not escaped.
- Arrays are comma-separated canonical values in original order, enclosed in square brackets. Empty arrays are `[]`.
- Objects are comma-separated canonical key/value pairs, enclosed in braces. Keys are sorted lexicographically by their UTF-8 byte sequences (unsigned byte comparison), not locale or UTF-16 order. Each key is serialized as a canonical JSON string, followed by colon and its canonical value. Empty objects are `{}`.

No whitespace is emitted outside strings. JSON null is distinct from a string containing the four letters `null`; array order is significant; object insertion order is not.

## Finalization request framing

The byte message begins with the exact ASCII domain separator:

`VELORA-SOURCE-FINALIZATION-REQUEST-V2\n`

Each following field is framed in its specified order as:

`<UTF-8 byte length in base-10>:<field bytes>\n`

The length counts bytes, not Unicode characters. There is no delimiter ambiguity because every field has an explicit byte length and a trailing LF.

### TED field order

1. source discriminator: ASCII `ted`
2. lower-case canonical UUID run ID
3. lower-case canonical UUID state ID
4. lease-updated timestamp text, exactly as passed to the finalizer
5. canonical JSON iteration-next-token (string or null)
6. pages-fetched safe non-negative integer in base-10
7. notices-fetched safe non-negative integer in base-10
8. canonical JSON first-total-notice-count (safe non-negative integer or null)
9. iteration-status text, exactly as passed
10. canonical JSON iteration-completed-at (string or null)
11. fetched-count safe non-negative integer in base-10
12. candidate-count safe non-negative integer in base-10
13. inserted-count safe non-negative integer in base-10
14. duplicate-count safe non-negative integer in base-10
15. rejected-count safe non-negative integer in base-10
16. canonical JSON result-summary

### World Bank field order

1. source discriminator: ASCII `worldbank`
2. lower-case canonical UUID run ID
3. canonical JSON notices array
4. fetched-count safe non-negative integer in base-10
5. candidate-count safe non-negative integer in base-10
6. inserted-count safe non-negative integer in base-10
7. duplicate-count safe non-negative integer in base-10
8. rejected-count safe non-negative integer in base-10
9. canonical JSON result-summary

The finalization request fingerprint is lowercase hexadecimal SHA-256 of the complete framed byte message. It is not itself a signature.

## Required signed-manifest and persistence semantics

A V2 manifest must domain-separate itself from V1 and include the lowercase 64-character request fingerprint as an authenticated field. The HMAC must cover that field. PostgreSQL must independently calculate the fingerprint from the actual finalizer arguments and reject any mismatch before writing evidence or invoking a legacy finalizer.

The evidence record must immutably retain the V2 protocol version, key ID, complete signed-manifest identity, signature, and request fingerprint. A successful first finalization and evidence persistence must be atomic. An exact post-commit retry may return the already-committed result only when the incoming signed manifest/signature and independently recomputed request fingerprint exactly match the immutable evidence for that same run and finalizer identity. A changed payload, signature, count, lease, state, notice array, summary, key identity, or run identity must fail closed. Do not require an old signing key to remain active merely to compare an exact replay with already-verified immutable evidence; do not accept a new or altered signature as an exact replay.

## Cross-runtime conformance and acceptance tests

TypeScript and PostgreSQL must independently emit identical canonical bytes and SHA-256 fingerprints for fixed golden vectors covering:
- nested objects whose keys are inserted in different orders;
- UTF-8 multibyte keys and values, including supplementary-plane characters;
- all JSON control escapes, quotes, and reverse-solidus;
- null versus string `null`, and numeric zero versus null;
- ordered and reordered arrays, including nested arrays;
- empty objects and arrays;
- minimum and maximum safe integers, zero, and negative safe integers;
- rejection of fractional, unsafe, non-finite, and exponent-overflow numbers;
- rejection of U+0000 and invalid Unicode;
- TED lease/state/token/count/status/completion/summary mutations;
- World Bank notice ordering/content, counters, and summary mutations.

Transactional PostgreSQL tests must prove first commit followed by exact retry returns the same committed result, while changed payloads, signatures, counts, leases, notices, summaries, run IDs, key identities, missing evidence, concurrent attempts, and duplicate-running attempts fail closed. Tests must exercise the actual attested wrapper and legacy finalizer boundary, not only the pure encoder.

## Release gate

This specification and the existing TypeScript-only helper do not make PR #139 production-ready. No production migration, key provisioning, deployment, source activation, or scheduler change is permitted until all acceptance tests pass on the exact PR head and independent security review approves the complete protocol and implementation.
