import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type Place, walkPages } from "./artWalk.ts";

type Doc = { id: number };
type Reply = { status?: number; hits?: number[]; found?: number };
type Written = { data: unknown; error: { message: string } | null };

/** An index of `found` lots in pages of 2, one stored place per department, and a writer that has seen every lot before. */
function world(found: number, opts: { replies?: Record<number, Reply>; land?: (lots: Doc[]) => Written; markError?: string } = {}) {
  const places: Record<string, Place> = {};
  const read: string[] = [];
  const run = (dept: string, pages: number, named = 0) => {
    const at = places[dept] ?? { pass: 0, last_page: 0 };
    return walkPages<Doc, Doc>(named ? { pass: 0, page: named } : { pass: at.pass, page: at.last_page + 1 }, { pages, size: 2 }, {
      fetchPage: (n) => {
        read.push(`${dept}:${n}`);
        const r = opts.replies?.[n] ?? {};
        const hits = r.hits ?? [2 * n - 1, 2 * n].filter((id) => id <= found);
        return Promise.resolve(new Response(JSON.stringify({ found: r.found ?? found, hits: hits.map((id) => ({ document: { id } })) }), { status: r.status ?? 200 }));
      },
      toLot: (d) => d,
      land: (lots) => Promise.resolve(opts.land?.(lots) ?? { data: { observations_new: 0, observations_same: lots.length, refused: 0 }, error: null }),
      mark: named ? null : (m) => {
        if (opts.markError) return Promise.resolve({ data: null, error: { message: opts.markError } });
        places[dept] = { pass: m.pass, last_page: m.page };
        return Promise.resolve({ data: true, error: null });
      },
      wait: () => Promise.resolve(),
    });
  };
  return { places, read, run };
}

Deno.test("a page whose lots are all unchanged is passed, and the next run reads the page after it", async () => {
  const w = world(20);
  w.places.EUR = { pass: 1, last_page: 3 };
  const a = await w.run("EUR", 2);
  assertEquals([a.stopped, a.marked], [null, ["1:4", "1:5"]]);
  await w.run("EUR", 2);
  assertEquals(w.read, ["EUR:4", "EUR:5", "EUR:6", "EUR:7"]);
});

Deno.test("past the last page the walk wraps to page 1 of the next pass, unchanged lots or not", async () => {
  const w = world(5);
  w.places.EUR = { pass: 1, last_page: 3 };
  const a = await w.run("EUR", 2);
  assertEquals(w.read, ["EUR:4", "EUR:1", "EUR:2"]);
  assertEquals([a.marked, w.places.EUR], [["2:1", "2:2"], { pass: 2, last_page: 2 }]);
  const b = await w.run("EUR", 2); // the short last page ends the run
  assertEquals([b.pagesRead, w.places.EUR], [1, { pass: 2, last_page: 3 }]);
});

Deno.test("a refused or failed page is not passed; the page before it in the same run is", async () => {
  for (const [status, kind] of [[403, "backoff"], [429, "backoff"], [500, "failed"]] as const) {
    const w = world(20, { replies: { 5: { status } } });
    w.places.EUR = { pass: 1, last_page: 3 };
    const a = await w.run("EUR", 2);
    assertEquals([a.stopped?.kind, w.places.EUR], [kind, { pass: 1, last_page: 4 }]);
    await w.run("EUR", 1);
    assertEquals(w.read, ["EUR:4", "EUR:5", "EUR:5"]);
  }
});

Deno.test("a refusal on the first page of the new pass keeps the old place, so the wrap is tried again", async () => {
  const w = world(6, { replies: { 1: { status: 429 } } });
  w.places.EUR = { pass: 1, last_page: 3 };
  assertEquals((await w.run("EUR", 2)).stopped, { kind: "backoff", status: 429 });
  assertEquals(w.places.EUR, { pass: 1, last_page: 3 });
});

Deno.test("an empty page inside the index's own count, or an empty index, does not wrap or move", async () => {
  for (const reply of [{ hits: [] }, { hits: [], found: 0 }]) {
    const w = world(20, { replies: { 4: reply, 1: reply } });
    w.places.EUR = { pass: 1, last_page: 3 };
    assertEquals((await w.run("EUR", 2)).stopped?.kind, "failed");
    assertEquals(w.places.EUR, { pass: 1, last_page: 3 });
  }
});

Deno.test("a page the writer did not accept is not passed", async () => {
  const answers: Written[] = [
    { data: null, error: { message: "statement timeout" } },
    { data: { observations_new: 0, observations_same: 0, refused: 2 }, error: null },
    { data: null, error: null },
  ];
  for (const land of answers) {
    const w = world(20, { land: () => land });
    w.places.EUR = { pass: 1, last_page: 3 };
    assertEquals((await w.run("EUR", 2)).stopped?.kind, "failed");
    assertEquals([w.places.EUR, w.read], [{ pass: 1, last_page: 3 }, ["EUR:4"]]);
  }
});

Deno.test("an unsaved place stops the run and says so", async () => {
  const w = world(20, { markError: "lock timeout" });
  const a = await w.run("EUR", 2);
  assertEquals([a.stopped?.kind, a.pagesRead, a.marked], ["failed", 1, []]);
});

Deno.test("two departments keep their own places", async () => {
  const w = world(20);
  w.places.EUR = { pass: 1, last_page: 3 };
  await w.run("EUR", 1);
  await w.run("PHO", 2);
  assertEquals(w.places, { EUR: { pass: 1, last_page: 4 }, PHO: { pass: 0, last_page: 2 } });
});

Deno.test("a repair of one named page never moves the place", async () => {
  const w = world(20);
  w.places.EUR = { pass: 1, last_page: 3 };
  const a = await w.run("EUR", 1, 7);
  assertEquals([a.pagesRead, a.marked, w.places.EUR], [1, [], { pass: 1, last_page: 3 }]);
});
