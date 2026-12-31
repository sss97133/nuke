// Run: deno test --allow-env --allow-read supabase/functions/poll-listing-feeds/removal.test.ts
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { adOnPage, classifyProbe, endedRow, sweepCraigslistRemovals } from "./removal.ts";

Deno.test("only a 404 or 410 is a removal; a block is not", () => {
  assertEquals(classifyProbe(404), "ended");
  assertEquals(classifyProbe(410), "ended");
  assertEquals(classifyProbe(200), "live");
  assertEquals(classifyProbe(403), "blocked");
  assertEquals(classifyProbe(429), "blocked");
  assertEquals(classifyProbe(503), "blocked");
  assertEquals(classifyProbe(null), "blocked");
});

Deno.test("the ended row carries the 404 as evidence, with the fetch time as ended_at", () => {
  const r: any = endedRow({ vehicle_id: "v", source_listing_id: "7889541022", source_url: "u" }, { status: 404, observed_at: "2026-10-15T03:30:00.000Z", snapshot_id: "s1" });
  assertEquals(r.event_status, "ended");
  assertEquals(r.ended_at, "2026-10-15T03:30:00.000Z");
  assertEquals(r.metadata.removal, { http_status: 404, observed_at: "2026-10-15T03:30:00.000Z", basis: "revisit", snapshot_id: "s1" });
});

function fakeSupabase(rows: any[]) {
  const writes: any[] = [];
  const q: any = {
    select: () => q, eq: () => q, in: () => q, lt: () => q, not: () => q, order: () => q, limit: () => Promise.resolve({ data: rows, error: null }),
    update: (patch: any) => { writes.push(patch); const u: any = { eq: () => u, is: () => u, select: () => ({ limit: () => Promise.resolve({ data: [{ id: "e" }], error: null }) }) }; return u; },
    insert: () => ({ select: () => ({ limit: () => Promise.resolve({ data: [{ id: "n" }], error: null }) }) }),
  };
  // writeVehicleEventByKey reads the live row first: a second select chain returning the row.
  const readChain: any = { select: () => readChain, eq: () => readChain, limit: () => Promise.resolve({ data: [{ id: "e", metadata: {}, ended_at: null, sold_at: null }], error: null }) };
  let calls = 0;
  return { writes, client: { from: () => (calls++ % 2 === 0 ? q : { ...q, ...readChain, update: q.update }) } };
}

Deno.test("a block stops the sweep and writes nothing", async () => {
  const f = fakeSupabase([{ id: "e", vehicle_id: "v", source_listing_id: "1", source_url: "a", metadata: {} }, { id: "f", vehicle_id: "w", source_listing_id: "2", source_url: "b", metadata: {} }]);
  const probed: string[] = [];
  const out = await sweepCraigslistRemovals({
    supabase: f.client, remainingMs: () => 100_000, sleep: async () => {},
    probe: async (u) => { probed.push(u); return { status: 429, observed_at: "2026-10-15T03:30:00.000Z", snapshot_id: null }; },
  });
  assertEquals(probed, ["a"]);
  assertEquals(out.stopped, "http_429");
  assertEquals(f.writes.length, 0);
});

Deno.test("a live probe promotes the episode to active", async () => {
  const f = fakeSupabase([{ id: "e", vehicle_id: "v", source_listing_id: "1", source_url: "a", metadata: {} }]);
  const out = await sweepCraigslistRemovals({
    supabase: f.client, remainingMs: () => 100_000, sleep: async () => {},
    probe: async () => ({ status: 200, observed_at: "2026-10-15T03:30:00.000Z", snapshot_id: null }),
  });
  assertEquals(out.live, 1);
  assertEquals(f.writes.some((p: any) => p.event_status === "active"), true);
});

