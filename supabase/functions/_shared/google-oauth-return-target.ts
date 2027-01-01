export type VeloraGoogleOAuthState = { nonce: string; returnTo: string };

const RETURN_TARGETS = new Map<string, string>([
  ["https://velora-intelligence-org.github.io", "/velora-intelligence-site/action-control-centre.html"],
  ["https://odorhenry002.github.io", "/velora-intelligence-site/action-control-centre.html"],
  ["https://velora-intelligence-site.vercel.app", "/action-control-centre.html"],
  ["https://velora-intelligence-site.netlify.app", "/action-control-centre.html"],
]);

export function buildVeloraGoogleOAuthReturnUrl(origin: string): string | null {
  const path = RETURN_TARGETS.get(origin);
  return path ? origin + path : null;
}

export function encodeVeloraGoogleOAuthState(nonce: string, returnTo: string): string {
  if (!/^[A-Za-z0-9_-]{40,60}$/.test(nonce)) throw new Error("Invalid OAuth nonce");
  const safe = validateVeloraGoogleOAuthReturnUrl(returnTo);
  if (!safe) throw new Error("Invalid OAuth return target");
  const bytes = new TextEncoder().encode(JSON.stringify({ nonce, return_to: safe }));
  const binary = Array.from(bytes, value => String.fromCharCode(value)).join("");
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

export function decodeVeloraGoogleOAuthState(state: string): VeloraGoogleOAuthState | null {
  if (!/^[A-Za-z0-9_-]{80,2048}$/.test(state)) return null;
  try {
    const padded = state.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - state.length % 4) % 4);
    const binary = atob(padded);
    const bytes = Uint8Array.from(binary, char => char.charCodeAt(0));
    const parsed = JSON.parse(new TextDecoder().decode(bytes));
    if (!parsed || typeof parsed !== "object" ||
        typeof parsed.nonce !== "string" || !/^[A-Za-z0-9_-]{40,60}$/.test(parsed.nonce) ||
        typeof parsed.return_to !== "string") return null;
    const returnTo = validateVeloraGoogleOAuthReturnUrl(parsed.return_to);
    return returnTo ? { nonce: parsed.nonce, returnTo } : null;
  } catch {
    return null;
  }
}

export function validateVeloraGoogleOAuthReturnUrl(value: string): string | null {
  try {
    const url = new URL(value);
    const expectedPath = RETURN_TARGETS.get(url.origin);
    if (!expectedPath || url.protocol !== "https:" || url.pathname !== expectedPath ||
        url.search || url.hash || url.username || url.password) return null;
    return url.origin + expectedPath;
  } catch {
    return null;
  }
}
