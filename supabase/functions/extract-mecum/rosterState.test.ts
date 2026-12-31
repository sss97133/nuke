// The real client over in-memory tables behind PostgREST's HTTP. Like production, a request answers at most 1,000 rows whatever limit it asks for.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { lotId, lotMovedToAnotherCar, queueStatedResults, settleWithdrawn } from "./rosterState.ts";

const TAG = "mecum-upcoming:1", NOW = new Date("2027-01-06T01:01:00Z");
let tables: Record<string, any[]> = {}, asked: string[] = [];
const get = (r: any, col: string) => col.split(/->>?/).reduce((v, k) => v?.[k], r);
const list = (v: string) => [...v.slice(1, -1).matchAll(/"((?:[^"\\]|\\.)*)"|([^,]+)/g)].map((m) => m[1] ?? m[2]);
const db = createClient("https://fixture.supabase.test", "sb_secret_fixture", {
  auth: { persistSession: false },
  global: { fetch: (async (input: RequestInfo | URL, init?: RequestInit) => {
    const req = new Request(input, init), url = new URL(req.url), path = url.pathname.replace("/rest/v1/", "");
    asked.push(`${req.method} ${path}`);
    let rows = tables[path].filter((r) => [...url.searchParams].every(([col, raw]) => {
      if (["select", "order", "limit"].includes(col)) return true;
      const [, op, val] = raw.match(/^(not\.is|eq|in|is|gte|lte|gt)\.(.*)$/s) ?? [], v = get(r, col);
      if (!op) throw new Error(`unsupported filter ${col}=${raw}`);
      return op === "eq" ? v != null && String(v) === val : op === "in" ? list(val).includes(String(v)) : op === "is" ? v == null : op === "not.is" ? v != null
        : v == null ? false : op === "gte" ? String(v) >= val : op === "lte" ? String(v) <= val : String(v) > val;
    }));
    if (req.method === "PATCH") { const body = await req.json(); for (const r of rows) Object.assign(r, body); }
    else {
      if (url.searchParams.get("order")?.startsWith("id")) rows = [...rows].sort((a, b) => a.id < b.id ? -1 : 1);
      rows = rows.slice(0, Math.min(Number(url.searchParams.get("limit") ?? 1000), 1000));
    }
    const cols = (url.searchParams.get("select") ?? "*").split(",").map((c) => c.trim().match(/^(?:(\w+):)?(.+)$/)!);
    const out = rows.map((r) => Object.fromEntries(cols.map(([, as, col]) => [as ?? col, get(r, col) ?? null])));
    return Response.json(req.headers.get("accept")?.includes("vnd.pgrst.object") ? out[0] ?? null : out);
  }) as typeof fetch },
});
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const at = (lot: number | string, words = "a-car") => `https://www.mecum.com/lots/${lot}/${words}/`;
const row = (id: string, url: string, day: string, more: any = {}, raw: any = {}) =>
  ({ id, listing_url: url, vehicle_id: `v-${id}`, status: "complete", priority: 100, extractor_version: TAG, raw_data: { sale: { run_day: day, sale_key: "kissimmee-2027" }, ...raw }, ...more });
const waiting = () => tables.import_queue.filter((r) => r.status === "pending").map((r) => [r.id, r.priority]).sort();
const hit = (lot: number, more: any = {}, words = "a-car") => ({ permalink: `/lots/${lot}/${words}/`, sold: 0, bid_goes_on: 0, highest_bid_or_price: 150, hammer_price_meta: 0, ...more });
const mecum = (days: Record<string, any[]>) => {
  const calls: string[] = [];
  return { calls, search: async (params: string) => {
    const day = decodeURIComponent(params).match(/run_date\.name:"([\d-]+)"/)![1]; calls.push(day);
    return { nbHits: days[day]?.length ?? 0, hits: (days[day] ?? []).slice(0, 1000) };
  } };
};

test("a lot is its number, under any address", async () => {
  assertEquals([at(1180198, "1976-yamaha-yz125"), "/lots/1180198/1976-yamaha-yz125x/", "https://www.mecum.com/lots/FL15-204118/x", "https://bringatrailer.com/listing/x/", null].map(lotId),
    ["1180198", "1180198", "204118", null, null]);
});

