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
  let row = [], field = "", quoted = false;
  for (let i = 0; i < input.length; i++) {
    const c = input[i];
    if (quoted) {
      if (c === '"' && input[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"' && field.length === 0) quoted = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n") { row.push(field.replace(/\r$/, "")); rows.push(row); row = []; field = ""; }
    else field += c;
  }
  if (quoted) throw new Error("CSV ends inside a quoted field.");
  if (field.length || row.length) { row.push(field.replace(/\r$/, "")); rows.push(row); }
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

async function fetchText(url) {
  const response = await fetch(url, { redirect: "follow", headers: { "user-agent": "Velora-IANA-Registry-Drift-Check/1.0", accept: "text/csv,text/html;q=0.9" }, signal: AbortSignal.timeout(20000) });
  if (!response.ok) throw new Error(`HTTP ${response.status} fetching ${url}`);
  return response.text();
}

export async function runMonitor({ fetcher = fetch } = {}) {
  const results = [];
  const errors = [];
  for (const registry of REGISTRIES) {
    try {
      const [html, csv] = await Promise.all([
        fetcher(registry.page, { redirect: "follow", signal: AbortSignal.timeout(20000) }).then(async (r) => { if (!r.ok) throw new Error(`HTTP ${r.status} for registry page`); if (!["www.iana.org", "data.iana.org"].includes(new URL(r.url).hostname)) throw new Error("Registry page redirected outside IANA."); return r.text(); }),
        fetcher(registry.csv, { redirect: "follow", signal: AbortSignal.timeout(20000) }).then(async (r) => { if (!r.ok) throw new Error(`HTTP ${r.status} for CSV`); if (!["www.iana.org", "data.iana.org"].includes(new URL(r.url).hostname)) throw new Error("CSV redirected outside IANA."); return r.text(); }),
      ]);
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
