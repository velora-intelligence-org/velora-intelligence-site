import {
  assertAllDnsAnswersGloballyRoutable,
  isGloballyRoutableDestination,
} from "./global-source-destination-policy.ts";

const MAX_RESPONSE_BYTES = 1_000_000;
const MAX_HEADER_BYTES = 32_768;
const CONNECT_TIMEOUT_MS = 3_000;
const TLS_TIMEOUT_MS = 3_000;
const READ_IDLE_TIMEOUT_MS = 3_000;
const TOTAL_TIMEOUT_MS = 10_000;

export interface PinnedHttpsDependencies {
  resolveDns?: (hostname: string, recordType: "A" | "AAAA") => Promise<string[]>;
  connect?: (validatedIp: string, port: number) => Promise<Deno.TcpConn>;
  startTls?: (
    socket: Deno.TcpConn,
    options: { hostname: string; alpnProtocols: string[]; caCerts?: string[] },
  ) => Promise<Deno.TlsConn>;
}

function remaining(deadline: number, phase: string): number {
  const ms = Math.min(READ_IDLE_TIMEOUT_MS, deadline - performance.now());
  if (ms <= 0) throw new Error(`Pinned HTTPS total deadline exceeded during ${phase}.`);
  return ms;
}

async function within<T>(promise: Promise<T>, ms: number, phase: string, signal?: AbortSignal): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let abortHandler: (() => void) | undefined;
  try {
    if (signal?.aborted) throw signal.reason ?? new DOMException("The operation was aborted.", "AbortError");
    const races: Promise<T>[] = [promise, new Promise<T>((_, reject) => {
      timer = setTimeout(() => reject(new Error(`Pinned HTTPS ${phase} timeout.`)), ms);
    })];
    if (signal) races.push(new Promise<T>((_, reject) => {
      abortHandler = () => reject(signal.reason ?? new DOMException("The operation was aborted.", "AbortError"));
      signal.addEventListener("abort", abortHandler, { once: true });
    }));
    return await Promise.race(races);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
    if (signal && abortHandler) signal.removeEventListener("abort", abortHandler);
  }
}

function hostForSocket(hostname: string): string {
  return hostname.startsWith("[") && hostname.endsWith("]")
    ? hostname.slice(1, -1)
    : hostname;
}

async function resolveAndPin(hostname: string, deadline: number, resolveDns: NonNullable<PinnedHttpsDependencies["resolveDns"]>, signal?: AbortSignal): Promise<string> {
  const host = hostForSocket(hostname);
  if (isGloballyRoutableDestination(host)) return host;

  // IP-looking literals must never fall through to DNS resolution.
  if (/^[0-9.]+$/.test(host) || host.includes(":")) {
    throw new Error("Malformed or non-global IP literal blocked.");
  }
  const dnsName = host.replace(/\.$/, "").toLowerCase();
  if (!dnsName || dnsName === "localhost" || /\.(localhost|local|internal|test)$/.test(dnsName)) {
    throw new Error("Reserved hostname blocked.");
  }

  async function lookup(recordType: "A" | "AAAA"): Promise<string[]> {
    try {
      return await within(
        resolveDns(dnsName, recordType),
        Math.min(1_500, remaining(deadline, `DNS ${recordType} lookup`)),
        `DNS ${recordType} lookup`,
        signal,
      );
    } catch (error) {
      // A missing record family is normal; timeout, resolver failure, and all
      // other errors are not evidence that the destination is safe.
      if (error instanceof Deno.errors.NotFound) return [];
      throw new Error(`DNS ${recordType} lookup failed; destination blocked.`);
    }
  }
  const [a, aaaa] = await Promise.all([lookup("A"), lookup("AAAA")]);
  const answers = [...a, ...aaaa];
  const normalized = assertAllDnsAnswersGloballyRoutable(answers);
  return normalized[0];
}

function concat(parts: Uint8Array[], total: number): Uint8Array {
  const result = new Uint8Array(total);
  let offset = 0;
  for (const part of parts) {
    result.set(part, offset);
    offset += part.length;
  }
  return result;
}

