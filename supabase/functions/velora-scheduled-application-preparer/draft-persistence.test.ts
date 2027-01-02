import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { saveDraftAndTransitionQueue } from "./draft-persistence.ts";

Deno.test("queue failure after draft save requires reconciliation and never retries generation", async () => {
  let applicationStatus = "Queued";
  let providerCalls = 0;
  let saveCalls = 0;
  const run = async () => {
    if (applicationStatus !== "Queued") return "already_saved";
    providerCalls++;
    return await saveDraftAndTransitionQueue({
      saveDraft: async () => { saveCalls++; applicationStatus = "Ready for review"; },
      markQueueReady: async () => ({ error: "simulated queue failure" }),
    });
  };
  assertEquals(await run(), {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "simulated queue failure",
  });
  assertEquals(await run(), "already_saved");
  assertEquals(providerCalls, 1);
  assertEquals(saveCalls, 1);
});

Deno.test("draft save failure prevents queue transition", async () => {
  let queueCalls = 0;
  await assertRejects(() => saveDraftAndTransitionQueue({
    saveDraft: async () => { throw new Error("draft save failed"); },
    markQueueReady: async () => { queueCalls++; return {}; },
  }), Error, "draft save failed");
  assertEquals(queueCalls, 0);
});

Deno.test("thrown queue transition failure is reported after draft save", async () => {
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => { throw new Error("transport failed"); },
  });
  assertEquals(result, {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "transport failed",
  });
});

Deno.test("zero-row queue transition is not reported as success", async () => {
  assertEquals(await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    markQueueReady: async () => ({ error: "no locked job matched" }),
  }), {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "no locked job matched",
  });
});
