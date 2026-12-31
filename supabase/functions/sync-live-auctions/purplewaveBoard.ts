/**
 * Purple Wave's open vehicle lots, for the live board and the monitored_auctions schedule. The house's public list answers with
 * every open lot of its passenger-vehicle category in one request: bid, bid count, what the next bid has to be, and the close.
 * The cars come from the feed (poll-listing-feeds/purplewave.ts); a lot without one goes on the schedule only.
 */
import { retainFetchedCapture } from "../_shared/archiveFetch.ts";
import { purplewaveBidding, purplewaveCarLink, purplewaveListUrl, type PurplewaveLot, readPurplewaveList } from "../poll-listing-feeds/purplewave.ts";

export const PURPLEWAVE = "purplewave";
/** The house opens a sale for bids about six weeks before it closes (41 days on 2026-12-31). */
export const PURPLEWAVE_DAYS_AHEAD = 60;
/** What a bid moves, as the house writes it. Its bidders are numbers, the same person's on every lot. */
const BID_STATE = ["auction", "item", "current_bid", "next_bid", "bid_count", "winning_bidder", "winning_bid_time", "unique_bidders",
  "endtime", "extended", "closed", "auction_closed"];

/** The board lot sync-live-auctions stores (its LiveAuction). */
export interface PurplewaveAuction {
  url: string; title: string; platform: string; auction_end_date: string; current_bid: number | null; bid_count: number;
  currency: string; no_reserve: boolean; reserve_met: null; year: number | null; make: string | null; model: string | null;
  thumbnail_url: string | null; external_id: string; schedule_only: boolean; raw_data: Record<string, unknown>;
}
type Db = { from: (table: string) => any }; // deno-lint-ignore-line no-explicit-any
type Read = { auctions: PurplewaveAuction[]; error: string | null; state?: string; truncated?: boolean; still_open?: string[] };

/** vehicles.high_bid holds whole dollars; a few small lots stand at 12.50. */
const wholeBid = (lot: PurplewaveLot) => lot.count > 0 ? Math.floor(lot.bid) : null;

/** Rows of one table for many lots, a hundred values to a request line. */
async function rowsFor(db: Db, table: string, columns: string, column: string, values: string[], narrow: (q: any) => any = (q) => q) { // deno-lint-ignore-line no-explicit-any
  const rows: Record<string, any>[] = []; // deno-lint-ignore-line no-explicit-any
  for (let i = 0; i < values.length; i += 100) {
    const { data, error } = await narrow(db.from(table).select(columns)).in(column, values.slice(i, i + 100));
    if (error) throw new Error(`${table}: ${error.message}`);
    rows.push(...(data ?? []));
  }
  return rows;
}

/**
 * The open record (vehicle_events) of a lot, brought to the bid, count and close the house states; null when it already says so,
 * and for a record that is a merged-away double or whose car is in doubt.
 */
export function purplewaveRecordPatch(record: Record<string, any>, lot: PurplewaveLot, snapshot: string | null): Record<string, unknown> | null { // deno-lint-ignore-line no-explicit-any
  if (record.duplicate_of_event_id || record.identity_check === "mismatch") return null;
  const bid = lot.count > 0 ? lot.bid : null, stored = record.current_price == null ? null : Number(record.current_price);
  if (stored === bid && record.bid_count === lot.count && record.metadata?.auction_end_date === lot.end) return null;
  if (Date.parse(record.metadata?.source_observed_at ?? "") >= Date.parse(lot.readAt)) return null;
  return { current_price: bid, high_bid: bid, bid_count: lot.count, updated_at: lot.readAt,
    metadata: { ...(record.metadata ?? {}), source_observed_at: lot.readAt, auction_end_date: lot.end, latest_bid_at: lot.bidAt,
      ...(snapshot ? { board_snapshot_id: snapshot } : {}) } };
}

