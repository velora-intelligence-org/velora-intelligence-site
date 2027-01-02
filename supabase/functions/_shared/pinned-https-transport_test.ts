import { assertEquals, assertRejects, assertThrows } from "jsr:@std/assert@1";
import {
  fetchPinnedHttps,
  fetchPinnedHttpsPostJson,
  parseHttpResponse,
} from "./pinned-https-transport.ts";

const encoder = new TextEncoder();
const parse = (wire: string) => parseHttpResponse(encoder.encode(wire));

Deno.test("parses bounded Content-Length HTTP responses", async () => {
  const response = parse(
    "HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Type: application/json\r\n\r\nhello",
  );
  assertEquals(response.status, 200);
  assertEquals(await response.text(), "hello");
});

Deno.test("parses chunked HTTP responses and valid trailers", async () => {
  const response = parse(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\nX-Trace: ok\r\n\r\n",
  );
  assertEquals(await response.text(), "hello");
});

Deno.test("accepts empty final chunk without trailers", async () => {
  const response = parse(
    "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
  );
  assertEquals(await response.text(), "");
});

Deno.test("rejects ambiguous, duplicate, malformed and truncated framing", () => {
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n0\r\n\r\n",
      ),
    Error,
    "Ambiguous",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nContent-Length: 1\r\ncontent-length: 1\r\n\r\nx",
      ),
    Error,
    "Duplicate",
  );
  assertThrows(
    () => parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhi"),
    Error,
    "mismatch",
  );
  assertThrows(
    () => parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nZ\r\n"),
    Error,
    "chunk size",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n0\r\n\r\n",
      ),
    Error,
    "Unsupported",
  );
});

Deno.test("rejects obsolete folded headers, compressed bodies and informational responses", () => {
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nX-Test: one\r\n two\r\nContent-Length: 0\r\n\r\n",
      ),
    Error,
    "folded",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 0\r\n\r\n",
      ),
    Error,
    "Compressed",
  );
  assertThrows(
    () => parse("HTTP/1.1 100 Continue\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "Informational",
  );
});

Deno.test("handles bodyless status codes without creating a body", async () => {
  const response = parse("HTTP/1.1 204 No Content\r\n\r\n");
  assertEquals(response.status, 204);
  assertEquals(await response.text(), "");
});

Deno.test("rejects malformed status lines and header syntax", () => {
  assertThrows(
    () => parse("NOTHTTP 200 OK\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "status",
  );
  assertThrows(
    () => parse("HTTP/2 200 OK\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "status",
  );
  assertThrows(
    () => parse("HTTP/1.1 600 Invalid\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "status",
  );
  assertThrows(
    () => parse("HTTP/1.1 200 OK\r\n: empty-name\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "header",
  );
  assertThrows(
    () =>
      parse("HTTP/1.1 200 OK\r\nBad Header: x\r\nContent-Length: 0\r\n\r\n"),
    Error,
    "header",
  );
  assertThrows(
    () => parse("HTTP/1.1 200 OK\r\nContent-Length: 0\r\nX-Bad\r\n\r\n"),
    Error,
    "header",
  );
});

Deno.test("rejects invalid Content-Length values and unsupported body encodings", () => {
  for (const value of ["-1", "+1", "01", "1, 1", "1.0", "9007199254740992"]) {
    assertThrows(
      () => parse(`HTTP/1.1 200 OK\r\nContent-Length: ${value}\r\n\r\nx`),
      Error,
    );
  }
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nContent-Encoding: br\r\nContent-Length: 0\r\n\r\n",
      ),
    Error,
    "Compressed",
  );
});

Deno.test("rejects malformed chunk terminators, trailers and bytes after final chunk", () => {
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nxXX0\r\n\r\n",
      ),
    Error,
    "chunk data",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nnot-a-header\r\n\r\n",
      ),
    Error,
    "trailers",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\nextra",
      ),
    Error,
    "Unexpected bytes",
  );
});

Deno.test("enforces the response header and body byte limits", () => {
  const oversizedHeaders = "HTTP/1.1 200 OK\r\nX-Fill: " + "a".repeat(32_770) +
    "\r\n\r\n";
  assertThrows(() => parse(oversizedHeaders), Error, "headers");
  const oversizedBody = new Uint8Array(1_000_001);
  const header = encoder.encode(
    "HTTP/1.1 200 OK\r\nContent-Length: 1000001\r\n\r\n",
  );
  const wire = new Uint8Array(header.length + oversizedBody.length);
  wire.set(header);
  wire.set(oversizedBody, header.length);
  assertThrows(() => parseHttpResponse(wire), Error, "size limit");
});

