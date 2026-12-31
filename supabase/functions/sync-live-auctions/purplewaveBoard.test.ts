import { assertEquals } from "jsr:@std/assert@1";
import { purplewaveLot } from "../poll-listing-feeds/purplewave.ts";
import { purplewaveRecordPatch, syncPurplewave } from "./purplewaveBoard.ts";

// One lot of https://www.purplewave.com/v1/search/search as the house sent it on 2026-12-31, its long texts cut.
const RAW = { auction: "270112", item: "EM6518", title: "Tuesday January 12 Vehicle Auction", new_description: "2014 Ford F150 SuperCrew pickup truck<br />4WD",
  industry_category_id: 277, halted: 0, closed: 0, auction_closed: 0, current_bid: 4400, next_bid: 4500, bid_count: 21, starttime: 1795500000, endtime: 1799769600,
  winning_bid_time: 1798700000, winning_bidder: 344173, unique_bidders: ["331513", "344173"], extended: 0, year: 2014, make: "Ford", model: "F150",
  summary: "All items sell regardless of price, inventory added daily." };
const END = "2027-01-12T16:00:00.000Z", LINK = "https://purplewave.com/auction/270112/item/EM6518";
type Row = Record<string, any>; // deno-lint-ignore-line no-explicit-any
const house = (...rows: Row[]) => (() => Promise.resolve(new Response(JSON.stringify(rows)))) as unknown as typeof fetch;
const lot = (item: string, more: Row = {}) => ({ ...RAW, item, ...more });

/** Tables as rows; every filter the reader sets is applied, so a wrong key or a missing guard shows as a wrong answer. */
function db(tables: Record<string, Row[]> = {}, opts: { fails?: string; meanwhile?: (row: Row) => void } = {}) {
  const writes: { id: unknown; patch: Row }[] = [], reads: { table: string; values: number }[] = [];
  const from = (table: string) => {
    const tests: ((r: Row) => boolean)[] = [];
    let patch: Row | null = null;
    const rows = () => (table === "live_auction_sources" ? tables[table] ?? [{ id: "house", slug: "purplewave" }] : tables[table] ?? []);
    const q: any = { // deno-lint-ignore-line no-explicit-any
      select: () => q, update: (p: Row) => (patch = p, q),
      eq: (c: string, v: unknown) => (tests.push((r) => r[c] === v), q), is: (c: string, v: unknown) => (tests.push((r) => (r[c] ?? null) === v), q),
      in: (c: string, v: unknown[]) => (reads.push({ table, values: v.length }), tests.push((r) => v.includes(r[c])), q),
      single: () => { const r = rows().find((x) => tests.every((t) => t(x))); return Promise.resolve(r ? { data: r, error: null } : { data: null, error: { message: "0 rows" } }); },
      then: (ok: (v: unknown) => unknown) => {
        if (opts.fails === table) return Promise.resolve({ data: null, error: { message: "timeout" } }).then(ok);
        if (patch) rows().forEach((r) => opts.meanwhile?.(r));
        const hit = rows().filter((r) => tests.every((t) => t(r)));
        if (patch) for (const r of hit) { writes.push({ id: r.id, patch }); Object.assign(r, patch); }
        return Promise.resolve({ data: hit.map((r) => ({ ...r })), error: null }).then(ok);
      },
    };
    return q;
  };
  return { client: { from }, writes, reads };
}
function keeper(refuses = false) {
  const kept: Row[] = [];
  const keep = (_: unknown, input: Row) => { kept.push({ ...input, body: JSON.parse(input.html) }); return Promise.resolve(refuses ? { reason: "too large" } : { status: "retained", snapshot_id: "snap", html_sha256: "h" }); };
  return { kept, keep: keep as any }; // deno-lint-ignore-line no-explicit-any
}
const read = (d: ReturnType<typeof db>, f: typeof fetch, k = keeper(), ms = 60_000) => syncPurplewave(d.client, Date.now() + ms, f, k.keep);
const record = (key: string, more: Row = {}): Row => ({ id: `r-${key}`, source_platform: "purplewave", source_listing_id: key, event_status: "active", sold_at: null, final_price: null,
  current_price: "4000.00", bid_count: 12, updated_at: "2026-12-30T12:00:00Z", metadata: { auction_end_date: END, source_observed_at: "2026-12-30T11:58:09.149Z", currency: "USD" }, ...more });
const scheduled = (key: string, more: Row = {}): Row => ({ source_id: "house", external_auction_id: key, current_bid_cents: 440000, bid_count: 21, auction_end_time: "2027-01-12T16:00:00+00:00", ...more });

