// Isolated Supabase Edge Runtime capability probe. Never deployed as a project function.
Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response("POST required", { status: 405 });
  let input: { port?: number; caCert?: string; tlsHostname?: string };
  try { input = await request.json(); } catch { return Response.json({ error: "invalid JSON" }, { status: 400 }); }
  const port = Number(input.port);
  const tlsHostname = input.tlsHostname ?? "source.test";
  if (!Number.isInteger(port) || port < 1 || port > 65535 || typeof input.caCert !== "string" ||
      typeof tlsHostname !== "string" || !/^[a-z0-9.-]+$/i.test(tlsHostname)) {
    return Response.json({ error: "port, CA certificate and valid TLS hostname required" }, { status: 400 });
  }
  let conn: Deno.Conn | undefined;
  try {
    // Connect to the numeric test listener; TLS identity remains the DNS hostname.
    conn = await Deno.connect({ hostname: "127.0.0.1", port });
    const tls = await Deno.startTls(conn, { hostname: tlsHostname, caCerts: [input.caCert] });
    const requestBytes = new TextEncoder().encode(
      "GET /probe HTTP/1.1\r\nHost: source.test\r\nConnection: close\r\n\r\n",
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
