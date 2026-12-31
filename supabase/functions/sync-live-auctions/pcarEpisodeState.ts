import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";
import { episodeFailureMessage } from "./batEpisodeState.ts";

export type PcarBoardLot = { url: string; current_bid: number | null; bid_count: number | null; currency?: string | null;
  auction_end_date: string | null; raw_data: Record<string, unknown> };

/**
 * The board's standing bid for a lot's own open episode, or null when there is nothing to write. The board names the lot by address.
 * vehicles.high_bid is never the source: on 2026-12-31 three of the ten open lots whose car had one carried an earlier lot's
 * (79,250 on a lot at 10,000). A board without a bid empties nothing, and an episode with a result is left alone.
 */
export function pcarEpisodePatch(event: any, lot: PcarBoardLot, now = Date.now()): Record<string, unknown> | null {
  if (event.source_platform !== "pcarmarket" || event.event_status !== "active" || event.event_type !== "auction"
    || event.sold_at || event.final_price != null || event.duplicate_of_event_id || event.identity_check === "mismatch"
    || !(Date.parse(event.ended_at ?? "") > now) || !(Date.parse(lot.auction_end_date ?? "") > now)
    || normalizeListingUrlKey(event.source_url) !== normalizeListingUrlKey(lot.url)) return null;
  if (typeof lot.current_bid !== "number" || !Number.isFinite(lot.current_bid) || lot.current_bid <= 0 || !/^[A-Z]{3}$/.test(lot.currency ?? "")) return null;
  const readAt = String(lot.raw_data.synced_at ?? ""), read = Date.parse(readAt);
  if (!Number.isFinite(read) || Date.parse(event.metadata?.source_observed_at ?? "") >= read) return null;
  // Both columns: vehicle_work_now_read shows high_bid first, search reads current_price.
  if (Number(event.current_price) === lot.current_bid && Number(event.high_bid) === lot.current_bid && event.currency_code === lot.currency
    && (lot.bid_count == null || event.bid_count === lot.bid_count)) return null;
  return { current_price: lot.current_bid, high_bid: lot.current_bid, ...(lot.bid_count == null ? {} : { bid_count: lot.bid_count }),
    currency_code: lot.currency, currency_source: "pcarmarket live board: item record", updated_at: readAt,
    metadata: { ...(event.metadata ?? {}), source_observed_at: readAt, board_item_id: lot.raw_data.basta_item_id ?? null } };
}

/** One bounded read of the open episodes, then one write for each whose bid moved. No page is fetched. */
export async function projectPcarBids(db: any, lots: PcarBoardLot[], deadline: number) {
  const out = { lots: lots.length, updated: 0, unchanged: 0, no_bid: 0, no_currency: 0, no_event: 0, ambiguous: 0, deferred: 0, errors: [] as string[] };
  if (!lots.length) return out;
  try {
    await project(db, lots, deadline, out);
  } catch (e) { out.errors.push(episodeFailureMessage(e)); }   // the bids never cost the board its sync
  return out;
}

async function project(db: any, lots: PcarBoardLot[], deadline: number, out: Record<string, any>) {
  const { data, error } = await db.from("vehicle_events")
    .select("id,source_platform,source_url,event_type,event_status,current_price,high_bid,bid_count,currency_code,ended_at,sold_at,final_price,duplicate_of_event_id,identity_check,metadata,updated_at")
    .eq("source_platform", "pcarmarket").eq("event_status", "active").gt("ended_at", new Date().toISOString()).limit(500);
  if (error) { out.errors.push(`open episodes: ${episodeFailureMessage(error)}`); return; }
  const byKey = new Map<string | null, any[]>();
  for (const e of data ?? []) { const k = normalizeListingUrlKey(e.source_url); byKey.set(k, [...(byKey.get(k) ?? []), e]); }
  for (const lot of lots) {
    const events = byKey.get(normalizeListingUrlKey(lot.url)) ?? [];
    if (!events.length) { out.no_event++; continue; }
    if (events.length > 1) { out.ambiguous++; continue; }
    if (!lot.current_bid) { out.no_bid++; continue; }
    if (!lot.currency) { out.no_currency++; continue; }
    const patch = pcarEpisodePatch(events[0], lot);
    if (!patch) { out.unchanged++; continue; }
    if (Date.now() >= deadline) { out.deferred++; continue; }
    // A result that lands between the read and this write wins: the row must still be the open one that was read.
    let write = db.from("vehicle_events").update(patch).eq("id", events[0].id).eq("event_status", "active").is("sold_at", null).is("final_price", null);
    write = events[0].updated_at == null ? write.is("updated_at", null) : write.eq("updated_at", events[0].updated_at);
    const saved = await write.select("id");
    if (saved.error) out.errors.push(`${events[0].id}: ${episodeFailureMessage(saved.error)}`);
    else if (saved.data?.length !== 1) out.deferred++;   // changed meanwhile: the next read, five minutes on, tries again
    else out.updated++;
  }
}