Deno.test("no time left means no request", async () => {
  const f = fakeSupabase([{ id: "e", vehicle_id: "v", source_listing_id: "1", source_url: "a", metadata: {} }]);
  let probes = 0;
  const out = await sweepCraigslistRemovals({ supabase: f.client, remainingMs: () => 5_000, sleep: async () => {}, probe: async () => { probes++; return { status: 404, observed_at: "x", snapshot_id: null }; } });
  assertEquals(probes, 0);
  assertEquals(out.stopped, "worker_deadline");
});

import { noticeFrom } from "./removal.ts";
const fx = (n: string) => Deno.readTextFileSync(new URL(`./fixtures/${n}`, import.meta.url));

Deno.test("each notice page is read as its own reason", () => {
  assertEquals(noticeFrom(fx("removed-deleted.html")), "deleted");
  assertEquals(noticeFrom(fx("removed-expired.html")), "expired");
  assertEquals(noticeFrom(fx("removed-flagged.html")), "flagged");
});

Deno.test("a live post that happens to use the notice words is not removed", () => {
  assertEquals(noticeFrom(fx("live-with-notice-words.html")), null);
  assertEquals(noticeFrom(null), null);
  assertEquals(noticeFrom(""), null);
});

Deno.test("a notice at status 200 ends the listing, and the notice is recorded; a 200 without one stays live", () => {
  assertEquals(classifyProbe(200, "flagged"), "ended");
  assertEquals(classifyProbe(200, null), "live");
  assertEquals(classifyProbe(404, "deleted"), "ended");
  assertEquals(classifyProbe(403, "deleted"), "blocked");
  const r: any = endedRow({ vehicle_id: "v", source_listing_id: "1", source_url: "u" }, { status: 200, observed_at: "2026-10-15T04:00:00.000Z", snapshot_id: null, notice: "flagged" });
  assertEquals(r.metadata.removal, { http_status: 200, observed_at: "2026-10-15T04:00:00.000Z", basis: "revisit", notice: "flagged" });
});

Deno.test("the sweep stops at its own time cap, not only at the worker deadline", async () => {
  const rows = [1, 2, 3, 4].map((n) => ({ id: `e${n}`, vehicle_id: "v", source_listing_id: String(n), source_url: `u${n}`, metadata: {} }));
  const f = fakeSupabase(rows);
  let probes = 0;
  const out = await sweepCraigslistRemovals({
    supabase: f.client, remainingMs: () => 100_000, sleep: async () => { await new Promise((r) => setTimeout(r, 30)); },
    probe: async () => { probes++; return { status: 200, observed_at: "2026-10-15T11:00:00.000Z", snapshot_id: null }; },
  }, 4, 24 * 3600_000, 0, 50);
  assertEquals(out.stopped, "sweep_time");
  assertEquals(probes < 4, true);
});

// ---- what a live page says about its own ad ----------------------------------------------------------------------

const POST = "7000000001", AD = "https://www.craigslist.org/view/d/sample-vehicle/FixtureToken000001";
const PAGE = "33333333-3333-4333-8333-333333333333", CAR = "11111111-1111-4111-8111-111111111111", EVENT = "44444444-4444-4444-8444-444444444444";
const OLDER = "2026-12-24T08:00:00.000Z";
const adPage = (price = "1234.00", currency = '"priceCurrency":"USD"') => Deno.readTextFileSync(new URL("../extract-craigslist/fixtures/classic-vin-manual-truck.html", import.meta.url))
  .replace(/"price":"[^"]*"/, `"price":"${price}"`).replace('"priceCurrency":"USD"', currency);