function indexOfBytes(bytes: Uint8Array, needle: number[]): number {
  outer: for (let i = 0; i <= bytes.length - needle.length; i++) {
    for (let j = 0; j < needle.length; j++) if (bytes[i + j] !== needle[j]) continue outer;
    return i;
  }
  return -1;
}

function parseChunked(input: Uint8Array): Uint8Array {
  const text = new TextDecoder("latin1").decode(input);
  const chunks: Uint8Array[] = [];
  let cursor = 0;
  let total = 0;
  while (true) {
    const lineEnd = text.indexOf("\r\n", cursor);
    if (lineEnd < 0) throw new Error("Malformed chunked response: missing size line.");
    const sizeText = text.slice(cursor, lineEnd).split(";", 1)[0].trim();
    if (!/^[0-9a-fA-F]+$/.test(sizeText)) throw new Error("Malformed chunk size.");
    const size = Number.parseInt(sizeText, 16);
    if (!Number.isSafeInteger(size) || size < 0 || total + size > MAX_RESPONSE_BYTES) {
      throw new Error("Chunked response exceeds size limit.");
    }
    cursor = lineEnd + 2;
    if (size === 0) {
      const trailerEnd = text.indexOf("\r\n\r\n", cursor);
      if (text.slice(cursor, cursor + 2) === "\r\n") {
        cursor += 2;
      } else if (trailerEnd >= 0) {
        const trailers = text.slice(cursor, trailerEnd);
        if (trailers.split("\r\n").some((line) => !/^[!#$%&\'*+.^_`|~0-9A-Za-z-]+:\s*[\x20-\x7e\x80-\xff\t]*$/.test(line))) {
          throw new Error("Malformed chunk trailers.");
        }
        cursor = trailerEnd + 4;
      } else {
        throw new Error("Malformed chunked response: incomplete trailers.");
      }
      if (cursor !== text.length) throw new Error("Unexpected bytes after final chunk.");
      return concat(chunks, total);
    }
    if (cursor + size + 2 > input.length || text.slice(cursor + size, cursor + size + 2) !== "\r\n") {
      throw new Error("Truncated or malformed chunk data.");
    }
    chunks.push(input.slice(cursor, cursor + size));
    total += size;
    cursor += size + 2;
  }
}

export function parseHttpResponse(raw: Uint8Array): Response {
  const headerEnd = indexOfBytes(raw, [13, 10, 13, 10]);
  if (headerEnd < 0 || headerEnd > MAX_HEADER_BYTES) throw new Error("Missing or oversized HTTP response headers.");
  const headerText = new TextDecoder("latin1").decode(raw.slice(0, headerEnd));
  const lines = headerText.split("\r\n");
  const statusMatch = lines.shift()?.match(/^HTTP\/1\.[01] ([1-5][0-9]{2})(?: [\x20-\x7e]*)?$/);
  if (!statusMatch) throw new Error("Malformed HTTP status line.");
  const status = Number(statusMatch[1]);
  if (status < 200) throw new Error("Informational HTTP responses are not supported.");
  const headers = new Headers();
  const seen = new Set<string>();
  for (const line of lines) {
    if (/^[ \t]/.test(line)) throw new Error("Obsolete folded HTTP headers are rejected.");
    const colon = line.indexOf(":");
    if (colon <= 0) throw new Error("Malformed HTTP header.");
    const name = line.slice(0, colon);
    const value = line.slice(colon + 1).trim();
    if (!/^[!#$%&\'*+.^_`|~0-9A-Za-z-]+$/.test(name) || /[\x00-\x08\x0a-\x1f\x7f]/.test(value)) {
      throw new Error("Invalid HTTP header syntax.");
    }
    const lower = name.toLowerCase();
    if (seen.has(lower)) throw new Error("Duplicate HTTP response header rejected: " + lower);
    seen.add(lower);
    headers.set(name, value);
  }

  const bodyStart = headerEnd + 4;
  const wireBody = raw.slice(bodyStart);
  const transferEncoding = headers.get("transfer-encoding");
  const contentLength = headers.get("content-length");
  const contentEncoding = headers.get("content-encoding");
  if (contentEncoding && contentEncoding.toLowerCase() !== "identity") {
    throw new Error("Compressed source responses are not supported.");
  }
  if (transferEncoding && contentLength) throw new Error("Ambiguous Transfer-Encoding and Content-Length rejected.");
  if (transferEncoding && transferEncoding.toLowerCase() !== "chunked") {
    throw new Error("Unsupported HTTP transfer encoding.");
  }

  let body: Uint8Array;
  if (status === 204 || status === 304) {
    if (wireBody.length !== 0) throw new Error("Unexpected body for bodyless HTTP status.");
    body = new Uint8Array();
  } else if (transferEncoding) {
    body = parseChunked(wireBody);
  } else if (contentLength !== null) {
    if (!/^(0|[1-9][0-9]*)$/.test(contentLength)) throw new Error("Invalid Content-Length.");
    const expected = Number(contentLength);
    if (!Number.isSafeInteger(expected) || expected > MAX_RESPONSE_BYTES || expected !== wireBody.length) {
      throw new Error("Content-Length mismatch or response size limit exceeded.");
    }
    body = wireBody;
  } else {
    // Connection: close was requested; close-delimited framing is unambiguous here.
    if (wireBody.length > MAX_RESPONSE_BYTES) throw new Error("Response exceeds size limit.");
    body = wireBody;
  }
  if (body.length > MAX_RESPONSE_BYTES) throw new Error("Response exceeds size limit.");
  return new Response(status === 204 || status === 304 ? null : new TextDecoder("utf-8", { fatal: true }).decode(body), { status, headers });
}

async function writeAll(conn: { write(bytes: Uint8Array): Promise<number> }, bytes: Uint8Array, deadline: number, signal?: AbortSignal): Promise<void> {
  let offset = 0;
  while (offset < bytes.length) {
    const count = await within(conn.write(bytes.subarray(offset)), remaining(deadline, "write"), "write", signal);
    if (count <= 0) throw new Error("Socket closed while writing request.");
    offset += count;
  }
}

/**
 * HTTPS GET over a TCP socket pinned to an address validated from one DNS
 * answer set. TLS SNI and certificate identity remain bound to the URL host.
 * Redirects are returned to the caller and are never followed here.
 */
export async function fetchPinnedHttps(url: string, accept: string, dependencies: PinnedHttpsDependencies = {}, signal?: AbortSignal): Promise<Response> {
  const parsed = new URL(url);
  if (parsed.protocol !== "https:" || parsed.username || parsed.password ||
      (parsed.port !== "" && parsed.port !== "443")) {
    throw new Error("Only credential-free standard HTTPS destinations are supported.");
  }
  // Accept is interpolated into the raw HTTP/1.1 request. Reject control
  // characters and unreasonable values before DNS or socket activity.
  if (typeof accept !== "string" || accept.length > 512 || /[\u0000-\u001f\u007f]/.test(accept)) {
    throw new Error("Invalid Accept header.");
  }
  const originalHost = parsed.hostname;
  const deadline = performance.now() + TOTAL_TIMEOUT_MS;
  const resolveDns = dependencies.resolveDns ?? ((host, type) => Deno.resolveDns(host, type));
  const connect = dependencies.connect ?? (async (ip, port) =>
    await Deno.connect({ hostname: ip, port, transport: "tcp" }) as Deno.TcpConn);
  const startTls = dependencies.startTls ?? ((conn, options) => Deno.startTls(conn, options));
  const pinnedIp = await resolveAndPin(originalHost, deadline, resolveDns, signal);
  let socket: Deno.TcpConn | undefined;
  let tls: Deno.TlsConn | undefined;
  try {
    if (signal?.aborted) throw signal.reason ?? new DOMException("The operation was aborted.", "AbortError");
    const connectPromise = connect(pinnedIp, 443);
    try {
      socket = await within(connectPromise, Math.min(CONNECT_TIMEOUT_MS, remaining(deadline, "connect")), "connect", signal) as Deno.TcpConn;
    } catch (error) {
      // Deno.connect has no AbortSignal; close any socket that resolves late.
      void connectPromise.then((lateSocket) => lateSocket.close()).catch(() => {});
      throw error;
    }
    const tlsPromise = startTls(socket, { hostname: hostForSocket(originalHost), alpnProtocols: ["http/1.1"] });
    try {
      tls = await within(
        tlsPromise,
        Math.min(TLS_TIMEOUT_MS, remaining(deadline, "TLS")),
        "TLS handshake",
        signal,
      );
    } catch (error) {
      // TLS setup is not abortable; close a TLS connection that completes after timeout/cancellation.
      void tlsPromise.then((lateTls) => lateTls.close()).catch(() => {});
      throw error;
    }
    const target = (parsed.pathname || "/") + parsed.search;
    const request = [
      `GET ${target} HTTP/1.1`,
      `Host: ${parsed.host}`,
      "User-Agent: Velora-Source-Connector/1.0",
      `Accept: ${accept}`,
      "Accept-Encoding: identity",
      "Connection: close",
      "",
      "",
    ].join("\r\n");
    await writeAll(tls, new TextEncoder().encode(request), deadline, signal);

    const chunks: Uint8Array[] = [];
    let total = 0;
    const buffer = new Uint8Array(16_384);
    while (true) {
      const count = await within(
        tls.read(buffer),
        remaining(deadline, "response read"),
        "response read",
        signal,
      );
      if (count === null) break;
      if (count === 0) continue;
      total += count;
      if (total > MAX_RESPONSE_BYTES + MAX_HEADER_BYTES + 4) {
        throw new Error("HTTP response exceeds the configured byte limit.");
      }
      chunks.push(buffer.slice(0, count));
    }
    return parseHttpResponse(concat(chunks, total));
  } finally {
    try { tls?.close(); } catch { /* best effort */ }
    if (!tls) try { socket?.close(); } catch { /* best effort */ }
  }
}


const GRANTSGOV_POST_PATHS = new Set([
  "/v1/api/fetchOpportunity",
  "/v1/api/search2",
]);

/**
 * Grants.gov's read-only JSON POST transport. This intentionally accepts only
 * the two documented, fixed API paths on the official production/staging
 * hosts; it is not a general-purpose POST client. DNS answers are validated
 * and the TCP connection is pinned while TLS identity remains the URL host.
 * Redirects are returned to the caller and are never followed.
 */
export async function fetchPinnedHttpsPostJson(
  url: string,
  jsonBody: string,
  dependencies: PinnedHttpsDependencies = {},
  signal?: AbortSignal,
): Promise<Response> {
  const parsed = new URL(url);
  if (parsed.protocol !== "https:" || parsed.username || parsed.password ||
      (parsed.port !== "" && parsed.port !== "443") || parsed.search || parsed.hash ||
      !new Set(["api.grants.gov", "api.staging.grants.gov"]).has(parsed.hostname) ||
      !GRANTSGOV_POST_PATHS.has(parsed.pathname)) {
    throw new Error("Grants.gov POST destination is not an approved fixed HTTPS endpoint.");
  }
  if (typeof jsonBody !== "string" || new TextEncoder().encode(jsonBody).byteLength > 32_768) {
    throw new Error("Grants.gov JSON request body is missing or exceeds 32 KiB.");
  }
  let parsedBody: unknown;
  try { parsedBody = JSON.parse(jsonBody); } catch {
    throw new Error("Grants.gov request body must be valid JSON.");
  }
  if (parsedBody === null || typeof parsedBody !== "object" || Array.isArray(parsedBody)) {
    throw new Error("Grants.gov request body must be a JSON object.");
  }
  const body = parsedBody as Record<string, unknown>;
  const keys = Object.keys(body).sort();
  if (parsed.pathname === "/v1/api/fetchOpportunity") {
    if (keys.length !== 1 || keys[0] !== "opportunityId" ||
        typeof body.opportunityId !== "number" ||
        !Number.isSafeInteger(body.opportunityId) || body.opportunityId <= 0) {
      throw new Error("fetchOpportunity body does not match the fixed read-only request schema.");
    }
  } else {
    const expectedKeys = [
      "agencies", "aln", "eligibilities", "fundingCategories",
      "keyword", "oppNum", "oppStatuses", "rows",
    ];
    if (keys.length !== expectedKeys.length ||
        keys.some((key, index) => key !== expectedKeys[index]) ||
        body.rows !== "10" || body.keyword !== "" || body.eligibilities !== "" ||
        body.agencies !== "" || body.aln !== "" || body.fundingCategories !== "" ||
        body.oppStatuses !== "posted|forecasted|closed|archived" ||
        typeof body.oppNum !== "string" || body.oppNum.length < 1 ||
        body.oppNum.length > 128 || !/^[A-Za-z0-9._/-]+$/.test(body.oppNum)) {
      throw new Error("Search2 body does not match the fixed read-only request schema.");
    }
  }
  const bodyBytes = new TextEncoder().encode(jsonBody);
  const originalHost = parsed.hostname;
  const deadline = performance.now() + TOTAL_TIMEOUT_MS;
  const resolveDns = dependencies.resolveDns ?? ((host, type) => Deno.resolveDns(host, type));
  const connect = dependencies.connect ?? (async (ip, port) =>
    await Deno.connect({ hostname: ip, port, transport: "tcp" }) as Deno.TcpConn);
  const startTls = dependencies.startTls ?? ((conn, options) => Deno.startTls(conn, options));
  const pinnedIp = await resolveAndPin(originalHost, deadline, resolveDns, signal);
  let socket: Deno.TcpConn | undefined;
  let tls: Deno.TlsConn | undefined;
  try {
    if (signal?.aborted) throw signal.reason ?? new DOMException("The operation was aborted.", "AbortError");
    const connectPromise = connect(pinnedIp, 443);
    try {
      socket = await within(connectPromise, Math.min(CONNECT_TIMEOUT_MS, remaining(deadline, "connect")), "connect", signal) as Deno.TcpConn;
    } catch (error) {
      void connectPromise.then((lateSocket) => lateSocket.close()).catch(() => {});
      throw error;
    }
    const tlsPromise = startTls(socket, { hostname: hostForSocket(originalHost), alpnProtocols: ["http/1.1"] });
    try {
      tls = await within(tlsPromise, Math.min(TLS_TIMEOUT_MS, remaining(deadline, "TLS")), "TLS handshake", signal);
    } catch (error) {
      void tlsPromise.then((lateTls) => lateTls.close()).catch(() => {});
      throw error;
    }
    const requestHead = [
      `POST ${parsed.pathname} HTTP/1.1`,
      `Host: ${parsed.host}`,
      "User-Agent: VeloraReadOnlyGrantsVerifier/1.0",
      "Accept: application/json",
      "Content-Type: application/json",
      "Accept-Encoding: identity",
      `Content-Length: ${bodyBytes.byteLength}`,
      "Connection: close",
      "",
      "",
    ].join("\r\n");
    await writeAll(tls, new TextEncoder().encode(requestHead), deadline, signal);
    await writeAll(tls, bodyBytes, deadline, signal);

    const chunks: Uint8Array[] = [];
    let total = 0;
    const buffer = new Uint8Array(16_384);
    while (true) {
      const count = await within(tls.read(buffer), remaining(deadline, "response read"), "response read", signal);
      if (count === null) break;
      if (count === 0) continue;
      total += count;
      if (total > MAX_RESPONSE_BYTES + MAX_HEADER_BYTES + 4) {
        throw new Error("HTTP response exceeds the configured byte limit.");
      }
      chunks.push(buffer.slice(0, count));
    }
    return parseHttpResponse(concat(chunks, total));
  } finally {
    try { tls?.close(); } catch { /* best effort */ }
    if (!tls) try { socket?.close(); } catch { /* best effort */ }
  }
}
