export type DraftPersistenceResult =
  | { status: "prepared" }
  | { status: "draft_saved_queue_reconciliation_required"; queueError: string };

type QueueTransition = { updated: boolean; error?: string | null };

export async function saveDraftAndTransitionQueue(input: {
  saveDraft: () => Promise<void>;
  markQueueReady: () => Promise<QueueTransition>;
  verifyQueueReady: () => Promise<boolean>;
}): Promise<DraftPersistenceResult> {
  await input.saveDraft();

  let lastError = "Queue transition did not confirm a ready, unlocked job.";
  // The database write is idempotent and bounded to two attempts. This handles
  // transient failures and lost responses without ever regenerating the draft.
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const transition = await input.markQueueReady();
      if (transition.updated) return { status: "prepared" };
      if (transition.error) lastError = transition.error;
    } catch (error) {
      lastError = String((error as Error).message || error);
    }

    try {
      if (await input.verifyQueueReady()) return { status: "prepared" };
    } catch (error) {
      lastError = String((error as Error).message || error);
    }
  }

  return {
    status: "draft_saved_queue_reconciliation_required",
    queueError: lastError.slice(0, 500),
  };
}
