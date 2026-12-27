// Minimal router that runs the probe as an Edge Runtime user worker.
Deno.serve(async (request) => {
  const worker = await EdgeRuntime.userWorkers.create({
    servicePath: "/probe/tcp-probe",
    memoryLimitMb: 128,
    workerTimeoutMs: 30_000,
    context: { supervisor: { requestAbsentTimeoutMs: 10_000 } },
    noModuleCache: true,
  });
  return await worker.fetch(request);
});
