import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { saveDraftAndTransitionQueue } from "./draft-persistence.ts";

Deno.test("queue failure after draft save requires reconciliation and never retries generation", async () => {
  let applicationStatus = "Queued";
  let providerCalls = 0;
  let saveCalls = 0;
  let queueCalls = 0;
  const run = async () => {
    if (applicationStatus !== "Queued") return "already_saved";
    providerCalls++;
    return await saveDraftAndTransitionQueue({
      saveDraft: async () => { saveCalls++; applicationStatus = "Ready for review"; },
      markQueueReady: async () => { queueCalls++; return { error: "simulated queue failure", updated: false }; },
      verifyQueueReady: async () => false,
    });
  };
  assertEquals(await run(), {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "simulated queue failure",
  });
  assertEquals(await run(), "already_saved");
  assertEquals(providerCalls, 1);
  assertEquals(saveCalls, 1);
  assertEquals(queueCalls, 2);
});

Deno.test("draft save failure prevents queue transition", async () => {
  let queueCalls = 0;
  await assertRejects(() => saveDraftAndTransitionQueue({
    saveDraft: async () => { throw new Error("draft save failed"); },
    markQueueReady: async () => { queueCalls++; return { updated: true }; },
    verifyQueueReady: async () => false,
  }), Error, "draft save failed");
  assertEquals(queueCalls, 0);
});

Deno.test("a lost successful queue-write response is confirmed by reading the ready unlocked row", async () => {
  let queueCalls = 0;
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => { queueCalls++; return { updated: false, error: "connection closed after commit" }; },
    verifyQueueReady: async () => true,
  });
  assertEquals(result, { status: "prepared" });
  assertEquals(queueCalls, 1);
});

Deno.test("transient queue write failure is retried once without regenerating the draft", async () => {
  let writes = 0;
  let verified = false;
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => {
      writes++;
      if (writes === 1) return { updated: false, error: "temporary database failure" };
      verified = true;
      return { updated: true };
    },
    verifyQueueReady: async () => verified,
  });
  assertEquals(result, { status: "prepared" });
  assertEquals(writes, 2);
});

Deno.test("thrown queue transition failure is retried once and then surfaced for reconciliation", async () => {
  let writes = 0;
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => { writes++; throw new Error("transport failed"); },
    verifyQueueReady: async () => false,
  });
  assertEquals(result, {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "transport failed",
  });
  assertEquals(writes, 2);
});

Deno.test("zero-row queue transition is not reported as success unless the row is already ready and unlocked", async () => {
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => ({ updated: false, error: "no locked job matched" }),
    verifyQueueReady: async () => true,
  });
  assertEquals(result, { status: "prepared" });
});
