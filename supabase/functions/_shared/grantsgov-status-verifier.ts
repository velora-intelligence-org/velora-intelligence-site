export type GrantsGovStoredIdentity = {
  id: string;
  opportunityNumber: string;
  title: string;
};

export type GrantsGovVerification = {
  verification: "verified_open" | "verified_not_open" | "unverified";
  sourceStatus: "posted" | "forecasted" | "closed" | "archived" | null;
  sourceOpenDate: string | null;
  sourceCloseDate: string | null;
  reason: string;
  checkedAt: string;
  sourceRevision: string | null;
  identity: GrantsGovStoredIdentity;
};

const STATUSES = new Set(["posted", "forecasted", "closed", "archived"]);

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function scalar(value: unknown): string {
  return typeof value === "string" || typeof value === "number"
    ? String(value).trim()
    : "";
}

export function normalizeGrantsGovTitle(value: unknown): string {
  return scalar(value).normalize("NFKC").replace(/\s+/gu, " ").trim().toLocaleLowerCase("en-US");
}

function validCalendarDate(year: number, month: number, day: number): boolean {
  if (!Number.isInteger(year) || !Number.isInteger(month) || !Number.isInteger(day) ||
      year < 1 || month < 1 || month > 12 || day < 1) return false;
  const days = new Date(Date.UTC(year, month, 0)).getUTCDate();
  return day <= days;
}

/** Parse only unambiguous Grants.gov open-date formats; date-only values begin at UTC day start. */
export function parseGrantsGovOpenDate(value: unknown): number | null {
  const raw = scalar(value);
  if (!raw) return null;
  let match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(raw);
  if (match) {
    const year = Number(match[1]), month = Number(match[2]), day = Number(match[3]);
    return validCalendarDate(year, month, day)
      ? Date.UTC(year, month - 1, day, 5, 0, 0, 0)
      : null;
  }
  match = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(raw);
  if (match) {
    const month = Number(match[1]), day = Number(match[2]), year = Number(match[3]);
    return validCalendarDate(year, month, day)
      ? Date.UTC(year, month - 1, day, 0, 0, 0, 0)
      : null;
  }
  match = /^(\d{4})-(\d{2})-(\d{2})T(.+)(Z|[+-]\d{2}:\d{2})$/i.exec(raw);
  if (!match) return null;
  const year = Number(match[1]), month = Number(match[2]), day = Number(match[3]);
  if (!validCalendarDate(year, month, day)) return null;
  const timestamp = Date.parse(raw);
  return Number.isFinite(timestamp) ? timestamp : null;
}

/** Parse only unambiguous Grants.gov close-date formats; date-only values expire at UTC day end. */
export function parseGrantsGovCloseDate(value: unknown): number | null {
  const raw = scalar(value);
  if (!raw) return null;

  let match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(raw);
  if (match) {
    const year = Number(match[1]), month = Number(match[2]), day = Number(match[3]);
    return validCalendarDate(year, month, day)
      ? Date.UTC(year, month - 1, day, 23, 59, 59, 999)
      : null;
  }

  match = /^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(raw);
  if (match) {
    const month = Number(match[1]), day = Number(match[2]), year = Number(match[3]);
    return validCalendarDate(year, month, day)
      ? Date.UTC(year, month - 1, day, 23, 59, 59, 999)
      : null;
  }

  match = /^(\d{4})-(\d{2})-(\d{2})T(.+)(Z|[+-]\d{2}:\d{2})$/i.exec(raw);
  if (!match) return null;
  const year = Number(match[1]), month = Number(match[2]), day = Number(match[3]);
  if (!validCalendarDate(year, month, day)) return null;
  const timestamp = Date.parse(raw);
  return Number.isFinite(timestamp) ? timestamp : null;
}

function unverified(
  identity: GrantsGovStoredIdentity,
  checkedAt: string,
  reason: string,
): GrantsGovVerification {
  return {
    verification: "unverified",
    sourceStatus: null,
    sourceOpenDate: null,
    sourceCloseDate: null,
    reason,
    checkedAt,
    sourceRevision: null,
    identity,
  };
}

/**
 * Pure, read-only decision core. It accepts already-fetched official API
 * payloads and performs no I/O or persistence.
 */