/** The tables a visit touches, kept as rows: one ad, its car, the board's choice and the stored page. */
function market(over: { event?: Record<string, unknown>; shown?: string | null; storedAt?: string; askingPrice?: number } = {}) {
  const event: Record<string, any> = { id: EVENT, vehicle_id: CAR, source_platform: "craigslist", source_listing_id: POST, source_url: AD, event_status: "active",
    current_price: 1234, currency_code: null, currency_source: null, sold_at: null, ended_at: null,
    metadata: { source: "ingest", observation_id: "first", snapshot_id: "first-page", source_observed_at: OLDER }, ...over.event };
  const car: Record<string, any> = { id: CAR, asking_price: over.askingPrice ?? 1234, is_for_sale: true, vin: "CKY145Z123456" };
  const written: string[] = [], reports: any[] = [];
  const from = (table: string) => {
    const ops: Record<string, any[]> = {};
    const settle = () => {
      const kind = ops.update ? "update" : ops.insert ? "insert" : "select";
      if (kind !== "select") written.push(`${table}:${kind}`);
      switch (table) {
        case "vehicle_events":
          if (kind === "update") { Object.assign(event, JSON.parse(JSON.stringify(ops.update[0]))); return [{ id: EVENT }]; }
          return [structuredClone(event)];
        case "vehicles":
          if (kind === "update") { Object.assign(car, ops.update[0]); return [{ id: CAR }]; }
          return ops.neq ? [] : ops.maybeSingle ? { ...car } : [{ ...car }];
        case "classified_asks_live": return over.shown === null ? null : { event_id: over.shown ?? EVENT };
        case "listing_page_snapshots": return { fetched_at: over.storedAt ?? new Date(Date.now()).toISOString().replace("Z", "+00:00") };
        case "observation_sources": return { id: "source-craigslist", base_trust_score: 0.4, supported_observations: ["listing"] };
        case "vehicle_observations":
          if (kind === "insert") { reports.push(ops.insert[0]); return { id: "55555555-5555-4555-8555-555555555555" }; }
          return null;
        case "field_evidence": return [{ id: "evidence" }];
        default: return ops.maybeSingle ? null : [];
      }
    };
    const b: any = new Proxy({}, { get: (_t, op: string) => op === "then"
      ? (ok: any, no: any) => Promise.resolve().then(() => ({ data: settle(), error: null })).then(ok, no)
      : (...args: any[]) => { ops[op] = args; return b; } });
    return b;
  };
  return { event, car, written, reports, client: { from, rpc: async () => ({ data: null, error: null }) } };
}
const visit = (m: ReturnType<typeof market>, html: string | null, over: Record<string, unknown> = {}) => sweepCraigslistRemovals({
  supabase: m.client, remainingMs: () => 100_000, sleep: async () => {},
  probe: async () => ({ status: 200, observed_at: new Date().toISOString(), snapshot_id: PAGE, html }), ...over,
}, 1);
/** Records what was landed and what had been written by then. */
const lander = (m: ReturnType<typeof market>, answer: any = { observation: "written", listing_event: { action: "updated", id: EVENT }, errors: [] }) => {
  const landed: any[] = [];
  return { landed, land: async (args: any) => { landed.push({ ...args, writtenBefore: m.written.length }); return answer; } };
};

Deno.test("a page is this ad only when it is stored, is the same post and states a price", () => {
  const probe = { status: 200, observed_at: "2026-12-31T18:00:00.000Z", snapshot_id: PAGE, html: adPage() };
  const row = { source_listing_id: POST, source_url: AD };
  const ad = adOnPage(probe, row)!;
  assertEquals([ad.price, ad.capture.asking_currency, ad.capture.post_id, ad.capture.source_capture], [1234, "USD", POST, { snapshot_id: PAGE, observed_at: probe.observed_at }]);
  assertEquals(adOnPage({ ...probe, snapshot_id: null }, row), null);
  assertEquals(adOnPage({ ...probe, html: null }, row), null);
  assertEquals(adOnPage(probe, { ...row, source_listing_id: "7000000002" }), null);
  assertEquals(adOnPage({ ...probe, html: adPage("") }, row), null);
});

