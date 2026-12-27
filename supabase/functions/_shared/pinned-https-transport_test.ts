import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import { parseHttpResponse } from "./pinned-https-transport.ts";

const encoder = new TextEncoder();
const parse = (wire: string) => parseHttpResponse(encoder.encode(wire));

Deno.test("parses bounded Content-Length HTTP responses", async () => {
  const response = parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\nContent-Type: application/json\r\n\r\nhello");
  assertEquals(response.status, 200);
  assertEquals(await response.text(), "hello");
});

Deno.test("parses chunked HTTP responses and valid trailers", async () => {
  const response = parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n0\r\nX-Trace: ok\r\n\r\n");
  assertEquals(await response.text(), "hello");
});

Deno.test("accepts empty final chunk without trailers", async () => {
  const response = parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n");
  assertEquals(await response.text(), "");
});

Deno.test("rejects ambiguous, duplicate, malformed and truncated framing", () => {
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n0\r\n\r\n"), Error, "Ambiguous");
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nContent-Length: 1\r\ncontent-length: 1\r\n\r\nx"), Error, "Duplicate");
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhi"), Error, "mismatch");
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nZ\r\n"), Error, "chunk size");
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nTransfer-Encoding: gzip, chunked\r\n\r\n0\r\n\r\n"), Error, "Unsupported");
});

Deno.test("rejects obsolete folded headers, compressed bodies and informational responses", () => {
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nX-Test: one\r\n two\r\nContent-Length: 0\r\n\r\n"), Error, "folded");
  assertThrows(() => parse("HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 0\r\n\r\n"), Error, "Compressed");
  assertThrows(() => parse("HTTP/1.1 100 Continue\r\nContent-Length: 0\r\n\r\n"), Error, "Informational");
});

Deno.test("handles bodyless status codes without creating a body", async () => {
  const response = parse("HTTP/1.1 204 No Content\r\n\r\n");
  assertEquals(response.status, 204);
  assertEquals(await response.text(), "");
});
