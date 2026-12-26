import {
  canonicalSourceRunManifest,
  sha256ResponseBytes,
  sha256ResponsePages,
  signSourceRunManifest,
  verifySourceRunManifestSignature,
  type SourceRunManifest,
} from "../functions/_shared/source-run-attestation.ts";

const manifest: SourceRunManifest = {
  protocolVersion: "1",
  keyId: "test-key-2026-01",
  organizationId: "fe577b61-ce5a-4a47-9663-32cf9a19b2d7",
  sourceRegistryId: "123e4567-e89b-42d3-a456-426614174000",
  runId: "223e4567-e89b-42d3-a456-426614174000",
  importerKey: "ted",
  sourceName: "TED Europe public procurement Search API",
  officialEndpoint: "https://api.ted.europa.eu/v3/notices/search",
  adapterVersion: "ted-notices-v1",
  responseSha256: "a".repeat(64),
  fetchedAtMs: 1798286400000,
  completedAtMs: 1798286403000,
  httpStatus: 200,
  fetchedCount: 21,
  parsedCount: 20,
  candidateCount: 18,
  insertedCount: 12,
  duplicateCount: 3,
  rejectedCount: 2,
  errorCount: 1,
  nonce: "abcdefghijklmnopqrstuv",
};

// Test-only key. Never copy this value into a deployed secret or production DB.
const TEST_KEY_HEX = "11".repeat(32);

Deno.test("canonical manifest uses the fixed domain and UTF-8 byte lengths", () => {
  const value = { ...manifest, sourceName: "TED — procurement" };
  const bytes = canonicalSourceRunManifest(value);
  const text = new TextDecoder().decode(bytes);
  if (!text.startsWith("VELORA-SOURCE-RUN-ATTESTATION-V1\n")) {
    throw new Error("Missing domain separation prefix");
  }
  if (!text.includes("19:TED — procurement\n")) {
    throw new Error("Field length must count UTF-8 bytes, including non-ASCII characters");
  }
  if (!text.includes("13:1798286400000")) {
    throw new Error("Timestamp must be encoded as decimal Unix milliseconds");
  }
});

Deno.test("V1 canonical manifest matches the independent golden HMAC vector", async () => {
  // Fixed cross-runtime vector: Python hashlib/hmac over the documented byte format.
  // The Unicode source name ensures byte lengths are UTF-8 lengths, not JS character counts.
  const vector = { ...manifest, sourceName: "TED — procurement" };
  const canonical = canonicalSourceRunManifest(vector);
  if (canonical.byteLength !== 437) {
    throw new Error(`Golden canonical byte length mismatch: ${canonical.byteLength}`);
  }
  const signature = await signSourceRunManifest(vector, TEST_KEY_HEX);
  if (signature !== "d70ced72a57a5acd7abfd24357b81b7d26391545147c8e32ea2eee80d8e01b20") {
    throw new Error("V1 canonical message or HMAC differs from the independent golden vector");
  }
});

Deno.test("HMAC signature verifies only the exact canonical manifest", async () => {
  const signature = await signSourceRunManifest(manifest, TEST_KEY_HEX);
  if (!await verifySourceRunManifestSignature(manifest, signature, TEST_KEY_HEX)) {
    throw new Error("Valid signature did not verify");
  }
  if (await verifySourceRunManifestSignature(
    { ...manifest, insertedCount: manifest.insertedCount + 1 }, signature, TEST_KEY_HEX,
  )) {
    throw new Error("Modified manifest unexpectedly verified");
  }
  if (await verifySourceRunManifestSignature(manifest, signature, "22".repeat(32))) {
    throw new Error("Wrong key unexpectedly verified");
  }
});

Deno.test("manifest rejects invalid timestamps, malformed digest and negative counts", () => {
  for (const invalid of [
    { ...manifest, fetchedAtMs: 1798286400 },
    { ...manifest, fetchedAtMs: -1 },
    { ...manifest, fetchedAtMs: 1798286400000.5 },
    { ...manifest, responseSha256: "A".repeat(64) },
    { ...manifest, fetchedCount: -1 },
    { ...manifest, parsedCount: 1.5 },
    { ...manifest, completedAtMs: 1798286399000 },
  ]) {
    let rejected = false;
    try {
      canonicalSourceRunManifest(invalid);
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("Invalid manifest was accepted");
  }
});


Deno.test("single-response digest hashes exact HTTP body bytes", async () => {
  const bytes = new TextEncoder().encode('{ "a": 1, "b": "☃" }');
  const digest = await sha256ResponseBytes(bytes);
  if (digest !== "c05780cebf4403f4a25c70bb35f4f6a6f8aeedc0f4c035a937c41e632d57edf6") {
    throw new Error("Raw response-byte SHA-256 differs from the independent vector");
  }
  const reserialized = new TextEncoder().encode(JSON.stringify(JSON.parse(new TextDecoder().decode(bytes))));
  if (await sha256ResponseBytes(reserialized) === digest) {
    throw new Error("Fixture must distinguish raw bytes from JSON re-serialization");
  }
});

Deno.test("multi-page digest uses ordered, length-prefixed raw response bytes", async () => {
  const pages = [
    new TextEncoder().encode('{"a":1}'),
    new TextEncoder().encode('{"b":"☃"}'),
  ];
  const digest = await sha256ResponsePages(pages);
  if (digest !== "312efc433545a6028deba1f6c266243d28c3bed089725e1515ca7e1e964a54b1") {
    throw new Error("Multi-page raw-byte digest differs from the independent vector");
  }
  if (await sha256ResponsePages([...pages].reverse()) === digest) {
    throw new Error("Page ordering must affect the aggregate response digest");
  }
  let rejected = false;
  try { await sha256ResponsePages([]); } catch { rejected = true; }
  if (!rejected) throw new Error("Empty page list unexpectedly accepted");
});
