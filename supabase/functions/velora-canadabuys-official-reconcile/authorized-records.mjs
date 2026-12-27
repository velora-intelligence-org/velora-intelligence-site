const ALLOWED_FIELDS = Object.freeze([
  "notice_title",
  "buyer",
  "publication_date",
  "closing_date",
  "notice_url",
]);
const CANADABUYS_HOST = "canadabuys.canada.ca";

export function parseCsvRows(input) {
  const rows = [];
  let row = [];
  let cell = "";
  let quoted = false;
  for (let i = 0; i < input.length; i += 1) {
    const ch = input[i];
    if (quoted) {
      if (ch === '"' && input[i + 1] === '"') { cell += '"'; i += 1; }
      else if (ch === '"') quoted = false;
      else cell += ch;
    } else if (ch === '"') quoted = true;
    else if (ch === ",") { row.push(cell); cell = ""; }
    else if (ch === "\n") {
      row.push(cell.replace(/\r$/, ""));
      if (row.some((value) => value.trim())) rows.push(row);
      row = []; cell = "";
    } else cell += ch;
  }
  if (quoted) throw new Error("CanadaBuys CSV has an unterminated quoted field.");
  row.push(cell.replace(/\r$/, ""));
  if (row.some((value) => value.trim())) rows.push(row);
  return rows;
}

export function normalizeCanadaBuysNoticeUrl(value) {
  let url;
  try { url = new URL(String(value ?? "").trim()); }
  catch { throw new Error("notice_url must be an absolute HTTPS URL."); }
  if (url.protocol !== "https:" || url.hostname.toLowerCase() !== CANADABUYS_HOST ||
      url.username || url.password || url.hash) {
    throw new Error("notice_url is outside the authorized CanadaBuys HTTPS origin.");
  }
  return url.href;
}

function normalizeTitle(value) {
  return String(value ?? "").normalize("NFKD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase().replace(/[^a-z0-9]+/g, " ").trim().replace(/\s+/g, " ");
}

function validateDateText(value, field) {
  const text = String(value ?? "").trim();
  if (!text) return "";
  // Preserve publisher date text; do not infer a timezone or an open/closed state.
  const match = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):(\d{2})(?::(\d{2})(?:\.(\d+))?)?(Z|[+-]\d{2}:?\d{2})?)?$/.exec(text);
  if (!match) throw new Error(field + " must be an ISO date or ISO date-time string.");
  const [, yearText, monthText, dayText, hourText, minuteText, secondText, , zone] = match;
  const year = Number(yearText), month = Number(monthText), day = Number(dayText);
  const daysInMonth = month >= 1 && month <= 12 ? new Date(Date.UTC(year, month, 0)).getUTCDate() : 0;
  if (day < 1 || day > daysInMonth) throw new Error(field + " contains an invalid calendar date.");
  if (hourText !== undefined) {
    const hour = Number(hourText), minute = Number(minuteText), second = Number(secondText ?? "0");
    if (hour > 23 || minute > 59 || second > 59) throw new Error(field + " contains an invalid time.");
    if (zone && zone !== "Z") {
      const offset = /([+-])(\d{2}):?(\d{2})$/.exec(zone);
      if (offset && (Number(offset[2]) > 14 || Number(offset[3]) > 59 ||
          (Number(offset[2]) === 14 && Number(offset[3]) !== 0))) {
        throw new Error(field + " contains an invalid timezone offset.");
      }
    }
  }
  return text;
}

export function parseAuthorizedCanadaBuysCsv(csv) {
  const rows = parseCsvRows(String(csv ?? "").replace(/^\uFEFF/, ""));
  if (rows.length < 2) throw new Error("CanadaBuys CSV contains no data rows.");
  const headers = rows[0].map((header) => header.trim().toLowerCase());
  const indices = Object.fromEntries(ALLOWED_FIELDS.map((field) => [field, headers.indexOf(field)]));
  const missing = ALLOWED_FIELDS.filter((field) => indices[field] < 0);
  if (missing.length) throw new Error("Authorized CanadaBuys fields missing: " + missing.join(", "));
  const seen = new Set();
  const records = [];
  for (const values of rows.slice(1)) {
    const get = (field) => String(values[indices[field]] ?? "").trim();
    const noticeTitle = get("notice_title");
    if (!noticeTitle) continue;
    const noticeUrl = normalizeCanadaBuysNoticeUrl(get("notice_url"));
    if (seen.has(noticeUrl)) throw new Error("Duplicate CanadaBuys notice_url: " + noticeUrl);
    seen.add(noticeUrl);
    records.push({
      notice_title: noticeTitle,
      buyer: get("buyer"),
      publication_date: validateDateText(get("publication_date"), "publication_date"),
      closing_date: validateDateText(get("closing_date"), "closing_date"),
      notice_url: noticeUrl,
    });
  }
  return { headers, records };
}

export function reconcileByAuthorizedNoticeUrl(existingRows, incomingRecords) {
  const byUrl = new Map();
  for (const record of incomingRecords) {
    const rows = byUrl.get(record.notice_url) ?? [];
    rows.push(record);
    byUrl.set(record.notice_url, rows);
  }
  const matches = [];
  let unmatched = 0;
  let titleMismatches = 0;
  let ambiguous = 0;
  const existingUrlCounts = new Map();
  for (const existing of existingRows) {
    const rawIdentity = existing.source_record_id || existing.source_url || "";
    if (!rawIdentity) continue;
    try {
      const normalized = normalizeCanadaBuysNoticeUrl(rawIdentity);
      existingUrlCounts.set(normalized, (existingUrlCounts.get(normalized) ?? 0) + 1);
    } catch { /* invalid identities are counted as unmatched below */ }
  }
  for (const existing of existingRows) {
    const identity = existing.source_record_id || existing.source_url || "";
    if (!identity) { unmatched += 1; continue; }
    let url;
    try { url = normalizeCanadaBuysNoticeUrl(identity); }
    catch { unmatched += 1; continue; }
    const candidates = byUrl.get(url) ?? [];
    if (candidates.length === 0) { unmatched += 1; continue; }
    if (candidates.length !== 1 || (existingUrlCounts.get(url) ?? 0) !== 1) { ambiguous += 1; continue; }
    const candidate = candidates[0];
    if (existing.source_url && normalizeCanadaBuysNoticeUrl(existing.source_url) !== url) {
      unmatched += 1; continue;
    }
    if (normalizeTitle(existing.title) !== normalizeTitle(candidate.notice_title)) {
      titleMismatches += 1; continue;
    }
    matches.push({
      opportunity_id: existing.id,
      notice_url: url,
      notice_title: candidate.notice_title,
      buyer: candidate.buyer,
      publication_date: candidate.publication_date,
      closing_date: candidate.closing_date,
    });
  }
  return { matches, unmatched, titleMismatches, ambiguous };
}

export const AUTHORIZED_CANADABUYS_FIELDS = ALLOWED_FIELDS;
