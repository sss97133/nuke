/**
 * What Purple Wave's closed lots sold for. The house lists the results of a sale, every vehicle lot in one answer: the winning bid,
 * the contract price (that bid and the house's 10%), the bids and the close. A lot's record (vehicle_events) stays open until its
 * result is written here, and a sale goes from the record to the car by trigger (sync_vehicle_sale_price_from_verified_event).
 *
 * A lot is asked about an hour, a day and a week after its close, until the house has a final word on it; after the week its record
 * ends without a result. While the house lists nothing for a sale it has not published it: nothing is written and the next run asks.
 */
import { retainFetchedCapture } from "../_shared/archiveFetch.ts";
import { vehicleEventWriterFor } from "../_shared/vehicleEventWrite.ts";
import { type PurplewaveLot, purplewaveResultsUrl, readPurplewaveResults } from "../poll-listing-feeds/purplewave.ts";
import { PURPLEWAVE } from "./purplewaveBoard.ts";

const HOUR = 3_600_000, TURNS = [HOUR, 24 * HOUR, 7 * 24 * HOUR];
const WRITER = "sync-live-auctions:purplewave-results";
const writeRecord = vehicleEventWriterFor(WRITER);
/** What the house says about a result. Its bidders are numbers, the same person's on every lot. */
const RESULT_STATE = ["auction", "item", "vin", "sold", "current_bid", "contract_price", "bid_count", "winning_bidder", "winning_bid_time",
  "endtime", "extended", "closed", "auction_closed"];

export interface ClosedRecord { vehicle_id: string; source_listing_id: string; source_url: string; closes: string; asked: string | null }

/** How many of the three turns are past at a time. */
const turnsPast = (closes: string, at: number) => TURNS.filter((wait) => at - Date.parse(closes) >= wait).length;
const saleOf = (r: ClosedRecord) => r.source_listing_id.split(":")[0];

/** The records whose turn it is, by sale, the latest sale first. */
export function salesDue(records: ClosedRecord[], now: number): [string, ClosedRecord[]][] {
  const sales = new Map<string, ClosedRecord[]>();
  for (const r of records) {
    if (turnsPast(r.closes, now) > (r.asked ? turnsPast(r.closes, Date.parse(r.asked)) : 0)) sales.set(saleOf(r), [...(sales.get(saleOf(r)) ?? []), r]);
  }
  return [...sales].sort(([a], [b]) => b.localeCompare(a));
}

/** What the house's word on a lot does to its record. `lot` is null when the sale's results do not hold it. */
export function purplewaveResultRow(record: ClosedRecord, lot: PurplewaveLot | null, read: { at: string; snapshot: string; run: string }) {
  const row = { vehicle_id: record.vehicle_id, source_platform: PURPLEWAVE, source_listing_id: record.source_listing_id,
    source_url: record.source_url, event_type: "auction", updated_at: read.at };
  const seen = { read_at: read.at, snapshot_id: read.snapshot, listed: lot !== null, sold: lot?.raw.sold ?? null };
  const turn = turnsPast(record.closes, Date.parse(read.at));
  const sold = !!lot?.closed && lot.raw.sold === "Yes" && lot.bid > 0;
  // an open lot says "No" too: on a lot with bids that is the final word only the day after its close
  if (!lot || (!sold && !(lot.closed && lot.raw.sold === "No" && (lot.count === 0 || turn > 1)))) {
    return { ...row, ...(turn < TURNS.length ? { event_status: "active" } : { event_status: "ended", ended_at: record.closes }),
      metadata: { purplewave_result: seen } };
  }

  const cited = `Purple Wave's results of sale ${lot.auction}, item ${lot.item} (listing_page_snapshots:${read.snapshot})`;
  const contract = typeof lot.raw.contract_price === "number" && lot.raw.contract_price >= lot.bid ? Math.round(lot.raw.contract_price * 100) / 100 : null;
  const fee = contract === null ? null : Math.round((contract - lot.bid) * 100) / 100;
  const outcome = sold ? "sold" : lot.count > 0 ? "bid_to" : "no_sale";
  const result = { ...row, ended_at: lot.end, bid_count: lot.count, currency_code: "USD", sale_type: "online",
    current_price: lot.count > 0 ? lot.bid : null, high_bid: lot.count > 0 ? lot.bid : null, high_bid_currency: lot.count > 0 ? "USD" : null,
    price_kind_source: `${cited}: sold = ${lot.raw.sold}`,
    sale_outcome: outcome, sale_outcome_source_url: lot.url, sale_outcome_run_id: read.run, sale_outcome_observed_at: read.at,
    sale_outcome_evidence: `${cited}: sold = ${lot.raw.sold}, winning bid ${lot.bid}${contract === null ? "" : `, contract price ${contract}`}`,
    metadata: { source_observed_at: read.at, auction_end_date: lot.end, latest_bid_at: lot.bidAt, sale_outcome: outcome,
      purplewave_result: { ...seen, winning_bid: lot.bid, contract_price: contract, bid_count: lot.count, closed_at: lot.end } } };
  if (!sold) return { ...result, event_status: "unsold", price_kind: lot.count > 0 ? "high_bid_unsold" : "unknown" };
  return { ...result, event_status: "sold", sold_at: lot.end, sold_at_precision: "day", final_price: lot.bid, price_kind: "sale", price_basis: "hammer", price_basis_run_id: read.run,
    price_verification: "verified", price_verification_source: cited, price_verification_run_id: read.run, price_verification_at: read.at,
    hammer_price: lot.bid, hammer_price_source: `${cited}: current_bid`, hammer_price_confidence: "observed",
    ...(fee === null ? {} : { buyer_premium_amount: fee, buyer_premium_rate: Math.round(fee / lot.bid * 10_000) / 10_000,
      buyer_premium_source: `${cited}: contract_price`, buyer_premium_confidence: "observed" }) };
}