Deno.test("every open lot is on the board: its car's link, whole dollars, close and key; one without a car is schedule only", async () => {
  const d = db({ vehicles: [{ listing_url: LINK, deleted_at: null }, { listing_url: LINK.replace("EM6518", "GN0001"), deleted_at: "2026-12-01" }] });
  const r = await read(d, house(RAW, lot("NC0001", { year: 0, summary: "", current_bid: 12.5 }), lot("GN0001"), lot("SH0001", { closed: 1 })));
  const { raw_data, ...first } = r.auctions[0];
  assertEquals(first, { url: LINK, title: "2014 Ford F150 SuperCrew pickup truck", platform: "purplewave", auction_end_date: END, current_bid: 4400, bid_count: 21,
    currency: "USD", no_reserve: true, reserve_met: null, year: 2014, make: "Ford", model: "F150", thumbnail_url: null, external_id: "270112:EM6518", schedule_only: false });
  assertEquals([raw_data.current_bid, raw_data.current_bid_kind, raw_data.no_reserve, typeof raw_data.purplewave_observed_at], [4400, "high_bid", true, "string"]);
  assertEquals(r.auctions.map((a) => [a.external_id, a.schedule_only]), [["270112:EM6518", false], ["270112:NC0001", true], ["270112:GN0001", true]]);
  assertEquals([r.auctions[1].current_bid, r.auctions[1].raw_data.current_bid, r.auctions[1].no_reserve, r.auctions[1].year, r.auctions[1].title],
    [12, 12.5, false, null, "Ford F150"]);
  assertEquals([r.error, r.truncated, r.state, r.still_open], [null, false, undefined, []]);
});

Deno.test("a lot nobody has bid on has no bid, and says what the first one has to be", async () => {
  const r = await read(db(), house(lot("NW0001", { current_bid: 0, bid_count: 0, next_bid: 10 })));
  assertEquals([r.auctions[0].current_bid, r.auctions[0].bid_count, r.auctions[0].raw_data.current_bid, r.auctions[0].raw_data.current_bid_kind], [null, 0, 10, "opening_price"]);
});

Deno.test("a lot that cannot be read is named and counts as open; the read is whole until more than one in ten are like that", async () => {
  const good = Array.from({ length: 19 }, (_, i) => lot(`OK${1000 + i}`));
  const one = await read(db(), house(lot("BD0001", { endtime: "soon" }), ...good));
  assertEquals([one.auctions.length, one.truncated, one.still_open, one.state], [19, false, ["https://purplewave.com/auction/270112/item/BD0001"], "1 lots not readable: 270112:BD0001"]);
  const three = await read(db(), house(lot("BD0001", { endtime: "soon" }), lot("BD0002", { endtime: null }), lot("BD0003", { bid_count: null }), ...good));
  assertEquals([three.auctions.length, three.truncated, three.state], [19, true, "incomplete: too many lots not readable; 3 lots not readable: 270112:BD0001, 270112:BD0002, 270112:BD0003"]);
});

Deno.test("a house that answers with an error, or with nothing, is a failed read, never an empty house", async () => {
  const d = db({ vehicle_events: [record("270112:EM6518")] }), k = keeper();
  const down = await read(d, (() => Promise.resolve(new Response("no", { status: 503 }))) as unknown as typeof fetch, k);
  const empty = await read(d, house(), k), unknown = await read(db({ live_auction_sources: [] }), house(RAW), k);
  assertEquals([down.error, empty.error, unknown.error], ["Purple Wave sync failed: PurpleWave HTTP 503; no fallback",
    "Purple Wave sync failed: PurpleWave list has no readable lot (0 returned)", "Purple Wave sync failed: no purplewave row in live_auction_sources: 0 rows"]);
  assertEquals([down.auctions, empty.auctions, d.writes, d.reads, k.kept], [[], [], [], [], []]);
});

