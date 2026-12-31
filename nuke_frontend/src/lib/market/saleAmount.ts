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

export type SaleAmount = {
  /** 'sold': the row says so. 'asking': the same number as the ask. null: recorded, but nothing says what it is. */
  kind: 'sold' | 'asking' | null;
  amount: number;
};

export function saleAmount(v: Row | null | undefined): SaleAmount | null {
  const sale = amount(v?.sale_price);
  if (sale === null) return null;
  if (rowSaysSold(v)) return { kind: 'sold', amount: sale };
  const ask = amount(v?.asking_price);
  return { kind: ask !== null && Math.abs(ask - sale) <= 1 ? 'asking' : null, amount: sale };
}

/** The row with an ask taken out of `sale_price`, for pages that sort vehicles into sold and for sale by that field. */
export function withoutAskAsSale<T extends Row>(v: T): T {
  return saleAmount(v)?.kind === 'asking' ? { ...v, sale_price: null } : v;
}
