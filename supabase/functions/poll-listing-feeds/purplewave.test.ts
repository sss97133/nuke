import { purplewaveBidding, purplewaveCarLink, purplewaveLot, purplewaveObservation, purplewaveListUrl, purplewaveProjection, purplewaveImages, landPurplewaveLot, pollPurplewave, readPurplewaveList } from "./purplewave.ts";
const equal = (a: unknown, b: unknown) => { if (JSON.stringify(a) !== JSON.stringify(b)) throw Error(`${JSON.stringify(a)} != ${JSON.stringify(b)}`); };
const clock = "2026-11-08T19:00:00.000Z";
const raw = { auction: "261111", item: "EX2391", year: 2012, make: "Dodge", model: "Ram 2500", industry_category_id: 277,
  current_bid: 8300, bid_count: 29, endtime: 1794412800, winning_bid_time: 1794110000, auction_closed: 0, closed: 0, halted: 0,
  new_description: "Source description", extension: 1, vin: "source claim", arbitrary_context: { retained: true } };

Deno.test("publisher gallery reaches sanctioned identity intake in source order without changing raw evidence", async () => {
  const base = "https://d323w7klwy72q3.cloudfront.net/i/a/2026/20261111example";
  const source = { ...raw, image_url: base, image: "EX2391.JPG", image_files: ["EX2391.JPG", "EX2391A.JPG", "EX2391ZA.JPG"] };
  const lot = purplewaveLot(source, clock), f = fixture();
  await landPurplewaveLot(f.db, lot);
  equal(f.calls[0].body.image_url, `${base}/EX2391.JPG`);
  equal(f.calls[0].body.image_urls, source.image_files.map(name => `${base}/${name}`));
  equal(f.calls[1].body.structured_data.source_payload, source);
  equal(purplewaveImages({ securebaseurl: base + "/", images: "EX2391.JPG EX2391A.JPG" }, "EX2391"), lot.images.slice(0, 2));
});
Deno.test("gallery rejects foreign lots, traversal and nonpublisher destinations", () => {
  const base = "https://d323w7klwy72q3.cloudfront.net/i/a/2026/20261111example";
  equal(purplewaveImages({ image_url: base, image_files: ["../EX2391.JPG", "OTHER.JPG", "EX2391.JPG?x", "https://evil.test/x", "EX2391.JPG"] }, "EX2391"), [`${base}/EX2391.JPG`]);
  for (const invalid of ["http://d323w7klwy72q3.cloudfront.net/i/a/2026/x", "https://evil.test/i/a/2026/x", base + "?x", base + "#x", "https://user@d323w7klwy72q3.cloudfront.net/i/a/2026/x"]) {
    equal(purplewaveImages({ image_url: invalid, image: "EX2391.JPG" }, "EX2391"), []);
  }
  equal(purplewaveImages({}, "EX2391"), []);
});

