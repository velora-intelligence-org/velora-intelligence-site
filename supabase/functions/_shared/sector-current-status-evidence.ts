export const SECTOR_STATUS_FRESHNESS_MS = 24 * 60 * 60 * 1000;
export const SECTOR_STATUS_RETRY_BACKOFF_MS = 15 * 60 * 1000;
export const SECTOR_PUBLICATION_FRESHNESS_MS = 30 * 24 * 60 * 60 * 1000;
export const SECTOR_CURRENT_STATUS_METHOD =
  "exact_title_open_signal_with_future_deadline_or_recent_publication";

export type SectorCurrentStatusDecision = {
  verification: "verified_open" | "verified_not_open" | "unverified";
  openSignals: string[];
  closureSignals: string[];
  hasFutureDeadline: boolean;
  hasRecentPublication: boolean;
  reason: string;
};

function normalize(value: string): string {
  return value.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    .replace(/[^a-z0-9]+/g, " ").replace(/\s+/g, " ").trim();
}

function timestamp(value: unknown): number {
  if (typeof value !== "string" || !value.trim()) return NaN;
  return Date.parse(value);
}

const OPEN_SIGNALS = [
  "applications are open",
  "applications currently open",
  "open for applications",
  "accepting applications",
  "apply now",
  "apply by",
  "submit your application",
  "submit an application",
  "open for bids",
  "bids are invited",
  "currently accepting bids",
  "submit your bid",
  "open for proposals",
  "accepting proposals",
  "submit your proposal",
  "tender is open",
  "open tender",
];

const CLOSURE_SIGNALS = [
  "no longer accepting applications",
  "position has been filled",
  "this position has been filled",
  "job is no longer available",
  "applications are closed",
  "tender has been cancelled",
  "procurement has been cancelled",
  "vacancy is closed",
  "opportunity is closed",
  "submission period has ended",
];

export function classifySectorOpportunityCurrentStatus(input: {
  titleMatch: boolean;
  pageText: string;
  deadlineAt?: string | null;
  publishedAt?: string | null;
  nowMs?: number;
}): SectorCurrentStatusDecision {
  const nowMs = input.nowMs ?? Date.now();
  const page = normalize(input.pageText);
  const openSignals = OPEN_SIGNALS.filter(signal => page.includes(normalize(signal)));
  const closureSignals = CLOSURE_SIGNALS.filter(signal => page.includes(normalize(signal)));
  const deadlineValue = typeof input.deadlineAt === "string" ? input.deadlineAt.trim() : "";
  const deadlineMs = timestamp(deadlineValue);
  const hasFutureDeadline = Number.isFinite(deadlineMs) && deadlineMs > nowMs;
  const publishedMs = timestamp(input.publishedAt);
  const hasRecentPublication = !deadlineValue && Number.isFinite(publishedMs) &&
    publishedMs <= nowMs && nowMs - publishedMs <= SECTOR_PUBLICATION_FRESHNESS_MS;

  if (!input.titleMatch) {
    return { verification: "unverified", openSignals, closureSignals, hasFutureDeadline,
      hasRecentPublication, reason: "The stored title did not match the approved publisher page." };
  }
  if (closureSignals.length) {
    return { verification: "verified_not_open", openSignals, closureSignals, hasFutureDeadline,
      hasRecentPublication, reason: "The exact-title publisher page contains an explicit closure signal." };
  }
  if (openSignals.length && (hasFutureDeadline || hasRecentPublication)) {
    return { verification: "verified_open", openSignals, closureSignals, hasFutureDeadline,
      hasRecentPublication, reason: "The exact-title publisher page contains an explicit open signal and a future deadline or recent publication date." };
  }
  return { verification: "unverified", openSignals, closureSignals, hasFutureDeadline,
    hasRecentPublication, reason: "Reachability/title match alone, or an open phrase without fresh deadline/publication evidence, is inconclusive." };
}

export function shouldRefreshSectorOpportunityStatus(input: {
  sourceCheckedAt?: string | null;
  currentStatus?: string | null;
  currentStatusCheckedAt?: string | null;
  currentStatusMethod?: string | null;
}, nowMs = Date.now()): boolean {
  const sourceChecked = timestamp(input.sourceCheckedAt);
  const sourceStale = !Number.isFinite(sourceChecked) || sourceChecked > nowMs || nowMs - sourceChecked > 30 * 24 * 60 * 60 * 1000;
  const isUnverified = input.currentStatus === "unverified" || input.currentStatus == null;
  const statusOwned = isUnverified || input.currentStatusMethod === SECTOR_CURRENT_STATUS_METHOD;
  const statusChecked = timestamp(input.currentStatusCheckedAt);
  const statusFreshness = isUnverified ? SECTOR_STATUS_RETRY_BACKOFF_MS : SECTOR_STATUS_FRESHNESS_MS;
  const noStatusCheckBackoff = !Number.isFinite(statusChecked) && Number.isFinite(sourceChecked) &&
    sourceChecked <= nowMs && nowMs - sourceChecked < SECTOR_STATUS_RETRY_BACKOFF_MS;
  const statusStale = statusOwned && (!Number.isFinite(statusChecked) || statusChecked > nowMs ||
    nowMs - statusChecked > statusFreshness) && !noStatusCheckBackoff;
  return sourceStale || statusStale;
}