Deno.test("only lots that moved since the last read are kept, and of them only what a bid moves", async () => {
  const k = keeper(), d = db({ monitored_auctions: [scheduled("270112:EM6518"), scheduled("270112:BI0001", { bid_count: 20 }), scheduled("270112:LT0001", { auction_end_time: "2027-01-12T15:50:00+00:00" }),
    scheduled("270112:ZR0001", { current_bid_cents: null, bid_count: 0 })] });
  await read(d, house(RAW, lot("BI0001"), lot("LT0001"), lot("ZR0001", { current_bid: 0, bid_count: 0 }), lot("NW0001")), k);
  assertEquals(k.kept.length, 1);
  assertEquals(k.kept[0].body.lots.map((l: Row) => l.item), ["BI0001", "LT0001", "NW0001"]);
  assertEquals(Object.keys(k.kept[0].body.lots[0]).sort(), ["auction", "auction_closed", "bid_count", "closed", "current_bid", "endtime", "extended", "item", "next_bid", "unique_bidders", "winning_bid_time", "winning_bidder"]);
  assertEquals([k.kept[0].metadata.capture_kind, k.kept[0].metadata.lots, k.kept[0].metadata.open_lots], ["changed_bid_states", 3, 5]);
  const quiet = keeper();
  await read(db({ monitored_auctions: [scheduled("270112:EM6518")] }), house(RAW), quiet);
  assertEquals(quiet.kept, []); // nothing moved, nothing kept
});

Deno.test("a lot's own record follows the standing bid; one with a result, a double or a doubtful car is left alone", async () => {
  const events = [record("270112:EM6518"), record("270112:SM0001", { current_price: "4400.00", bid_count: 21 }), record("270112:SD0001", { event_status: "sold", sold_at: "2026-12-30T00:00:00Z", final_price: 9000 }),
    record("270112:DB0001", { duplicate_of_event_id: "other" }), record("270112:DT0001", { identity_check: "mismatch" }), record("270112:EM6518", { id: "elsewhere", source_platform: "other" })];
  const d = db({ vehicle_events: events });
  const r = await read(d, house(RAW, ...["SM0001", "SD0001", "DB0001", "DT0001"].map((i) => lot(i))));
  assertEquals([r.state, d.writes.map((w) => w.id)], [undefined, ["r-270112:EM6518"]]);
  const { metadata, updated_at: _, ...patch } = d.writes[0].patch;
  assertEquals(patch, { current_price: 4400, high_bid: 4400, bid_count: 21 });
  assertEquals([metadata.board_snapshot_id, metadata.auction_end_date, metadata.currency, metadata.source_observed_at > "2026-12-30T11:58:09.149Z"], ["snap", END, "USD", true]);
});

Deno.test("an older read never replaces a newer record", () => {
  const newer = record("270112:EM6518", { metadata: { source_observed_at: "2026-12-31T16:00:00.000Z" } });
  assertEquals(purplewaveRecordPatch(newer, purplewaveLot(RAW, "2026-12-31T15:00:00.000Z"), null), null);
  assertEquals(purplewaveRecordPatch(newer, purplewaveLot({ ...RAW, current_bid: 0, bid_count: 0 }, "2026-12-31T17:00:00.000Z"), null)?.current_price, null);
});

Deno.test("a record changed while the house was read is not overwritten, and what time does not allow waits for the next read", async () => {
  const raced = db({ vehicle_events: [record("270112:EM6518")] }, { meanwhile: (r) => { r.updated_at = "2026-12-31T15:00:00Z"; } });
  assertEquals([(await read(raced, house(RAW))).state, raced.writes], [undefined, []]);
  const late = db({ vehicle_events: [record("270112:EM6518")] }), r = await read(late, house(RAW), keeper(), -1);
  assertEquals([r.auctions.length, r.truncated, late.writes], [1, false, []]);
});

Deno.test("a side write that fails is told in the state and costs the board nothing; without the cars there is no board", async () => {
  const refused = await read(db({ vehicle_events: [record("270112:EM6518")] }), house(RAW), keeper(true));
  assertEquals([refused.auctions.length, refused.truncated, refused.state], [1, false, "1 writes failed: changed bids not kept: too large"]);
  const events = await read(db({}, { fails: "vehicle_events" }), house(RAW));
  assertEquals([events.auctions.length, events.error, events.state], [1, null, "1 writes failed: vehicle_events: timeout"]);
  const cars = await read(db({}, { fails: "vehicles" }), house(RAW)); // which lots have a car is unknown: writing would make twins
  assertEquals([cars.auctions, cars.error], [[], "Purple Wave sync failed: vehicles: timeout"]);
});

Deno.test("a list of 477 lots is looked up a hundred at a time", async () => {
  const d = db();
  await read(d, house(...Array.from({ length: 477 }, (_, i) => lot(`LT${1000 + i}`))));
  assertEquals(d.reads.map((r) => `${r.table} ${r.values}`), ["vehicles", "monitored_auctions", "vehicle_events"].flatMap((t) => [100, 100, 100, 100, 77].map((n) => `${t} ${n}`)));
});