export function verifyGrantsGovPayloads(input: {
  stored: GrantsGovStoredIdentity;
  searchPayload: unknown;
  detailPayload: unknown;
  checkedAt?: string;
  evidenceCapturedAt: string;
  maxEvidenceAgeMs?: number;
}): GrantsGovVerification {
  const checkedAt = input.checkedAt ?? new Date().toISOString();
  const identity = input.stored;
  const invalid = (reason: string) => unverified(identity, checkedAt, reason);

  if (!/^\d+$/.test(identity.id) || !identity.opportunityNumber || !identity.title) {
    return invalid("Stored identity is incomplete or invalid.");
  }

  const checkedMs = Date.parse(checkedAt);
  const capturedMs = Date.parse(input.evidenceCapturedAt);
  const maxAge = input.maxEvidenceAgeMs ?? 5 * 60 * 1000;
  if (!Number.isFinite(checkedMs) || !Number.isFinite(capturedMs) ||
      !Number.isFinite(maxAge) || maxAge < 0 || capturedMs > checkedMs ||
      checkedMs - capturedMs > maxAge) {
    return invalid("Evidence timestamp is invalid, future-dated, or stale.");
  }

  const search = record(input.searchPayload);
  const searchData = record(search?.data);
  if (!search || Number(search.errorcode) !== 0 || !searchData ||
      !Array.isArray(searchData.oppHits) ||
      !Number.isInteger(Number(searchData.hitCount))) {
    return invalid("Search2 response is malformed or reports an API error.");
  }

  if (Number(searchData.hitCount) !== 1 || searchData.oppHits.length !== 1) {
    return invalid("Exact opportunity-number search is ambiguous or has no unique hit.");
  }

  const hit = record(searchData.oppHits[0]);
  if (!hit) return invalid("Search2 hit is malformed.");

  const searchId = scalar(hit.id);
  const searchNumber = scalar(hit.number);
  const searchTitle = normalizeGrantsGovTitle(hit.title);
  const status = scalar(hit.oppStatus).toLowerCase();

  if (searchId !== identity.id ||
      searchNumber !== identity.opportunityNumber ||
      !searchTitle ||
      searchTitle !== normalizeGrantsGovTitle(identity.title)) {
    return invalid("Search2 identity does not exactly match the stored record.");
  }

  if (!STATUSES.has(status)) {
    return invalid("Search2 status is missing or unsupported.");
  }

  const detail = record(input.detailPayload);
  const detailData = record(detail?.data);
  if (!detail || Number(detail.errorcode) !== 0 || !detailData) {
    return invalid("fetchOpportunity response is malformed or reports an API error.");
  }

  if (scalar(detailData.id) !== identity.id ||
      scalar(detailData.opportunityNumber) !== identity.opportunityNumber ||
      normalizeGrantsGovTitle(detailData.opportunityTitle) !== normalizeGrantsGovTitle(identity.title)) {
    return invalid("fetchOpportunity identity does not exactly match the stored record.");
  }

  const searchOpenDate = scalar(hit.openDate);
  if (status === "posted" && searchOpenDate) {
    const openMs = parseGrantsGovOpenDate(searchOpenDate);
    if (openMs === null) return invalid("Posted opportunity has a malformed open date.");
    if (openMs > checkedMs) return invalid("Posted opportunity open date is in the future.");
  }

  const searchCloseDate = scalar(hit.closeDate);
  const detailCloseDate = scalar(detailData.closeDate);
  if (searchCloseDate && detailCloseDate) {
    const searchCloseMs = parseGrantsGovCloseDate(searchCloseDate);
    const detailCloseMs = parseGrantsGovCloseDate(detailCloseDate);
    if (searchCloseMs === null || detailCloseMs === null || searchCloseMs !== detailCloseMs) {
      return invalid("Search2 and fetchOpportunity close dates are malformed or inconsistent.");
    }
  }
  const closeDate = searchCloseDate || detailCloseDate;
  if (status === "posted" && closeDate) {
    const closeMs = parseGrantsGovCloseDate(closeDate);
    if (closeMs === null) return invalid("Posted opportunity has a malformed close date.");
    if (closeMs < checkedMs) return invalid("Posted opportunity close date has elapsed; current open status is not verified.");
  }

  const sourceRevision = scalar(detailData.revision) || null;
  return {
    verification: status === "posted" ? "verified_open" : "verified_not_open",
    sourceStatus: status as GrantsGovVerification["sourceStatus"],
    sourceOpenDate: searchOpenDate || null,
    sourceCloseDate: closeDate || null,
    reason: status === "posted"
      ? "Both official endpoints match the stored identity; Grants.gov reports posted and any published close date is current."
      : "Both official endpoints match the stored identity; Grants.gov does not report posted.",
    checkedAt,
    sourceRevision,
    identity,
  };
}
