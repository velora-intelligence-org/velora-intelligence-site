export type SendFailureState = "held" | "send_uncertain";
export type ProviderOutcome = "accepted" | "send_uncertain";

/** Once the Gmail send request starts, an exception is ambiguous and must never be retried automatically. */
export function classifySendFailure(sendStarted: boolean): SendFailureState {
  return sendStarted ? "send_uncertain" : "held";
}

/** Gmail acceptance requires both a successful HTTP response and a provider message ID. */
export function classifyProviderOutcome(responseOk: boolean, providerMessageId: unknown): ProviderOutcome {
  return responseOk && typeof providerMessageId === "string" && providerMessageId.trim().length > 0
    ? "accepted"
    : "send_uncertain";
}

function normalizedHeader(headers: Array<{name?: string; value?: string}> | undefined, name: string): string {
  const item = (headers || []).find((h) => String(h.name || "").toLowerCase() === name.toLowerCase());
  return String(item?.value || "").trim();
}

function addressMatches(header: string, recipient: string): boolean {
  const target = recipient.trim().toLowerCase();
  if (!target) return false;
  return header.toLowerCase().split(/[;,]/).some((part) => {
    const angle = part.match(/<([^<>]+)>/);
    const candidate = (angle?.[1] || part).trim().toLowerCase();
    return candidate === target;
  });
}

export type SentMessageCandidate = {
  id: string;
  threadId?: string;
  internalDate?: string;
  payload?: { headers?: Array<{name?: string; value?: string}> };
};

export type ReconciliationResult =
  | { status: "no_match"; candidateIds: [] }
  | { status: "ambiguous"; candidateIds: string[] }
  | { status: "review_candidate"; candidateIds: [string]; messageId: string; threadId: string | null };

/**
 * Produces review candidates only. It never changes action state or authorizes a retry.
 * A candidate requires exact recipient + subject and a bounded timestamp window.
 */
export function findSentMessageForReview(input: {
  recipient: string;
  subject: string;
  notBeforeMs: number;
  notAfterMs: number;
  messages: SentMessageCandidate[];
}): ReconciliationResult {
  const expectedSubject = input.subject.trim().replace(/\s+/g, " ").toLowerCase();
  const matches = (input.messages || []).filter((message) => {
    if (!message?.id || !message.internalDate) return false;
    const timestamp = Number(message.internalDate);
    if (!Number.isFinite(timestamp) || timestamp < input.notBeforeMs || timestamp > input.notAfterMs) return false;
    const headers = message.payload?.headers;
    const to = normalizedHeader(headers, "to");
    const subject = normalizedHeader(headers, "subject").replace(/\s+/g, " ").toLowerCase();
    return addressMatches(to, input.recipient) && subject === expectedSubject;
  });
  const ids = matches.map((message) => message.id);
  if (matches.length === 0) return { status: "no_match", candidateIds: [] };
  if (matches.length > 1) return { status: "ambiguous", candidateIds: ids };
  return {
    status: "review_candidate",
    candidateIds: [matches[0].id],
    messageId: matches[0].id,
    threadId: matches[0].threadId || null
  };
}

/** Build a broad Gmail search restricted to Sent and a bounded UTC calendar window.
 * Exact timestamp, recipient, and subject checks must still run locally on returned messages.
 */
export function buildSentMailboxQuery(input: {
  recipient: string;
  notBeforeMs: number;
  notAfterMs: number;
}): string {
  const recipient = input.recipient.trim().toLowerCase();
  if (!/^[^\s<>@]+@[^\s<>@]+\.[^\s<>@]+$/.test(recipient))
    throw new Error("A valid recipient is required for Sent reconciliation.");
  if (!Number.isFinite(input.notBeforeMs) || !Number.isFinite(input.notAfterMs) ||
      input.notBeforeMs < 0 || input.notAfterMs < input.notBeforeMs)
    throw new Error("A valid bounded reconciliation time window is required.");
  const day = (value: number) => new Date(value).toISOString().slice(0, 10).replace(/-/g, "/");
  const beforeExclusive = new Date(input.notAfterMs);
  beforeExclusive.setUTCDate(beforeExclusive.getUTCDate() + 1);
  return `in:sent to:${recipient} after:${day(input.notBeforeMs)} before:${day(beforeExclusive.getTime())}`;
}