Deno.test("PurpleWave snapshots retain native context and distinct read/bid clocks without asserting individual bids", () => {
  const lot = purplewaveLot(raw, clock), post = purplewaveObservation(lot, "vehicle");
  equal(lot.key, "261111:EX2391"); equal(post.kind, "listing"); equal(post.observed_at, clock);
  equal(post.structured_data.source_payload, raw); equal(post.structured_data.individual_bid, false);
  equal(post.structured_data.latest_bid_at, new Date(raw.winning_bid_time * 1000).toISOString());
  equal("sale_price" in post.structured_data, false); equal(lot.closed, false);
  equal(purplewaveLot({ ...raw, endtime: 1 }, clock).closed, false);
  equal(purplewaveLot({ ...raw, closed: 1 }, clock).closed, true);
  equal(purplewaveLot({ ...raw, auction: "261111A" }, clock).url, "https://www.purplewave.com/auction/261111A/item/EX2391");
});
Deno.test("PurpleWave rejects wrong taxonomy, malformed identity and invalid bid clocks/counts", () => {
  for (const patch of [{ auction: "../../other" }, { item: "evil?" }, { current_bid: -1 }, { bid_count: 1.5 }, { endtime: null }, { industry_category_id: 151 }]) {
    let failed = false; try { purplewaveLot({ ...raw, ...patch }, clock); } catch { failed = true; } equal(failed, true);
  }
  const asked = new URL(purplewaveListUrl()).searchParams;
  equal([asked.get("filters"), asked.get("page"), asked.get("perPage")], ["industry_category_id:277", "1", "1000"]);
});
Deno.test("a number the house writes as text is read; one that is no number still refuses the lot", () => {
  const asText = purplewaveLot({ ...raw, endtime: String(raw.endtime), current_bid: "8300", bid_count: "29", closed: "0", halted: "0" }, clock), lot = purplewaveLot(raw, clock);
  equal([asText.end, asText.bid, asText.count, asText.closed], [lot.end, lot.bid, lot.count, lot.closed]);
  for (const patch of [{ endtime: "soon" }, { endtime: "" }, { current_bid: "8,300" }, { bid_count: "2.5" }, { halted: "1" }]) {
    let failed = false; try { purplewaveLot({ ...raw, ...patch }, clock); } catch { failed = true; } equal(failed, true);
  }
});
Deno.test("one unreadable lot is named and the others are read; an answer without a readable lot is an error, not an empty house", async () => {
  const answer = (rows: unknown) => (async () => new Response(JSON.stringify(rows))) as unknown as typeof fetch;
  const list = await readPurplewaveList(answer([{ ...raw, endtime: null }, { ...raw, item: "EX2392" }, { ...raw, item: "EX2392" }, null]));
  equal([list.lots.map(l => l.key), list.unread, list.cut], [["261111:EX2392"], ["261111:EX2391", "?:?"], false]);
  for (const [rows, words] of [[[], "PurpleWave list has no readable lot (0 returned)"], [[{ ...raw, endtime: null }], "PurpleWave list has no readable lot (1 returned)"],
    [{ error: "moved" }, "PurpleWave response is not a lot array"]] as const) {
    let said = ""; try { await readPurplewaveList(answer(rows)); } catch (e) { said = (e as Error).message; } equal(said, words);
  }
});
Deno.test("the bidding a car carries: the standing bid, or what the first bid has to be; no reserve only in the house's words", () => {
  const terms = "All items sell regardless of price, inventory added daily.";
  const { currency_source: _, ...open } = purplewaveBidding(purplewaveLot({ ...raw, current_bid: 0, bid_count: 0, next_bid: 10, summary: terms }, clock));
  equal(open, { bid_count: 0, currency: "USD", current_bid: 10, current_bid_kind: "opening_price", no_reserve: true });
  const { currency_source: __, ...bid } = purplewaveBidding(purplewaveLot({ ...raw, next_bid: 8400 }, clock));
  equal(bid, { bid_count: 29, currency: "USD", current_bid: 8300, current_bid_kind: "high_bid" });
  equal(purplewaveBidding(purplewaveLot({ ...raw, bid_count: 0 }, clock)).current_bid_kind, "unknown");
  equal(purplewaveCarLink("261111A:EX2391"), "https://purplewave.com/auction/261111A/item/EX2391");
});

