// Test-only evaluation of a strict raw-JSON gate for source-run attestations.
import { parseTree } from "npm:jsonc-parser@3.3.1";
const MAX_BYTES = 16 * 1024;
const MAX_DEPTH = 64;
function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
function decodeUtf8(bytes: Uint8Array): string {
  if (bytes.byteLength > MAX_BYTES) throw new Error("JSON envelope too large");
  return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
}
function assertDepth(text: string): void {
  let depth = 0, inString = false, escaped = false;
  for (const character of text) {
    if (inString) {
      if (escaped) escaped = false;
      else if (character === "\\") escaped = true;
      else if (character === '"') inString = false;
      continue;
    }
    if (character === '"') inString = true;
    else if (character === "{" || character === "[") {
      if (++depth > MAX_DEPTH) throw new Error("JSON nesting limit exceeded");
    } else if (character === "}") depth--;
    else if (character === "]") depth--;
  }
}
function assertWellFormedUnicode(value: string): void {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = value.charCodeAt(i + 1);
      if (next < 0xdc00 || next > 0xdfff) throw new Error("unpaired high surrogate");
      i++;
    } else if (code >= 0xdc00 && code <= 0xdfff) throw new Error("unpaired low surrogate");
  }
}
function inspectTree(node: any): void {
  if (node.type === "string") assertWellFormedUnicode(String(node.value));
  if (node.type === "number") {
    const number = Number(node.value);
    if (!Number.isFinite(number)) throw new Error("non-finite JSON number");
    if (Number.isInteger(number) && !Number.isSafeInteger(number)) throw new Error("unsafe integer");
  }
  if (node.type === "object") {
    const names = new Set<string>();
    for (const property of node.children ?? []) {
      assert(property.type === "property", "unexpected object AST child");
      const key = property.children?.[0], value = property.children?.[1];
      assert(key?.type === "string" && typeof key.value === "string", "invalid object key");
      assert(!names.has(key.value), "duplicate decoded JSON member: " + key.value);
      names.add(key.value);
      inspectTree(key);
      if (value) inspectTree(value);
    }
    return;
  }
  for (const child of node.children ?? []) inspectTree(child);
}

function assertRawSurrogateEscapes(text: string): void {
  // Inspect original JSON string tokens before AST decoding can normalize escapes.
  for (let i = 0; i < text.length; i++) {
    if (text[i] !== '"') continue;
    i++;
    while (i < text.length && text[i] !== '"') {
      if (text[i] !== "\\") { i++; continue; }
      if (text[i + 1] !== "u") { i += 2; continue; }
      const hex = text.slice(i + 2, i + 6);
      if (!/^[0-9a-fA-F]{4}$/.test(hex)) { i += 6; continue; }
      const code = Number.parseInt(hex, 16);
      if (code >= 0xd800 && code <= 0xdbff) {
        const nextEscape = text.slice(i + 6, i + 8);
        const lowHex = text.slice(i + 8, i + 12);
        if (nextEscape !== "\\u" || !/^[0-9a-fA-F]{4}$/.test(lowHex)) {
          throw new Error("unpaired high surrogate escape");
        }
        const low = Number.parseInt(lowHex, 16);
        if (low < 0xdc00 || low > 0xdfff) throw new Error("invalid surrogate pair");
        i += 12;
      } else if (code >= 0xdc00 && code <= 0xdfff) {
        throw new Error("unpaired low surrogate escape");
      } else {
        i += 6;
      }
    }
  }
}

function parseStrict(bytes: Uint8Array): any {
  const text = decodeUtf8(bytes);
  assertDepth(text);
  assertRawSurrogateEscapes(text);
  const errors: any[] = [];
  const root = parseTree(text, errors, { disallowComments: true, allowTrailingComma: false, allowEmptyContent: false });
  if (!root || errors.length) throw new SyntaxError("invalid strict JSON");
  inspectTree(root);
  return root;
}
const utf8 = (text: string): Uint8Array => new TextEncoder().encode(text);

Deno.test("preserves and rejects duplicate decoded object members", () => {
  const errors: any[] = [];
  const root = parseTree('{"role":"reader","role":"writer"}', errors, {
    disallowComments: true, allowTrailingComma: false, allowEmptyContent: false,
  });
  assert(root && errors.length === 0, "valid JSON should parse");
  assert(root.children?.length === 2, "both duplicate properties must remain in the tree");
  let rejected = false;
  try { parseStrict(utf8('{"role":"reader","\\u0072ole":"writer"}')); }
  catch (error) { rejected = String(error).includes("duplicate decoded JSON member"); }
  assert(rejected, "escaped-equivalent duplicate member names must be rejected");
});

Deno.test("rejects nested duplicates, comments, trailing commas, and trailing data", () => {
  for (const input of [
    '{"outer":{"id":1,"\\u0069d":2}}', '{"a":1,}', '{"a":1} // comment', '{"a":1} trailing', "{'a':1}",
  ]) {
    let rejected = false;
    try { parseStrict(utf8(input)); } catch { rejected = true; }
    assert(rejected, "invalid input should be rejected: " + input);
  }
});

Deno.test("rejects invalid UTF-8 and unpaired surrogate escapes", () => {
  let invalidUtf8Rejected = false;
  try { parseStrict(new Uint8Array([0x7b, 0x22, 0x61, 0x22, 0x3a, 0xff, 0x7d])); }
  catch { invalidUtf8Rejected = true; }
  assert(invalidUtf8Rejected, "invalid UTF-8 must be rejected");
  for (const input of ['{"value":"\\uD800"}', '{"value":"\\uDC00"}']) {
    let rejected = false;
    try { parseStrict(utf8(input)); } catch { rejected = true; }
    assert(rejected, "unpaired surrogate escape must be rejected");
  }
  parseStrict(utf8('{"value":"\\uD83D\\uDE00"}'));
});

Deno.test("enforces byte, nesting, and numeric bounds", () => {
  let oversizedRejected = false;
  try { parseStrict(new Uint8Array(MAX_BYTES + 1)); } catch { oversizedRejected = true; }
  assert(oversizedRejected, "oversized input must be rejected");
  let depthRejected = false;
  try { parseStrict(utf8("[".repeat(MAX_DEPTH + 1) + "0" + "]".repeat(MAX_DEPTH + 1))); }
  catch { depthRejected = true; }
  assert(depthRejected, "excessive nesting must be rejected");
  for (const input of ["1e400", "9007199254740993"]) {
    let numberRejected = false;
    try { parseStrict(utf8(input)); } catch { numberRejected = true; }
    assert(numberRejected, "out-of-range numeric values must be rejected");
  }
});
