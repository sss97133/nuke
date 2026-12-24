// Run: deno test supabase/functions/extract-bonhams-typesense/
import { assertEquals, assertRejects } from "https://deno.land/std@0.224.0/assert/mod.ts";
import type { WalkCursor } from "./landCursor.ts";
import { callFailure, type LandAnswer, type LandDeps, landRun, LOTS_PER_CALL, MAX_TRIES, SECOND_PAGE_BEFORE_MS } from "./landWalk.ts";

const OK = (n: number): LandAnswer => ({ status: 200, body: { success: true, received: n, created: 0, updated: n, rejected: 0, failed: 0, not_attempted: 0 } });
/** An index of `pages` pages of 50 lots; `bad` lists lots whose call is stopped for CPU. run() is one cron run from the stored place. */
function world(pages: number, place: WalkCursor, bad: string[] = []) {
  const w = {
    place, bad: new Set(bad), tries: new Map<string, { n: number; ids: string[]; error?: string; skipped?: boolean }>(),
    calls: [] as string[][], landed: new Set<string>(), fetched: [] as number[], clock: 0, perCall: 0, upstream: new Map<number, number>(), die: false,
  };
  const k = (at: WalkCursor) => `${at.pass}:${at.last_page}`;
  const deps: LandDeps<string> = {
    fetchPage: (_pass, page) => {
      w.fetched.push(page);
      const status = w.upstream.get(page) ?? 200;
      const lots = page <= pages && status === 200 ? Array.from({ length: 50 }, (_, i) => ({ id: `${page}-${i}`, lot: `${page}-${i}` })) : [];
      return Promise.resolve({ status, found: pages * 50, totalPages: pages, lots, empty: !lots.length });
    },
    land: (lots) => {
      if (w.die) throw new Error("run killed");
      w.calls.push(lots); w.clock += w.perCall;
      if (lots.some((l) => w.bad.has(l))) return Promise.resolve({ status: 546, body: { error: "HTTP 546, no JSON" } });
      lots.forEach((l) => w.landed.add(l));
      return Promise.resolve(OK(lots.length));
    },
    tries: (at) => Promise.resolve(w.tries.get(k(at))?.n ?? 0),
    startTry: (at, n, ids) => { w.tries.set(k(at), { n, ids }); return Promise.resolve(); },
    failTry: (at, error) => { w.tries.get(k(at))!.error = error; return Promise.resolve(); },
    skip: (at) => { w.tries.get(k(at))!.skipped = true; return Promise.resolve(); },
    clearTries: (at) => { w.tries.delete(k(at)); return Promise.resolve(); },
    savePlace: (at) => { w.place = at; return Promise.resolve(); },
    wait: () => Promise.resolve(),
    elapsed: () => w.clock,
  };
  const run = () => { w.calls = []; w.fetched = []; w.clock = 0; return landRun({ pass: w.place.pass, page: w.place.last_page + 1 }, 2, true, deps); };
  return Object.assign(w, { run, deps });
}

Deno.test("a run lands two pages in four calls of 25 and moves past both", async () => {
  const w = world(10, { pass: 3, last_page: 4 });
  const r = await w.run();
  assertEquals([w.calls.map((c) => c.length), w.place, r.pagesLanded, w.tries.size], [[LOTS_PER_CALL, 25, 25, 25], { pass: 3, last_page: 6 }, 2, 0]);
});

Deno.test("the second page's call fails: the place stays on the first page, and the next run starts at the second", async () => {
  const w = world(10, { pass: 3, last_page: 4 }, ["6-0"]);
  const r = await w.run();
  assertEquals([w.place.last_page, r.failed, w.tries.get("3:6")?.n], [5, { page: 6, error: "HTTP 546" }, 1]);
  assertEquals(w.landed.has("6-49"), true); // its other call still ran
  w.bad.clear();
  await w.run();
  assertEquals([w.fetched, w.place.last_page, w.tries.size], [[6, 7], 7, 0]);
});

