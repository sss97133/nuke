/**
 * The sold amount of one vehicle for readers that start from its raw row (the public API, the page's embedded data and
 * its crawler text). It is the answer of vehicle_price_facts, the reader the page header uses. vehicles.sale_price is
 * never given out as it stands: it can be a bid, an unproven sale or an amount marked untrusted.
 */
type J = Record<string, unknown>;

export type SoldAnswer = {
  /** US dollars; null when the reader gives no sold amount. */
  amount: number | null;
  on: string | null;
  platform: string | null;
  /** What was paid, when a sold event says the sale was in another currency; `amount` is then its dollars, if known. */
  native: { amount: number; currency: string } | null;
  /** Amounts the reader refuses for this vehicle: a sold event with one of these is not shown either. */
  refused: number[];
};

const positive = (x: unknown): number | null => {
  const n = typeof x === 'number' || (typeof x === 'string' && x.trim()) ? Number(x) : NaN;
  return Number.isFinite(n) && n > 0 ? n : null;
};
const text = (x: unknown): string | null => (typeof x === 'string' && x ? x : null);
export const sameAmount = (a: number, b: number) => Math.abs(a - b) < 1;

/**
 * facts: what rpc/vehicle_price_facts returned. trust: the vehicle's vehicle_sale_price_trust row, where the caller has it.
 * sold: its sold events. vehicles.sale_price carries no currency of its own, so where nobody stored its dollars the reader
 * answers the foreign amount as if it were dollars; the event of that sale says which currency it was.
 * Null when facts is not an answer: the caller then shows no price at all.
 */
export function soldAnswer(row: J, facts: unknown, trust: unknown = null, sold: unknown = null): SoldAnswer | null {
  if (!Array.isArray(facts)) return null;
  const fact = (facts.find((f) => f && typeof f === 'object' && (f as J).vehicle_id === row.id) ?? {}) as J;
  const raw = positive(row.sale_price);
  const t = (Array.isArray(trust) ? trust[0] : trust) as J | null | undefined;
  const marked = positive(t?.sale_price);
  const refused = raw != null && (
    (t?.untrusted === true && marked != null && sameAmount(marked, raw))
    // On a car the reader calls sold it takes sale_price first, so another origin means it refused this one.
    || (fact.outcome === 'sold' && fact.sold_amount_from !== 'sale_price')) ? [raw] : [];
  const said = positive(fact.sold_amount);
  // The reader falls back to older price columns, which can repeat the amount it has just refused.
  let amount = said != null && refused.some((r) => sameAmount(r, said)) ? null : said;
  let native: SoldAnswer['native'] = null;
  // Safety net: converting a sale abroad is the job of vehicle_price_facts. Once it does, only the naming below still acts.
  if (amount != null && raw != null && fact.sold_amount_from === 'sale_price') {
    const sameSale = (Array.isArray(sold) ? sold as J[] : []).filter((e) => sameAmount(positive(e.final_price) ?? 0, raw));
    // An event in dollars, or one that does not say, leaves the reader's answer as it is.
    const foreign = sameSale.every((e) => (text(e.currency_code) ?? 'USD').toUpperCase() !== 'USD') ? sameSale[0] : undefined;
    if (foreign) {
      native = { amount: raw, currency: String(foreign.currency_code).toUpperCase() };
      const fx = positive(foreign.fx_to_usd);
      if (sameAmount(amount, raw)) amount = fx != null ? Math.round(raw * fx) : null;
    }
  }
  return { amount, native, on: text(fact.sold_on)?.slice(0, 10) ?? null, platform: text(fact.platform), refused };
}

/**
 * The vehicle row as given out: the same fields, with sale_price as the reader answers it (null when it could not be read).
 * It is US dollars here, while the column vehicles.sale_price holds the amount in the currency of the sale: never pair this
 * one with a currency code from the row or its events. The events and the mark read beside the row are left out.
 */
export function withSoldAnswer<T extends J>(row: T, answer: SoldAnswer | null): T {
  const { sold: _sold, trust: _trust, ...given } = row as J;
  return { ...given, sale_price: answer?.amount ?? null } as unknown as T;
}

/** What soldAnswer needs beyond the row, read with it: the select part and the filters of the sold events. */
export const SOLD_CONTEXT = {
  select: 'sold:vehicle_events!vehicle_events_vehicle_id_fkey(final_price,currency_code,fx_to_usd),trust:vehicle_sale_price_trust(sale_price,untrusted)',
  filter: 'sold.event_status=eq.sold&sold.final_price=gt.0&sold.order=sold_at.desc.nullslast&sold.limit=20',
};