Deno.test("returns redirects to the caller without following their Location", async () => {
  let connectCount = 0;
  let readCount = 0;
  const tls = {
    close: () => {},
    write: async (bytes: Uint8Array) => bytes.length,
    read: async (buffer: Uint8Array) => {
      if (readCount++) return null;
      const response = encoder.encode(
        "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1/admin\r\nContent-Length: 0\r\n\r\n",
      );
      buffer.set(response);
      return response.length;
    },
  } as unknown as Deno.TlsConn;
  const response = await fetchPinnedHttps(
    "https://source.example/opportunity",
    "*/*",
    {
      resolveDns: async (_hostname, type) => type === "A" ? ["8.8.8.8"] : [],
      connect: async () => {
        connectCount++;
        return fakeSocket(() => {});
      },
      startTls: async () => tls,
    },
  );
  assertEquals(response.status, 302);
  assertEquals(response.headers.get("location"), "http://127.0.0.1/admin");
  assertEquals(connectCount, 1);
});

Deno.test("passes the original URL hostname to TLS after connecting to a pinned IP", async () => {
  let connectedIp = "";
  let tlsHostname = "";
  let readCount = 0;
  const tls = {
    close: () => {},
    write: async (bytes: Uint8Array) => bytes.length,
    read: async (buffer: Uint8Array) => {
      if (readCount++) return null;
      const response = encoder.encode(
        "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n",
      );
      buffer.set(response);
      return response.length;
    },
  } as unknown as Deno.TlsConn;
  await fetchPinnedHttps("https://source.example/path", "*/*", {
    resolveDns: async (_hostname, type) => type === "A" ? ["8.8.8.8"] : [],
    connect: async (ip) => {
      connectedIp = ip;
      return fakeSocket(() => {});
    },
    startTls: async (_socket, options) => {
      tlsHostname = options.hostname;
      return tls;
    },
  });
  assertEquals(connectedIp, "8.8.8.8");
  assertEquals(tlsHostname, "source.example");
});

Deno.test({
  name: "TLS validates the certificate hostname against the original URL host",
  fn: async () => {
    const certPath = Deno.env.get("VELORA_TEST_TLS_CERT");
    const keyPath = Deno.env.get("VELORA_TEST_TLS_KEY");
    if (!certPath || !keyPath) {
      throw new Error(
        "Local TLS fixture certificate and key paths are required.",
      );
    }
    const cert = await Deno.readTextFile(certPath);
    const key = await Deno.readTextFile(keyPath);
    const listener = Deno.listenTls({
      hostname: "127.0.0.1",
      port: 0,
      cert,
      key,
    });
    const port = (listener.addr as Deno.NetAddr).port;

    async function request(hostname: string): Promise<Response> {
      let accepted: Deno.TlsConn | undefined;
      const server = (async () => {
        accepted = await listener.accept();
        try {
          const requestBuffer = new Uint8Array(4096);
          await accepted.read(requestBuffer);
          await accepted.write(
            encoder.encode("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"),
          );
        } finally {
          accepted.close();
        }
      })();
      try {
        return await fetchPinnedHttps(`https://${hostname}/`, "*/*", {
          resolveDns: async (_host, type) => type === "A" ? ["8.8.8.8"] : [],
          connect: async () =>
            await Deno.connect({ hostname: "127.0.0.1", port }),
          startTls: async (socket, options) =>
            await Deno.startTls(socket, { ...options, caCerts: [cert] }),
        });
      } finally {
        await server.catch(() => {});
      }
    }

    try {
      const valid = await request("source.example");
      assertEquals(valid.status, 200);
      await assertRejects(
        () => request("other.example"),
        Error,
      );
    } finally {
      listener.close();
    }
  },
});

function fakeSocket(onClose: () => void): Deno.TcpConn {
  return {
    close: onClose,
    read: async () => null,
    write: async (bytes: Uint8Array) => bytes.length,
  } as unknown as Deno.TcpConn;
}

function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

Deno.test({
  name: "connect timeout closes a socket that resolves after the deadline",
  timeout: 5_000,
  fn: async () => {
    let closeCount = 0;
    const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
      connect: async () => {
        await delay(3_050);
        return fakeSocket(() => closeCount++);
      },
    });
    await assertRejects(() => response, Error, "timeout");
    await delay(80);
    assertEquals(closeCount, 1);
  },
});