test("results are found behind more completed lots than one answer holds, and only lots with a stated result are read again", async () => {
  tables = { import_queue: [
    ...Array.from({ length: 1500 }, (_, i) => row(`a${String(i).padStart(4, "0")}`, at(5000 + i), i % 2 ? "2026-12-04" : "2027-01-10", {}, i % 2 ? { result_read: true } : {})),
    ...Array.from({ length: 1100 }, (_, i) => row(`m${String(i).padStart(4, "0")}`, at(20000 + i), "2027-01-05")), // yesterday: more due rows than one answer
    row("z1", at(1), "2027-01-05"), row("z2", at(2), "2027-01-05"), row("z3", at(3), "2027-01-05"), row("z4", at(4), "2027-01-05"),
    row("z5", at(5), "2027-01-06"), row("z6", at(6), "2027-01-05", { status: "failed" }), row("z7", at(7), "2026-12-04"),
  ] };
  const m = mecum({ "2027-01-05": [hit(1, { sold: 1, highest_bid_or_price: 88000 }), hit(2, { bid_goes_on: 1 }), hit(3), hit(4, { sold: 1, highest_bid_or_price: 0 }), hit(6, { sold: 1 })],
    "2027-01-06": [hit(5, { sold: 1, highest_bid_or_price: 0, hammer_price_meta: 5000 })], "2026-12-04": [hit(7, { sold: 1 })] });
  const r = await queueStatedResults(db, m.search, TAG, NOW, 3);
  // 3 has no result, 4 is sold with no price yet, 6 failed its last read, 7 is older than the three days asked for
  assertEquals([r, waiting()], [{ waiting: 1105, stated: 3, queued: 3, cut: [] }, [["z1", 110], ["z2", 110], ["z5", 110]]]);
  assertEquals(m.calls, ["2027-01-06", "2027-01-05"]);
  assertEquals((await queueStatedResults(db, m.search, TAG, NOW, 60)).queued, 1); // the longer look back finds 7
});

test("with nothing waiting Mecum is not asked", async () => {
  tables = { import_queue: [row("a", at(1), "2027-01-05", {}, { result_read: true }), row("b", at(2), "2027-01-09")] };
  const m = mecum({});
  assertEquals([await queueStatedResults(db, m.search, TAG, NOW, 3), m.calls.length], [{ waiting: 0, stated: 0, queued: 0, cut: [] }, 0]);
});

test("a read that got no result out of the lot is asked again a day later, not at the next run", async () => {
  tables = { import_queue: [row("a", at(1), "2027-01-05", {}, { result_missed_at: "2027-01-06T00:40:00Z" }), row("b", at(2), "2027-01-05", {}, { result_missed_at: "2027-01-04T23:00:00Z" })] };
  await queueStatedResults(db, mecum({ "2027-01-05": [hit(1, { sold: 1 }), hit(2, { sold: 1 })] }).search, TAG, NOW, 3);
  assertEquals(waiting(), [["b", 110]]);
});

test("a lot whose address changed is read once, at the present address when a car stands there", async () => {
  tables = { import_queue: [
    row("old1", at(1, "1976-yamaha-yz125"), "2027-01-05"), row("new1", at(1, "1976-yamaha-yz125x"), "2027-01-05"),
    row("old2", at(2, "before"), "2027-01-05"), row("new2", at(2, "after"), "2027-01-05", { status: "failed", vehicle_id: null }),
  ] };
  const r = await queueStatedResults(db, mecum({ "2027-01-05": [hit(1, { sold: 1 }, "1976-yamaha-yz125x"), hit(2, { sold: 1 }, "after")] }).search, TAG, NOW, 3);
  assertEquals([r.queued, waiting()], [2, [["new1", 110], ["old2", 110]]]);
});

test("a day over the index's page is reported", async () => {
  tables = { import_queue: [row("a", at(1), "2027-01-05")] };
  const r = await queueStatedResults(db, async () => ({ nbHits: 1400, hits: [hit(1, { sold: 1 })] }), TAG, NOW, 3);
  assertEquals([r.queued, r.cut], [1, ["2027-01-05"]]);
});

