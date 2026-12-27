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
    "0.1.2.3", "10.1.2.3", "100.64.0.1", "127.0.0.1",
    "169.254.1.1", "172.16.0.1", "192.0.0.1", "192.0.2.1",
    "192.88.99.1", "192.168.1.1", "198.18.0.1", "198.51.100.1",
    "203.0.113.1", "224.0.0.1", "240.0.0.1", "255.255.255.255",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("rejects IPv6 non-global, translation, transition and special-use ranges", () => {
  const denied = [
    "::", "::1", "::ffff:8.8.8.8", "64:ff9b::808:808",
    "64:ff9b:1::1", "100::1", "100:0:0:1::1", "2001::1",
    "2001:2::1", "2001:10::1", "2001:db8::1", "2002::1",
    "2d00::1", "2001:ffff::1", "3fff::1", "5f00::1", "fc00::1", "fe80::1", "fec0::1",
    "ff02::1", "1fff::1",
  ];
  for (const address of denied) {
    assertEquals(isGloballyRoutableDestination(address), false, address);
  }
});

Deno.test("rejects non-canonical IPv4 forms, zone IDs, embedded IPv4 and malformed values", () => {
  const denied = [
    " 8.8.8.8", "8.8.8.8 ", "08.8.8.8", "0x08080808",
    "8.8.2056", "134744072", "fe80::1%eth0", "::ffff:8.8.8.8",
    "2001:4860::192.0.2.1", "999.1.1.1", "not-an-ip",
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

Deno.test("fails closed for empty, malformed and mixed DNS answer sets", () => {
  assertThrows(() => assertAllDnsAnswersGloballyRoutable([]), Error, "no destination");
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "127.0.0.1"]),
    Error,
    "non-global",
  );
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["2606:4700:4700::1111", "fe80::1"]),
    Error,
    "non-global",
  );
  assertThrows(
    () => assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "malformed"]),
    Error,
    "non-global",
  );
  assertEquals(
    assertAllDnsAnswersGloballyRoutable(["8.8.8.8", "2606:4700:4700::1111"]),
    ["8.8.8.8", "2606:4700:4700::1111"],
  );
});
