/**
 * The currency of a BaT lot, from what the lot's own page states. Pure, no I/O.
 *
 * Where the page states it (read 2026-12-30 on a USD, a GBP and three EUR lots: open, open without a bid, and sold):
 *   - its bid form, on every page: <th scope="row">Your Bid:</th> <td>EUR €<span …>
 *   - its auction record and bids: "Sold on 6/24/25 for EUR €10,000.00 to …", "EUR €9,900 bid placed by …"
 * Where it states it wrongly: the <title> ("sold for $10,000") and the JSON-LD ("priceCurrency":"USD","price":10000)
 * of that same EUR 10,000 sale. Neither is read here, and a bare "$" is not a statement.
 *
 * No statement, or statements that disagree, is null: the caller writes no currency, never a default.
 */
export interface BatPageMoney {
  currency: string | null;
  /** which statement, for vehicle_events.currency_source */
  source: string | null;
  /** the price in the sale record, whatever its currency (summarizeAuction reads dollar amounts only) */
  saleAmount: number | null;
}

const BID_FORM = />\s*Your Bid:\s*<\/th>\s*<td>\s*([A-Z]{3})\s*[$€£]/g;
// BaT's own wording only, from its start, so nothing a member typed can match.
const BID = /^([A-Z]{3}) ?[$€£] ?([0-9][0-9,]*)(?:\.\d+)? bid placed by/;
const RECORD = /^(?:Sold on \S+ for|Reserve not met on \S+ at) (?:([A-Z]{3}) ?)?[$€£] ?([0-9][0-9,]*)/i;

export function batPageMoney(html: string, comments: any[] | null): BatPageMoney {
  const said: { code: string; source: string }[] = [];
  for (const m of html.matchAll(BID_FORM)) said.push({ code: m[1], source: "bat lot page: bid form" });
  let saleAmount: number | null = null;
  for (const c of comments ?? []) {
    const type = String(c?.type ?? "");
    if (type !== "bat-bid" && type !== "bat-bid-reserve" && type !== "bat-rnm-accepted") continue;
    const text = String(c?.content ?? c?.comment ?? "").replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim();
    const m = text.match(type === "bat-bid" ? BID : RECORD);
    if (!m) continue;
    if (m[1]) said.push({ code: m[1].toUpperCase(), source: type === "bat-bid" ? "bat lot page: bid" : "bat lot page: auction record" });
    if (/^sold/i.test(text)) saleAmount = Number(m[2].replace(/,/g, "")) || null;
  }
  if (new Set(said.map((s) => s.code)).size !== 1) return { currency: null, source: null, saleAmount };
  const best = said.find((s) => s.source.endsWith("auction record")) ?? said[0];
  return { currency: best.code, source: best.source, saleAmount };
}

/** "$72,000", "EUR 72,000", or the bare number with the gap said. */
export function moneyText(amount: number, currency: string | null): string {
  const n = Math.round(amount).toLocaleString("en-US");
  if (currency === "USD") return "$" + n;
  return currency ? `${currency} ${n}` : `${n} (currency not stated)`;
}

/**
 * A car row's sale_price in another currency is written with that currency; vehicles_sale_currency_guard adds the dollars
 * (20261230235910), or keeps the amount off the row when no rate exists for its day. Without one it reads as dollars.
 */
export function stateSaleCurrency(row: Record<string, any>, currency: string | null): void {
  if (currency && currency !== "USD" && Number(row.sale_price) > 0) row.sale_price_currency = currency;
}

export type Corrections = Record<string, { value: string | null; expected?: string | null }>;

/**
 * A sale is one fact: when the corrections carry sale_price, its currency (USD included), day and status go in the same
 * correction, not in the plain update that follows. `held` is given when the car already holds the page's amount: then only a
 * different currency is corrected. False when a corrected price has no stated currency: nothing is assumed, the caller logs
 * the lot.
 */
export function correctSaleWhole(
  corrections: Corrections,
  update: Record<string, any>,
  currency: string | null,
  held?: { sale_price_currency?: string | null },
): boolean {
  if (!corrections.sale_price?.value) {
    if (!held) return true;
    delete update.sale_price_currency;
    const label = held.sale_price_currency ?? null;
    if (currency && currency !== (label ?? "USD").toUpperCase()) corrections.sale_price_currency = { value: currency, expected: label };
    return true;
  }
  for (const f of ["sale_date", "sale_status", "auction_outcome"]) {
    if (update[f] == null) continue;
    corrections[f] = { value: String(update[f]), expected: null }; // still here, so the car holds none
    delete update[f];
  }
  delete update.sale_price_currency;
  if (currency) corrections.sale_price_currency = { value: currency };
  return !!currency;
}

const SALE_FIELDS = ["sale_price", "sale_status", "auction_outcome", "reserve_status", "high_bid", "sale_date", "auction_end_date", "bat_buyer"];

/**
 * What a re-read lot corrects on a car that exists. `update` is what the importer wants to write; the sale fields the car
 * already holds leave it for `supersede`. The importer puts sale_price in `update` only when it differs, so whether the car
 * holds the page's own amount is asked of the car, not of `update`.
 */
export function saleCorrections(
  existing: Record<string, any> | null,
  update: Record<string, any>,
  page: { price: number | null; currency: string | null; latest: boolean },
): { supersede: Corrections; currencyUnknown: boolean } {
  stateSaleCurrency(update, page.currency);
  const supersede: Corrections = {};
  for (const f of SALE_FIELDS) {
    if (!(f in update)) continue;
    const cur = existing?.[f];
    if (cur === null || cur === undefined || String(cur).trim() === "") continue; // gap-fill
    const next = update[f];
    if (String(cur) === String(next ?? "")) { delete update[f]; continue; } // no-op
    supersede[f] = { value: next === null || next === undefined ? null : String(next), expected: String(cur) };
    delete update[f];
  }
  const sameAmount = page.latest && page.price !== null && page.price > 0 && existing?.sale_price === page.price;
  return { supersede, currencyUnknown: !correctSaleWhole(supersede, update, page.currency, sameAmount ? existing! : undefined) };
}