test("the mark goes on lots that left the list and comes off lots that are on it or have a result", async () => {
  const event = (id: string, car: string, url: string, day: string, status: string, metadata: any = {}) =>
    ({ id, vehicle_id: car, source_platform: "mecum", source_url: url, event_status: status, ended_at: `${day}T00:00:00+00:00`, metadata: { sale_key: "kissimmee-2027", lot_number: "F1", ...metadata } });
  const old = "2026-12-20T06:07:00Z", filler = Array.from({ length: 1200 }, (_, i) => row(`f${String(i).padStart(4, "0")}`, at(90000 + i), "2027-01-10"));
  tables = {
    import_queue: [...filler,
      row("renamed", at(1, "1976-yamaha-yz125"), "2027-01-10", { vehicle_id: "c1" }), row("renamed2", at(1, "1976-yamaha-yz125x"), "2027-01-10", { vehicle_id: "c1" }),
      row("gone", at(2), "2027-01-10", { vehicle_id: "c2" }), row("sold", at(3), "2026-12-04", { vehicle_id: "c3" }), row("past", at(4), "2027-01-05", { vehicle_id: "c4" }),
      row("other-sale", at(5), "2027-02-03", { vehicle_id: "c5" }), row("former", at(6, "2027-jet-ev-x6"), "2027-01-10", { vehicle_id: "c6" }), row("holder", at(6, "2014-escalade"), "2027-01-10", { vehicle_id: "c7" }),
      row("here", at(7), "2027-01-10", { vehicle_id: "c8" }), row("gone2", at(8), "2027-01-10", { vehicle_id: "c9" }),
    ],
    vehicle_events: [
      event("renamed", "c1", at(1, "1976-yamaha-yz125"), "2027-01-10", "upcoming", { withdrawn_at: old }),
      event("gone", "c2", at(2), "2027-01-10", "upcoming"), event("sold", "c3", at(3), "2026-12-04", "sold", { withdrawn_at: old, sale_key: "kansas-city-2026" }),
      event("past", "c4", at(4), "2027-01-05", "listed"), // its day is over: no longer a lot that left before its day
      event("other-sale", "c5", at(5), "2027-02-03", "upcoming", { sale_key: "lv-motorcycles-2027" }), // that sale was not read whole
      event("former", "c6", at(6, "2027-jet-ev-x6"), "2027-01-10", "upcoming"), event("holder", "c7", at(6, "2014-escalade"), "2027-01-10", "upcoming"),
      event("here", "c8", at(7), "2027-01-10", "upcoming"), event("gone2", "c9", at(8), "2027-01-10", "upcoming", { withdrawn_at: old }),
      { ...event("elsewhere", "c8", "https://another-house.example/lots/7/a-car/", "2027-01-10", "upcoming", { withdrawn_at: old }), source_platform: "another-house" },
    ],
  };
  const listed = new Map([["1", at(1, "1976-yamaha-yz125x")], ["6", at(6, "2014-escalade")], ["7", at(7)]]);
  const before = structuredClone(tables.vehicle_events);
  const r = await settleWithdrawn(db, TAG, ["kissimmee-2027"], listed, NOW);
  assertEquals([r.marked, r.cleared], [2, 2]);
  const marked = Object.fromEntries(tables.vehicle_events.map((e) => [e.id, e.metadata.withdrawn_at ?? null])), now = NOW.toISOString();
  assertEquals(marked, { renamed: null, gone: now, sold: null, past: null, "other-sale": null, former: now, holder: null, here: null, gone2: old, elsewhere: old });
  const by = (id: string) => tables.vehicle_events.find((e) => e.id === id).metadata;
  assertEquals([by("renamed").withdrawn_mark_cleared, by("sold").withdrawn_mark_cleared.because, by("renamed").lot_number],
    [{ marked_at: old, cleared_at: now, because: "on the list" }, "has a result", "F1"]);
  for (const id of ["past", "other-sale", "holder", "here", "gone2"]) assertEquals(tables.vehicle_events.find((e) => e.id === id), before.find((e: any) => e.id === id));
  asked = [];
  assertEquals([(await settleWithdrawn(db, TAG, ["kissimmee-2027"], listed, NOW)).marked, asked.filter((a) => a.startsWith("PATCH")).length], [0, 0]); // a second pass writes nothing
});

test("a lot the house rewrote belongs to the car at the present address", async () => {
  tables = { import_queue: [row("a", at(6, "jet"), "2027-01-10", { vehicle_id: "c6" }), row("b", at(6, "escalade"), "2027-01-10", { vehicle_id: "c7" }), row("c", at(1, "yz"), "2027-01-10", { vehicle_id: "c1" }), row("d", at(1, "yzx"), "2027-01-10", { vehicle_id: "c1" })] };
  assertEquals([await lotMovedToAnotherCar(db, at(6, "jet"), at(6, "escalade")), await lotMovedToAnotherCar(db, at(1, "yz"), at(1, "yzx")), await lotMovedToAnotherCar(db, at(6, "jet"), at(6, "jet")), await lotMovedToAnotherCar(db, at(6, "jet"), at(6, "new"))],
    [true, false, false, false]);
});
