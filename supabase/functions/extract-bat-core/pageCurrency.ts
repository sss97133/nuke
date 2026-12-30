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
 * A car row's sale_price in another currency is written with its currency and its dollar conversion, or not at all.
 * vehicles.sale_price without a currency reads as dollars, and once the lot's event is labelled the database copies the
 * label to the car row and refuses it without the conversion (vehicles_sale_price_usd_required).
 */
export async function stateSaleCurrency(db: any, row: Record<string, any>, currency: string | null): Promise<void> {
  if (!currency || currency === "USD" || !(Number(row.sale_price) > 0)) return;
  const { data, error } = await db.rpc("vehicle_sale_price_fx_usd",
    { p_amount: row.sale_price, p_currency: currency, p_sale_date: row.sale_date ?? null });
  const fx = Array.isArray(data) ? data[0] : data;
  if (error || fx?.amount_usd == null) {
    console.warn(`[currency] ${currency} sale has no dollar rate, car row keeps no price: ${error?.message ?? "no rate"}`);
    delete row.sale_price;
    return;
  }
  Object.assign(row, { sale_price_currency: currency, sale_price_usd: fx.amount_usd, sale_price_fx_rate: fx.fx_rate,
    sale_price_fx_date: fx.fx_date, sale_price_fx_source: fx.fx_source });
}