function fixture(failAdmission = false, ingestAnswer: any = { status: "created", vehicle_id: "vehicle" }) {
  const calls: { name: string; body: any }[] = [], writes: { table: string; body: any }[] = [];
  const snapshots = new Map<string, any>();
  const controls = { progressConflict: false, newerEpisode: false, onFile: [] as string[], failing: [] as string[] };
  let saved: any;
  const db = { functions: { invoke: async (name: string, { body }: any) => {
    calls.push({ name, body });
    if (name === "ingest") return { data: controls.failing.some(item => body.url.endsWith(item)) ? { status: "error", reason: "timeout" } : ingestAnswer };
    saved = body;
    return failAdmission ? { error: { message: "refused" } } : { data: { success: true, observation_id: "observation" } };
  } }, from(table: string) {
    let action = "read";
    let selectedId: string | undefined, insertedId: string | undefined, asked: string[] | undefined;
    const result = () => ({ data: table === "listing_page_snapshots" ? (action === "insert" ? { id: insertedId } : [...snapshots.values()].filter(r => !selectedId || r.id === selectedId))
      : table === "listing_feeds" ? (controls.progressConflict ? [] : [{ id: "feed" }])
      : table === "observation_sources" ? { species: "timed_auction", supported_observations: ["listing"] }
      : table === "vehicle_observations" ? { id: "observation", ...saved }
      : table === "vehicle_events" && asked ? controls.onFile.filter(key => asked!.includes(key)).map(key => ({ source_listing_id: key }))
      : table === "vehicle_events" ? (action === "insert" ? [{ id: "episode" }] : controls.newerEpisode ? [{ id: "episode", metadata: { source_observed_at: "2026-11-09T00:00:00Z" } }] : [])
      : table === "vehicles" ? (action === "update" ? [{ id: "vehicle" }] : { id: "vehicle", platform_source: "purplewave", listing_url: `https://www.purplewave.com/auction/${raw.auction}/item/${raw.item}`, origin_metadata: null, deleted_at: null })
      : null, error: null });
    const q: any = { select: () => q, eq: (key: string, value: string) => { if (key === "id") selectedId = value; return q; }, is: () => q, limit: () => q, in: (_: string, keys: string[]) => { asked = keys; return q; },
      maybeSingle: async () => { const r = result(); return table === "listing_page_snapshots" && action === "read" ? { ...r, data: (r.data as any[])[0] } : r; }, single: async () => result(),
      update: (body: any) => { action = "update"; writes.push({ table, body }); return q; },
      insert: (body: any) => { action = "insert"; writes.push({ table, body });
        if (table === "listing_page_snapshots") { insertedId = `00000000-0000-4000-8000-${String(snapshots.size + 1).padStart(12, "0")}`; snapshots.set(insertedId, { ...body, id: insertedId }); }
        return q; },
      then: (resolve: any) => Promise.resolve(result()).then(resolve) };
    return q;
  } };
  return { db, calls, writes, snapshots, controls };
}
Deno.test("PurpleWave lands identity -> attributed snapshot -> episode -> high bid, never asking/sale price", async () => {
  const f = fixture(), result = await landPurplewaveLot(f.db, purplewaveLot(raw, clock));
  equal(result.episode_id, "episode"); equal(f.calls.map(c => c.name), ["ingest", "ingest-observation"]);
  equal(f.calls[0].body.enrich, false); equal("price" in f.calls[0].body, false);
  equal(f.writes.map(w => w.table), ["vehicle_events", "vehicles"]);
  equal(f.writes[0].body.source_listing_id, "261111:EX2391");
  equal(f.writes[0].body.metadata.source_observation_id, "observation");
  equal(f.writes[1].body.high_bid, 8300); equal("sale_price" in f.writes[1].body, false);
});
Deno.test("failed admission never projects an episode or high bid", async () => {
  const f = fixture(true); let failed = false;
  try { await landPurplewaveLot(f.db, purplewaveLot(raw, clock)); } catch { failed = true; }
  equal(failed, true); equal(f.writes.length, 0);
});
Deno.test("an exhausted grant stops before any identity or testimony write", async () => {
  const f = fixture(); let failed = false;
  try { await landPurplewaveLot(f.db, purplewaveLot(raw, clock), AbortSignal.abort()); } catch { failed = true; }
  equal(failed, true); equal(f.calls, []); equal(f.writes, []);
});
Deno.test("missing source identity stays unresolved rather than inventing a vehicle", async () => {
  const f = fixture(); const result = await landPurplewaveLot(f.db, purplewaveLot({ ...raw, year: 0 }, clock));
  equal(result.vehicle_id, null); equal(f.calls.map(c => c.name), ["ingest-observation"]); equal(f.writes, []);
});
const freely = () => ({ refusal: () => null, reserve: () => ({ timeout_ms: 5000 }), record: () => {} }) as any;
const lots = (n: number, more: Record<string, unknown> = {}) => Array.from({ length: n }, (_, i) => ({ ...raw, item: `EX${String(i).padStart(4, "0")}`, ...more }));
const answering = (rows: unknown[]) => async () => new Response(JSON.stringify(rows));
const landed = (f: ReturnType<typeof fixture>) => f.calls.filter(c => c.name === "ingest").map(c => c.body.url.slice(-6));
const progressOf = (f: ReturnType<typeof fixture>) => f.writes.filter(w => w.table === "listing_feeds").at(-1)!.body;

