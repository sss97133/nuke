import { drainBatSaleQueue } from "../batch-extract-snapshots/batSaleQueue.ts";
import { drainRetainedListingProperties, RETAINED_LISTING_DRAIN_MODE } from "./retainedListingDrain.ts";

function check(ok: unknown, detail: string) {
  if (!ok) throw new Error(detail);
}
const request = new Request("https://db.test/ingest-observation", { method: "POST" });
const listing = { mode: RETAINED_LISTING_DRAIN_MODE, batch_size: 120 };
const sale = { mode: "source_sale_qualification", use_source_queue: true, dry_run: false, batch_size: 120 };
const admit = () => Promise.reject(new Error("empty claim cannot admit"));

for (const first of ["listing", "sale"]) {
  Deno.test(`shared isolate, ${first} first: other drain yields before taking leases`, async () => {
    const held = Promise.withResolvers<void>();
    const calls: string[] = [];
    const db = {
      rpc(name: string) {
        calls.push(name);
        return { abortSignal: async () => {
          if (calls.length === 1) await held.promise;
          return { data: [], error: null };
        } };
      },
    };
    const list = () => drainRetainedListingProperties(request, listing, db, admit);
    const qualify = () => drainBatSaleQueue(db, sale, { request, admit });
    const [start, other, mode] = first === "listing" ? [list, qualify, sale.mode] as const : [qualify, list, listing.mode] as const;
    const pending = start();
    try {
      check(calls.length === 1, "first batch must reach claim");
      for (const run of [other, start]) {
        const response = await run();
        const body = await response.json();
        check(response.ok && body.success && body.status === "skipped" && body.reason === "retained_drain_busy",
          "busy response must distinguish overlap from a drained queue");
        check(body.mode === (run === other ? mode : first === "listing" ? listing.mode : sale.mode), "wrong mode");
        check(body.claimed === 0 && body.writes === 0 && body.stored === 0 && body.model_calls === 0, "claimed during overlap");
      }
      check((await drainRetainedListingProperties(request, { ...listing, extra: true }, db, admit)).status === 400,
        "an overlap cannot hide invalid listing input");
      check((await drainBatSaleQueue(db, { ...sale, dry_run: true }, { request, admit })).status === 400,
        "an overlap cannot hide invalid sale input");
      check(calls.length === 1, "busy or malformed request reached the DB");
      check((await drainBatSaleQueue(db, { ...sale, batch_size: 20 })).ok && calls.length === 2,
        "legacy separate worker keeps its original claim path");
    } finally {
      held.resolve();
      await pending;
    }
    const next = await (await other()).json();
    check(next.success && next.claimed === 0 && !next.reason && calls.length === 3, "next run must reach its queue");
  });
}

Deno.test("claim errors and throws release the shared isolate", async () => {
  let calls = 0;
  const db = { rpc: () => ({ abortSignal: async () => {
    if (++calls === 1) throw new Error("transport failure");
    return { data: [], error: calls === 2 ? { message: "unavailable" } : null };
  } }) };
  const failed = await drainRetainedListingProperties(request, listing, db, admit).catch(() => null);
  check(failed === null, "original exception propagates");
  check((await drainBatSaleQueue(db, sale, { request, admit })).status === 503, "failed claim remains a failure");
  check((await drainRetainedListingProperties(request, listing, db, admit)).ok && calls === 3, "worker stayed busy");
});

Deno.test("admitted work keeps the slot until the queue verifies completion", async () => {
  const started = Promise.withResolvers<void>();
  const finish = Promise.withResolvers<void>();
  const calls: string[] = [];
  const item = {
    source_observation_id: "11111111-1111-4111-8111-111111111111",
    property_id: "514cacd3-82b4-4330-b3df-e292612ee718",
    mode: "retained_listing_interior_color_v1",
  };
  const db = { rpc(name: string) {
    calls.push(name);
    return { abortSignal: async () => {
      if (name === "claim_retained_listing_properties") return { data: [item], error: null };
      if (name === "finish_retained_listing_properties") {
        started.resolve();
        await finish.promise;
        return { data: [true], error: null };
      }
      return { data: [], error: null };
    } };
  } };
  const pending = drainRetainedListingProperties(request, listing, db, async () =>
    Response.json({ success: true, observation_id: "22222222-2222-4222-8222-222222222222", duplicate: false }));
  try {
    await Promise.race([started.promise, pending.then(() => { throw new Error("never reached completion"); })]);
    const busy = await (await drainBatSaleQueue(db, sale, { request, admit })).json();
    check(busy.reason === "retained_drain_busy" && calls.length === 2, "released during completion");
  } finally {
    finish.resolve();
  }
  const done = await (await pending).json();
  check(done.stored === 1 && done.writes === 1, "verified listing completion lost");
  await drainBatSaleQueue(db, sale, { request, admit });
  check(calls[2] === "claim_bat_sale_snapshots", "did not release on verified completion");
});
