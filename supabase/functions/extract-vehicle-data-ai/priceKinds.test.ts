// Run: deno test --allow-read=supabase/functions/extract-vehicle-data-ai/fixtures supabase/functions/extract-vehicle-data-ai/priceKinds.test.ts
import { declaredAskFor, extractPageFacts, factsPreamble, htmlToText } from "./pageFacts.ts";
import { kindsOfAmount, resolveListing } from "./priceKinds.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}
const textOf = (n: string) => {
  const html = Deno.readTextFileSync(new URL(`./fixtures/${n}`, import.meta.url));
  const f = extractPageFacts(html);
  const t = htmlToText(html);
  return { text: factsPreamble(f, declaredAskFor(f, t)) + t, f, offerNotAsk: f.declaredAskingFrom === "schema_offer" && declaredAskFor(f, t) === null ? f.declaredAsking : null };
};

Deno.test("a live auction's current bid is a bid, not an asking price (the Senna that landed with a null ask)", () => {
  const { text, f } = textOf("dr-live-bid.html");
  const r = resolveListing({ asking_price: 326000, listing_state: "auction_live", state_evidence: "Current Bid $326,000 by Jeffazevedo" }, text, f.declaredAsking);
  equal([r.state, r.asking_price, r.current_bid], ["auction_live", null, null]);
  const r2 = resolveListing({ current_bid: 326000, listing_state: "auction_live", state_evidence: "Current Bid $326,000 by Jeffazevedo" }, text, f.declaredAsking);
  equal([r2.state, r2.asking_price, r2.current_bid], ["auction_live", null, 326000]);
});

Deno.test("the old single 'price' field is an asking claim, and a bid in it is dropped", () => {
  const { text } = textOf("dr-live-bid.html");
  const r = resolveListing({ price: 326000 }, text);
  equal(r.asking_price, null);
  equal(r.dropped.length, 1);
});

Deno.test("another vehicle's 'Sold For' card is neither this vehicle's ask nor its sale", () => {
  const { text } = textOf("dr-live-bid.html");
  equal(resolveListing({ asking_price: 114450 }, text).asking_price, null);
  equal(resolveListing({ sold_price: 114450, listing_state: "auction_live", state_evidence: "Current Bid $326,000 by Jeffazevedo" }, text).sold_price, null);
});

Deno.test("a sold page lands as sold, with no ask and no invented price", () => {
  const { text } = textOf("bhcc-sold.html");
  const r = resolveListing({ listing_state: "sold", state_evidence: "The vehicle you are looking for has been sold.", asking_price: 16750 }, text);
  equal([r.state, r.asking_price, r.sold_price, r.current_bid], ["sold", null, null, null]);
});

Deno.test("'Sold Inventory' in the menu does not make a listing sold", () => {
  const { text } = textOf("bhcc-sold.html");
  equal(resolveListing({ listing_state: "sold", state_evidence: "Sold Inventory" }, text).state, "unknown");
});

Deno.test("a state quote that is not on the page is not believed", () => {
  const { text } = textOf("bhcc-active-markdown.html");
  const r = resolveListing({ listing_state: "sold", state_evidence: "This car has been sold to a happy buyer" }, text);
  equal(r.state, "unknown");
});

Deno.test("a sold price is kept only on a sold state and only where the page labels it sold", () => {
  const text = "Winning bid is in. Sold For $405,825 Closed Dec 10, 2026 2019 Ferrari 488 Pista";
  const ok = resolveListing({ listing_state: "auction_ended_sold", state_evidence: "Sold For $405,825 Closed", sold_price: 405825 }, text);
  equal([ok.state, ok.sold_price], ["auction_ended_sold", 405825]);
  const noState = resolveListing({ sold_price: 405825 }, text);
  equal(noState.sold_price, null);
});

Deno.test("the page's declared ask beats a price the model read from prose", () => {
  const { text, f } = textOf("bhcc-active-markdown.html");
  const r = resolveListing({ asking_price: 19750, listing_state: "for_sale" }, text + " Total Price: $19,750", f.declaredAsking);
  equal(r.asking_price, 22500);
});

Deno.test("an amount the page does not contain is dropped, whatever the model says", () => {
  const { text } = textOf("bhcc-active-markdown.html");
  equal(resolveListing({ asking_price: 30000 }, text).asking_price, null);
});

Deno.test("an unlabeled amount is an ask on an ordinary listing, not on a live auction", () => {
  equal(resolveListing({ asking_price: 12500 }, "1978 Chevrolet C10 12,500 miles runs well $12,500 obo").asking_price, 12500);
  equal(resolveListing({ asking_price: 12500, listing_state: "auction_live", state_evidence: "Bid now" }, "Bid now. $12,500 ends in 2 days").asking_price, null);
});

Deno.test("labels are read nearest the amount, before or after it", () => {
  equal(kindsOfAmount("Sold For $114,450 Closed Dec 10", 114450), ["sold"]);
  equal(kindsOfAmount("$326,000 Current bid by: Jeff", 326000), ["current_bid"]);
  equal(kindsOfAmount("Estimate $80,000 - $100,000", 80000), ["estimate"]);
  equal(kindsOfAmount("Total Price: $24,750", 24750), ["asking"]);
  equal(kindsOfAmount("For $24,750 Introducing", 24750), ["asking"]);
});

Deno.test("ACC auction: the schema.org offer claimed as an ask is dropped even when the state is unknown; the bid stays a bid", () => {
  const { text, f, offerNotAsk } = textOf("acc-auction-1932-ford.html");
  const r = resolveListing({ asking_price: 94000, current_bid: 35000, listing_state: "unknown" }, text, null, offerNotAsk);
  equal([r.asking_price, r.current_bid], [null, 35000]);
  equal(f.declaredAsking, 94000);
});

Deno.test("ACC sold auction: the schema.org offer is not an ask", () => {
  const { text, offerNotAsk } = textOf("acc-sold-riviera.html");
  equal(resolveListing({ asking_price: 9200, listing_state: "unknown" }, text, null, offerNotAsk).asking_price, null);
});

Deno.test("ACC buy-now: the schema.org offer is the ask", () => {
  const { text, f } = textOf("acc-buy-now-harley.html");
  equal(resolveListing({ asking_price: 34900, listing_state: "for_sale" }, text, f.declaredAsking, null).asking_price, 34900);
});
