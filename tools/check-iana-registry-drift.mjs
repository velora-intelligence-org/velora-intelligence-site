import { createHash } from "node:crypto";
import { isIP } from "node:net";
import { fileURLToPath } from "node:url";
import { resolve } from "node:path";

export const REGISTRIES = [
  {
    id: "ipv4-special",
    page: "https://www.iana.org/assignments/iana-ipv4-special-registry/",
    csv: "https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry-1.csv",
    updated: "2026-12-08",
    expectedSha256: "eb6a86019369dfaa928ce6122a9ffa64a60478654ea3122efd146892695d955b",
    columns: ["Address Block", "Name", "RFC", "Allocation Date", "Termination Date", "Source", "Destination", "Forwardable", "Globally Reachable", "Reserved-by-Protocol"],
    prefixColumn: "Address Block",
    family: 4,
  },
  {
    id: "ipv6-special",
    page: "https://www.iana.org/assignments/iana-ipv6-special-registry/",
    csv: "https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry-1.csv",
    updated: "2025-10-09",
    expectedSha256: "bf56772aef97fbf9b4a27c98b8511f2bb1ba96da4b9ccc12ab203a2496faba66",
    columns: ["Address Block", "Name", "RFC", "Allocation Date", "Termination Date", "Source", "Destination", "Forwardable", "Globally Reachable", "Reserved-by-Protocol"],
    prefixColumn: "Address Block",
    family: 6,
  },
  {
    id: "ipv6-unicast-assignments",
    page: "https://www.iana.org/assignments/ipv6-unicast-address-assignments/",
    csv: "https://www.iana.org/assignments/ipv6-unicast-address-assignments/ipv6-unicast-address-assignments.csv",
    updated: "2025-10-10",
    expectedSha256: "65d96c4fb7bfe5e314bb5832edb2f1957cfcfe764a7d983485a4e1704011ef18",
    columns: ["Prefix", "Designation", "Date", "WHOIS", "RDAP", "Status", "Note"],
    prefixColumn: "Prefix",
    family: 6,
  },
];

