/**
 * Canonical HMAC-SHA-256 attestation primitives for scheduled source importers.
 *
 * This module deliberately does not read environment variables or call Supabase.
 * Callers must supply the separately provisioned importer key. Never use the
 * Supabase service-role JWT, scheduler token, or user credentials as this key.
 *
 * Canonical timestamps are integer Unix milliseconds, matching the database
 * attestation contract. Accepted values must be plausible millisecond epochs.
 */
export interface SourceRunManifest {
  protocolVersion: "1";
  keyId: string;
  organizationId: string;
  sourceRegistryId: string;
  runId: string;
  importerKey: string;
  sourceName: string;
  officialEndpoint: string;
  adapterVersion: string;
  responseSha256: string;
  fetchedAtMs: number;
  completedAtMs: number;
  httpStatus: number;
  fetchedCount: number;
  parsedCount: number;
  candidateCount: number;
  insertedCount: number;
  duplicateCount: number;
  rejectedCount: number;
  errorCount: number;
  nonce: string;
}

const DOMAIN = "VELORA-SOURCE-RUN-ATTESTATION-V1\n";
const HEX_32 = /^[0-9a-f]{64}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const NONCE = /^[A-Za-z0-9_-]{22,128}$/;
const MIN_EPOCH_MS = 1_000_000_000_000;

function canonicalMilliseconds(value: number, field: string): string {
  if (!Number.isSafeInteger(value) || value < MIN_EPOCH_MS) {
    throw new Error(`${field} must be a plausible integer Unix timestamp in milliseconds`);
  }
  return String(value);
}

function canonicalFields(m: SourceRunManifest): string[] {
  if (m.protocolVersion !== "1") throw new Error("Unsupported attestation protocol version");
  if (!m.keyId.trim() || !m.importerKey.trim() || !m.sourceName.trim() ||
      !m.officialEndpoint.startsWith("https://") || !m.adapterVersion.trim()) {
    throw new Error("Manifest identity fields are incomplete");
  }
  if (!UUID.test(m.organizationId) || !UUID.test(m.sourceRegistryId) || !UUID.test(m.runId)) {
    throw new Error("Manifest identifiers must be canonical UUIDs");
  }
  if (!HEX_32.test(m.responseSha256)) throw new Error("responseSha256 must be lowercase SHA-256 hex");
  if (!Number.isSafeInteger(m.httpStatus) || m.httpStatus < 100 || m.httpStatus > 599) {
    throw new Error("httpStatus must be an integer HTTP status");
  }
  for (const [field, value] of Object.entries({
    fetchedCount: m.fetchedCount,
    parsedCount: m.parsedCount,
    candidateCount: m.candidateCount,
    insertedCount: m.insertedCount,
    duplicateCount: m.duplicateCount,
    rejectedCount: m.rejectedCount,
    errorCount: m.errorCount,
  })) {
    if (!Number.isSafeInteger(value) || value < 0) {
      throw new Error(`${field} must be a non-negative safe integer`);
    }
  }
  if (!NONCE.test(m.nonce)) throw new Error("nonce must be 22-128 URL-safe characters");
  const fetched = canonicalMilliseconds(m.fetchedAtMs, "fetchedAtMs");
  const completed = canonicalMilliseconds(m.completedAtMs, "completedAtMs");
  if (m.completedAtMs < m.fetchedAtMs) throw new Error("completedAtMs precedes fetchedAtMs");

  return [
    m.protocolVersion, m.keyId, m.organizationId.toLowerCase(),
    m.sourceRegistryId.toLowerCase(), m.runId.toLowerCase(), m.importerKey,
    m.sourceName, m.officialEndpoint, m.adapterVersion, m.responseSha256,
    fetched, completed, String(m.httpStatus), String(m.fetchedCount),
    String(m.parsedCount), String(m.candidateCount), String(m.insertedCount),
    String(m.duplicateCount), String(m.rejectedCount), String(m.errorCount), m.nonce,
  ];
}

export function canonicalSourceRunManifest(m: SourceRunManifest): Uint8Array {
  const encoder = new TextEncoder();
  const fields = canonicalFields(m);
  const chunks = [encoder.encode(DOMAIN)];
  for (const field of fields) {
    const bytes = encoder.encode(field);
    chunks.push(encoder.encode(`${bytes.byteLength}:`), bytes, encoder.encode("\n"));
  }
  const size = chunks.reduce((total, chunk) => total + chunk.byteLength, 0);
  const output = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    output.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return output;
}

function decodeHex(value: string): Uint8Array {
  if (!/^(?:[0-9a-f]{2}){32,}$/.test(value)) {
    throw new Error("Attestation key must be at least 32 bytes of lowercase hex");
  }
  return Uint8Array.from(value.match(/.{2}/g)!, (byte) => Number.parseInt(byte, 16));
}

export async function signSourceRunManifest(manifest: SourceRunManifest, keyHex: string): Promise<string> {
  const key = await crypto.subtle.importKey("raw", decodeHex(keyHex), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, canonicalSourceRunManifest(manifest));
  return Array.from(new Uint8Array(signature), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function verifySourceRunManifestSignature(
  manifest: SourceRunManifest, signatureHex: string, keyHex: string,
): Promise<boolean> {
  if (!HEX_32.test(signatureHex)) return false;
  const key = await crypto.subtle.importKey("raw", decodeHex(keyHex), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const signature = Uint8Array.from(signatureHex.match(/.{2}/g)!, (byte) => Number.parseInt(byte, 16));
  return await crypto.subtle.verify("HMAC", key, signature, canonicalSourceRunManifest(manifest));
}


/** Hash exact HTTP response bytes obtained from Response.arrayBuffer(). */
export async function sha256ResponseBytes(responseBytes: Uint8Array): Promise<string> {
  if (!(responseBytes instanceof Uint8Array)) throw new Error("Response body must be raw Uint8Array bytes");
  const digest = await crypto.subtle.digest("SHA-256", responseBytes);
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/**
 * Hash multi-page responses as an ordered, unambiguous byte stream:
 * domain LF, page-count ":" LF, then each byte-length ":" raw-bytes LF.
 * No JSON parsing or re-serialization is involved.
 */
export async function sha256ResponsePages(pages: readonly Uint8Array[]): Promise<string> {
  if (!Array.isArray(pages) || pages.length < 1 || pages.some((page) => !(page instanceof Uint8Array))) {
    throw new Error("At least one raw response page is required");
  }
  const encoder = new TextEncoder();
  const chunks: Uint8Array[] = [encoder.encode("VELORA-SOURCE-RESPONSE-PAGES-V1\n")];
  chunks.push(encoder.encode(String(pages.length) + ":\n"));
  for (const page of pages) {
    chunks.push(encoder.encode(String(page.byteLength) + ":"), page, encoder.encode("\n"));
  }
  const totalBytes = chunks.reduce((total, chunk) => total + chunk.byteLength, 0);
  const framed = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    framed.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return await sha256ResponseBytes(framed);
}

/** Return the exact V1 fields signed by signSourceRunManifest, in database order. */
export function sourceRunManifestFields(manifest: SourceRunManifest): string[] {
  return canonicalFields(manifest);
}
