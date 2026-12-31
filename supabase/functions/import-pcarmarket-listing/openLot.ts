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

const CAR_FACTS = ['trim', 'mileage', 'description', 'color', 'interior_color', 'engine_type', 'transmission'];
const lotSlug = (u?: string | null) => /\/(?:auction|results|marketplace)\/([^/?#]+)/.exec(u ?? '')?.[1]?.toLowerCase();

/**
 * The page's fields for a lot with a stated result. A field the page leaves out is not an answer: the car keeps what it has,
 * and for the same lot so do its bid and close, and the board's origin_metadata keys. Another lot's bid and close do go.
 * sale_price and sale_date stay as given: with a stated "not sold" their null is the answer (vehicles_guard_sale_fields judges it).
 */
export function settledLotFields(fields: Record<string, unknown>, held: { listing_url?: string | null; discovery_url?: string | null; origin_metadata?: Record<string, unknown> | null } | null, url: string): Record<string, unknown> {
  const sameLot = !held || !!lotSlug(url) && [held?.listing_url, held?.discovery_url].some((u) => lotSlug(u) === lotSlug(url));
  const stated = (o: Record<string, unknown>, keep: (k: string) => boolean) => Object.fromEntries(Object.entries(o).filter(([k, v]) => (v !== null && v !== undefined) || keep(k)));
  const out = stated(fields, (k) => sameLot ? k === 'sale_price' || k === 'sale_date' : !CAR_FACTS.includes(k));
  if (sameLot) out.origin_metadata = { ...(held?.origin_metadata ?? {}), ...stated((fields.origin_metadata ?? {}) as Record<string, unknown>, () => false) };
  if (!held) delete out.origin_metadata;   // no row was read: nothing is blanked, and there is nothing to add the page's keys to
  return out;
}
