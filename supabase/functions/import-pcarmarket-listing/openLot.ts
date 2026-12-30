/** What the live board (sync-live-auctions, every five minutes) owns on an open lot: a page read never writes over it. */
const BOARD_OWNED = ['sale_price', 'high_bid', 'bid_count', 'sale_date', 'auction_end_date', 'auction_outcome'];

/**
 * The page's fields for a lot the board shows as open: what the page states, and nothing it left out. The board's own fields
 * and origin_metadata keys (bid_count, last_sync, currency, no_reserve) stay; a null on the page is not a correction.
 */
export function openLotFields(fields: Record<string, unknown>, held: Record<string, unknown> | null | undefined): Record<string, unknown> {
  const stated = (o: Record<string, unknown>) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== null && v !== undefined));
  const out = stated(fields);
  for (const k of BOARD_OWNED) delete out[k];
  const { sold_status: _sold, ...page } = stated((fields.origin_metadata ?? {}) as Record<string, unknown>);   // an open lot is neither
  out.origin_metadata = { ...page, ...(held ?? {}) };
  return out;
}
