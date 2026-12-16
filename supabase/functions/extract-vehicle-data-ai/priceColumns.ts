/**
 * Which vehicles price column a generic AI extraction fills.
 *
 * This extractor reads an arbitrary page with a language model. A price on such a page is an ask. It goes
 * to vehicles.asking_price and nowhere else. This extractor never writes vehicles.sale_price: a sale is a
 * status proven by a source-specific path (the BaT, Mecum and Cars & Bids extractors, ingest-observation),
 * and a sold_price that a model reads off an arbitrary page is not that proof. The database holds the
 * same line: guard_vehicle_sale_price (migration 20260927170000) refuses a positive sale_price unless
 * sale_status or auction_outcome says sold. sold_price stays in the extraction and in its observation
 * for a later sale writer. It is accepted here only so the rule can say it is ignored.
 *
 * Coercion is strict. A price is a finite number above zero. Zero and negatives become null, because
 * zero is a missing price and not a free car. A string such as '28,500' is rejected to null, never
 * parsed. The extraction normalizer has already turned the model's prices into numbers, so a string
 * here means something upstream changed.
 */
export function listingPriceColumns(
  extraction: { price?: unknown; sold_price?: unknown },
): { asking_price: number | null; sale_price: null } {
  return { asking_price: askingPrice(extraction.price), sale_price: null };
}

function askingPrice(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null;
}

/**
 * The price and sale columns for an extraction whose amounts were sorted by kind (priceKinds.resolveListing).
 *
 * - asking_price: a real ask only.
 * - high_bid: the current or last bid on an auction. Never asking_price.
 * - sale_price: the price a sold listing states it sold for, and only with sale_status = 'sold' in the same
 *   write (guard_vehicle_sale_price refuses it otherwise). A sold page that states no price lands sold, with no price.
 * - sale_status / auction_outcome: set only when the page proves the state; a plain for-sale page leaves the column's default.
 * An estimate has no column on vehicles; it stays in the observation.
 */
export interface ListingStateColumns {
  asking_price: number | null
  sale_price: number | null
  high_bid: number | null
  sale_status?: 'sold' | 'auction_live' | 'ended'
  auction_outcome?: 'sold' | 'ended'
}

export function listingStateColumns(r: {
  state: string
  asking_price: number | null
  current_bid: number | null
  sold_price: number | null
}): ListingStateColumns {
  const pos = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : null)
  const cols: ListingStateColumns = { asking_price: pos(r.asking_price), sale_price: null, high_bid: pos(r.current_bid) }
  if (r.state === 'sold' || r.state === 'auction_ended_sold') {
    cols.sale_status = 'sold'
    cols.sale_price = pos(r.sold_price)
    if (r.state === 'auction_ended_sold') cols.auction_outcome = 'sold'
  } else if (r.state === 'auction_ended_unsold') {
    cols.sale_status = 'ended'
    cols.auction_outcome = 'ended'
  } else if (r.state === 'auction_live' || (r.state === 'unknown' && cols.high_bid)) {
    // 1.9: a current bid is kept only on an auction (priceKinds), so an unverified state with a current bid is a live
    // auction whose state quote the model did not prove (2026-12-16: ACC 9202c333, e47feb4c, 03e25a9d, 58488aed stayed
    // 'available' with a current bid).
    cols.sale_status = 'auction_live'
  }
  return cols
}

/**
 * What a re-extraction may correct on a vehicle that already exists.
 *
 * Gap-fill never overwrites, so a wrong value this extractor wrote itself could never be corrected by running it
 * again. These columns describe the listing's current state, and the extractor that wrote the row owns them:
 * - only a row whose extractor_version starts with 'extract-vehicle-data-ai:' is touched; another source's row is
 *   gap-filled and nothing more;
 * - a row written before 1.4 may hold a bid or an estimate in asking_price (the bug this fixes), so for those the
 *   verified ask replaces it, null included;
 * - sale_status, auction_outcome and sale_price move only on a row not yet sold. A recorded sale is never rewritten
 *   here (corrections go through correct_vehicle_sale_provenance_batch()).
 */
export function listingStateRefresh(
  row: Record<string, unknown>,
  cols: ListingStateColumns,
  version: string,
  opts: {
    /** The stored asking_price is this auction page's schema.org offer, which the page does not present as an ask. */
    storedAskIsAuctionOffer?: boolean
  } = {},
): Record<string, unknown> {
  const ours = typeof row.extractor_version === 'string' && row.extractor_version.startsWith('extract-vehicle-data-ai:')
  if (!ours) return {}
  const rowMinor = Number(String(row.extractor_version).split(':')[1])
  const legacy = !(rowMinor >= 1.4)
  const want: Record<string, unknown> = {}
  if (legacy) want.asking_price = cols.asking_price
  else if (cols.asking_price) want.asking_price = cols.asking_price
  // 1.6: a 1.5 row can hold an auction page's schema.org offer as its ask (ACC 1932 Ford coupe: ask 94,000, current bid
  // 35,000). When the page proves that, the re-run clears it, but only while the stored ask is still that offer.
  else if (opts.storedAskIsAuctionOffer && cols.asking_price === null && row.asking_price != null) want.asking_price = null
  if (cols.high_bid) want.high_bid = cols.high_bid
  const alreadySold = row.sale_status === 'sold' || row.auction_outcome === 'sold'
  if (!alreadySold) {
    if (cols.sale_status) want.sale_status = cols.sale_status
    if (cols.auction_outcome) want.auction_outcome = cols.auction_outcome
    if (cols.sale_status === 'sold' && cols.sale_price) want.sale_price = cols.sale_price
  }
  const out: Record<string, unknown> = {}
  for (const [k, v] of Object.entries(want)) {
    const cur = row[k]
    const same = v === null ? cur == null : cur != null && String(cur) === String(v)
    if (!same) out[k] = v
  }
  // vehicles.price is the legacy mixed column. The observation gap-fill used to copy this extractor's
  // price field onto it, and before 1.4 that field held whatever amount the model read, a current bid
  // included (dR LIVE Ram 1aa6e2a2 12,500 and 458 1a066618 800,000). On a row this extractor wrote, a price
  // that equals the row's bid while the page states no ask is that bid: clear it. A price that equals the
  // ask, or a recorded sale, is left alone.
  {
    const num = (v: unknown) => (v === null || v === undefined || v === '' ? null : Number(v))
    const price = num(row.price)
    const bid = num(row.high_bid) ?? cols.high_bid
    const sold = row.sale_status === 'sold' || row.auction_outcome === 'sold' || num(row.sale_price) !== null
    if (price !== null && price > 0 && bid !== null && price === bid && cols.asking_price === null && num(row.asking_price) === null && !sold) {
      out.price = null
    }
  }
  if (Object.keys(out).length > 0) out.extractor_version = version
  return out
}
