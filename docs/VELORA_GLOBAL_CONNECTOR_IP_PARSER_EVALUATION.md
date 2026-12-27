# Address Parser Evaluation — Global Connector

Status: **candidate evaluated; not approved for production use**.

Date: 2026-12-27
Target: `supabase/functions/velora-global-source-connector-engine/index.ts`

## Candidate

`ipaddr.js` 2.5.0 is a plausible parser dependency for IPv4/IPv6 syntax, CIDR matching and address-family inspection. Its documented API includes `IPv4.isValidFourPartDecimal()`, `IPv6.isValid()`, `parse()`, `kind()`, `range()`, `isIPv4MappedAddress()`, and CIDR matching. Package documentation: https://www.npmjs.com/package/ipaddr.js

## Important limitations

Do **not** treat `addr.range() === "unicast"` as proof that an address is globally reachable.

The package documents a finite set of built-in named ranges (for example private, loopback, link-local, multicast, reserved and carrier-grade NAT). That is useful parser/library behavior, but it is not a continuously synchronized implementation of the IANA IPv4 and IPv6 special-purpose registries or their `Globally Reachable` attributes. The current vulnerability specifically includes special-use ranges that simple private-range checks miss.

The parser also intentionally accepts non-standard IPv4 forms through its general `IPv4.isValid()` and `parse()` APIs, including abbreviated, octal and hexadecimal forms. For security-sensitive hostname/IP handling, use only strict four-part decimal validation for IPv4. For IPv6, reject zone identifiers before parsing and reject IPv4-mapped/embedded forms unless an explicit reviewed policy normalizes them safely.

## Required implementation shape

1. Pin an exact dependency version and lock its integrity in the repository's supported Deno dependency mechanism.
2. Wrap the library in a narrow helper that accepts only canonical IPv4 four-part decimal or canonical IPv6 text, rejects whitespace, zone IDs and mapped/translation forms, and returns a normalized parsed address.
3. Keep syntax parsing separate from reachability policy.
4. Build reachability policy from a reviewed, versioned snapshot of the IANA IPv4 and IPv6 special-purpose registries. Deny all entries that are not explicitly globally reachable; account for parent/child prefix precedence exactly as the registries specify. Constrain IPv6 to globally allocated unicast space and deny special-purpose subranges.
5. Add exhaustive generated tests for every registry prefix and the immediately adjacent boundary addresses. Include mixed-family and mixed-public/private DNS answer sets.
6. Prove the dependency and helper work under the repository's Deno type-check/test workflow, then prove the complete resolver/pinned transport in the actual Supabase Edge Runtime.

## Decision

Use `ipaddr.js` only as a **candidate syntax parser**, not as the security policy or the DNS-pinning solution. Do not replace the current `private4()` / `private6()` functions with `range() === "unicast"`; that would not close the demonstrated gap. No application code was changed by this evaluation. The connector remains blocked pending the registry-backed policy, pinned transport, runtime integration tests and independent review.
