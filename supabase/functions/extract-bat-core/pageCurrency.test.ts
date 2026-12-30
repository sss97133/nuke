import { batPageMoney, moneyText, stateSaleCurrency } from "./pageCurrency.ts";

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

Deno.test("a car row's euro price carries its conversion, or is left out when there is no rate", async () => {
  const asked: unknown[] = [];
  const db = (data: unknown, error: unknown = null) => ({ rpc: (f: string, a: unknown) => { asked.push([f, a]); return Promise.resolve({ data, error }); } });
  const row: Record<string, unknown> = { sale_price: 72000, sale_date: "2026-12-20", sale_status: "sold" };
  await stateSaleCurrency(db([{ amount_usd: 84000, fx_rate: 1.1667, fx_date: "2026-12-19", fx_source: "ecb" }]), row, "EUR");
  same(asked, [["vehicle_sale_price_fx_usd", { p_amount: 72000, p_currency: "EUR", p_sale_date: "2026-12-20" }]]);
  same(row, { sale_price: 72000, sale_date: "2026-12-20", sale_status: "sold", sale_price_currency: "EUR", sale_price_usd: 84000,
    sale_price_fx_rate: 1.1667, sale_price_fx_date: "2026-12-19", sale_price_fx_source: "ecb" });
  const none: Record<string, unknown> = { sale_price: 72000, sale_status: "sold" };
  await stateSaleCurrency(db(null, { message: "no rate" }), none, "EUR");
  same(none, { sale_status: "sold" });
  for (const unit of ["USD", null]) {
    const kept: Record<string, unknown> = { sale_price: 17500 };
    await stateSaleCurrency(db(null), kept, unit);
    same(kept, { sale_price: 17500 });
  }
  same(asked.length, 2);
});