Deno.test("the first page fails: the second is not read and the place does not move", async () => {
  const w = world(10, { pass: 3, last_page: 4 }, ["5-30"]);
  await w.run();
  assertEquals([w.fetched, w.place.last_page], [[5], 4]);
});

Deno.test("a page that keeps failing is tried three times, then recorded as skipped with its lots, and the walk goes on", async () => {
  const w = world(10, { pass: 3, last_page: 4 }, ["5-0"]);
  for (let i = 0; i < MAX_TRIES; i++) { await w.run(); assertEquals(w.place.last_page, 4); }
  const r = await w.run();
  const left = w.tries.get("3:5")!;
  assertEquals([r.skipped, w.fetched, w.place.last_page], [[5], [6, 7], 7]);
  assertEquals([left.n, left.skipped, left.ids.length, left.error], [3, true, 50, "HTTP 546"]);
});

Deno.test("a run killed while landing counts as a try, so it cannot repeat for ever", async () => {
  const w = world(10, { pass: 3, last_page: 4 });
  w.die = true;
  for (let i = 0; i < MAX_TRIES; i++) await assertRejects(() => w.run());
  w.die = false;
  assertEquals((await w.run()).skipped, [5]);
});

Deno.test("past the last page the walk starts page 1 of the next pass, also when the last page was skipped", async () => {
  const w = world(10, { pass: 3, last_page: 10 });
  const r = await w.run();
  assertEquals([w.fetched, w.place, r.pass, r.page], [[11, 1, 2], { pass: 4, last_page: 2 }, 4, 1]);
  const v = world(10, { pass: 3, last_page: 9 }, ["10-0"]);
  for (let i = 0; i < MAX_TRIES; i++) await v.run();
  await v.run();
  assertEquals(v.place, { pass: 4, last_page: 2 });
});

Deno.test("the last page is landed alone and nothing past it is asked for", async () => {
  const w = world(10, { pass: 3, last_page: 9 });
  await w.run();
  assertEquals([w.fetched, w.place.last_page], [[10], 10]);
});

Deno.test("Bonhams refusing a page is no try, and a refused second page keeps the first", async () => {
  const w = world(10, { pass: 3, last_page: 4 });
  w.upstream.set(6, 429);
  const r = await w.run();
  assertEquals([r.upstream, r.pagesLanded, w.place.last_page, w.tries.size], [429, 1, 5, 0]);
});

Deno.test("a slow first page leaves the second for the next run", async () => {
  const w = world(10, { pass: 3, last_page: 4 });
  w.perCall = SECOND_PAGE_BEFORE_MS;
  await w.run();
  assertEquals([w.fetched, w.place.last_page], [[5], 5]);
});

Deno.test("a run given its page by hand counts no try and moves no place", async () => {
  const w = world(10, { pass: 3, last_page: 4 }, ["8-0"]);
  const r = await landRun({ pass: 0, page: 8 }, 1, false, w.deps);
  assertEquals([r.failed?.page, w.place.last_page, w.tries.size], [8, 4, 0]);
});

Deno.test("a call succeeded only when it answered, attempted every lot, and did not fail them all", () => {
  const body = OK(25).body;
  assertEquals(callFailure(OK(25)), null);
  assertEquals(callFailure({ status: 200, body: { ...body, updated: 0, rejected: 25 } }), null); // refused lots are filed, not retried
  assertEquals(callFailure({ status: 200, body: { ...body, updated: 24, failed: 1 } }), null);
  assertEquals(callFailure({ status: 200, body: { ...body, updated: 0, failed: 25 } }), "all 25 lots failed");
  assertEquals(callFailure({ status: 200, body: { ...body, updated: 20, not_attempted: 5 } }), "5 lots not attempted");
  assertEquals(callFailure({ status: 200, body: { error: "x" } }), "lander: x");
  assertEquals(callFailure({ status: 0, body: { error: "reset" } }), "HTTP 0");
});
