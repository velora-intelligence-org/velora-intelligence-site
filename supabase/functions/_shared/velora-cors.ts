export const VELORA_ALLOWED_ORIGINS = new Set([
  "https://velora-intelligence-site.vercel.app",
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io",
  "https://velora-intelligence-site.netlify.app",
]);

export function isAllowedVeloraOrigin(origin: string): boolean {
  return VELORA_ALLOWED_ORIGINS.has(origin);
}

export function veloraCorsHeaders(origin: string, methods = "POST, OPTIONS"): Record<string, string> {
  return {
    "Access-Control-Allow-Origin": isAllowedVeloraOrigin(origin) ? origin : "null",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": methods,
    "Vary": "Origin",
  };
}
