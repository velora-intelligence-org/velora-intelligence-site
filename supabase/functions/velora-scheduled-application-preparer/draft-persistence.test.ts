import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { saveDraftAndTransitionQueue } from "./draft-persistence.ts";

Deno.test("saved draft is retained and queue transition failure is returned as reconciliation, not a retry", async () => {
  let applicationStatus = "Queued";
  let saveCalls = 0;
  let queueCalls = 0;
  let providerCalls = 0;

  const generateAndPersist = async () => {
    if (applicationStatus !== "Queued") return "already_saved";
    providerCalls += 1;
    const result = await saveDraftAndTransitionQueue({
      saveDraft: async () => {
        saveCalls += 1;
        applicationStatus = "Ready for review";
      },
      markQueueReady: async () => {
        queueCalls += 1;
        return { error: "simulated queue write failure" };
      },
    });
    return result;
  };

  const first = await generateAndPersist();
  assertEquals(first, {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "simulated queue write failure",
  });
  assertEquals(applicationStatus, "Ready for review");

  // A subsequent worker pass sees the saved application state and must not
  // invoke generation or persist a second copy of the draft.
  const second = await generateAndPersist();
  assertEquals(second, "already_saved");
  assertEquals(providerCalls, 1);
  assertEquals(saveCalls, 1);
  assertEquals(queueCalls, 1);
});

Deno.test("draft save failure prevents the queue-ready transition", async () => {
  let queueCalls = 0;
  await assertRejects(
    () => saveDraftAndTransitionQueue({
      saveDraft: async () => { throw new Error("simulated draft save failure"); },
      markQueueReady: async () => { queueCalls += 1; return {}; },
    }),
    Error,
    "simulated draft save failure",
  );
  assertEquals(queueCalls, 0);
});

Deno.test("thrown queue transition failure is also surfaced for reconciliation after the draft is saved", async () => {
  let applicationStatus = "Queued";
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => { applicationStatus = "Ready for review"; },
    markQueueReady: async () => { throw new Error("simulated transport failure"); },
  });
  assertEquals(applicationStatus, "Ready for review");
  assertEquals(result, {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "simulated transport failure",
  });
});

Deno.test("zero-row queue transition is treated as reconciliation, not success", async () => {
  const result = await saveDraftAndTransitionQueue({
    saveDraft: async () => {},
    // Mirrors a Supabase update returning no error but matching no locked job.
    markQueueReady: async () => ({ error: "Queue transition matched no active job" }),
  });
  assertEquals(result, {
    status: "draft_saved_queue_reconciliation_required",
    queueError: "Queue transition matched no active job",
  });
});
