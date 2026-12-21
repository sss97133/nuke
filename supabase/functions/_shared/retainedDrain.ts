// Both 120-record drains share ingest-observation's CPU allowance when they
// land in the same isolate. Let one take leases. The other schedule can try
// again without reserving any records or spending attempts. This holds no
// request data and does not coordinate separate isolates or individual reads.
let busy = false;

export async function runRetainedDrain(run: () => Promise<Response>, skipped: () => Response): Promise<Response> {
  if (busy) return skipped();
  busy = true;
  try {
    return await run();
  } finally {
    busy = false;
  }
}
