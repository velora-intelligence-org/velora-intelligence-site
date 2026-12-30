// Isolated Supabase Edge Runtime capability and pinned-transport integration probe.
// This worker is only mounted in CI; it is never deployed as a project function.
import { fetchPinnedHttps } from "../functions/_shared/pinned-https-transport.ts";

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response("POST required", { status: 405 });
  let input: { port?: number; caCert?: string; tlsHostname?: string; mode?: string; dnsMode?: string };
  try { input = await request.json(); } catch { return Response.json({ error: "invalid JSON" }, { status: 400 }); }
  const port = Number(input.port);
  const tlsHostname = input.tlsHostname ?? "source.example.com";
  if (!Number.isInteger(port) || port < 1 || port > 65535 || typeof input.caCert !== "string" ||
      typeof tlsHostname !== "string" || !/^[a-z0-9.-]+$/i.test(tlsHostname)) {
    return Response.json({ error: "port, CA certificate and valid TLS hostname required" }, { status: 400 });
  }

  if (input.mode === "pinned-transport") {
    const resolverCalls: string[] = [];
    const connectionTargets: string[] = [];
    try {
      const response = await fetchPinnedHttps(`https://${tlsHostname}/probe`, "text/plain", {
        resolveDns: async (_hostname, recordType) => {
          resolverCalls.push(recordType);
          if (input.dnsMode === "mixed" && recordType === "AAAA") return ["127.0.0.1"];
          if (input.dnsMode === "resolver-error" && recordType === "AAAA") throw new Error("injected DNS timeout");
          return recordType === "A" ? ["8.8.8.8"] : [];
        },
        connect: async (validatedIp, destinationPort) => {
          connectionTargets.push(`${validatedIp}:${destinationPort}`);
          if (validatedIp !== "8.8.8.8" || destinationPort !== 443) {
            throw new Error("Transport did not use the validated numeric destination.");
          }
          // The test connector maps the asserted validated IP to the local TLS
          // fixture. Production uses Deno.connect(validatedIp, 443) directly.
          return await Deno.connect({ hostname: "127.0.0.1", port }) as Deno.TcpConn;
        },
        startTls: async (socket, options) => Deno.startTls(socket, {
          ...options,
          caCerts: [input.caCert!],
        }),
      });
      return Response.json({
        ok: response.status === 200 && await response.text() === "edge-runtime-tcp-tls-ok",
        status: response.status,
        resolverCalls,
        connectionTargets,
        tlsHostname,
      });
    } catch (error) {
      return Response.json({
        ok: false,
        error: String(error),
        resolverCalls,
        connectionTargets,
        blockedBeforeConnect: connectionTargets.length === 0,
      }, { status: 500 });
    }
  }

  let conn: Deno.TcpConn | undefined;
  try {
    // Baseline runtime capability check: numeric TCP destination, DNS TLS identity.
    conn = await Deno.connect({ hostname: "127.0.0.1", port });
    const tls = await Deno.startTls(conn, { hostname: tlsHostname, caCerts: [input.caCert] });
    const requestBytes = new TextEncoder().encode(
      `GET /probe HTTP/1.1\r\nHost: source.example.com\r\nConnection: close\r\n\r\n`,
    );
    await tls.write(requestBytes);
    const chunks: Uint8Array[] = [];
    let total = 0;
    const buffer = new Uint8Array(4096);
    while (total < 8192) {
      const count = await tls.read(buffer);
      if (count === null) break;
      const part = buffer.slice(0, count);
      chunks.push(part);
      total += count;
    }
    await tls.close();
    const response = new Uint8Array(total);
    let offset = 0;
    for (const chunk of chunks) { response.set(chunk, offset); offset += chunk.length; }
    const responseText = new TextDecoder().decode(response);
    if (!responseText.startsWith("HTTP/1.1 200") || !responseText.endsWith("edge-runtime-tcp-tls-ok")) {
      return Response.json({ ok: false, response: responseText.slice(0, 1000) }, { status: 502 });
    }
    return Response.json({ ok: true, connectedIp: "127.0.0.1", tlsHostname, responseBody: "edge-runtime-tcp-tls-ok" });
  } catch (error) {
    try { conn?.close(); } catch { /* best effort */ }
    return Response.json({ ok: false, error: String(error) }, { status: 500 });
  }
});