Deno.test("the same price: the visit stamps the ad with the currency and the stored page's own clock", async () => {
  const stored = new Date(Date.now() + 5).toISOString();
  const m = market({ storedAt: stored.replace("Z", "+00:00") }), l = lander(m);
  const out = await visit(m, adPage(), l);
  assertEquals([out.live, out.repriced, out.errors, l.landed.length], [1, 0, [], 0]);
  assertEquals([m.event.current_price, m.event.currency_code, m.event.currency_source], [1234, "USD", `craigslist offers.priceCurrency, page ${PAGE}`]);
  assertEquals([m.event.metadata.source_observed_at, m.event.metadata.last_checked_at], [stored, stored]);
  assertEquals([m.event.metadata.snapshot_id, m.event.metadata.observation_id], ["first-page", "first"]);
  // a page that states no currency takes nothing away from the amount it repeats
  const quiet = market({ event: { currency_code: "USD", currency_source: "earlier page" } });
  await visit(quiet, adPage("1234.00", '"x":1'));
  assertEquals([quiet.event.currency_code, quiet.event.currency_source], ["USD", "earlier page"]);
});

Deno.test("another price lands before the visit is stamped, with this page as its receipt", async () => {
  const stored = new Date(Date.now() + 5).toISOString();
  const m = market({ storedAt: stored }), l = lander(m);
  const out = await visit(m, adPage("999.00"), l);
  assertEquals([out.live, out.repriced, out.errors, l.landed.length], [1, 1, [], 1]);
  const [a] = l.landed;
  assertEquals([a.vehicleId, a.listingUrl, a.capture.asking_price, a.capture.asking_currency, a.isNewVehicle, a.speaksForCar, a.writtenBefore], [CAR, AD, 999, "USD", false, true, 0]);
  assertEquals(a.capture.source_capture, { snapshot_id: PAGE, observed_at: stored });
  assertEquals([a.written, a.sourceDescription.startsWith("SAMPLE POSTING TEXT.")], [{ mileage: 96213 }, true]);
  // the stamp follows on the same clock and says nothing about the amount: that was the landing's to write
  assertEquals([m.event.metadata.source_observed_at, m.event.metadata.last_checked_at, m.event.currency_code], [stored, stored, null]);
  // an ad whose record holds no amount yet is the same case
  const blank = market({ event: { current_price: null } }), b = lander(blank);
  assertEquals([(await visit(blank, adPage(), b)).repriced, b.landed.length], [1, 1]);
});

Deno.test("a refusal is noted on the ad, and the next good visit clears it", async () => {
  const m = market(), l = lander(m);
  await visit(m, null, { probe: async () => ({ status: 403, observed_at: "2026-12-30T08:00:00.000Z", snapshot_id: null }) });
  assertEquals([m.event.metadata.last_check_status, m.event.metadata.last_checked_at], [403, "2026-12-30T08:00:00.000Z"]);
  await visit(m, adPage(), l);
  assertEquals([m.event.metadata.last_check_status, m.event.metadata.last_checked_at], [200, m.event.metadata.source_observed_at]);
});

Deno.test("only the ad the live board shows speaks for the car", async () => {
  for (const [shown, speaks] of [[EVENT, true], [null, true], ["66666666-6666-4666-8666-666666666666", false]] as const) {
    const m = market({ shown }), l = lander(m);
    await visit(m, adPage("999.00"), l);
    assertEquals(l.landed[0].speaksForCar, speaks);
  }
});

Deno.test("a page that is not this ad's, or that was not stored, only says the ad is up", async () => {
  for (const html of [null, adPage("999.00").replaceAll(POST, "7000000002"), adPage(""), "<html>a page we cannot read</html>"]) {
    const m = market(), l = lander(m);
    const out = await visit(m, html, l);
    assertEquals([out.live, out.repriced, l.landed.length, m.event.current_price, m.event.currency_code], [1, 0, 0, 1234, null]);
    assertEquals(typeof m.event.metadata.last_checked_at, "string");
  }
});

