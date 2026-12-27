/**
 * Canonical V2 finalization-request fingerprint primitives.
 *
 * This is deliberately not wired into production importers yet. The matching
 * SQL encoder and signed V2 manifest must land before callers can rely on it.
 * JSON objects use UTF-8-byte-sorted keys; arrays retain order. Numbers are
 * restricted to safe integers so PostgreSQL JSONB and JavaScript cannot
 * disagree through decimal/exponent formatting.
 */

export type CanonicalJson =
  | null | boolean | number | string
  | CanonicalJson[]
  | { [key: string]: CanonicalJson };

export interface TedFinalizationRequest {
  source: "ted";
  runId: string;
  stateId: string;
  leaseUpdatedAt: string;
  iterationNextToken: string | null;
  pagesFetched: number;
  noticesFetched: number;
  firstTotalNoticeCount: number | null;
  iterationStatus: string;
  iterationCompletedAt: string | null;
  fetchedCount: number;
  candidateCount: number;
  insertedCount: number;
  duplicateCount: number;
  rejectedCount: number;
  resultSummary: CanonicalJson;
}

export interface WorldBankFinalizationRequest {
  source: "worldbank";
  runId: string;
  notices: CanonicalJson[];
  fetchedCount: number;
  candidateCount: number;
  insertedCount: number;
  duplicateCount: number;
  rejectedCount: number;
  resultSummary: CanonicalJson;
}

const DOMAIN = "VELORA-SOURCE-FINALIZATION-REQUEST-V2\n";
const encoder = new TextEncoder();

function compareUtf8(a: string, b: string): number {
  const aa = encoder.encode(a);
  const bb = encoder.encode(b);
  const n = Math.min(aa.length, bb.length);
  for (let i = 0; i < n; i++) if (aa[i] !== bb[i]) return aa[i] - bb[i];
  return aa.length - bb.length;
}

function canonicalJson(value: CanonicalJson, depth = 0): string {
  if (depth > 64) throw new Error("Canonical JSON nesting exceeds 64 levels");
  if (value === null) return "null";
  if (typeof value === "boolean") return value ? "true" : "false";
  if (typeof value === "string") return JSON.stringify(value);
  if (typeof value === "number") {
    if (!Number.isSafeInteger(value)) throw new Error("Canonical JSON numbers must be safe integers");
    return String(value);
  }
  if (Array.isArray(value)) {
    return "[" + value.map((item) => canonicalJson(item, depth + 1)).join(",") + "]";
  }
  if (typeof value !== "object" || Object.getPrototypeOf(value) !== Object.prototype) {
    throw new Error("Canonical JSON accepts only plain objects, arrays and JSON primitives");
  }
  const keys = Object.keys(value).sort(compareUtf8);
  return "{" + keys.map((key) => {
    const item = value[key];
    if (item === undefined) throw new Error("Canonical JSON does not permit undefined values");
    return JSON.stringify(key) + ":" + canonicalJson(item, depth + 1);
  }).join(",") + "}";
}

function assertCount(value: number, name: string): void {
  if (!Number.isSafeInteger(value) || value < 0) throw new Error(name + " must be a non-negative safe integer");
}

function frame(fields: readonly string[]): Uint8Array {
  const chunks: Uint8Array[] = [encoder.encode(DOMAIN)];
  for (const field of fields) {
    const bytes = encoder.encode(field);
    chunks.push(encoder.encode(String(bytes.byteLength) + ":"), bytes, encoder.encode("\n"));
  }
  const output = new Uint8Array(chunks.reduce((n, part) => n + part.byteLength, 0));
  let offset = 0;
  for (const part of chunks) { output.set(part, offset); offset += part.byteLength; }
  return output;
}

function validateUuid(value: string, name: string): void {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value)) {
    throw new Error(name + " must be a UUID");
  }
}

export function canonicalTedFinalizationRequest(request: TedFinalizationRequest): Uint8Array {
  if (request.source !== "ted") throw new Error("TED request source discriminator mismatch");
  validateUuid(request.runId, "runId");
  validateUuid(request.stateId, "stateId");
  if (!request.leaseUpdatedAt || !request.iterationStatus) throw new Error("TED lease and iteration status are required");
  for (const [name, value] of Object.entries({
    pagesFetched: request.pagesFetched, noticesFetched: request.noticesFetched,
    fetchedCount: request.fetchedCount, candidateCount: request.candidateCount,
    insertedCount: request.insertedCount, duplicateCount: request.duplicateCount,
    rejectedCount: request.rejectedCount,
  })) assertCount(value, name);
  if (request.firstTotalNoticeCount !== null) {
    assertCount(request.firstTotalNoticeCount, "firstTotalNoticeCount");
  }
  return frame([
    "ted", request.runId.toLowerCase(), request.stateId.toLowerCase(),
    request.leaseUpdatedAt, canonicalJson(request.iterationNextToken),
    String(request.pagesFetched), String(request.noticesFetched),
    canonicalJson(request.firstTotalNoticeCount), request.iterationStatus,
    canonicalJson(request.iterationCompletedAt), String(request.fetchedCount),
    String(request.candidateCount), String(request.insertedCount),
    String(request.duplicateCount), String(request.rejectedCount),
    canonicalJson(request.resultSummary),
  ]);
}

export function canonicalWorldBankFinalizationRequest(request: WorldBankFinalizationRequest): Uint8Array {
  if (request.source !== "worldbank") throw new Error("World Bank request source discriminator mismatch");
  validateUuid(request.runId, "runId");
  for (const [name, value] of Object.entries({
    fetchedCount: request.fetchedCount, candidateCount: request.candidateCount,
    insertedCount: request.insertedCount, duplicateCount: request.duplicateCount,
    rejectedCount: request.rejectedCount,
  })) assertCount(value, name);
  return frame([
    "worldbank", request.runId.toLowerCase(), canonicalJson(request.notices),
    String(request.fetchedCount), String(request.candidateCount),
    String(request.insertedCount), String(request.duplicateCount),
    String(request.rejectedCount), canonicalJson(request.resultSummary),
  ]);
}

export async function sha256FinalizationRequest(canonicalRequest: Uint8Array): Promise<string> {
  if (!(canonicalRequest instanceof Uint8Array) || canonicalRequest.byteLength === 0) {
    throw new Error("Canonical finalization request bytes are required");
  }
  const digest = await crypto.subtle.digest("SHA-256", canonicalRequest);
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}