Deno.test("cancellation closes a socket returned by a late connect", async () => {
  let closeCount = 0;
  const controller = new AbortController();
  const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
    connect: async () => {
      await delay(30);
      return fakeSocket(() => closeCount++);
    },
  }, controller.signal);
  setTimeout(() => controller.abort(), 5);
  await assertRejects(() => response);
  await delay(50);
  assertEquals(closeCount, 1);
});

Deno.test("cancellation closes the raw socket and a TLS connection returned late", async () => {
  let rawCloseCount = 0;
  let tlsCloseCount = 0;
  const controller = new AbortController();
  const raw = fakeSocket(() => rawCloseCount++);
  const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
    connect: async () => raw,
    startTls: async () => {
      await delay(30);
      return fakeSocket(() => tlsCloseCount++) as unknown as Deno.TlsConn;
    },
  }, controller.signal);
  setTimeout(() => controller.abort(), 5);
  await assertRejects(() => response);
  await delay(50);
  assertEquals(rawCloseCount, 1);
  assertEquals(tlsCloseCount, 1);
});

Deno.test("TLS setup failure closes the established raw socket", async () => {
  let rawCloseCount = 0;
  const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
    connect: async () => fakeSocket(() => rawCloseCount++),
    startTls: async () => {
      throw new Error("synthetic TLS failure");
    },
  });
  await assertRejects(() => response, Error, "synthetic TLS failure");
  assertEquals(rawCloseCount, 1);
});

Deno.test({
  name: "TLS handshake timeout closes the raw socket and late TLS connection",
  timeout: 5_000,
  fn: async () => {
    let rawCloseCount = 0;
    let tlsCloseCount = 0;
    const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
      connect: async () => fakeSocket(() => rawCloseCount++),
      startTls: async () => {
        await delay(3_050);
        return fakeSocket(() => tlsCloseCount++) as unknown as Deno.TlsConn;
      },
    });
    await assertRejects(() => response, Error, "timeout");
    await delay(80);
    assertEquals(rawCloseCount, 1);
    assertEquals(tlsCloseCount, 1);
  },
});

Deno.test({
  name: "write timeout closes the established TLS socket",
  timeout: 5_000,
  fn: async () => {
    let tlsCloseCount = 0;
    const slowTls = {
      close: () => tlsCloseCount++,
      write: () => new Promise<number>(() => {}),
      read: async () => null,
    } as unknown as Deno.TlsConn;
    const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
      connect: async () => fakeSocket(() => {}),
      startTls: async () => slowTls,
    });
    await assertRejects(() => response, Error, "timeout");
    assertEquals(tlsCloseCount, 1);
  },
});

Deno.test({
  name: "response-read idle timeout closes the established TLS socket",
  timeout: 5_000,
  fn: async () => {
    let tlsCloseCount = 0;
    const slowTls = {
      close: () => tlsCloseCount++,
      write: async (bytes: Uint8Array) => bytes.length,
      read: () => new Promise<number | null>(() => {}),
    } as unknown as Deno.TlsConn;
    const response = fetchPinnedHttps("https://8.8.8.8/", "*/*", {
      connect: async () => fakeSocket(() => {}),
      startTls: async () => slowTls,
    });
    await assertRejects(() => response, Error, "timeout");
    assertEquals(tlsCloseCount, 1);
  },
});

Deno.test("rejects control characters in Accept before DNS or socket activity", async () => {
  let connectCount = 0;
  await assertRejects(
    () =>
      fetchPinnedHttps(
        "https://8.8.8.8/",
        "application/json\r\nX-Injected: yes",
        {
          connect: async () => {
            connectCount++;
            return fakeSocket(() => {});
          },
        },
      ),
    Error,
    "Invalid Accept header",
  );
  assertEquals(connectCount, 0);
});

Deno.test("rejects non-HTTPS, credentialed, and non-standard-port URLs before DNS", async () => {
  const urls = [
    "http://8.8.8.8/",
    "https://user@8.8.8.8/",
    "https://user:secret@8.8.8.8/",
    "https://8.8.8.8:444/",
  ];
  for (const url of urls) {
    let resolverCount = 0;
    let connectCount = 0;
    await assertRejects(
      () =>
        fetchPinnedHttps(url, "*/*", {
          resolveDns: async () => {
            resolverCount++;
            return [];
          },
          connect: async () => {
            connectCount++;
            return fakeSocket(() => {});
          },
        }),
      Error,
      "Only credential-free standard HTTPS",
    );
    assertEquals(resolverCount, 0);
    assertEquals(connectCount, 0);
  }
});

