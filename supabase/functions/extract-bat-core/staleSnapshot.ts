import { readOwnAuctionEnd, summarizeAuction } from "../_shared/batAuctionRecord.ts";

/**
 * A cached page that shows a running lot whose own end has passed is a pre-close capture, never the lot's result.
 *
 * 2026-11-25: bat-settlement-drain reads through this function with the snapshot preference on. The newest
 * listing_page_snapshots row of a closed lot was the one taken in its closing minute (closing reads retain terminal
 * pages elsewhere), so 22 of the 11-24 closes were re-read from a page with no result record: auction_events got
 * 'bid_to' or 'live', and preserve_bat_live_projection kept the old projection because the replayed clock was not
 * newer than the last stream frame. The caller then fetches the page directly.
 *
 * A reserve-not-met page is not final either while the seller and the high bidder can still agree a price: BaT gives
 * them 72 h (auction_source_post_auction_rules), and of 4,409 sales agreed after the close 99% were on the page within
 * 71 h. On 2026-12-30 every reserve-not-met lot that sold after our one settlement read was still recorded unsold, and
 * half of a 60-lot sample held a page captured before the sale, which a second read would have replayed.
 *
 * Returns the reason to skip the snapshot, or null to use it.
 */
export const DEAL_WINDOW_MS = 96 * 60 * 60 * 1000; // the 72 h rule and a day over

export function staleClosedSnapshot(html: string, nowMs: number, fetchedAt: string | null = null): string | null {
  const record = summarizeAuction(html);
  if (record.reserveNotMet && !record.sold && record.reserveNotMetAt) {
    const fetched = fetchedAt ? Date.parse(fetchedAt) : NaN;
    // no capture clock: cannot show the window had passed, so the page is read again
    if (!(fetched - Date.parse(record.reserveNotMetAt) >= DEAL_WINDOW_MS)) {
      return `snapshot shows reserve not met ${record.reserveNotMetAt}; captured before the post-auction deal window ended`;
    }
  }
  const end = readOwnAuctionEnd(html);
  const endMs = end.endsAt ? Date.parse(end.endsAt) : NaN;
  if (!Number.isFinite(endMs) || endMs > nowMs) return null;     // running, or no end of its own on the page
  if (record.sold || record.reserveNotMet) return null;         // the page already carries the result
  return `snapshot shows the lot running; its own end ${end.endsAt} has passed`;
}
