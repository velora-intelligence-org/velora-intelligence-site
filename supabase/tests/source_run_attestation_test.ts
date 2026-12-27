import {
  canonicalSourceRunManifest,
  sha256ResponseBytes,
  sha256ResponsePages,
  signSourceRunManifest,
  verifySourceRunManifestSignature,
  type SourceRunManifest,
} from "../functions/_shared/source-run-attestation.ts";
import {
  canonicalTedFinalizationRequest,
  canonicalWorldBankFinalizationRequest,
  sha256FinalizationRequest,
  frameSourceFinalizationRequestV2,
  type TedFinalizationRequest,
  type WorldBankFinalizationRequest,
  type CanonicalJson,
} from "../functions/_shared/source-finalization-request.ts";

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


const tedRequest: TedFinalizationRequest = {
  source: "ted",
  runId: "223e4567-e89b-42d3-a456-426614174000",
  stateId: "523e4567-e89b-42d3-a456-426614174000",
  leaseUpdatedAt: "2026-12-27T12:00:00.000Z",
  iterationNextToken: "next-page-token",
  pagesFetched: 2,
  noticesFetched: 40,
  firstTotalNoticeCount: 91,
  iterationStatus: "running",
  iterationCompletedAt: null,
  fetchedCount: 40,
  candidateCount: 35,
  insertedCount: 20,
  duplicateCount: 15,
  rejectedCount: 5,
  resultSummary: { z: true, nested: { beta: 2, alpha: 1 }, a: "summary" },
};

const worldBankRequest: WorldBankFinalizationRequest = {
  source: "worldbank",
  runId: "223e4567-e89b-42d3-a456-426614174000",
  notices: [{ id: "OP123", title: "Road works", source_url: "https://projects.worldbank.org/example" }],
  fetchedCount: 10,
  candidateCount: 8,
  insertedCount: 5,
  duplicateCount: 3,
  rejectedCount: 2,
  resultSummary: { latest_window: true, page_size: 200 },
};

Deno.test("V2 TED request fingerprint binds every finalizer argument", async () => {
  const baseline = canonicalTedFinalizationRequest(tedRequest);
  const variants: TedFinalizationRequest[] = [
    { ...tedRequest, iterationNextToken: "different-token" },
    { ...tedRequest, pagesFetched: 3 },
    { ...tedRequest, noticesFetched: 41 },
    { ...tedRequest, firstTotalNoticeCount: 92 },
    { ...tedRequest, iterationStatus: "completed" },
    { ...tedRequest, iterationCompletedAt: "2026-12-27T12:01:00.000Z" },
    { ...tedRequest, insertedCount: 19 },
    { ...tedRequest, resultSummary: { z: true, changed: true } },
  ];
  for (const variant of variants) {
    if (new TextDecoder().decode(canonicalTedFinalizationRequest(variant)) === new TextDecoder().decode(baseline)) {
      throw new Error("Changed TED finalizer argument did not change canonical request bytes");
    }
  }
  if (!/^[0-9a-f]{64}$/.test(await sha256FinalizationRequest(baseline))) {
    throw new Error("TED request fingerprint is not lowercase SHA-256 hex");
  }
});

Deno.test("V2 World Bank request fingerprint binds notices, counters and summary", () => {
  const baseline = new TextDecoder().decode(canonicalWorldBankFinalizationRequest(worldBankRequest));
  const variants: WorldBankFinalizationRequest[] = [
    { ...worldBankRequest, notices: [{ id: "OP124" }] },
    { ...worldBankRequest, fetchedCount: 11 },
    { ...worldBankRequest, candidateCount: 9 },
    { ...worldBankRequest, insertedCount: 4 },
    { ...worldBankRequest, duplicateCount: 4 },
    { ...worldBankRequest, rejectedCount: 3 },
    { ...worldBankRequest, resultSummary: { latest_window: false, page_size: 200 } },
  ];
  for (const variant of variants) {
    if (new TextDecoder().decode(canonicalWorldBankFinalizationRequest(variant)) === baseline) {
      throw new Error("Changed World Bank finalizer argument did not change canonical request bytes");
    }
  }
});

Deno.test("V2 canonical JSON ignores object insertion order but preserves array order and null types", () => {
  const a = canonicalWorldBankFinalizationRequest({
    ...worldBankRequest, notices: [{ b: 2, a: 1 }, null, "null"],
    resultSummary: { z: 1, a: { y: true, x: false } },
  });
  const b = canonicalWorldBankFinalizationRequest({
    ...worldBankRequest, notices: [{ a: 1, b: 2 }, null, "null"],
    resultSummary: { a: { x: false, y: true }, z: 1 },
  });
  if (new TextDecoder().decode(a) !== new TextDecoder().decode(b)) {
    throw new Error("Object key insertion order changed canonical JSON");
  }
  const reordered = canonicalWorldBankFinalizationRequest({
    ...worldBankRequest, notices: ["null", null, { a: 1, b: 2 }],
    resultSummary: { a: { x: false, y: true }, z: 1 },
  });
  if (new TextDecoder().decode(a) === new TextDecoder().decode(reordered)) {
    throw new Error("Array order must remain significant");
  }
});

