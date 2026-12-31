import { assertEquals } from "jsr:@std/assert@1";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "./velora-cors.ts";

Deno.test("allows only the canonical Velora production origins", () => {
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site.vercel.app"), true);
  assertEquals(isAllowedVeloraOrigin("https://odorhenry002.github.io"), true);
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site.netlify.app"), true);
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site-git-main-preview.vercel.app"), false);
  assertEquals(isAllowedVeloraOrigin("https://attacker.example"), false);
  assertEquals(isAllowedVeloraOrigin(""), false);
});

Deno.test("echoes an allow-listed origin and never emits wildcard CORS", () => {
  const headers = veloraCorsHeaders("https://velora-intelligence-site.vercel.app", "GET, POST, OPTIONS");
  assertEquals(headers["Access-Control-Allow-Origin"], "https://velora-intelligence-site.vercel.app");
  assertEquals(headers["Access-Control-Allow-Methods"], "GET, POST, OPTIONS");
  assertEquals(headers["Vary"], "Origin");
  assertEquals(headers["Access-Control-Allow-Origin"].includes("*"), false);
});

Deno.test("denies unknown origins without wildcard fallback", () => {
  const headers = veloraCorsHeaders("https://attacker.example");
  assertEquals(headers["Access-Control-Allow-Origin"], "null");
});