export function parseCsv(input) {
  const rows = [];
  let row = [], field = "", quoted = false, afterQuote = false;
  const endRow = () => { row.push(field); rows.push(row); row = []; field = ""; afterQuote = false; };
  for (let i = 0; i < input.length; i++) {
    const c = input[i];
    if (quoted) {
      if (c === '"' && input[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') { quoted = false; afterQuote = true; }
      else if (c === "\r") {
        if (input[i + 1] !== "\n") throw new Error("CSV contains a bare carriage return inside a quoted field.");
        field += "\n"; i++;
      } else field += c;
      continue;
    }
    if (afterQuote) {
      if (c === ",") { row.push(field); field = ""; afterQuote = false; }
      else if (c === "\n") endRow();
      else if (c === "\r" && input[i + 1] === "\n") { endRow(); i++; }
      else throw new Error("CSV contains characters after a closing quote.");
      continue;
    }
    if (c === '"') {
      if (field.length !== 0) throw new Error("CSV contains a quote inside an unquoted field.");
      quoted = true;
    } else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n") endRow();
    else if (c === "\r" && input[i + 1] === "\n") { endRow(); i++; }
    else if (c === "\r") throw new Error("CSV contains a bare carriage return.");
    else field += c;
  }
  if (quoted) throw new Error("CSV ends inside a quoted field.");
  if (afterQuote || field.length || row.length) { row.push(field); rows.push(row); }
  return rows.filter((r) => !(r.length === 1 && r[0] === ""));
}

function validCidr(value, family) {
  const parts = value.split("/");
  if (parts.length !== 2 || !/^\d+$/.test(parts[1])) return false;
  const bits = Number(parts[1]);
  return isIP(parts[0]) === family && bits >= 0 && bits <= (family === 4 ? 32 : 128);
}

export function digestDriftError(registry, observedSha256) {
  if (observedSha256 === registry.expectedSha256) return null;
  return `${registry.id}: SHA-256 changed from ${registry.expectedSha256} to ${observedSha256}; inspect and review the registry snapshot/policy.`;
}

export function validateRegistryCsv(csv, registry) {
  const rows = parseCsv(csv);
  if (rows.length < 2) throw new Error(`${registry.id}: CSV has no data rows.`);
  const headers = rows[0].map((h) => h.replace(/^\uFEFF/, "").trim());
  for (const required of registry.columns) {
    if (!headers.includes(required)) throw new Error(`${registry.id}: missing required column '${required}'.`);
  }
  const prefixIndex = headers.indexOf(registry.prefixColumn);
  const seen = new Set();
  for (let i = 1; i < rows.length; i++) {
    if (rows[i].length !== headers.length) throw new Error(`${registry.id}: row ${i + 1} has ${rows[i].length} columns; expected ${headers.length}.`);
    const prefixes = rows[i][prefixIndex].split(",").map((value) => value.trim().replace(/\s+\[\d+\]$/, "")).filter(Boolean);
    if (prefixes.length === 0) throw new Error(`${registry.id}: empty prefix at row ${i + 1}.`);
    for (const prefix of prefixes) {
      if (!validCidr(prefix, registry.family)) throw new Error(`${registry.id}: invalid IPv${registry.family} CIDR at row ${i + 1}: ${prefix}`);
      if (seen.has(prefix)) throw new Error(`${registry.id}: duplicate prefix at row ${i + 1}: ${prefix}`);
      seen.add(prefix);
    }
  }
  return { rowCount: rows.length - 1, prefixes: seen.size };
}

function lastUpdatedFromHtml(html) {
  const text = html.replace(/<[^>]*>/g, " ").replace(/&nbsp;/g, " ").replace(/\s+/g, " ");
  const match = text.match(/Last Updated\s*:?\s*(\d{4}-\d{2}-\d{2})/i);
  if (!match) throw new Error("Could not locate IANA 'Last Updated' metadata.");
  return match[1];
}

const IANA_HOSTS = new Set(["www.iana.org", "data.iana.org"]);

export function validateIanaUrl(value, label = "IANA URL") {
  let url;
  try { url = new URL(value); }
  catch { throw new Error(`${label} is missing or malformed.`); }
  if (url.protocol !== "https:" || !IANA_HOSTS.has(url.hostname) ||
      (url.port !== "" && url.port !== "443") || url.username || url.password) {
    throw new Error(`${label} must be credential-free HTTPS on an approved IANA host.`);
  }
  return url;
}

export function validateIanaResponse(initialUrl, response, label = "IANA response") {
  const initial = validateIanaUrl(initialUrl, `${label} request URL`);
  if (!response || typeof response.url !== "string" || response.url.trim() === "") {
    throw new Error(`${label} has no final response URL.`);
  }
  const finalUrl = validateIanaUrl(response.url, `${label} final URL`);
  if (!IANA_HOSTS.has(finalUrl.hostname) || finalUrl.origin !== `https://${finalUrl.host}`) {
    throw new Error(`${label} redirected outside the approved IANA HTTPS boundary.`);
  }
  return finalUrl;
}

export async function runMonitor({ fetcher = fetch } = {}) {
  const results = [];
  const errors = [];
  for (const registry of REGISTRIES) {
    try {
      const pageUrl = validateIanaUrl(registry.page, "Registry page request URL");
      const csvUrl = validateIanaUrl(registry.csv, "Registry CSV request URL");
      const [pageResponse, csvResponse] = await Promise.all([
        fetcher(pageUrl.href, { redirect: "follow", signal: AbortSignal.timeout(20000) }),
        fetcher(csvUrl.href, { redirect: "follow", signal: AbortSignal.timeout(20000) }),
      ]);
      validateIanaResponse(pageUrl.href, pageResponse, "Registry page");
      validateIanaResponse(csvUrl.href, csvResponse, "Registry CSV");
      if (!pageResponse.ok) throw new Error(`HTTP ${pageResponse.status} for registry page`);
      if (!csvResponse.ok) throw new Error(`HTTP ${csvResponse.status} for CSV`);
      const [html, csv] = await Promise.all([pageResponse.text(), csvResponse.text()]);
      const observedUpdated = lastUpdatedFromHtml(html);
      const validated = validateRegistryCsv(csv, registry);
      const sha256 = createHash("sha256").update(csv, "utf8").digest("hex");
      const result = { id: registry.id, expectedLastUpdated: registry.updated, observedLastUpdated: observedUpdated, sha256, ...validated };
      results.push(result);
      if (observedUpdated !== registry.updated) errors.push(`${registry.id}: Last Updated changed from ${registry.updated} to ${observedUpdated}; inspect and review the snapshot/policy.`);
      const digestError = digestDriftError(registry, sha256);
      if (digestError) errors.push(digestError);
    } catch (error) {
      errors.push(`${registry.id}: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  return { results, errors };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  const { results, errors } = await runMonitor();
  const report = { generatedAt: new Date().toISOString(), policyMutation: false, results, errors };
  console.log(JSON.stringify(report, null, 2));
  if (process.env.GITHUB_STEP_SUMMARY) {
    const summary = [
      "# IANA registry drift check",
      "",
      "Runtime destination policy was not modified.",
      "",
      ...results.map((r) => `- **${r.id}** — ${r.rowCount} rows; Last Updated ${r.observedLastUpdated}; SHA-256 \`${r.sha256}\``),
      "",
      ...(errors.length ? ["## Review required", ...errors.map((e) => `- ${e}`)] : ["No registry-date drift or schema/prefix validation errors detected."]),
    ].join("\n");
    await (await import("node:fs/promises")).appendFile(process.env.GITHUB_STEP_SUMMARY, summary + "\n");
  }
  if (errors.length) process.exitCode = 1;
}
