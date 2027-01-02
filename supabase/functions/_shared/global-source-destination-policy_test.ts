import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import {
  assertAllDnsAnswersGloballyRoutable,
  isGloballyRoutableDestination,
} from "./global-source-destination-policy.ts";

Deno.test("accepts public IPv4 and IPv6 unicast controls", () => {
  assertEquals(isGloballyRoutableDestination("8.8.8.8"), true);
  assertEquals(isGloballyRoutableDestination("1.1.1.1"), true);
  assertEquals(isGloballyRoutableDestination("2606:4700:4700::1111"), true);
  assertEquals(isGloballyRoutableDestination("2001:4860:4860::8888"), true);
});

Deno.test("rejects IPv4 private, shared, loopback, link-local and special-use ranges", () => {
  const denied = [
    "0.1.2.3",
    "10.1.2.3",
    "100.64.0.1",
    "127.0.0.1",
    "169.254.1.1",
    "172.16.0.1",
    "192.0.0.1",
    "192.0.2.1",
    "192.88.99.1",
    "192.168.1.1",
    "198.18.0.1",
    "198.51.100.1",
    "203.0.113.1",
    "224.0.0.1",
    "240.0.0.1",
    "255.255.255.255",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("rejects first and last addresses of every IPv4 deny prefix", () => {
  const deniedBoundaries = [
    ["0.0.0.0", "0.255.255.255"],
    ["10.0.0.0", "10.255.255.255"],
    ["100.64.0.0", "100.127.255.255"],
    ["127.0.0.0", "127.255.255.255"],
    ["169.254.0.0", "169.254.255.255"],
    ["172.16.0.0", "172.31.255.255"],
    ["192.0.0.0", "192.0.0.255"],
    ["192.0.2.0", "192.0.2.255"],
    ["192.88.99.0", "192.88.99.255"],
    ["192.168.0.0", "192.168.255.255"],
    ["198.18.0.0", "198.19.255.255"],
    ["198.51.100.0", "198.51.100.255"],
    ["203.0.113.0", "203.0.113.255"],
    ["224.0.0.0", "239.255.255.255"],
    ["240.0.0.0", "255.255.255.255"],
  ];
  for (const [first, last] of deniedBoundaries) {
    assertEquals(
      isGloballyRoutableDestination(first),
      false,
      `first: ${first}`,
    );
    assertEquals(isGloballyRoutableDestination(last), false, `last: ${last}`);
  }
});

Deno.test("accepts representative IPv4 addresses immediately outside deny prefixes", () => {
  const accepted = [
    "1.0.0.0",
    "9.255.255.255",
    "11.0.0.0",
    "100.63.255.255",
    "100.128.0.0",
    "126.255.255.255",
    "128.0.0.0",
    "169.253.255.255",
    "169.255.0.0",
    "172.15.255.255",
    "172.32.0.0",
    "191.255.255.255",
    "192.0.1.0",
    "192.0.1.255",
    "192.0.3.0",
    "192.88.98.255",
    "192.88.100.0",
    "192.167.255.255",
    "192.169.0.0",
    "198.17.255.255",
    "198.20.0.0",
    "198.51.99.255",
    "198.51.101.0",
    "203.0.112.255",
    "203.0.114.0",
    "223.255.255.255",
  ];
  for (const address of accepted) {
    assertEquals(isGloballyRoutableDestination(address), true, address);
  }
});

Deno.test("rejects IPv6 non-global, translation, transition and special-use ranges", () => {
  const denied = [
    "::",
    "::1",
    "::ffff:8.8.8.8",
    "64:ff9b::808:808",
    "64:ff9b:1::1",
    "100::1",
    "100:0:0:1::1",
    "2001::1",
    "2001:2::1",
    "2001:10::1",
    "2001:db8::1",
    "2002::1",
    "2d00::1",
    "2001:ffff::1",
    "3fff::1",
    "5f00::1",
    "fc00::1",
    "fe80::1",
    "fec0::1",
    "ff02::1",
    "1fff::1",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("rejects non-canonical IPv4 forms, zone IDs, embedded IPv4 and malformed values", () => {
  const denied = [
    " 8.8.8.8",
    "8.8.8.8 ",
    "08.8.8.8",
    "0x08080808",
    "8.8.2056",
    "134744072",
    "fe80::1%eth0",
    "::ffff:8.8.8.8",
    "2001:4860::192.0.2.1",
    "999.1.1.1",
    "not-an-ip",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("checks boundaries adjacent to denied special-purpose prefixes", () => {
  // Immediately adjacent public controls remain accepted.
  assertEquals(isGloballyRoutableDestination("198.17.255.255"), true);
  assertEquals(isGloballyRoutableDestination("198.20.0.0"), true);
  assertEquals(isGloballyRoutableDestination("192.0.1.255"), true);
  assertEquals(isGloballyRoutableDestination("192.0.2.0"), false);
  assertEquals(isGloballyRoutableDestination("198.18.0.0"), false);
  assertEquals(isGloballyRoutableDestination("198.19.255.255"), false);
  assertEquals(isGloballyRoutableDestination("198.20.0.0"), true);
  assertEquals(isGloballyRoutableDestination("2001:1ff:ffff::1"), false);
  assertEquals(isGloballyRoutableDestination("2001:200::1"), true);
});

Deno.test("accepts the first and last addresses of every explicitly allocated IPv6 global-unicast prefix", () => {
  // Prefix boundaries reconciled against the IANA IPv6 Global Unicast
  // Address Space registry (Last Updated 2025-10-10). The broad 2001::/23
  // IANA protocol-assignment block is intentionally excluded by policy.
  const allocatedBoundaries = [
    ["2001:200::", "2001:3ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:400::", "2001:5ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:600::", "2001:7ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:800::", "2001:bff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:c00::", "2001:dff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:e00::", "2001:fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:1200::", "2001:13ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:1400::", "2001:17ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:1800::", "2001:19ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:1a00::", "2001:1bff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:1c00::", "2001:1fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:2000::", "2001:3fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4000::", "2001:41ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4200::", "2001:43ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4400::", "2001:45ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4600::", "2001:47ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4800::", "2001:49ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4a00::", "2001:4bff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:4c00::", "2001:4dff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:5000::", "2001:5fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:8000::", "2001:9fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:a000::", "2001:afff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2001:b000::", "2001:bfff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2003::", "2003:3fff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2400::", "240f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2410::", "241f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2600::", "260f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2610::", "2610:1ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2620::", "2620:1ff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2630::", "263f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2800::", "280f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2a00::", "2a0f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2a10::", "2a1f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
    ["2c00::", "2c0f:ffff:ffff:ffff:ffff:ffff:ffff:ffff"],
  ];
  for (const [first, last] of allocatedBoundaries) {
    assertEquals(isGloballyRoutableDestination(first), true, `first: ${first}`);
    assertEquals(isGloballyRoutableDestination(last), true, `last: ${last}`);
  }
});

Deno.test("rejects unallocated IPv6 gaps and broad special-purpose allocation space", () => {
  const denied = [
    "2001:1ff:ffff:ffff:ffff:ffff:ffff:ffff",
    "2001:4e00::1",
    "2001:6000::1",
    "2001:c000::1",
    "2004::1",
    "2420::1",
    "2612::1",
    "2640::1",
    "2a20::1",
    "2c10::1",
    "2d00::1",
    "3000::1",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("fails closed for empty, malformed and mixed DNS answer sets", () => {
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable([]),
    Error,
    "no destination",
  );
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "127.0.0.1"]),
    Error,
    "non-global",
  );
  assertThrows(
    () =>
      assertAllDnsAnswersGloballyRoutable(["2606:4700:4700::1111", "fe80::1"]),
    Error,
    "non-global",
  );
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "malformed"]),
    Error,
    "non-global",
  );
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "::ffff:8.8.8.8"]),
    Error,
    "non-global",
  );
  assertEquals(
    assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "2606:4700:4700::1111"]),
    ["8.8.8.8", "2606:4700:4700::1111"],
  );
});