Deno.test("a landing that fails is reported, and the ad still goes to the back of the line", async () => {
  const m = market(), l = lander(m, { observation: "written", listing_event: { action: "skipped", reason: "older source observation" }, errors: ["place: not written"] });
  const out = await visit(m, adPage("999.00"), l);
  assertEquals([out.live, out.repriced], [1, 0]);
  assertEquals(out.errors, [`price of ${POST}: older source observation`, `price of ${POST}: place: not written`]);
  assertEquals([m.event.current_price, typeof m.event.metadata.last_checked_at], [1234, "string"]);
});

Deno.test("a visit that runs out of time before landing writes nothing, so the next run makes it again", async () => {
  const m = market(), l = lander(m);
  let left = 21_000;
  const out = await visit(m, adPage("999.00"), { ...l, remainingMs: () => (left -= 5_000) + 5_000 });
  assertEquals([out.stopped, l.landed.length, m.written], [null, 1, ["vehicle_events:update"]]);
  const late = market(), n = lander(late);
  let calls = 0;
  const cut = await visit(late, adPage("999.00"), { ...n, remainingMs: () => calls++ ? 9_000 : 21_000 });
  assertEquals([cut.stopped, n.landed.length, late.written], ["worker_deadline", 0, []]);
});

Deno.test("the site gets its two seconds after each answer, and a landing is written inside them", async () => {
  const slept: number[] = [];
  const quick = market();
  await visit(quick, adPage(), { sleep: async (ms: number) => { slept.push(ms); } });
  const slow = market(), l = lander(slow);
  await visit(slow, adPage("999.00"), { sleep: async (ms: number) => { slept.push(ms); },
    land: async (args: any) => { await new Promise((r) => setTimeout(r, 120)); return await l.land(args); } });
  assertEquals([slept.length, slept[0] > 1900 && slept[0] <= 2000, slept[1] > 1700 && slept[1] <= 1881], [2, true, true]);
});

Deno.test("a page identical to one stored earlier keeps the visit's own clock", async () => {
  const m = market({ storedAt: "2026-12-24T08:00:01.000+00:00" });
  const before = Date.now();
  await visit(m, adPage());
  assertEquals(Date.parse(m.event.metadata.source_observed_at) >= before, true);
});

Deno.test("through ingest's own landing: the ad, its report and the car all hold the new price", async () => {
  const stored = new Date(Date.now() + 5).toISOString();
  const m = market({ storedAt: stored, askingPrice: 1234 });
  const out = await visit(m, adPage("999.00"));
  assertEquals([out.live, out.repriced, out.errors], [1, 1, []]);
  assertEquals([m.event.current_price, m.event.currency_code, m.event.currency_source, m.event.event_status], [999, "USD", `craigslist offers.priceCurrency, page ${PAGE}`, "active"]);
  // what the car page checks before it dates a price: report, page and both clocks are one visit
  assertEquals([m.event.metadata.observation_id, m.event.metadata.snapshot_id, m.event.metadata.source_observed_at, m.event.metadata.last_checked_at],
    ["55555555-5555-4555-8555-555555555555", PAGE, stored, stored]);
  assertEquals([m.reports.length, m.reports[0].observed_at, m.reports[0].structured_data.listing_asking_price, m.reports[0].source_identifier], [1, stored, 999, POST]);
  const raw = m.reports[0].extraction_metadata.raw;
  assertEquals([raw.post_id, raw.asking_price, raw.asking_currency, raw.source_capture], [POST, 999, "USD", { snapshot_id: PAGE, observed_at: stored }]);
  assertEquals([m.car.asking_price, m.car.price], [999, 999]);
  // the car's older ad: its own record moves, the car does not
  const older = market({ shown: "66666666-6666-4666-8666-666666666666", askingPrice: 5000 });
  assertEquals((await visit(older, adPage("999.00"))).repriced, 1);
  assertEquals([older.event.current_price, older.car.asking_price], [999, 5000]);
});
