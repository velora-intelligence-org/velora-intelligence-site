// Capture PostgREST error results and rejected writes so compensation cannot
// replace the original importer failure.
export async function captureRunLedgerFailure(
  writeFailure: () => PromiseLike<{ error: unknown; data?: unknown }>,
): Promise<string | null> {
  try {
    const { error, data } = await writeFailure();
    if (!error && data == null) return "Run-ledger update matched no row.";
    if (!error) return null;
    return error instanceof Error
      ? error.message.slice(0, 500)
      : String((error as { message?: unknown }).message ?? "Unable to persist run failure status.").slice(0, 500);
  } catch (error) {
    return error instanceof Error
      ? error.message.slice(0, 500)
      : "Run-ledger failure update rejected unexpectedly.";
  }
}
