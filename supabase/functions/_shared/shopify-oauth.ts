export const SHOP_RE = /^[a-z0-9][a-z0-9-]*\.myshopify\.com$/;

export function canonicalizeShopifyQuery(params: URLSearchParams): string {
  return [...params.entries()]
    .filter(([key]) => key !== "hmac" && key !== "signature")
    .sort(([ak, av], [bk, bv]) => ak < bk ? -1 : ak > bk ? 1 : av < bv ? -1 : av > bv ? 1 : 0)
    .map(([key, value]) => `${key}=${value}`)
    .join("&");
}

export function isShopifyAuthorizationDenied(params: URLSearchParams): boolean {
  return params.get("error") === "access_denied";
}

export function isValidShopifyCallbackFields(params: URLSearchParams): boolean {
  // Reject duplicate keys so validation, HMAC canonicalization, and later field
  // reads cannot disagree about which value a parameter represents.
  const seen = new Set<string>();
  for (const key of params.keys()) {
    if (seen.has(key)) return false;
    seen.add(key);
  }
  const shop = (params.get("shop") || "").toLowerCase();
  const state = params.get("state") || "";
  const timestamp = Number(params.get("timestamp") || "0");
  return SHOP_RE.test(shop) && /^[a-f0-9]{64}$/i.test(state) &&
    Number.isSafeInteger(timestamp) && timestamp > 0 &&
    (isShopifyAuthorizationDenied(params) || Boolean(params.get("code")));
}

export function safeHexEqual(a: string, b: string): boolean {
  if (!/^[a-f0-9]{64}$/i.test(a) || !/^[a-f0-9]{64}$/i.test(b)) return false;
  let diff = 0;
  for (let i = 0; i < 64; i++) diff |= a.toLowerCase().charCodeAt(i) ^ b.toLowerCase().charCodeAt(i);
  return diff === 0;
}

export async function hmacSha256Hex(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const digest = new Uint8Array(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(message)));
  return [...digest].map((b) => b.toString(16).padStart(2, "0")).join("");
}
