import { batPageMoney, type Corrections, correctSaleWhole, moneyText, saleCorrections, stateSaleCurrency } from "./pageCurrency.ts";

const same = (got: unknown, want: unknown) => {
  if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
};
// Trimmed from lot pages read 2026-12-30.
const form = (unit: string) =>
  `<tr> <th scope="row">Your Bid:</th>\n\t\t<td>${unit}<span data-bind="currencyText: bidAmount"></span></td> </tr>`;
const lies = `<title>1992 Fiat Panda - sold for $10,000 on June 24, 2025</title>` +
  `<script>{"offers":{"@type":"Offer","priceCurrency":"USD","price":10000}}</script>`;
const bid = { type: "bat-bid", bidAmount: 9900, content: "EUR €9,900 bid placed by someone" };
const sold = { type: "bat-bid-reserve", content: "Sold on 6/24/25 for EUR €10,000.00 to <a href='/member/x/'>x</a>" };

Deno.test("a euro sale is euros although the title and JSON-LD say dollars", () => {
  same(batPageMoney(lies + form("EUR €"), [bid, sold]), { currency: "EUR", source: "bat lot page: auction record", saleAmount: 10000 });
});

Deno.test("a lot without a bid yet is stated by its bid form", () => {
  same(batPageMoney(form("GBP £"), []), { currency: "GBP", source: "bat lot page: bid form", saleAmount: null });
  same(batPageMoney(form("USD $"), null).currency, "USD");
});

Deno.test("nothing stated is null: a bare dollar sign, the title and the JSON-LD are not statements", () => {
  same(batPageMoney(lies + form("$"), [{ type: "bat-bid-reserve", content: "Sold on 1/28/23 for $17,000 to Matsu71" }]),
    { currency: null, source: null, saleAmount: 17000 });
});

Deno.test("statements that disagree are null", () => {
  same(batPageMoney(form("USD $"), [sold]).currency, null);
});

Deno.test("a member's words are never a statement", () => {
  same(batPageMoney("", [
    { type: "comment", content: "Sold on 6/24/25 for EUR €10,000" },
    { type: "bat-bid", content: "I saw one: EUR €5,000 bid placed by a friend" },
  ]), { currency: null, source: null, saleAmount: null });
});

Deno.test("money is written in its own currency", () => {
  same([moneyText(72000, "USD"), moneyText(72000, "EUR"), moneyText(72000, null)],
    ["$72,000", "EUR 72,000", "72,000 (currency not stated)"]);
});

Deno.test("a sale price in another currency carries it; dollars and an unstated currency add nothing", () => {
  const row: Record<string, unknown> = { sale_price: 72000, sale_status: "sold" };
  stateSaleCurrency(row, "EUR");
  same(row, { sale_price: 72000, sale_status: "sold", sale_price_currency: "EUR" });
  for (const [price, unit] of [[17500, "USD"], [17500, null], [null, "EUR"]] as const) {
    const kept: Record<string, unknown> = { sale_price: price };
    stateSaleCurrency(kept, unit);
    same(kept, { sale_price: price });
  }
});

Deno.test("a corrected price takes its currency, day and status into the same correction", () => {
  const price = (): Corrections => ({ sale_price: { value: "61000", expected: "50000" } });
  // the car held a price only: day and status would have followed in the plain update
  let c = price(), update: Record<string, any> = { sale_price_currency: "EUR", sale_date: "2025-08-13", sale_status: "sold", color: "Red" };
  same(correctSaleWhole(c, update, "EUR"), true);
  same(c, { sale_price: { value: "61000", expected: "50000" }, sale_date: { value: "2025-08-13", expected: null }, sale_status: { value: "sold", expected: null },
    sale_price_currency: { value: "EUR" } });
  same(update, { color: "Red" });
  // dollars are stated too: the car may still say euros
  c = price(); same([correctSaleWhole(c, {}, "USD"), c.sale_price_currency], [true, { value: "USD" }]);
  // a page that states none: no currency is sent, and the caller hears it
  c = price(); update = { sale_date: "2025-08-13" }; same([correctSaleWhole(c, update, null), "sale_price_currency" in c, update], [false, false, {}]);
});

Deno.test("without a corrected price the plain update stays as it was", () => {
  const c: Corrections = { bat_buyer: { value: "b", expected: "a" } }, update = { sale_price: 61000, sale_price_currency: "EUR", sale_date: "2025-08-13" };
  same([correctSaleWhole(c, update, "EUR"), Object.keys(c), Object.keys(update)], [true, ["bat_buyer"], ["sale_price", "sale_price_currency", "sale_date"]]);
  same(correctSaleWhole({ sale_price: { value: null, expected: "61000" } }, {}, null), true); // a price taken off names no currency
});

Deno.test("the amount is on the car already: only a different currency is corrected, and never in the plain update", () => {
  const run = (currency: string | null, label: string | null) => {
    const c: Corrections = {}, update: Record<string, any> = currency && currency !== "USD" ? { sale_price_currency: currency } : {};
    correctSaleWhole(c, update, currency, { sale_price_currency: label });
    return [c, update];
  };
  same(run("EUR", null), [{ sale_price_currency: { value: "EUR", expected: null } }, {}]);
  same(run("USD", "EUR"), [{ sale_price_currency: { value: "USD", expected: "EUR" } }, {}]);
  for (const [page, label] of [["USD", null], ["EUR", "EUR"], [null, "EUR"], [null, null]]) same(run(page, label), [{}, {}]);
});

// The way to the rule, with what the importer hands over: sale_price is in the update only when it differs from the car's.
const held = (over: Record<string, any> = {}) => ({ sale_price: 42000, sale_price_currency: null, sale_date: "2026-11-10", sale_status: "sold", auction_outcome: "sold", high_bid: 42000, ...over });
const wants = (over: Record<string, any> = {}): Record<string, any> => ({ sale_status: "sold", auction_outcome: "sold", sale_date: "2026-11-10", ...over });

Deno.test("a sterling lot read again on a car that holds its amount without a currency corrects the currency alone", () => {
  const update = wants();
  same(saleCorrections(held(), update, { price: 42000, currency: "GBP", latest: true }), { supersede: { sale_price_currency: { value: "GBP", expected: null } }, currencyUnknown: false });
  same(update, {});
});

Deno.test("a dollar lot read again unchanged corrects nothing", () => {
  const update = wants();
  same([saleCorrections(held(), update, { price: 42000, currency: "USD", latest: true }), update], [{ supersede: {}, currencyUnknown: false }, {}]);
});

Deno.test("an older lot of the car corrects nothing, also at the same amount", () => {
  const update = {};   // the importer writes no sale field for an older lot
  same([saleCorrections(held(), update, { price: 42000, currency: "GBP", latest: false }), update], [{ supersede: {}, currencyUnknown: false }, {}]);
});

Deno.test("a changed amount goes with its currency, and is reported when the page states none", () => {
  const run = (currency: string | null) => { const update = wants({ sale_price: 43000 }); return [saleCorrections(held(), update, { price: 43000, currency, latest: true }), update]; };
  same(run("GBP"), [{ supersede: { sale_price: { value: "43000", expected: "42000" }, sale_price_currency: { value: "GBP" } }, currencyUnknown: false }, {}]);
  same(run(null), [{ supersede: { sale_price: { value: "43000", expected: "42000" } }, currencyUnknown: true }, {}]);
});
