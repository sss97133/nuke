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
 * Null when facts is not an answer: the caller then shows no price at all.
 */
export function soldAnswer(row: J, facts: unknown, trust: unknown = null): SoldAnswer | null {
  if (!Array.isArray(facts)) return null;
  const fact = (facts.find((f) => f && typeof f === 'object' && (f as J).vehicle_id === row.id) ?? {}) as J;
  const raw = positive(row.sale_price);
  const t = (Array.isArray(trust) ? trust[0] : trust) as J | null | undefined;
  const marked = positive(t?.sale_price);
  const refused = raw != null && (
    (t?.untrusted === true && marked != null && sameAmount(marked, raw))
    // On a car the reader calls sold it takes sale_price first, so another origin means it refused this one.
    || (fact.outcome === 'sold' && fact.sold_amount_from !== 'sale_price')) ? [raw] : [];
  const sold = positive(fact.sold_amount);
  // The reader falls back to older price columns, which can repeat the amount it has just refused.
  const amount = sold != null && refused.some((r) => sameAmount(r, sold)) ? null : sold;
  return { amount, on: text(fact.sold_on)?.slice(0, 10) ?? null, platform: text(fact.platform), refused };
}

/**
 * The vehicle row as given out: the same fields, with sale_price as the reader answers it (null when it could not be read).
 * It is US dollars here, while the column vehicles.sale_price holds the amount in the currency of the sale: never pair this
 * one with a currency code from the row or its events.
 */
export function withSoldAnswer<T extends J>(row: T, answer: SoldAnswer | null): T {
  return { ...row, sale_price: answer?.amount ?? null };
}