Deno.test("a poll lands what its slots allow, keeps the feed's settings and drops the paged reader's place", async () => {
  const f = fixture(); let reservations = 0;
  const budget = { ...freely(), reserve: () => (++reservations <= 1 ? { timeout_ms: 5000 } : null) } as any;
  const feed = { id: "feed", enabled: true, display_name: "PurpleWave", search_criteria: { native_page: 3, native_offset: 16, native_capture: { id: "old" }, kept: true } };
  const result = await pollPurplewave(f.db, feed, budget, 5, answering([raw, { ...raw, item: "EX2392" }]));
  equal([result.snapshots_admitted, result.waiting, result.error], [1, 2, null]);
  equal(progressOf(f).search_criteria, { kept: true, native_aside: { unnamed: [], refused: [], failed: [] } });
  equal("poll_interval_minutes" in progressOf(f), false); equal("enabled" in progressOf(f), false);
});
Deno.test("scalar projection preserves other source ownership, freshness and opening-price semantics", () => {
  const lot = purplewaveLot(raw, clock);
  const held = { platform_source: "purplewave", listing_url: lot.url, origin_metadata: { keep: true }, deleted_at: null };
  equal(purplewaveProjection(lot, { ...held, platform_source: "bat" }, "obs"), null);
  equal(purplewaveProjection(lot, { ...held, sale_status: "no_sale" }, "obs"), null);
  equal(purplewaveProjection(lot, { ...held, listing_url: lot.url + "other" }, "obs"), null);
  equal(purplewaveProjection(lot, { ...held, origin_metadata: { purplewave_observed_at: "2026-11-09T00:00:00Z" } }, "obs"), null);
  equal(purplewaveProjection(purplewaveLot({ ...raw, bid_count: 0 }, clock), held, "obs")?.high_bid, null);
  equal(purplewaveProjection(purplewaveLot({ ...raw, current_bid: 8300.75 }, clock), held, "obs")?.high_bid, 8300);
  equal(purplewaveProjection(lot, held, "obs")?.origin_metadata.keep, true);
});
Deno.test("public API refusal does not invoke a renderer or intake", async () => {
  const f = fixture();
  const result = await pollPurplewave(f.db, { enabled: true }, { refusal: () => null } as any, 1,
    async () => new Response("denied", { status: 403 }));
  equal(result.error, "PurpleWave HTTP 403; no fallback"); equal(f.calls, []);
});

Deno.test("only lots without a record are landed, the first to close first and eight a poll, until none is left", async () => {
  const f = fixture(), rows = lots(20).map((r, i) => ({ ...r, endtime: raw.endtime + (20 - i) * 60 }));
  f.controls.onFile = ["261111:EX0019", "261111:EX0000"];
  const feed = { id: "feed", enabled: true, search_criteria: {} };
  for (const expected of [8, 8, 2, 0]) {
    const before = landed(f).length, result = await pollPurplewave(f.db, feed, freely(), 40, answering(rows));
    equal([result.error, result.snapshots_admitted, result.items_found], [null, expected, 20]);
    f.controls.onFile.push(...landed(f).slice(before).map(item => `261111:${item}`));
  }
  equal(landed(f), Array.from({ length: 18 }, (_, i) => `EX${String(18 - i).padStart(4, "0")}`));
  equal(f.snapshots.size, 3); // a poll with nothing to land keeps nothing
});

