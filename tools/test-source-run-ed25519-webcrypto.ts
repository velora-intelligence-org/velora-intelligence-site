// Runtime-only compatibility proof. This does not define or authorize the
// production source-run attestation protocol.
const hex = (value: string): Uint8Array<ArrayBuffer> => {
  const bytes = new Uint8Array(new ArrayBuffer(value.length / 2));
  value.match(/.{2}/g)!.forEach((byte, index) => {
    bytes[index] = Number.parseInt(byte, 16);
  });
  return bytes;
};

const publicKey = hex(
  "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
);
const signature = hex(
  "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155" +
    "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
);

Deno.test("Deno WebCrypto verifies the RFC 8032 Ed25519 known-answer vector", async () => {
  const key = await crypto.subtle.importKey(
    "raw",
    publicKey,
    { name: "Ed25519" } as Algorithm,
    false,
    ["verify"],
  );
  const valid = await crypto.subtle.verify(
    { name: "Ed25519" } as Algorithm,
    key,
    signature,
    new Uint8Array(),
  );
  if (!valid) throw new Error("Ed25519 known-answer signature was rejected");
});

Deno.test("Ed25519 verification rejects altered messages and signatures", async () => {
  const key = await crypto.subtle.importKey(
    "raw",
    publicKey,
    { name: "Ed25519" } as Algorithm,
    false,
    ["verify"],
  );
  const alteredMessage = new TextEncoder().encode("not the signed message");
  const alteredSignature = signature.slice();
  alteredSignature[0] ^= 0x01;

  const messageAccepted = await crypto.subtle.verify(
    { name: "Ed25519" } as Algorithm,
    key,
    signature,
    alteredMessage,
  );
  const signatureAccepted = await crypto.subtle.verify(
    { name: "Ed25519" } as Algorithm,
    key,
    alteredSignature,
    new Uint8Array(),
  );
  if (messageAccepted) throw new Error("Altered message was accepted");
  if (signatureAccepted) throw new Error("Altered signature was accepted");
});
