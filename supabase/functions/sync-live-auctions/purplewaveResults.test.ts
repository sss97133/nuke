import { assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import { purplewaveLot } from "../poll-listing-feeds/purplewave.ts";
import { type ClosedRecord, purplewaveResultRow, salesDue, settlePurplewave } from "./purplewaveResults.ts";

// One sold lot of the results of sale 261230 as the house sent it on 2026-12-31, its long texts cut.
const RAW = { auction: "261230", item: "EK9512", title: "Tuesday December 30 Vehicle Auction", new_description: "2020 Chevrolet Silverado 1500 pickup truck",
  industry_category_id: 277, halted: 0, closed: 1, auction_closed: 1, sold: "Yes", current_bid: "9100.00", contract_price: 10010, next_bid: "9200.00", bid_count: 53,
  starttime: "1796900000", endtime: "1798648200", winning_bid_time: "1798648110", winning_bidder: "344173", extended: 0, year: 2020, make: "Chevrolet", model: "Silverado 1500",
  summary: "All items sell regardless of price, inventory added daily." };
type Row = Record<string, any>; // deno-lint-ignore-line no-explicit-any
const CLOSE = new Date(1798648200_000).toISOString(), HOUR = 3_600_000, at = (hours: number) => Date.parse(CLOSE) + hours * HOUR;
const lot = (item: string, more: Row = {}) => ({ ...RAW, item, ...more });
const record = (key: string, more: Partial<ClosedRecord> = {}): ClosedRecord => ({ vehicle_id: `car-${key}`, source_listing_id: key,
  source_url: `https://www.purplewave.com/auction/${key.replace(":", "/item/")}`, closes: CLOSE, asked: null, ...more });
const read = { at: new Date(at(12)).toISOString(), snapshot: "snap", run: "run" };

/** The house's results by sale: rows, one bare lot, an error status. */
const house = (sales: Record<string, unknown>) => {
  const asked: string[] = [];
  const get = (url: string) => {
    const sale = decodeURIComponent(url).match(/auction:(\w+)/)![1], answer = sales[sale] ?? [];
    asked.push(sale);
    return Promise.resolve(typeof answer === "number" ? new Response("", { status: answer }) : new Response(JSON.stringify(answer)));
  };
  return { asked, get: get as unknown as typeof fetch };
};
const db = (records: ClosedRecord[], fails = false) => {
  const q: any = new Proxy({}, { get: (_, k) => k === "then" // deno-lint-ignore-line no-explicit-any
    ? (ok: (v: unknown) => unknown) => Promise.resolve(fails ? { data: null, error: { message: "timeout" } } : { data: records, error: null }).then(ok) : () => q });
  return { from: () => q };
};
function run(records: ClosedRecord[], sales: Record<string, unknown>, more: Row = {}) {
  const h = house(sales), rows: Row[] = [], kept: Row[] = [];
  const keep = (_: unknown, input: Row) => { kept.push({ ...input, body: JSON.parse(input.html) }); return Promise.resolve(more.refuses ? { reason: "too large" } : { status: "retained", snapshot_id: "snap", html_sha256: "x" }); };
  const write = (_: unknown, row: Row, policy: Row) => { rows.push({ ...row, policy }); return Promise.resolve(more.answer?.(row) ?? { action: "updated", id: "e" }); };
  const done = settlePurplewave(more.db ?? db(records), Date.now() + (more.ms ?? 60_000), { now: more.now ?? at(12), fetcher: h.get, keep, write } as any); // deno-lint-ignore-line no-explicit-any
  return done.then((out) => ({ out, rows, kept, asked: h.asked }));
}

Deno.test("a sold lot's record carries the winning bid, the house's fee, the close and what it is cited to", () => {
  const row = purplewaveResultRow(record("261230:EK9512"), purplewaveLot(RAW, read.at), read) as Row;
  assertEquals([row.event_status, row.sold_at, row.ended_at, row.final_price, row.hammer_price, row.current_price, row.high_bid, row.bid_count, row.currency_code],
    ["sold", CLOSE, CLOSE, 9100, 9100, 9100, 9100, 53, "USD"]);
  assertEquals([row.buyer_premium_amount, row.buyer_premium_rate, row.price_kind, row.price_basis, row.price_verification, row.sale_outcome, row.sale_type],
    [910, 0.1, "sale", "hammer", "verified", "sold", "online"]);
  assertEquals(row.sale_outcome_source_url, "https://www.purplewave.com/auction/261230/item/EK9512");
  for (const c of ["price_verification_source", "hammer_price_source", "buyer_premium_source", "sale_outcome_evidence"]) assertStringIncludes(row[c], "listing_page_snapshots:snap");
  assertEquals(row.metadata.purplewave_result, { read_at: read.at, snapshot_id: "snap", listed: true, sold: "Yes", winning_bid: 9100, contract_price: 10010, bid_count: 53, closed_at: CLOSE });
  assertEquals(row.sold_at_precision, "day"); // without it the car page says "Sale record", not "Sold"
  assertEquals([row.source_url, row.vehicle_id, row.source_listing_id], [record("261230:EK9512").source_url, "car-261230:EK9512", "261230:EK9512"]);
});

Deno.test("a lot the house did not sell gets no price", () => {
  const say = (hours: number, more: Row) => purplewaveResultRow(record("261230:EK9512"), purplewaveLot(lot("EK9512", more), read.at), { ...read, at: new Date(at(hours)).toISOString() }) as Row;
  const none = say(1, { sold: "No", current_bid: "0.00", bid_count: 0, contract_price: 0, winning_bidder: null, winning_bid_time: 0 });
  assertEquals([none.event_status, none.sale_outcome, none.price_kind, none.current_price, none.high_bid, none.high_bid_currency, none.ended_at], ["unsold", "no_sale", "unknown", null, null, null, CLOSE]);
  const bid = say(24, { sold: "No" });
  assertEquals([bid.event_status, bid.sale_outcome, bid.price_kind, bid.high_bid, bid.high_bid_currency], ["unsold", "bid_to", "high_bid_unsold", 9100, "USD"]);
  for (const row of [none, bid]) for (const c of ["final_price", "sold_at", "hammer_price", "price_verification", "buyer_premium_amount"]) assertEquals(c in row, false);
  const nofee = say(1, { contract_price: null });
  assertEquals([nofee.event_status, nofee.final_price, "buyer_premium_amount" in nofee], ["sold", 9100, false]);
});

Deno.test("without a final word a record stays open until the week is over, and then ends without a result", () => {
  const say = (hours: number, more: Row | null) => {
    const row = purplewaveResultRow(record("261230:EK9512"), more && purplewaveLot(lot("EK9512", more), read.at), { ...read, at: new Date(at(hours)).toISOString() }) as Row;
    assertEquals(["final_price" in row, "sale_outcome" in row, "source_observed_at" in row.metadata], [false, false, false]);
    return [row.event_status, row.ended_at ?? null, row.metadata.purplewave_result.listed, row.metadata.purplewave_result.sold];
  };
  assertEquals(say(12, null), ["active", null, false, null]);
  assertEquals(say(168, null), ["ended", CLOSE, false, null]);
  assertEquals(say(12, { sold: "No" }), ["active", null, true, "No"]); // it had bids, and an open lot says "No" too
  assertEquals(say(12, { sold: null }), ["active", null, true, null]);
  assertEquals(say(30, { sold: "No", closed: 0, auction_closed: 0 }), ["active", null, true, "No"]);
  assertEquals(say(200, { sold: "Yes", current_bid: "0.00", bid_count: 0 }), ["ended", CLOSE, true, "Yes"]);
});

Deno.test("a lot is asked about an hour, a day and a week after its close, the latest sale first", () => {
  const due = (hours: number, asked: number | null, closes = CLOSE) =>
    salesDue([record("261230:A1", { closes, asked: asked === null ? null : new Date(at(asked)).toISOString() })], at(hours)).length;
  assertEquals([due(0.5, null), due(1, null), due(12, null)], [0, 1, 1]);
  assertEquals([due(12, 2), due(24, 2), due(100, 25), due(168, 25), due(9999, 169)], [0, 1, 0, 1, 0]);
  assertEquals(salesDue(["261118:A1", "261230:A1", "261111A:A1", "261230:A2"].map((k) => record(k)), at(12)).map(([sale, r]) => [sale, r.length]),
    [["261230", 2], ["261118", 1], ["261111A", 1]]);
});

Deno.test("each sale is one request and one kept capture of its due lots; a sale with one lot answers with the lot itself", async () => {
  const { out, rows, kept, asked } = await run([record("261230:EK9512"), record("261230:EK0002"), record("261111:FA0001")],
    { "261230": [RAW, lot("EK0002", { sold: "No", bid_count: 0, current_bid: 0 }), lot("EK0003")], "261111": lot("FA0001", { auction: "261111" }) });
  assertEquals(asked, ["261230", "261111"]);
  assertEquals([out.due, out.sold, out.not_sold, out.failed], [3, 2, 1, 0]);
  assertEquals(rows.map((r) => [r.source_listing_id, r.event_status]), [["261230:EK9512", "sold"], ["261230:EK0002", "unsold"], ["261111:FA0001", "sold"]]);
  assertEquals(kept.map((k) => [k.metadata.sale, k.body.lots.length, k.body.lots_of_sale]), [["261230", 2, 3], ["261111", 1, 1]]);
  assertEquals(kept[0].body.lots[0], { auction: "261230", item: "EK9512", vin: null, sold: "Yes", current_bid: "9100.00", contract_price: 10010, bid_count: 53,
    winning_bidder: "344173", winning_bid_time: "1798648110", endtime: "1798648200", extended: 0, closed: 1, auction_closed: 1 });
  assertEquals([rows[0].policy.compactMetadataCas, rows[0].policy.sourceObservedAt === kept[0].fetchedAt], [true, true]);
});

Deno.test("a sale without published results is asked again by the next run, and its lots end after a week", async () => {
  const early = await run([record("261230:EK9512")], {});
  assertEquals([early.out.not_published, early.rows, early.kept, early.out.failed], [["261230"], [], [], 0]);
  const closes = new Date(Date.now() - 200 * HOUR).toISOString();
  const late = await run([record("261230:EK9512", { closes })], {}, { now: Date.now() });
  assertEquals([late.out.ended, late.rows[0].event_status, late.rows[0].ended_at], [1, "ended", closes]);
});

Deno.test("a lot its published sale leaves out is marked as asked, and the kept answer says so", async () => {
  const closes = new Date(Date.now() - 20 * HOUR).toISOString();
  const { out, rows, kept } = await run([record("261230:EU0962", { closes })], { "261230": [RAW] }, { now: Date.now() });
  assertEquals([out.waiting, out.sold, out.failed], [1, 0, 0]);
  assertEquals([rows[0].event_status, rows[0].metadata.purplewave_result.listed, "ended_at" in rows[0]], ["active", false, false]);
  assertEquals([kept[0].body.not_listed, kept[0].body.lots], [["261230:EU0962"], []]);
  assertEquals(salesDue([record("261230:EU0962", { closes, asked: rows[0].metadata.purplewave_result.read_at })], Date.now()), []);
});

Deno.test("one failure is named and costs the other lots and sales nothing", async () => {
  const mixed = await run([record("261230:EK9512"), record("261230:EK0002"), record("261217:A1")],
    { "261230": [RAW, lot("EK0002", { current_bid: "x" })], "261217": 503 });
  assertEquals([mixed.out.sold, mixed.out.failed], [1, 2]);
  assertStringIncludes(mixed.out.errors.join(" "), "sale 261230: 1 results not readable: 261230:EK0002");
  assertStringIncludes(mixed.out.errors.join(" "), "sale 261217: PurpleWave HTTP 503");
  const raced = await run([record("261230:EK9512")], { "261230": [RAW] }, { answer: () => ({ action: "skipped", reason: "listing changed during projection; retry" }) });
  assertEquals([raced.out.sold, raced.out.errors], [0, ["261230:EK9512: listing changed during projection; retry"]]);
  const unkept = await run([record("261230:EK9512")], { "261230": [RAW] }, { refuses: true });
  assertEquals([unkept.rows, unkept.out.errors], [[], ["sale 261230: results not kept: too large"]]);
  const late = await run([record("261230:EK9512")], { "261230": [RAW] }, { ms: -1 });
  assertEquals([late.asked, late.rows, late.out.due], [[], [], 1]);
  const none = await run([], {}, { db: db([], true) }).catch((e) => e.message);
  assertEquals(none, "closed lots: timeout");
});