Deno.test("explicit native VIN reaches intake and raw source HTML remains attributed", async () => {
  const source = { ...raw, vin: "1GT19LE74NF216181", new_description: "<b>GMC Sierra</b><li>VIN: 1GT19LE74NF216181</li>" };
  const lot = purplewaveLot(source, clock), f = fixture();
  await landPurplewaveLot(f.db, lot);
  equal(f.calls[0].body.vin, source.vin);
  equal(f.calls[0].body.description.includes("<"), false);
  equal(f.calls[1].body.structured_data.source_payload.new_description, source.new_description);
  const owned = { platform_source: "purplewave", listing_url: lot.url, description: source.new_description };
  equal(purplewaveProjection(lot, owned, "obs")?.description, lot.description);
  equal(purplewaveProjection(lot, { ...owned, description: "Owner's separate description" }, "obs")?.description, undefined);
});

Deno.test("what the house sent for the landed lots is kept once, with the read's clock, and every snapshot cites it", async () => {
  const f = fixture(), rows = lots(12);
  await pollPurplewave(f.db, { id: "feed", enabled: true, search_criteria: {} }, freely(), 40, answering(rows));
  const observations = f.calls.filter(c => c.name === "ingest-observation").map(c => c.body), [[id, kept]] = [...f.snapshots];
  const body = JSON.parse(kept.html);
  equal(body.lots, rows.slice(0, 8)); equal(kept.metadata.open_lots, 12);
  equal(new Set(observations.map(o => o.raw_source_ref)), new Set([`listing_page_snapshots:${id}`]));
  equal([...new Set(observations.map(o => o.observed_at))], [body.read_at]);
});

Deno.test("a lot that fails goes behind the others and stops nobody; a poll in which every lot fails says why", async () => {
  const f = fixture(), rows = lots(10); f.controls.failing = ["EX0000", "EX0001"];
  const feed = { id: "feed", enabled: true, error_count: 0, search_criteria: {} as any };
  const first = await pollPurplewave(f.db, feed, freely(), 40, answering(rows));
  equal([first.error, first.snapshots_admitted, first.failed], [null, 6, ["261111:EX0000", "261111:EX0001"]]);
  equal([progressOf(f).error_count, progressOf(f).search_criteria.native_aside.failed], [0, ["261111:EX0000", "261111:EX0001"]]);
  f.controls.onFile = ["EX0002", "EX0003", "EX0004", "EX0005", "EX0006", "EX0007"].map(item => `261111:${item}`);
  feed.search_criteria = progressOf(f).search_criteria;
  const from = landed(f).length;
  await pollPurplewave(f.db, feed, freely(), 40, answering(rows));
  equal(landed(f).slice(from), ["EX0008", "EX0009", "EX0000", "EX0001"]);
  f.controls.onFile.push("261111:EX0008", "261111:EX0009");
  feed.search_criteria = progressOf(f).search_criteria;
  const last = await pollPurplewave(f.db, feed, freely(), 40, answering(rows));
  equal([last.error, last.snapshots_admitted, progressOf(f).error_count], ["PurpleWave identity unresolved: timeout", 0, 1]);
});

Deno.test("an unreadable lot is named in the feed's own row and the rest land", async () => {
  const f = fixture();
  const result = await pollPurplewave(f.db, { id: "feed", enabled: true, search_criteria: {} }, freely(), 40, answering([{ ...raw, endtime: "soon" }, { ...raw, item: "EX2392" }]));
  equal([result.error, result.snapshots_admitted, result.items_found], [null, 1, 2]);
  equal([progressOf(f).last_error, progressOf(f).error_count], ["PurpleWave lots not readable (1): 261111:EX2391", 0]);
});

Deno.test("progress that another run changed meanwhile is reported, not overwritten", async () => {
  const f = fixture(); f.controls.progressConflict = true;
  const result = await pollPurplewave(f.db, { id: "feed", enabled: true, search_criteria: {} }, freely(), 8, answering([raw]));
  equal(result.error, "PurpleWave progress changed concurrently or could not be saved");
});