Deno.test("V2 canonical JSON rejects unsafe numeric and non-JSON values", () => {
  let rejectedFraction = false;
  try {
    canonicalWorldBankFinalizationRequest({
      ...worldBankRequest, resultSummary: { amount: 1.25 } as unknown as CanonicalJson,
    });
  } catch { rejectedFraction = true; }
  if (!rejectedFraction) throw new Error("Fractional JSON number unexpectedly accepted");
  let rejectedUndefined = false;
  try {
    canonicalWorldBankFinalizationRequest({
      ...worldBankRequest, resultSummary: { absent: undefined } as unknown as CanonicalJson,
    });
  } catch { rejectedUndefined = true; }
  if (!rejectedUndefined) throw new Error("Undefined JSON property unexpectedly accepted");
});


Deno.test("V2 TED nullable token and literal string remain distinct", () => {
  const nullToken = canonicalTedFinalizationRequest({ ...tedRequest, iterationNextToken: null });
  const literalToken = canonicalTedFinalizationRequest({ ...tedRequest, iterationNextToken: "null" });
  if (new TextDecoder().decode(nullToken) === new TextDecoder().decode(literalToken)) {
    throw new Error("Null iteration token collided with the literal string 'null'");
  }
  const nullTotal = canonicalTedFinalizationRequest({ ...tedRequest, firstTotalNoticeCount: null });
  const numericTotal = canonicalTedFinalizationRequest({ ...tedRequest, firstTotalNoticeCount: 0 });
  if (new TextDecoder().decode(nullTotal) === new TextDecoder().decode(numericTotal)) {
    throw new Error("Null TED total notice count collided with numeric zero");
  }
});


Deno.test("V2 canonical JSON rejects sparse arrays and non-index array properties", () => {
  const sparse = new Array(1) as unknown as CanonicalJson[];
  const extra = [] as unknown as CanonicalJson[] & { metadata?: string };
  extra.metadata = "not JSON array content";
  for (const notices of [sparse, extra]) {
    let rejected = false;
    try {
      canonicalWorldBankFinalizationRequest({ ...worldBankRequest, notices });
    } catch { rejected = true; }
    if (!rejected) throw new Error("Sparse or extended array unexpectedly accepted");
  }
});

Deno.test("V2 canonical JSON rejects PostgreSQL-incompatible strings and accessors", () => {
  const invalidValues: CanonicalJson[] = [
    "embedded\u0000nul",
    "unpaired high \ud800",
    "unpaired low \udc00",
    { ["bad\u0000key"]: "value" },
  ];
  for (const resultSummary of invalidValues) {
    let rejected = false;
    try {
      canonicalWorldBankFinalizationRequest({
        ...worldBankRequest, resultSummary,
      });
    } catch { rejected = true; }
    if (!rejected) throw new Error("PostgreSQL-incompatible canonical string unexpectedly accepted");
  }

  const accessor = {} as { unsafe?: string };
  Object.defineProperty(accessor, "unsafe", {
    enumerable: true,
    get: () => "side effect",
  });
  let rejectedAccessor = false;
  try {
    canonicalWorldBankFinalizationRequest({
      ...worldBankRequest, resultSummary: accessor as CanonicalJson,
    });
  } catch { rejectedAccessor = true; }
  if (!rejectedAccessor) throw new Error("Accessor-backed object unexpectedly accepted");

  const symbolKeyed = { visible: true, [Symbol("hidden")]: false } as unknown as CanonicalJson;
  let rejectedSymbol = false;
  try {
    canonicalWorldBankFinalizationRequest({
      ...worldBankRequest, resultSummary: symbolKeyed,
    });
  } catch { rejectedSymbol = true; }
  if (!rejectedSymbol) throw new Error("Symbol-keyed object unexpectedly accepted");
});


Deno.test("V2 request framing matches the SQL UTF-8 byte and SHA-256 golden vectors", async () => {
  const bytes = frameSourceFinalizationRequestV2(["é", "x"]);
  const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
  const expectedHex = "56454c4f52412d534f555243452d46494e414c495a4154494f4e2d524551554553542d56320a323ac3a90a313a780a";
  if (hex !== expectedHex) {
    throw new Error("TypeScript V2 framed bytes differ from the SQL golden vector");
  }
  const digest = await sha256FinalizationRequest(bytes);
  if (digest !== "03a6f7c67277ef54c44c234c95283b17162eb28523cd4ea163ccfc352a60c623") {
    throw new Error("TypeScript V2 SHA-256 differs from the SQL golden vector");
  }
});

Deno.test("V2 request framing rejects empty, sparse and non-string field arrays", () => {
  const invalid = [
    [],
    new Array(1),
    ["valid", 1] as unknown as string[],
  ];
  for (const fields of invalid) {
    let rejected = false;
    try { frameSourceFinalizationRequestV2(fields); } catch { rejected = true; }
    if (!rejected) throw new Error("Invalid V2 framing fields unexpectedly accepted");
  }
});
