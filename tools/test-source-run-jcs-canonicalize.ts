// RFC 8785 compatibility tests for the pinned upstream JavaScript implementation.
// This is a test-only dependency probe; it is not a production signing/verifier path.
import canonicalize from "npm:canonicalize@5.1.0";

function assertEquals(actual: unknown, expected: unknown, message: string): void {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${String(expected)}, got ${String(actual)}`);
  }
}

Deno.test("canonicalize matches RFC 8785 section 3.2.2 primitive serialization", () => {
  const input = {
    numbers: [333333333.33333329, 1e30, 4.50, 2e-3, 1e-27],
    string: "\u20ac$\u000f\u000aA'\u0042\u0022\u005c\\\"\/",
    literals: [null, true, false],
  };
  const expected =
    '{"literals":[null,true,false],"numbers":[333333333.3333333,1e+30,4.5,0.002,1e-27],"string":' +
    JSON.stringify(input.string) +
    '}';
  assertEquals(canonicalize(input), expected, "RFC 8785 primitive sample");
});

Deno.test("canonicalize sorts nested object properties by UTF-16 code units", () => {
  const input = {
    "\u20ac": "Euro Sign",
    "\r": "Carriage Return",
    "\ufb33": "Hebrew Letter Dalet With Dagesh",
    "1": "One",
    "\ud83d\ude00": "Emoji: Grinning Face",
    "\u0080": "Control",
    "\u00f6": "Latin Small Letter O With Diaeresis",
  };
  const expected = [
    [JSON.stringify("\r"), JSON.stringify("Carriage Return")],
    [JSON.stringify("1"), JSON.stringify("One")],
    [JSON.stringify("\u0080"), JSON.stringify("Control")],
    [JSON.stringify("ö"), JSON.stringify("Latin Small Letter O With Diaeresis")],
    [JSON.stringify("€"), JSON.stringify("Euro Sign")],
    [JSON.stringify("😀"), JSON.stringify("Emoji: Grinning Face")],
    [JSON.stringify("דּ"), JSON.stringify("Hebrew Letter Dalet With Dagesh")],
  ].map(([key, value]) => key + ":" + value).join(",");
  const expectedJson = "{" + expected + "}";
  assertEquals(canonicalize(input), expectedJson, "RFC 8785 UTF-16 ordering sample");
});

Deno.test("canonicalize preserves array order while sorting objects inside arrays", () => {
  const input = [{ z: 1, a: 2 }, { b: 3, a: 4 }];
  assertEquals(
    canonicalize(input),
    '[{"a":2,"z":1},{"a":4,"b":3}]',
    "nested array/object ordering",
  );
});

Deno.test("canonicalize rejects non-finite numbers and lone surrogate strings", () => {
  for (const value of [Number.NaN, Number.POSITIVE_INFINITY, Number.NEGATIVE_INFINITY]) {
    let rejected = false;
    try {
      canonicalize({ value });
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("Non-finite number was accepted");
  }

  let loneSurrogateRejected = false;
  try {
    canonicalize({ value: "\ud800" });
  } catch {
    loneSurrogateRejected = true;
  }
  if (!loneSurrogateRejected) throw new Error("Lone surrogate was accepted");
});

Deno.test("canonicalize matches RFC 8785 number serialization edge cases", () => {
  const buffer = new ArrayBuffer(8);
  const view = new DataView(buffer);
  const samples: Array<[string, string]> = [
    ["0000000000000000", "0"],
    ["8000000000000000", "0"],
    ["0000000000000001", "5e-324"],
    ["8000000000000001", "-5e-324"],
    ["7fefffffffffffff", "1.7976931348623157e+308"],
    ["ffefffffffffffff", "-1.7976931348623157e+308"],
    ["44b52d02c7e14af5", "9.999999999999997e+22"],
    ["44b52d02c7e14af6", "1e+23"],
    ["44b52d02c7e14af7", "1.0000000000000001e+23"],
    ["444b1ae4d6e2ef4e", "999999999999999700000"],
    ["444b1ae4d6e2ef4f", "999999999999999900000"],
    ["444b1ae4d6e2ef50", "1e+21"],
    ["3eb0c6f7a0b5ed8c", "9.999999999999997e-7"],
    ["3eb0c6f7a0b5ed8d", "0.000001"],
    ["becbf647612f3696", "-0.0000033333333333333333"],
    ["43143ff3c1cb0959", "1424953923781206.2"],
  ];

  for (const [hex, expected] of samples) {
    const bytes = new Uint8Array(hex.match(/.{2}/g)!.map((part) => Number.parseInt(part, 16)));
    view.setUint8(0, bytes[0]);
    view.setUint8(1, bytes[1]);
    view.setUint8(2, bytes[2]);
    view.setUint8(3, bytes[3]);
    view.setUint8(4, bytes[4]);
    view.setUint8(5, bytes[5]);
    view.setUint8(6, bytes[6]);
    view.setUint8(7, bytes[7]);
    assertEquals(canonicalize(view.getFloat64(0, false)), expected, `IEEE-754 vector ${hex}`);
  }
});