Deno.test("an older snapshot is retained without regressing a newer episode", async () => {
  const f = fixture(); f.controls.newerEpisode = true;
  const result = await landPurplewaveLot(f.db, purplewaveLot(raw, clock));
  equal(result.observation_id, "observation"); equal("newer_state_preserved" in result && result.newer_state_preserved, true);
  equal(f.writes, []); equal(f.calls.map(c => c.name), ["ingest", "ingest-observation"]);
});

const gateRefusal = { status: "rejected", reason: "quality_gate_reject: vin_make_mismatch — vin_make_mismatch: VIN prefix indicates Dodge, claimed RAM" };
Deno.test("a deterministic quality-gate refusal is kept as an unresolved snapshot, never a vehicle or episode", async () => {
  const f = fixture(false, gateRefusal);
  const result: any = await landPurplewaveLot(f.db, purplewaveLot(raw, clock));
  equal(result.vehicle_id, null); equal(result.episode_id, null); equal(result.identity_refused, gateRefusal.reason);
  equal(f.calls.map(c => c.name), ["ingest", "ingest-observation"]);
  equal(f.calls[1].body.vehicle_id, undefined);
  equal(f.calls[1].body.extraction_metadata.identity_refusal, gateRefusal.reason);
  equal(f.writes, []);
});
Deno.test("a refused lot and one without a year are set aside while they are open, asked once, and forgotten when they leave", async () => {
  const f = fixture(false, gateRefusal), unnamed = { ...raw, item: "EX2392", year: 0 };
  const feed = { id: "feed", enabled: true, search_criteria: {} as any };
  const first: any = await pollPurplewave(f.db, feed, freely(), 40, answering([raw, unnamed]));
  equal([first.error, first.identity_refused, first.unresolved], [null, 1, 2]);
  feed.search_criteria = progressOf(f).search_criteria;
  equal(feed.search_criteria.native_aside, { unnamed: ["261111:EX2392"], refused: ["261111:EX2391"], failed: [] });
  const calls = f.calls.length, second = await pollPurplewave(f.db, feed, freely(), 40, answering([raw, unnamed]));
  equal([second.error, second.waiting, f.calls.length - calls], [null, 0, 0]);
  const named: any = await pollPurplewave(f.db, feed, freely(), 40, answering([raw, { ...unnamed, year: 2012 }])); // the house filled the year in
  equal([named.waiting, landed(f).at(-1)], [1, "EX2392"]);
  await pollPurplewave(f.db, feed, freely(), 40, answering([{ ...raw, item: "EX2393" }]));
  equal(progressOf(f).search_criteria.native_aside, { unnamed: [], refused: ["261111:EX2393"], failed: [] });
});
Deno.test("a transient intake failure is a failure, never an unresolved snapshot", async () => {
  const f = fixture(false, { status: "error", reason: "timeout" }); let failed = false;
  try { await landPurplewaveLot(f.db, purplewaveLot(raw, clock)); } catch { failed = true; }
  equal(failed, true); equal(f.calls.map(c => c.name), ["ingest"]);
});

Deno.test("an untitled PurpleWave row takes the lot's own name; a held title or a first line that is no name is left alone", () => {
  const named = (d: string) => purplewaveLot({ ...raw, new_description: d }, clock), y = purplewaveLot(raw, clock).year;
  const row = { platform_source: "purplewave", listing_url: purplewaveLot(raw, clock).url };
  const name = `${y} RAM 2500 Crew Cab pickup truck`;
  equal(purplewaveProjection(named(`${name}<br>Miles: 107,535 on odometer`), row, "obs")?.title, name);
  equal(purplewaveProjection(named(`${name}<br>Miles`), { ...row, title: "Held" }, "obs")?.title, undefined);
  equal(purplewaveProjection(named("Runs and drives"), row, "obs")?.title, undefined);
});
