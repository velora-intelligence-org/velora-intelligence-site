// Runtime-only compatibility proof. This does not define or authorize the
// production source-run attestation protocol.
const hex = (value: string): Uint8Array => {
  const bytes = new Uint8Array(new ArrayBuffer(value.length / 2));
  value.match(/.{2}/g)!.forEach((byte, index) => {
    bytes[index] = Number.parseInt(byte, 16);
  });
  return bytes;
};

// The backing buffers are allocated above as ordinary ArrayBuffers. This cast
// bridges Deno 2.1's non-generic Uint8Array types and newer TS BufferSource types.
const asBufferSource = (bytes: Uint8Array): BufferSource =>
  bytes as unknown as BufferSource;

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
    asBufferSource(publicKey),
    { name: "Ed25519" } as Algorithm,
    false,
    ["verify"],
  );
  const valid = await crypto.subtle.verify(
    { name: "Ed25519" } as Algorithm,
    key,
    asBufferSource(signature),
    asBufferSource(new Uint8Array()),
  );
  if (!valid) throw new Error("Ed25519 known-answer signature was rejected");
});

Deno.test("Ed25519 verification rejects altered messages and signatures", async () => {
  const key = await crypto.subtle.importKey(
    "raw",
    asBufferSource(publicKey),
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
    asBufferSource(signature),
    asBufferSource(alteredMessage),
  );
  const signatureAccepted = await crypto.subtle.verify(
    { name: "Ed25519" } as Algorithm,
    key,
    asBufferSource(alteredSignature),
    asBufferSource(new Uint8Array()),
  );
  if (messageAccepted) throw new Error("Altered message was accepted");
  if (signatureAccepted) throw new Error("Altered signature was accepted");
});


// Additional RFC 8032 test vectors exercise non-empty messages and independent
// public keys. The vectors are compatibility tests, not a production protocol.
Deno.test("Deno WebCrypto verifies RFC 8032 Ed25519 non-empty-message vectors", async () => {
  const vectors = [
    {
      publicKey: "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
      message: "72",
      signature:
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da" +
        "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
    },
    {
      publicKey: "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
      message: "af82",
      signature:
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac" +
        "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
    },
  ];

  for (const [index, vector] of vectors.entries()) {
    const key = await crypto.subtle.importKey(
      "raw",
      asBufferSource(hex(vector.publicKey)),
      { name: "Ed25519" } as Algorithm,
      false,
      ["verify"],
    );
    const valid = await crypto.subtle.verify(
      { name: "Ed25519" } as Algorithm,
      key,
      asBufferSource(hex(vector.signature)),
      asBufferSource(hex(vector.message)),
    );
    if (!valid) throw new Error(`RFC 8032 non-empty vector ${index + 2} was rejected`);
  }
});
