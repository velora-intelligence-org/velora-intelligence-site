import {
  clampPreparationBatchSize,
  clampPreparationConcurrency,
  mapWithConcurrency,
} from "./velora-preparation-concurrency.ts";

Deno.test("preparation batch size defaults safely and is capped at twenty", () => {
  if (clampPreparationBatchSize(undefined) !== 1) throw new Error("Default batch must remain one");
  if (clampPreparationBatchSize(0) !== 1) throw new Error("Invalid batch must fail to one");
  if (clampPreparationBatchSize(3.8) !== 3) throw new Error("Batch size must be an integer");
  if (clampPreparationBatchSize(20) !== 20) throw new Error("Twenty-item batch should be supported");
  if (clampPreparationBatchSize(1000) !== 20) throw new Error("Batch size must never exceed twenty");
});

Deno.test("preparation concurrency defaults to one and is capped at five", () => {
  if (clampPreparationConcurrency(undefined) !== 1) throw new Error("Default concurrency must remain one");
  if (clampPreparationConcurrency(0) !== 1) throw new Error("Invalid concurrency must fail to one");
  if (clampPreparationConcurrency(2.9) !== 2) throw new Error("Concurrency must be an integer");
  if (clampPreparationConcurrency(5) !== 5) throw new Error("Five concurrent jobs should be supported");
  if (clampPreparationConcurrency(50) !== 5) throw new Error("Concurrency must never exceed five");
});

Deno.test("bounded preparation mapper preserves result order and never exceeds concurrency", async () => {
  let active = 0;
  let peak = 0;
  const results = await mapWithConcurrency([0, 1, 2, 3, 4, 5, 6], 3, async (item) => {
    active++;
    peak = Math.max(peak, active);
    await Promise.resolve();
    active--;
    return item * 2;
  });
  if (peak > 3 || peak < 2) throw new Error("Mapper did not respect the concurrency bound");
  if (results.join(",") !== "0,2,4,6,8,10,12") throw new Error("Mapper must preserve input order");
});


Deno.test("bounded mapper waits for every claimed item before surfacing a worker error", async () => {
  const completed: number[] = [];
  let caught = false;
  try {
    await mapWithConcurrency([0, 1, 2, 3], 2, async (item) => {
      await Promise.resolve();
      completed.push(item);
      if (item === 1) throw new Error("expected test failure");
      return item;
    });
  } catch (error) {
    caught = String(error).includes("expected test failure");
  }
  if (!caught) throw new Error("Mapper must surface the worker error");
  if (completed.length !== 4) throw new Error("Mapper must await all claimed work before rejecting");
});
