import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { MAX_REVERIFY_TRIES, PAGE_SIZE, type Place, placesAfter, reverifyRequeue, scanTargets, type Target } from "./targetWalk.ts";

const WANT = 40;
/** A target list with its settled ids, and the stored places; each run() is one batch_from_targets run. */
function world(ids: number[], open: number[] = []) {
  const w = {
    ids, open: new Set(open), fresh: { pass: 0, last: 1 } as Place, lap: { pass: 0, last: 1 } as Place,
    seen: [] as number[], pageReads: 0, chunks: 0,
    reads: {
      page: (after: number, upTo: number | null) => {
        w.pageReads++;
        const rows = w.ids.filter((id) => id > after && (upTo === null || id <= upTo)).slice(0, PAGE_SIZE);
        w.seen.push(...rows);
        return Promise.resolve(rows.map((id) => ({ id, listing_url: `u${id}` })));
      },
      unsettled: (chunk: Target[]) => { w.chunks++; return Promise.resolve(chunk.filter((t) => w.open.has(t.id))); },
    },
    /** `tries` = how many of the picked targets the run gets to; a target tried is settled. */
    async run(tries = WANT, settle = true) {
      w.seen = []; w.pageReads = 0; w.chunks = 0;
      const scan = await scanTargets({ fresh: w.fresh, lap: w.lap }, WANT, w.reads);
      const tried = new Set(scan.picked.slice(0, tries).map((t) => t.id));
      if (settle) for (const id of tried) w.open.delete(id);
      const next = placesAfter(scan, tried);
      if (next.fresh) w.fresh = next.fresh;
      if (next.lap) w.lap = next.lap;
      return { scan, tried: [...tried] };
    },
  };
  return w;
}
const range = (from: number, n: number) => Array.from({ length: n }, (_, i) => from + i);

Deno.test("a run over settled targets makes at most 3 page reads and 40 chunks, and moves past them", async () => {
  const w = world(range(1000, 5000));
  w.fresh.last = 5999;
  await w.run();
  assertEquals([w.pageReads, w.chunks, w.lap], [3, 40, { pass: 0, last: 1399 }]); // 1 empty read at the end of the list + 2 lap pages
  await w.run();
  assertEquals([w.seen[0], w.lap.last], [1400, 1799]);
});

Deno.test("at the end of the list the lap starts again from the beginning, and an older target opened since is picked", async () => {
  const w = world(range(1000, 450));
  w.fresh.last = 1449;
  await w.run();
  await w.run();
  assertEquals(w.lap, { pass: 1, last: 1 });
  w.open.add(1005);
  const { tried } = await w.run();
  assertEquals(tried, [1005]);
});

Deno.test("a list whose length is a whole number of pages still finishes its lap", async () => {
  const w = world(range(1000, 400));
  w.fresh.last = 1399;
  await w.run();
  assertEquals(w.lap, { pass: 0, last: 1399 });
  await w.run();
  assertEquals(w.lap, { pass: 1, last: 1 });
});

Deno.test("targets added at the end are picked by the next run, in mid-lap, and the lap keeps its place", async () => {
  const w = world(range(1000, 5000));
  w.fresh.last = 5999;
  await w.run();
  w.ids = [...w.ids, ...range(9000, 5)];
  for (const id of range(9000, 5)) w.open.add(id);
  const { tried } = await w.run();
  assertEquals([tried, w.fresh.last, w.lap], [range(9000, 5), 9004, { pass: 0, last: 1599 }]);
});

Deno.test("more open targets than one run takes: every one is tried once, in order, none skipped", async () => {
  const ids = range(1000, 300), w = world(ids, ids);
  const all: number[] = [];
  for (let i = 0; i < 8; i++) all.push(...(await w.run()).tried);
  assertEquals([all, w.fresh.last], [ids, 1299]);
});

Deno.test("a run stopped early holds the place before the first target it did not get to", async () => {
  const w = world(range(1000, 200), [1010, 1020, 1030]);
  await w.run(1);
  assertEquals(w.fresh.last, 1019);
  assertEquals((await w.run()).tried, [1020, 1030]);
  assertEquals(w.fresh.last, 1199);
});

Deno.test("a target that was tried and stays unsettled does not hold the walk", async () => {
  const w = world(range(1000, 200), [1010]);
  await w.run(WANT, false);
  assertEquals(w.fresh.last, 1199);
});

Deno.test("a failed lookup or page read throws, so no place moves", async () => {
  const w = world(range(1000, 200));
  await assertRejects(() => scanTargets({ fresh: w.fresh, lap: w.lap }, WANT, { ...w.reads, unsettled: () => Promise.reject(new Error("414")) }));
  await assertRejects(() => scanTargets({ fresh: w.fresh, lap: w.lap }, WANT, { ...w.reads, page: () => Promise.reject(new Error("57014")) }));
});

const TAG = "mecum-reverify:1";
const row = (over: Record<string, unknown> = {}) => ({ status: "failed", next_action: null, extractor_version: TAG, raw_data: { event_id: "e1" }, ...over });

Deno.test("a sale whose lot keeps failing is re-queued up to the limit, then left as failed", () => {
  let r = row() as Parameters<typeof reverifyRequeue>[0];
  let reads = 1;
  for (let i = 0; i < 10; i++) {
    const d = reverifyRequeue(r, "e1", TAG);
    if (!d.requeue) break;
    reads++;
    r = row({ raw_data: { event_id: "e1", tries: d.tries } }) as typeof r;
  }
  assertEquals(reads, MAX_REVERIFY_TRIES);
});

Deno.test("a sale already read, waiting, or filed for a relink is not re-queued; another event of the lot is", () => {
  for (const status of ["pending", "processing", "complete", "skipped", "revision"]) assertEquals(reverifyRequeue(row({ status }), "e1", TAG).requeue, false, status);
  assertEquals(reverifyRequeue(row({ next_action: "relink" }), "e1", TAG).requeue, false);
  assertEquals(reverifyRequeue(row({ status: "complete" }), "e2", TAG), { requeue: true, tries: 1 });
  assertEquals(reverifyRequeue(row({ status: "complete", extractor_version: "mecum-targets:1" }), "e1", TAG), { requeue: true, tries: 1 });
  assertEquals(reverifyRequeue(row({ status: "processing" }), "e2", TAG).requeue, false);
});
