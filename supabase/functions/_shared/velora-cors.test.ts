import { assertEquals } from "jsr:@std/assert@1";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "./velora-cors.ts";

Deno.test("allows only canonical Velora production origins", () => {
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site.vercel.app"), true);
  assertEquals(isAllowedVeloraOrigin("https://odorhenry002.github.io"), true);
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-org.github.io"), true);
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site.netlify.app"), true);
  assertEquals(isAllowedVeloraOrigin("https://velora-intelligence-site-git-main-preview.vercel.app"), false);
  assertEquals(isAllowedVeloraOrigin("https://attacker.example"), false);
  assertEquals(isAllowedVeloraOrigin(""), false);
});

Deno.test("echoes an allow-listed origin and varies by Origin", () => {
  const headers = veloraCorsHeaders("https://velora-intelligence-org.github.io", "POST, OPTIONS");
  assertEquals(headers["Access-Control-Allow-Origin"], "https://velora-intelligence-org.github.io");
  assertEquals(headers["Vary"], "Origin");
  assertEquals(headers["Access-Control-Allow-Origin"].includes("*"), false);
});

Deno.test("unknown and missing origins never receive wildcard access", () => {
  assertEquals(veloraCorsHeaders("https://attacker.example")["Access-Control-Allow-Origin"], "null");
  assertEquals(veloraCorsHeaders("")["Access-Control-Allow-Origin"], "null");
});