Deno.test("rejects malformed and non-global numeric IP literals without DNS fallback", async () => {
  for (
    const url of [
      "https://127.0.0.1/",
      "https://0177.0.0.1/",
      "https://0x7f000001/",
    ]
  ) {
    let resolverCount = 0;
    let connectCount = 0;
    await assertRejects(
      () =>
        fetchPinnedHttps(url, "*/*", {
          resolveDns: async () => {
            resolverCount++;
            return ["8.8.8.8"];
          },
          connect: async () => {
            connectCount++;
            return fakeSocket(() => {});
          },
        }),
    );
    assertEquals(resolverCount, 0);
    assertEquals(connectCount, 0);
  }
});

Deno.test("keeps encoded path delimiters inside the request target", async () => {
  let request = "";
  let responseSent = false;
  const tls = {
    close: () => {},
    write: async (bytes: Uint8Array) => {
      request += new TextDecoder().decode(bytes);
      return bytes.length;
    },
    read: async (buffer: Uint8Array) => {
      if (responseSent) return null;
      responseSent = true;
      const bytes = encoder.encode(
        "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n",
      );
      buffer.set(bytes);
      return bytes.length;
    },
  } as unknown as Deno.TlsConn;
  await fetchPinnedHttps(
    "https://8.8.8.8/safe%0d%0aInjected:%20yes?x=%0d%0a",
    "*/*",
    {
      connect: async () => fakeSocket(() => {}),
      startTls: async () => tls,
    },
  );
  assertEquals(
    request.startsWith("GET /safe%0d%0aInjected:%20yes?x=%0d%0a HTTP/1.1\r\n"),
    true,
  );
  assertEquals(request.includes("\r\nInjected:"), false);
  assertEquals((request.match(/\r\nHost:/g) || []).length, 1);
});

Deno.test("rejects control bytes in HTTP response header and chunk trailer values", () => {
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nX-Test: safe\x01unsafe\r\nContent-Length: 0\r\n\r\n",
      ),
    Error,
    "header syntax",
  );
  assertThrows(
    () =>
      parse(
        "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nX-Test: safe\x7funsafe\r\n\r\n",
      ),
    Error,
    "trailers",
  );
});


Deno.test("pinned Grants.gov POST sends bounded JSON only to fixed official endpoints", async () => {
  let request = "";
  let reads = 0;
  const tls = {
    close: () => {},
    write: async (bytes: Uint8Array) => {
      request += new TextDecoder().decode(bytes);
      return bytes.length;
    },
    read: async (buffer: Uint8Array) => {
      if (reads++) return null;
      const bytes = encoder.encode("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nContent-Type: application/json\r\n\r\n{}");
      buffer.set(bytes);
      return bytes.length;
    },
  } as unknown as Deno.TlsConn;
  const requestBody = JSON.stringify({
    rows: "10",
    keyword: "",
    oppNum: "ABC-123",
    eligibilities: "",
    agencies: "",
    oppStatuses: "posted|forecasted|closed|archived",
    aln: "",
    fundingCategories: "",
  });
  const response = await fetchPinnedHttpsPostJson(
    "https://api.grants.gov/v1/api/search2",
    requestBody,
    {
      resolveDns: async (_host, type) => type === "A" ? ["8.8.8.8"] : [],
      connect: async () => fakeSocket(() => {}),
      startTls: async () => tls,
    },
  );
  assertEquals(response.status, 200);
  assertEquals(request.startsWith("POST /v1/api/search2 HTTP/1.1\r\n"), true);
  assertEquals(request.includes("Content-Type: application/json\r\n"), true);
  assertEquals(request.includes(`Content-Length: ${new TextEncoder().encode(requestBody).byteLength}\r\n`), true);
  assertEquals(request.endsWith(requestBody), true);
});