export async function syncPurplewave(supabase: Db, deadline: number, fetcher: typeof fetch = fetch, keep: typeof retainFetchedCapture = retainFetchedCapture): Promise<Read> {
  try {
    const list = await readPurplewaveList(fetcher, AbortSignal.timeout(20_000));
    const open = list.lots.filter((lot) => !lot.closed), keys = open.map((lot) => lot.key);
    const source = await supabase.from("live_auction_sources").select("id").eq("slug", PURPLEWAVE).single();
    if (source.error || !source.data) throw new Error(`no ${PURPLEWAVE} row in live_auction_sources: ${source.error?.message ?? "none"}`);

    const cars = new Set((await rowsFor(supabase, "vehicles", "listing_url", "listing_url", keys.map(purplewaveCarLink), (q) => q.is("deleted_at", null)))
      .map((v) => v.listing_url));
    const auctions = open.map((lot): PurplewaveAuction => ({
      url: purplewaveCarLink(lot.key), title: lot.name ?? lot.title, platform: PURPLEWAVE, auction_end_date: lot.end,
      current_bid: wholeBid(lot), bid_count: lot.count, currency: "USD", no_reserve: lot.noReserve, reserve_met: null,
      year: lot.year || null, make: lot.make, model: lot.model, thumbnail_url: lot.image, external_id: lot.key,
      // the upsert inserts a lot whose link no car holds, and the feed may match its VIN to a car we have: never write a twin
      schedule_only: !cars.has(purplewaveCarLink(lot.key)),
      raw_data: { source: "purplewave_public_list", purplewave_observed_at: lot.readAt, ...purplewaveBidding(lot) },
    }));

    // Keep what moved since the last read, then bring the lots' own records to it. A failure here is told in the state and tried
    // again on the next read; it never makes the read of the house incomplete.
    const failed: string[] = [];
    let kept = 0, records = 0;
    try {
      const last = new Map((await rowsFor(supabase, "monitored_auctions", "external_auction_id, current_bid_cents, bid_count, auction_end_time",
        "external_auction_id", keys, (q) => q.eq("source_id", source.data.id))).map((r) => [r.external_auction_id, r]));
      const moved = open.filter((lot) => {
        const was = last.get(lot.key), bid = wholeBid(lot);
        return !was || (was.current_bid_cents == null ? null : Number(was.current_bid_cents)) !== (bid === null ? null : bid * 100)
          || was.bid_count !== lot.count || Date.parse(was.auction_end_time ?? "") !== Date.parse(lot.end);
      });
      let snapshot: string | null = null;
      if (moved.length) {
        const capture = await keep(supabase, { platform: PURPLEWAVE, url: purplewaveListUrl(), httpStatus: 200, fetchedAt: list.readAt,
          html: JSON.stringify({ read_at: list.readAt, lots: moved.map((lot) => Object.fromEntries(BID_STATE.map((k) => [k, lot.raw[k] ?? null]))) }),
          metadata: { producer: "sync-live-auctions", capture_kind: "changed_bid_states", lots: moved.length, open_lots: open.length } });
        if ("reason" in capture) failed.push(`changed bids not kept: ${capture.reason}`);
        else { snapshot = capture.snapshot_id; kept = moved.length; }
      }
      const byKey = new Map(open.map((lot) => [lot.key, lot]));
      const stale = (await rowsFor(supabase, "vehicle_events", "id, source_listing_id, current_price, bid_count, duplicate_of_event_id, identity_check, metadata, updated_at", "source_listing_id", keys,
        (q) => q.eq("source_platform", PURPLEWAVE).eq("event_status", "active").is("sold_at", null).is("final_price", null)))
        .flatMap((record) => {
          const patch = purplewaveRecordPatch(record, byKey.get(record.source_listing_id)!, snapshot);
          return patch ? [{ record, patch }] : [];
        });
      for (let i = 0; i < stale.length && Date.now() < deadline; i += 8) {
        await Promise.all(stale.slice(i, i + 8).map(async ({ record, patch }) => {
          // a result that lands between the read and this write wins: the row must still be the open one that was read
          const write = supabase.from("vehicle_events").update(patch).eq("id", record.id).eq("event_status", "active").is("sold_at", null).is("final_price", null);
          const saved = await (record.updated_at == null ? write.is("updated_at", null) : write.eq("updated_at", record.updated_at)).select("id");
          if (saved.error) failed.push(`record ${record.id}: ${saved.error.message}`);
          else records += saved.data?.length ?? 0; // changed meanwhile: the next read tries again
        }));
      }
    } catch (e: unknown) {
      failed.push(e instanceof Error ? e.message : String(e));
    }
    console.log(`[sync-live-auctions] Purple Wave: ${open.length} open lots, ${cars.size} with a car, ${kept} moved, ${records} records updated, ${list.unread.length} not readable`);

    // An unreadable lot is still on the house's list: it is named, counts as open, and holds nothing up. Many of them mean the
    // list changed its shape, and then this is not a whole read.
    const cut = list.cut ? "the list is cut at its first thousand lots" : list.unread.length > 0.1 * (list.lots.length + list.unread.length) ? "too many lots not readable" : null;
    const state = [cut && `incomplete: ${cut}`,
      list.unread.length && `${list.unread.length} lots not readable: ${list.unread.slice(0, 5).join(", ")}`,
      failed.length && `${failed.length} writes failed: ${failed[0]}`].filter(Boolean).join("; ");
    if (failed.length) console.warn(`[sync-live-auctions] Purple Wave: ${failed.slice(0, 3).join("; ")}`);
    return { auctions, error: null, truncated: cut !== null, still_open: list.unread.map(purplewaveCarLink), ...(state ? { state } : {}) };
  } catch (e: unknown) {
    return { auctions: [], error: `Purple Wave sync failed: ${e instanceof Error ? e.message : String(e)}` };
  }
}
