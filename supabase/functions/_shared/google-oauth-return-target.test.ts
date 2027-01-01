import { assertEquals } from "jsr:@std/assert@1";
import {
  buildVeloraGoogleOAuthReturnUrl,
  decodeVeloraGoogleOAuthState,
  encodeVeloraGoogleOAuthState,
  validateVeloraGoogleOAuthReturnUrl,
} from "./google-oauth-return-target.ts";

const nonce = "a".repeat(43);

Deno.test("GitHub Pages OAuth returns to the project-scoped Action Centre", () => {
  assertEquals(
    buildVeloraGoogleOAuthReturnUrl("https://velora-intelligence-org.github.io"),
    "https://velora-intelligence-org.github.io/velora-intelligence-site/action-control-centre.html",
  );
});

Deno.test("Vercel and Netlify OAuth return paths remain exact", () => {
  assertEquals(buildVeloraGoogleOAuthReturnUrl("https://velora-intelligence-site.vercel.app"),
    "https://velora-intelligence-site.vercel.app/action-control-centre.html");
  assertEquals(buildVeloraGoogleOAuthReturnUrl("https://velora-intelligence-site.netlify.app"),
    "https://velora-intelligence-site.netlify.app/action-control-centre.html");
});

Deno.test("unknown origins and open redirects are rejected", () => {
  assertEquals(buildVeloraGoogleOAuthReturnUrl("https://attacker.example"), null);
  assertEquals(validateVeloraGoogleOAuthReturnUrl("https://attacker.example/action-control-centre.html"), null);
  assertEquals(validateVeloraGoogleOAuthReturnUrl("https://velora-intelligence-org.github.io/evil"), null);
  assertEquals(validateVeloraGoogleOAuthReturnUrl("https://velora-intelligence-org.github.io/velora-intelligence-site/action-control-centre.html?next=https://attacker.example"), null);
});

Deno.test("OAuth state carries a validated return target and rejects tampering", () => {
  const target = buildVeloraGoogleOAuthReturnUrl("https://velora-intelligence-org.github.io")!;
  const state = encodeVeloraGoogleOAuthState(nonce, target);
  assertEquals(decodeVeloraGoogleOAuthState(state), { nonce, returnTo: target });
  assertEquals(decodeVeloraGoogleOAuthState(state + "x"), null);
  assertEquals(decodeVeloraGoogleOAuthState("invalid"), null);
});