Deno.test("pinned Grants.gov POST rejects unapproved URL, query, method-shaped path and invalid bodies before DNS", async () => {
  const urls = [
    "https://attacker.example/v1/api/search2",
    "https://api.grants.gov/v1/api/search2?next=https://127.0.0.1",
    "https://api.grants.gov/v1/api/other",
    "http://api.grants.gov/v1/api/search2",
    "https://api.grants.gov:444/v1/api/search2",
  ];
  for (const url of urls) {
    let dnsCalls = 0;
    await assertRejects(() => fetchPinnedHttpsPostJson(url, "{}", {
      resolveDns: async () => { dnsCalls++; return ["8.8.8.8"]; },
      connect: async () => fakeSocket(() => {}),
    }));
    assertEquals(dnsCalls, 0);
  }
  const invalidBodies = [
    "not-json",
    "[]",
    "null",
    "x".repeat(32_769),
    JSON.stringify({ opportunityId: 123 }),
    JSON.stringify({ opportunityId: 1, unexpected: true }),
    JSON.stringify({ rows: "10", keyword: "", oppNum: "", eligibilities: "", agencies: "", oppStatuses: "posted|forecasted|closed|archived", aln: "", fundingCategories: "" }),
    JSON.stringify({ rows: "100", keyword: "", oppNum: "ABC-123", eligibilities: "", agencies: "", oppStatuses: "posted|forecasted|closed|archived", aln: "", fundingCategories: "" }),
  ];
  for (const body of invalidBodies) {
    let dnsCalls = 0;
    await assertRejects(() => fetchPinnedHttpsPostJson("https://api.grants.gov/v1/api/search2", body, {
      resolveDns: async () => { dnsCalls++; return ["8.8.8.8"]; },
      connect: async () => fakeSocket(() => {}),
    }));
    assertEquals(dnsCalls, 0);
  }
});


Deno.test("rejects mixed public and private DNS answer sets before opening a socket", async () => {
  const answerSets = [
    { A: ["8.8.8.8"], AAAA: ["::1"] },
    { A: ["8.8.8.8", "192.168.1.10"], AAAA: [] },
    { A: [], AAAA: ["2606:4700:4700::1111", "fe80::1"] },
  ];
  for (const answers of answerSets) {
    let connectCount = 0;
    await assertRejects(
      () => fetchPinnedHttps("https://source.example/feed", "*/*", {
        resolveDns: async (_hostname, type) => answers[type],
        connect: async () => {
          connectCount++;
          return fakeSocket(() => {});
        },
      }),
      Error,
      "non-global",
    );
    assertEquals(connectCount, 0);
  }
});

Deno.test("rejects empty and malformed DNS answer sets before opening a socket", async () => {
  const answerSets = [
    { A: [], AAAA: [] },
    { A: ["not-an-ip-address"], AAAA: [] },
    { A: ["8.8.8.8"], AAAA: ["2001:db8::1"] },
  ];
  for (const answers of answerSets) {
    let connectCount = 0;
    await assertRejects(
      () => fetchPinnedHttps("https://source.example/feed", "*/*", {
        resolveDns: async (_hostname, type) => answers[type],
        connect: async () => {
          connectCount++;
          return fakeSocket(() => {});
        },
      }),
      Error,
    );
    assertEquals(connectCount, 0);
  }
});


Deno.test("DNS resolver failure in either address family blocks connection", async () => {
  for (const failedFamily of ["A", "AAAA"] as const) {
    let connectCount = 0;
    await assertRejects(
      () => fetchPinnedHttps("https://source.example/feed", "*/*", {
        resolveDns: async (_hostname, type) => {
          if (type === failedFamily) throw new Error("synthetic resolver failure");
          return ["8.8.8.8"];
        },
        connect: async () => {
          connectCount++;
          return fakeSocket(() => {});
        },
      }),
      Error,
      "lookup failed",
    );
    assertEquals(connectCount, 0);
  }
});

Deno.test("a genuinely absent AAAA record is tolerated when A answers are public", async () => {
  let connectCount = 0;
  let readCount = 0;
  const tls = {
    close: () => {},
    write: async (bytes: Uint8Array) => bytes.length,
    read: async (buffer: Uint8Array) => {
      if (readCount++) return null;
      const response = encoder.encode("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
      buffer.set(response);
      return response.length;
    },
  } as unknown as Deno.TlsConn;
  const response = await fetchPinnedHttps("https://source.example/feed", "*/*", {
    resolveDns: async (_hostname, type) => {
      if (type === "AAAA") throw new Deno.errors.NotFound("no AAAA record");
      return ["8.8.8.8"];
    },
    connect: async () => {
      connectCount++;
      return fakeSocket(() => {});
    },
    startTls: async () => tls,
  });
  assertEquals(response.status, 200);
  assertEquals(connectCount, 1);
});
