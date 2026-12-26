export type DraftPersistenceResult =
  | { status: "prepared" }
  | { status: "draft_saved_queue_reconciliation_required"; queueError: string };

export async function saveDraftAndTransitionQueue(input: {
  saveDraft: () => Promise<void>;
  markQueueReady: () => Promise<{ error?: string | null }>;
}): Promise<DraftPersistenceResult> {
  await input.saveDraft();
  try {
    const transition = await input.markQueueReady();
    if (transition.error) {
      return {
        status: "draft_saved_queue_reconciliation_required",
        queueError: transition.error.slice(0, 500),
      };
    }
  } catch (error) {
    return {
      status: "draft_saved_queue_reconciliation_required",
      queueError: String((error as Error).message || error).slice(0, 500),
    };
  }
  return { status: "prepared" };
}
