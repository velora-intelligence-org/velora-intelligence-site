export type RemoteSourceRegistryEntry = {
  source_name: string;
  source_url: string;
  enabled: boolean;
  health_status: string;
  rights_status: string;
  access_mode: string;
};

const APPROVED_REMOTE_FEEDS = new Map<string, string>([
  ["Jobicy", "https://jobicy.com/api/jobs?count=50"],
  ["Himalayas", "https://himalayas.app/jobs/api?limit=20"]
]);

/**
 * Replace isolated UTF-16 surrogates with U+FFFD before strings enter JSON/Postgres.
 * Valid surrogate pairs are preserved byte-for-byte (including emoji and historic scripts).
 */
export function sanitizeUnicode(value: string): string {
  let output = "";
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = i + 1 < value.length ? value.charCodeAt(i + 1) : 0;
      if (next >= 0xdc00 && next <= 0xdfff) {
        output += value[i] + value[i + 1];
        i++;
      } else {
        output += "\uFFFD";
      }
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      output += "\uFFFD";
    } else {
      output += value[i];
    }
  }
  return output;
}

/** Return only the exact feeds whose current registry state permits public open-data ingestion. */
export function selectApprovedRemoteFeeds(rows: unknown): RemoteSourceRegistryEntry[] {
  if (!Array.isArray(rows)) return [];
  return rows.filter((value): value is RemoteSourceRegistryEntry => {
    if (!value || typeof value !== "object") return false;
    const row = value as Record<string, unknown>;
    const expectedUrl = APPROVED_REMOTE_FEEDS.get(String(row.source_name || ""));
    return Boolean(expectedUrl) &&
      row.source_url === expectedUrl &&
      row.enabled === true &&
      row.health_status === "healthy" &&
      row.rights_status === "open_data" &&
      row.access_mode === "public_no_key";
  });
}
