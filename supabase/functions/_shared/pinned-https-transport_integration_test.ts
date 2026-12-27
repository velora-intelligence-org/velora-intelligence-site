import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { fetchPinnedHttps } from "./pinned-https-transport.ts";

const encoder = new TextEncoder();

function fakeSocket() {
  let closed = false;
  const socket = {
    get closed() { return closed; },
    close() { closed = true; },
    async write(bytes: Uint8Array) { return bytes.length; },
    async read(_buffer: Uint8Array): Promise<number | null> { return null; },
  };
  return socket as unknown as Deno.TcpConn & { readonly closed: boolean };
}

function fakeTls(read: (buffer: Uint8Array) => Promise<number | null>) {
  let closed = false;
  const tls = {
    get closed() { return closed; },
    close() { closed = true; },
    async write(bytes: Uint8Array) { return bytes.length; },
    read,
  };
  return tls as unknown as Deno.TlsConn & { readonly closed: boolean };
}

const publicResolver = async (_host: string, type: "A" | "AAAA") =>
  type === "A" ? ["8.8.8.8"] : [];

Deno.test("DNS rejection never invokes the socket connector", async () => {
  let connectCalls = 0;
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: async (_host, type) =>
        type === "A" ? ["127.0.0.1"] : [],
      connect: async () => {
        connectCalls++;
        return fakeSocket();
      },
    }),
    Error,
  );
  assertEquals(connectCalls, 0);
});

Deno.test("mixed public and private DNS answers never invoke the connector", async () => {
  let connectCalls = 0;
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: async (_host, type) =>
        type === "A" ? ["8.8.8.8"] : ["10.0.0.8"],
      connect: async () => {
        connectCalls++;
        return fakeSocket();
      },
    }),
    Error,
  );
  assertEquals(connectCalls, 0);
});

Deno.test("transport enforces the aggregate response byte cap while reading", async () => {
  const socket = fakeSocket();
  let reads = 0;
  const tls = fakeTls(async (buffer) => {
    reads++;
    buffer.fill(0x61);
    return buffer.length;
  });
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: publicResolver,
      connect: async () => socket,
      startTls: async () => tls,
    }),
    Error,
    "byte limit",
  );
  assertEquals(reads > 1, true);
  assertEquals(tls.closed, true);
});

Deno.test("idle read timeout closes the TLS socket and rejects the request", async () => {
  const socket = fakeSocket();
  const tls = fakeTls((_buffer) => new Promise<number | null>(() => {}));
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: publicResolver,
      connect: async () => socket,
      startTls: async () => tls,
    }),
    Error,
    "response read timeout",
  );
  assertEquals(tls.closed, true);
});

Deno.test("redirect responses are returned and are not followed", async () => {
  const socket = fakeSocket();
  const wire = encoder.encode(
    "HTTP/1.1 302 Found\r\nLocation: https://other.example/path\r\nContent-Length: 0\r\n\r\n",
  );
  let delivered = false;
  const tls = fakeTls(async (buffer) => {
    if (delivered) return null;
    delivered = true;
    buffer.set(wire);
    return wire.length;
  });
  let connectCalls = 0;
  const response = await fetchPinnedHttps("https://source.example.com/data", "*/*", {
    resolveDns: publicResolver,
    connect: async () => {
      connectCalls++;
      return socket;
    },
    startTls: async () => tls,
  });
  assertEquals(response.status, 302);
  assertEquals(response.headers.get("location"), "https://other.example/path");
  assertEquals(connectCalls, 1);
});


Deno.test("connection timeout closes a socket that resolves after the deadline", async () => {
  let lateSocket: ReturnType<typeof fakeSocket> | undefined;
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: publicResolver,
      connect: async () => {
        await new Promise((resolve) => setTimeout(resolve, 3_100));
        lateSocket = fakeSocket();
        return lateSocket;
      },
      startTls: async () => {
        throw new Error("TLS must not start after a connect timeout");
      },
    }),
    Error,
    "connect timeout",
  );
  await new Promise((resolve) => setTimeout(resolve, 100));
  assertEquals(lateSocket?.closed, true);
});

Deno.test("TLS handshake timeout closes the underlying TCP socket", async () => {
  const socket = fakeSocket();
  await assertRejects(
    () => fetchPinnedHttps("https://source.example.com/data", "*/*", {
      resolveDns: publicResolver,
      connect: async () => socket,
      startTls: async () => new Promise<Deno.TlsConn>(() => {}),
    }),
    Error,
    "TLS handshake timeout",
  );
  assertEquals(socket.closed, true);
});
