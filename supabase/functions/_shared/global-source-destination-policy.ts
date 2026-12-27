import ipaddr from "npm:ipaddr.js@2.5.0";

// Conservative interim destination policy for outbound source fetches.
// Prefixes below are derived from the IANA special-purpose registries
// (IPv4 snapshot updated 2026-12-08; IPv6 snapshot updated 2025-10-09).
// This is a reviewed denylist, not an automated registry sync or a proof
// that every address outside these ranges is globally allocated/reachable.
// Special-purpose prefixes are denied even where IANA marks a narrower
// assignment globally reachable; this avoids transition/anycast exceptions.
const IPV4_DENY = [
  "0.0.0.0/8",
  "10.0.0.0/8",
  "100.64.0.0/10",
  "127.0.0.0/8",
  "169.254.0.0/16",
  "172.16.0.0/12",
  "192.0.0.0/24",
  "192.0.2.0/24",
  "192.88.99.0/24",
  "192.168.0.0/16",
  "198.18.0.0/15",
  "198.51.100.0/24",
  "203.0.113.0/24",
  "224.0.0.0/4",
  "240.0.0.0/4",
  "255.255.255.255/32",
] as const;

const IPV6_DENY = [
  "::/128",
  "::1/128",
  "::ffff:0:0/96",
  "64:ff9b::/96",
  "64:ff9b:1::/48",
  "100::/64",
  "100:0:0:1::/64",
  "2001::/23",
  "2001:2::/48",
  "2001:10::/28",
  "2001:db8::/32",
  "2002::/16",
  "3fff::/20",
  "5f00::/16",
  "fc00::/7",
  "fe80::/10",
  "fec0::/10",
  "ff00::/8",
] as const;

function matchesAny(address: ReturnType<typeof ipaddr.parse>, ranges: readonly string[]): boolean {
  return ranges.some((cidr) => {
    const parsed = ipaddr.parseCIDR(cidr);
    return address.kind() === parsed[0].kind() && address.match(parsed);
  });
}

/** Strict syntax plus conservative globally-routable destination policy. */
export function isGloballyRoutableDestination(value: string): boolean {
  if (typeof value !== "string" || value.length === 0 || value.trim() !== value) return false;

  if (value.includes(":")) {
    // No zone identifiers or dotted IPv4 tails; no mapped/translated forms.
    if (value.includes("%") || value.includes(".") || !ipaddr.IPv6.isValid(value)) return false;
    let address: ipaddr.IPv6;
    try {
      address = ipaddr.IPv6.parse(value);
    } catch {
      return false;
    }
    if (address.zoneId || address.isIPv4MappedAddress()) return false;
    // Permit only currently allocated global-unicast space, then apply
    // conservative exclusions for special-purpose and transition prefixes.
    return address.match(ipaddr.parseCIDR("2000::/3")) && !matchesAny(address, IPV6_DENY);
  }

  if (!ipaddr.IPv4.isValidFourPartDecimal(value)) return false;
  let address: ipaddr.IPv4;
  try {
    address = ipaddr.IPv4.parse(value);
  } catch {
    return false;
  }
  return address.toString() === value && !matchesAny(address, IPV4_DENY);
}

/** Reject empty, malformed, or mixed public/non-public DNS answer sets. */
export function assertAllDnsAnswersGloballyRoutable(addresses: string[]): string[] {
  if (!Array.isArray(addresses) || addresses.length === 0) {
    throw new Error("DNS returned no destination addresses.");
  }
  const normalized: string[] = [];
  for (const address of addresses) {
    if (!isGloballyRoutableDestination(address)) {
      throw new Error("DNS answer set contains a non-global or malformed destination.");
    }
    normalized.push(ipaddr.parse(address).toString());
  }
  return normalized;
}