/** Reads the sales with a lot that is due, the latest first, and writes what the house says until the deadline; the next run goes on. */
export async function settlePurplewave(
  db: any, // deno-lint-ignore-line no-explicit-any
  deadline: number,
  { now = Date.now(), fetcher = fetch, keep = retainFetchedCapture, write = writeRecord } = {},
) {
  const out = { due: 0, sold: 0, not_sold: 0, waiting: 0, ended: 0, not_published: [] as string[], errors: [] as string[] };
  const { data, error } = await db.from("vehicle_events")
    .select("vehicle_id, source_listing_id, source_url, closes:metadata->>auction_end_date, asked:metadata->purplewave_result->>read_at")
    .eq("source_platform", PURPLEWAVE).eq("event_status", "active").is("duplicate_of_event_id", null)
    .lt("metadata->>auction_end_date", new Date(now - HOUR).toISOString())
    .order("source_listing_id", { ascending: false }).limit(1000);
  if (error) throw new Error(`closed lots: ${error.message}`);
  const sales = salesDue(data ?? [], now), run = `${WRITER}:${new Date(now).toISOString().slice(0, 10)}:${crypto.randomUUID()}`;
  out.due = sales.reduce((n, [, records]) => n + records.length, 0);

  for (const [sale, due] of sales) {
    if (Date.now() >= deadline) break;
    try {
      const list = await readPurplewaveResults(sale, fetcher), lots = new Map(list.lots.map((lot) => [lot.key, lot]));
      if (list.unread.length) out.errors.push(`sale ${sale}: ${list.unread.length} results not readable: ${list.unread.slice(0, 5).join(", ")}`);
      if (list.cut) out.errors.push(`sale ${sale}: more results than one answer holds`);
      const published = lots.size + list.unread.length > 0;
      if (!published) out.not_published.push(sale);
      const records = published ? due : due.filter((r) => turnsPast(r.closes, now) === TURNS.length);
      if (!records.length) continue;

      const said = records.flatMap((r) => lots.get(r.source_listing_id) ?? []);
      const capture = await keep(db, { platform: PURPLEWAVE, url: purplewaveResultsUrl(sale), httpStatus: 200, fetchedAt: list.readAt,
        html: JSON.stringify({ read_at: list.readAt, sale, lots_of_sale: lots.size, unread: list.unread,
          not_listed: records.map((r) => r.source_listing_id).filter((key) => !lots.has(key)),
          lots: said.map((lot) => Object.fromEntries(RESULT_STATE.map((k) => [k, lot.raw[k] ?? null]))) }),
        metadata: { producer: "sync-live-auctions", capture_kind: "sale_results", sale, lots: said.length, lots_of_sale: lots.size } });
      if ("reason" in capture) { out.errors.push(`sale ${sale}: results not kept: ${capture.reason}`); continue; }

      const read = { at: list.readAt, snapshot: capture.snapshot_id, run };
      for (let i = 0; i < records.length && Date.now() < deadline; i += 4) {
        await Promise.all(records.slice(i, i + 4).map(async (record) => {
          const row = purplewaveResultRow(record, lots.get(record.source_listing_id) ?? null, read);
          const done = await write(db, row, { runId: run, sourceObservedAt: list.readAt, compactMetadataCas: true });
          if (done.action !== "updated" && done.action !== "updated_clock_locked") {
            out.errors.push(`${record.source_listing_id}: ${done.action === "skipped" ? done.reason : done.action === "error" ? done.error : done.action}`.slice(0, 200));
          } else out[({ sold: "sold", unsold: "not_sold", ended: "ended" } as const)[row.event_status as "sold" | "unsold" | "ended"] ?? "waiting"]++;
        }));
      }
    } catch (e: unknown) { // one sale's failure costs the others nothing
      out.errors.push(`sale ${sale}: ${e instanceof Error ? e.message : String(e)}`.slice(0, 200));
    }
  }
  const { errors, ...counts } = out;
  if (out.due) console.log(`[sync-live-auctions] Purple Wave results: ${JSON.stringify(counts)}, ${errors.length} errors`);
  return { ...counts, failed: errors.length, errors: errors.slice(0, 5) };
}
