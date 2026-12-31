// deno-lint-ignore-file no-explicit-any
import { assertEquals, assertMatch } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type ClosedLot, readHagertyResults, resultsDue } from "./hagertyResults.ts";

const NOW = Date.parse("2026-12-31T12:00:00Z"), HOUR = 3_600_000, DAY = 24 * HOUR;
const lot = (id: string, ago: number, after_close?: unknown): ClosedLot => ({
  id, external_auction_url: `https://www.hagerty.com/marketplace/auction/x/${id}`, auction_end_time: new Date(NOW - ago).toISOString(),
  stream_state: { board: "hagerty-marketplace", ...(after_close ? { after_close } : {}) },
});
const seen = (reads: number, status: string | null, ago: number) => ({ reads, status, at: new Date(NOW - ago).toISOString() });

function fakeDb(lots: ClosedLot[], claim = true) {
  const rows = new Map(lots.map((l) => [l.id, structuredClone(l)]));
  const from = () => {
    let patch: any = null, id = "";
    const q: any = {};
    for (const m of ["select", "gte", "lte", "order", "limit"]) q[m] = () => q;
    q.update = (p: any) => (patch = p, q);
    q.eq = (c: string, v: string) => (c === "id" && (id = v), q);
    q.then = (ok: any) => {
      if (!patch) return Promise.resolve({ data: [...rows.values()], error: null }).then(ok);
      if (claim) rows.get(id)!.stream_state = patch.stream_state;
      return Promise.resolve({ data: claim ? [{ id }] : [], error: null }).then(ok);
    };
    return q;
  };
  return { db: { from }, state: (id: string) => rows.get(id)!.stream_state as any };
}

Deno.test("a lot is due an hour after its close, then once more after seven days, and only when it was not sold", () => {
  const due = resultsDue([
    lot("too-soon", 30 * 60_000), lot("first", 2 * HOUR), lot("read-unsold", 3 * DAY, seen(1, "unsold", 2.9 * DAY)),
    lot("second", 7.1 * DAY, seen(1, "unsold", 7 * DAY)), lot("second-unknown", 7.2 * DAY, seen(1, null, 7 * DAY)),
    lot("sold", 8 * DAY, seen(1, "sold", 7.9 * DAY)), lot("done", 9 * DAY, seen(2, "unsold", DAY)),
    lot("first-read-was-late", 7.1 * DAY, seen(1, "unsold", HOUR)),
  ], NOW).map((l) => l.id);
  assertEquals(due, ["second-unknown", "second", "first"]);
});

Deno.test("two lots a run; the read is counted before the page is asked for, and the result is kept", async () => {
  const { db, state } = fakeDb([lot("a", 5 * HOUR), lot("b", 4 * HOUR), lot("c", 3 * HOUR)]);
  const during: number[] = [];
  const got = await readHagertyResults(db, "src", (url) => {
    during.push(state(url.split("/").pop()!).after_close.reads);
    return Promise.resolve({ status: url.endsWith("a") ? "sold" : "unsold", error: null });
  }, { now: NOW });
  assertEquals([got.due, got.read, got.sold, during], [3, 2, 1, [1, 1]]);
  assertEquals([state("a").after_close.status, state("b").after_close.status, state("c").after_close], ["sold", "unsold", undefined]);
  assertEquals(state("a").board, "hagerty-marketplace", "the board's own keys stay");
});

Deno.test("a stop gives the read back and ends the run; a failed read stays counted", async () => {
  const stop = fakeDb([lot("a", 5 * HOUR), lot("b", 4 * HOUR)]);
  let asked = 0;
  const got = await readHagertyResults(stop.db, "src", () => (asked++, Promise.resolve({ status: null, error: "allowance_deferred: Hagerty refused …" })), { now: NOW });
  assertEquals([asked, got.stopped, got.read, stop.state("a").after_close], [1, true, 0, undefined]);
  const fail = fakeDb([lot("a", 5 * HOUR)]);
  const failed = await readHagertyResults(fail.db, "src", () => Promise.resolve({ status: null, error: "HTTP 500" }), { now: NOW });
  assertEquals([failed.read, fail.state("a").after_close.reads, fail.state("a").after_close.status], [1, 1, null]);
});

Deno.test("a read that cannot be counted is not made", async () => {
  const { db } = fakeDb([lot("a", 5 * HOUR)], false);
  let asked = 0;
  const got = await readHagertyResults(db, "src", () => (asked++, Promise.resolve({ status: "sold", error: null })), { now: NOW });
  assertEquals([asked, got.read], [0, 0]);
  assertMatch(got.errors[0], /not asked/);
});
