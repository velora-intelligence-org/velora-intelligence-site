import test from "node:test";
import assert from "node:assert/strict";
import { parseCsv, validateRegistryCsv, REGISTRIES, digestDriftError, validateIanaUrl, validateIanaResponse } from "./check-iana-registry-drift.mjs";

test("CSV parser handles quoted commas, escaped quotes and embedded newlines", () => {
  assert.deepEqual(parseCsv('a,b\n1,"hello, ""world""\nagain"\n'), [["a","b"],["1",'hello, "world"\nagain']]);
});

test("IPv4 special-purpose fixture validates schema and CIDRs", () => {
  const csv = [
    REGISTRIES[0].columns.join(","),
    '192.0.2.0/24,Documentation,RFC 5737,2001-04,N/A,False,False,False,False,False',
  ].join("\n");
  assert.deepEqual(validateRegistryCsv(csv, REGISTRIES[0]), { rowCount: 1, prefixes: 1 });
});

test("IPv6 allocation fixture validates", () => {
  const csv = [
    REGISTRIES[2].columns.join(","),
    '2001:db8::/32,Documentation,1999-07-01,whois.iana.org,,ALLOCATED,"Reserved, see special-purpose registry"',
  ].join("\n");
  assert.equal(validateRegistryCsv(csv, REGISTRIES[2]).rowCount, 1);
});

test("rejects duplicate and malformed prefixes", () => {
  const header = REGISTRIES[0].columns.join(",");
  const row = '192.0.2.0/24,Documentation,RFC 5737,2001-04,N/A,False,False,False,False,False';
  assert.throws(() => validateRegistryCsv([header,row,row].join("\n"), REGISTRIES[0]), /duplicate prefix/);
  assert.throws(() => validateRegistryCsv([header,row.replace("192.0.2.0/24","192.0.2.0/99")].join("\n"), REGISTRIES[0]), /invalid IPv4 CIDR/);
});

test("validates multiple CIDRs within one quoted registry field", () => {
  const header = REGISTRIES[0].columns.join(",");
  const row = '"192.0.0.170/32, 192.0.0.171/32",NAT64,RFC 8880,2013-02,N/A,False,False,False,False,True';
  assert.deepEqual(validateRegistryCsv([header,row].join("\n"), REGISTRIES[0]), { rowCount: 1, prefixes: 2 });
});

test("enforces IPv6 prefix-length bounds", () => {
  const header = REGISTRIES[2].columns.join(",");
  const row = '2001:db8::/129,Invalid,1999-07-01,whois.iana.org,,ALLOCATED,';
  assert.throws(() => validateRegistryCsv([header,row].join("\n"), REGISTRIES[2]), /invalid IPv6 CIDR/);
});

test("accepts IANA CIDR values with footnote markers", () => {
  const header = REGISTRIES[0].columns.join(",");
  const row = '192.0.0.0/24 [2],IETF Protocol Assignments,RFC 6890,2010-01,N/A,False,False,False,False,False';
  assert.deepEqual(validateRegistryCsv([header,row].join("\n"), REGISTRIES[0]), { rowCount: 1, prefixes: 1 });
});

test("rejects unexpected schema changes", () => {
  assert.throws(() => validateRegistryCsv("Address Block,Name\n192.0.2.0/24,Doc", REGISTRIES[0]), /missing required column/);
});

test("pinned SHA-256 baselines pass unchanged content and fail on content drift", () => {
  for (const registry of REGISTRIES) {
    assert.equal(digestDriftError(registry, registry.expectedSha256), null);
    assert.match(digestDriftError(registry, "0".repeat(64)), /SHA-256 changed/);
  }
});

test("rejects a quote appearing inside an unquoted CSV field", () => {
  assert.throws(() => parseCsv('a,b\\nvalue"bad,tail\\n'), /quote inside an unquoted field/);
});

test("rejects non-delimiter characters after a closing CSV quote", () => {
  assert.throws(() => parseCsv('a,b\\n"quoted"x,tail\\n'), /characters after a closing quote/);
});

test("strict CSV parser accepts CRLF records and quoted CRLF fields", () => {
  assert.deepEqual(parseCsv('a,b\\r\\n1,"two\\r\\nlines"\\r\\n'), [["a","b"],["1","two\\nlines"]]);
});

test("IANA request URLs must be HTTPS on an approved host without credentials", () => {
  assert.equal(validateIanaUrl("https://www.iana.org/assignments/").hostname, "www.iana.org");
  assert.throws(() => validateIanaUrl("http://www.iana.org/assignments/"), /HTTPS/);
  assert.throws(() => validateIanaUrl("https://example.com/registry.csv"), /approved IANA host/);
  assert.throws(() => validateIanaUrl("https://user:pass@www.iana.org/"), /credential-free HTTPS/);
});

test("rejects absent or malformed final response URLs", () => {
  const request = "https://www.iana.org/assignments/";
  assert.throws(() => validateIanaResponse(request, { url: "" }), /no final response URL/);
  assert.throws(() => validateIanaResponse(request, { url: "not a URL" }), /missing or malformed/);
});

test("rejects redirects outside the approved IANA HTTPS hosts", () => {
  const request = "https://www.iana.org/assignments/";
  assert.throws(() => validateIanaResponse(request, { url: "https://attacker.example/registry.csv" }), /approved IANA host/);
  assert.equal(validateIanaResponse(request, { url: "https://data.iana.org/assignments/registry.csv" }).hostname, "data.iana.org");
});
