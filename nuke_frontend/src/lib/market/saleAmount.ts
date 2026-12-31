/**
 * What a vehicle row's `sale_price` is. The amount alone proves nothing: until 2026-09-27 classified imports stored the
 * asking price there, and live lots stored the bid. Only a sold status, outcome or event makes it a sale
 * (public.vehicle_sale_basis is the same rule in the database). Every card that prints SOLD asks this file.
 */
type Row = Record<string, any>;

const amount = (val: unknown): number | null => {
  const n = typeof val === 'number' ? val : typeof val === 'string' ? Number(val.replace(/[^0-9.]/g, '')) : NaN;
  return Number.isFinite(n) && n > 0 ? n : null;
};
const word = (val: unknown) => String(val ?? '').toLowerCase();

export function rowSaysSold(v: Row | null | undefined): boolean {
  if (!v) return false;
  if (word(v.sale_status) === 'sold' || word(v.auction_outcome) === 'sold') return true;
  if (v.sale_confirmed === true) return true; // universal-search found the house's sale marker or a sold event at this price
  const event = v.vehicle_events?.[0] ?? v.external_listings?.[0];
  return word(event?.event_status || event?.listing_status) === 'sold' && Boolean(event.final_price || event.sold_at);
}

/** The word for a car whose last lot did not sell. Its number is that lot's high bid, never sale_price. universal-search
 *  sends the word from the car page's own price reader; a plain vehicles row is read by its outcome. */
export function unsoldLotWord(v: Row | null | undefined): 'RESERVE NOT MET' | 'NOT SOLD' | null {
  if (v?.lot_result) return v.lot_result;
  if (!v || rowSaysSold(v)) return null;
  const outcome = word(v.auction_outcome);
  return outcome === 'reserve_not_met' ? 'RESERVE NOT MET' : outcome === 'no_sale' ? 'NOT SOLD' : null;
}

const CLASSIFIEDS = /facebook|craigslist|ebay|autotrader|oldcaronline|classiccars\.?-?com|classic-?driver|jamesedition|\bksl\b/i;

/** Something on the row offers the car: the flag, the status, or a classified as its source. `available` is only the
 *  default status, and an auction house's import can store its result as the ask too (Broad Arrow, 77 cars). */
function rowOffers(v: Row): boolean {
  return v.is_for_sale === true || word(v.sale_status) === 'for_sale'
    || CLASSIFIEDS.test([v.discovery_source, v.platform_source, v.source, v.discovery_url, v.listing_url].join(' '));
}

const same = (a: number | null, b: number) => a !== null && Math.abs(a - b) <= 1;

export type SaleAmount = {
  /** 'sold': the row says so. 'asking': equal to the ask of a car the row offers. null: nothing says what it is. */
  kind: 'sold' | 'asking' | null;
  amount: number;
};

export function saleAmount(v: Row | null | undefined): SaleAmount | null {
  const sale = amount(v?.sale_price);
  if (sale === null) return null;
  if (rowSaysSold(v)) return { kind: 'sold', amount: sale };
  return { kind: same(amount(v?.asking_price), sale) && rowOffers(v!) ? 'asking' : null, amount: sale };
}

/** The ask a card may print as one. An ask equal to a sale_price nothing explains is not: it may be the hammer price. */
export function askAmount(v: Row | null | undefined): number | null {
  const ask = amount(v?.asking_price);
  const recorded = saleAmount(v);
  return recorded?.kind === null && same(ask, recorded.amount) ? null : ask;
}

/** The row with an ask taken out of `sale_price`, for pages that sort vehicles into sold and for sale by that field. */
export function withoutAskAsSale<T extends Row>(v: T): T {
  return saleAmount(v)?.kind === 'asking' ? { ...v, sale_price: null } : v;
}
