/** What the live board (sync-live-auctions, every five minutes) owns on an open lot: a page read never writes over it. */
const BOARD_OWNED = ['sale_price', 'high_bid', 'bid_count', 'sale_date', 'auction_end_date', 'auction_outcome'];

/**
 * After a missed reserve PCarMarket moves the lot to /marketplace/ with a "Buy now price" and drops the result and the close.
 * That page is an offer, never a live auction. An open lot's own address stays /auction/; /results/ states the result.
 * A page with no Car Details block states none either.
 */
export const resultNotStated = (l: { carDetails?: boolean; pageUrl?: string; auctionLive?: boolean; auctionOutcome?: unknown; auctionEndDate?: string }) =>
  (!l.carDetails || /\/marketplace\//.test(l.pageUrl ?? '')) && !l.auctionLive && !l.auctionOutcome && !l.auctionEndDate;

/**
 * The page's fields for a lot the board shows as open: what the page states, and nothing it left out. The board's own fields
 * and origin_metadata keys (bid_count, last_sync, currency, no_reserve) stay; a null on the page is not a correction.
 * A lot the board has ended owns nothing (owned = []): a page that states no result still must not blank its bid and close.
 */
export function openLotFields(fields: Record<string, unknown>, held: Record<string, unknown> | null | undefined, owned = BOARD_OWNED): Record<string, unknown> {
  const stated = (o: Record<string, unknown>) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== null && v !== undefined));
  const out = stated(fields);
  for (const k of owned) delete out[k];
  const { sold_status: _sold, ...page } = stated((fields.origin_metadata ?? {}) as Record<string, unknown>);   // an open lot is neither
  out.origin_metadata = { ...page, ...(held ?? {}) };
  return out;
}
