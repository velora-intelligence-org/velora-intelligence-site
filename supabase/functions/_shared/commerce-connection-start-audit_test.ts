import { writeAuthorizationStartedAudit } from "./commerce-connection-start-audit.ts";

Deno.test("audit insert error removes pending state and blocks authorization", async () => {
  let cleanupCalls = 0;
  try {
    await writeAuthorizationStartedAudit(
      async () => ({ error: new Error("audit unavailable") }),
      async () => { cleanupCalls++; return { error: null }; },
    );
    throw new Error("Expected audit failure");
  } catch (error) {
    if (!(error instanceof Error) || error.message !== "Authorization audit write failed; pending OAuth state was removed.") throw error;
  }
  if (cleanupCalls !== 1) throw new Error("Pending OAuth state was not cleaned up");
});

Deno.test("audit insert exception also removes pending state", async () => {
  let cleanupCalls = 0;
  try {
    await writeAuthorizationStartedAudit(
      async () => { throw new Error("network failure"); },
      async () => { cleanupCalls++; return { error: null }; },
    );
    throw new Error("Expected audit exception");
  } catch (error) {
    if (!(error instanceof Error) || !error.message.includes("pending OAuth state was removed")) throw error;
  }
  if (cleanupCalls !== 1) throw new Error("Cleanup was not attempted after audit exception");
});

Deno.test("cleanup failure is surfaced and authorization remains blocked", async () => {
  let cleanupCalls = 0;
  try {
    await writeAuthorizationStartedAudit(
      async () => ({ error: new Error("audit unavailable") }),
      async () => { cleanupCalls++; return { error: new Error("delete denied") }; },
    );
    throw new Error("Expected cleanup failure");
  } catch (error) {
    if (!(error instanceof Error) || error.message !== "Authorization audit write failed and pending OAuth state cleanup also failed.") throw error;
  }
  if (cleanupCalls !== 1) throw new Error("Cleanup was not attempted");
});

Deno.test("successful audit does not remove pending state", async () => {
  let cleanupCalls = 0;
  await writeAuthorizationStartedAudit(
    async () => ({ error: null }),
    async () => { cleanupCalls++; return { error: null }; },
  );
  if (cleanupCalls !== 0) throw new Error("Successful audit unexpectedly removed OAuth state");
});
