// What a car whose stored result says "did not sell" may show. The word and the number come from vehicle_price_facts,
// the reader behind the car page's header, never from vehicles.sale_price, which can hold an earlier sale or a bid.
// The car's row can be older than its lots, so a lot recorded as sold after the unsold one is shown instead, with its day.
export interface PriceFact {
  vehicle_id: string; price_kind: string | null; price_amount: number | string | null; price_live: boolean | null;
  sold_amount: number | string | null; sold_on: string | null; bid_amount: number | string | null; bid_on: string | null;
}
export interface PastLot {
  vehicle_id: string; event_type: string | null; event_status: string | null; sale_outcome: string | null; final_price: number | string | null; current_price: number | string | null;
  currency_code: string | null; duplicate_of_event_id: string | null; identity_check: string | null; source_suspect: string[] | null; sale_truth_role: string | null;
}
export interface CarRow { sale_status?: string | null; auction_outcome?: string | null }
/** A sale after the unsold lot. `on` is null unless the source names the day of the sale. */
export interface LaterSale { price: number; on: string | null; currency?: string }

const UNSOLD = ['not_sold', 'unsold', 'bid_to', 'reserve_not_met', 'no_sale'];
const money = (v: unknown): number | undefined => (v != null && Number(v) > 0 ? Number(v) : undefined);
const day = (v: string | null): string => String(v ?? '').slice(0, 10);
const currency = (e?: PastLot): string => (/^[A-Z]{3}$/.test(e?.currency_code ?? '') ? e!.currency_code! : 'USD');

/** The row's own words say its last lot ended without a sale. An open lot is liveBid.ts's. */
export const saysUnsold = (r: CarRow): boolean => r.sale_status !== 'auction_live'
  && [r.sale_status, r.auction_outcome].some((w) => UNSOLD.includes(String(w)));

/** One definition of sold for a lot, the same as the car page's: sale_outcome decides, event_status only where it is empty. */
export const lotOutcome = (e: Pick<PastLot, 'sale_outcome' | 'event_status'>): string | null => e.sale_outcome ?? e.event_status;
const usable = (events: PastLot[]): PastLot[] => events.filter((e) => e.event_type === 'auction' && !e.duplicate_of_event_id
  && e.identity_check !== 'mismatch' && !e.source_suspect?.length && e.sale_truth_role !== 'duplicate' && e.sale_truth_role !== 'ask');

/** A row of vehicle_later_sales, the rule the car page's header uses too: public, not a duplicate, trusted, at another address. */
export const asLaterSale = (r?: { amount: number | string | null; currency_code: string | null; sold_on: string | null }): LaterSale | undefined =>
  (r && money(r.amount) ? { price: money(r.amount)!, on: r.sold_on, currency: r.currency_code ?? undefined } : undefined);

/** The metadata to lay over an unsold car's row. Without a fact (a failed read) the word stands alone. */
export function lotResult(row: CarRow, fact: PriceFact | undefined, events: PastLot[], later?: LaterSale): Record<string, unknown> {
  const lots = usable(events);
  const sold = (price: number, on: string | null, unit?: string) =>
    ({ sale_price: price, sold_on: on ?? undefined, currency: unit, sale_status: 'sold', auction_outcome: 'sold', sale_confirmed: true });
  // A price whose currency nobody recorded is not printed as dollars: the card says SOLD, with the day when it is known.
  if (later) return { ...sold(later.price, later.on, later.currency), ...(!later.currency && { sale_price: undefined }) };
  if (fact?.price_kind === 'sold' && money(fact.sold_amount) && fact.sold_on) {
    return sold(money(fact.sold_amount)!, day(fact.sold_on), currency(lots.find((e) => lotOutcome(e) === 'sold' && money(e.final_price) === money(fact.sold_amount))));
  }
  const unsold = { sale_price: undefined, sale_confirmed: undefined, sale_status: row.sale_status === 'sold' ? 'not_sold' : row.sale_status ?? undefined,
    auction_outcome: row.auction_outcome === 'sold' ? undefined : row.auction_outcome ?? undefined };
  // The car is offered again: the header prints the ask. An ask whose ad is no longer up (price_live false) is not an offer, and the lot's
  // own result stands.
  if (fact?.price_kind === 'ask' && fact.price_live !== false && money(fact.price_amount)) return { ...unsold, auction_outcome: undefined, asking_price: money(fact.price_amount), for_sale: true };
  const bid = fact?.price_kind === 'bid' && fact.price_live ? undefined : money(fact?.bid_amount);
  return { ...unsold, lot_result: row.auction_outcome === 'reserve_not_met' ? 'RESERVE NOT MET' : 'NOT SOLD',
    ...(bid && { high_bid: bid, currency: currency(lots.find((e) => money(e.current_price) === bid)) }) };
}
