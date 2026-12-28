import { manualReceiptStatus } from "./velora-revenue-evidence.ts";

Deno.test("manual receipt evidence can never self-verify collected revenue", () => {
  if (manualReceiptStatus() !== "reported") {
    throw new Error("Owner-entered receipt evidence must remain reported pending independent verification");
  }
});
