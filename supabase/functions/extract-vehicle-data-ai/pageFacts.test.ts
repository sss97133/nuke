// Run: deno test --allow-read=supabase/functions/extract-vehicle-data-ai/fixtures supabase/functions/extract-vehicle-data-ai/pageFacts.test.ts
import { extractPageFacts, factsPreamble, htmlToText, imagesFromMarkdown, MAX_GALLERY_IMAGES } from "./pageFacts.ts";

function equal(actual: unknown, expected: unknown) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`Expected ${JSON.stringify(expected)}, received ${JSON.stringify(actual)}`);
}
const page = (n: string) => Deno.readTextFileSync(new URL(`./fixtures/${n}`, import.meta.url));

Deno.test("the gallery is every image the page links from the vehicle's own image directory, full size once", () => {
  const f = extractPageFacts(page("dr-live-bid.html"));
  equal(f.images.map((u) => u.split("/").pop()), ["img-1.jpg", "img-2.jpg", "img-3.jpg", "img-4.jpg"]);
});

Deno.test("images of other vehicles on the page and the site logo are not in the gallery", () => {
  const f = extractPageFacts(page("dr-live-bid.html"));
  equal(f.images.some((u) => u.includes("/BBB/") || u.includes("logo")), false);
});

Deno.test("a page with only og:image anchors its directory", () => {
  const f = extractPageFacts(page("bhcc-sold.html"));
  equal(f.images.map((u) => u.split("/").pop()), ["18764_main_f.jpg", "18764_p1_l.jpg", "18764_p2_l.jpg"]);
});

Deno.test("the title year and the page's declared ask are read from the page, not the model", () => {
  const f = extractPageFacts(page("bhcc-active-markdown.html"));
  equal(f.titleYear, 1967);
  equal(f.declaredAsking, 22500); // the current sale price, not the struck original
  equal(f.declaredWas, 24750);
  equal(extractPageFacts(page("dr-live-bid.html")).declaredAsking, null); // a bid is not a declared ask
});

Deno.test("the preamble puts the declared ask and the struck price, labelled, ahead of the text", () => {
  const p = factsPreamble(extractPageFacts(page("bhcc-active-markdown.html")));
  equal(p.includes("Declared current asking price: $22,500"), true);
  equal(p.includes("not the current ask): $24,750"), true);
});

Deno.test("page text keeps the bid, the sold notice and decodes entities", () => {
  const t = htmlToText(page("dr-live-bid.html"));
  equal(t.includes("Current Bid $326,000 by Jeffazevedo"), true);
  equal(htmlToText("<p>Tom &amp; Jerry&#039;s</p>".padEnd(600, " ")).startsWith("Tom & Jerry's"), true);
});

Deno.test("markdown images are found when the page has no HTML", () => {
  equal(imagesFromMarkdown("![a](https://x.test/1.jpg) text ![](https://x.test/2.png) ![a](https://x.test/1.jpg)"), ["https://x.test/1.jpg", "https://x.test/2.png"]);
});

Deno.test("the gallery cap leaves room for the largest galleries seen", () => {
  equal(MAX_GALLERY_IMAGES, 150);
});

// ---- ACC: table rows reach the model; an auction page's schema.org offer is not an ask (2026-12-16) ----
import { auctionSignals, declaredAskFor, tableRowsAsLines } from "./pageFacts.ts";

Deno.test("ACC auction spec table: label from th text, th title or icon file name, as 'label: value' rows", () => {
  const t = htmlToText(page("acc-auction-el-camino.html"));
  for (const row of ["Location: Waconia, MN 55387", "Mileage: 39092", "vin: 136809Z336324", "Current Bid: $18,000", "Time Remaining:"]) {
    equal(t.includes(row), true);
  }
});

Deno.test("ACC buy-now spec table keeps location, mileage and VIN too", () => {
  const t = htmlToText(page("acc-buy-now-harley.html"));
  equal([t.includes("Location: FAIRFIELD, NJ 07004"), t.includes("Mileage: 35394"), t.includes("vin: 36BLD1587")], [true, true, true]);
});

Deno.test("a two-cell row with no label is just its value; scripts inside cells are dropped", () => {
  equal(tableRowsAsLines("<table><tr><td><strong>Ended On:</strong></td><td>12/15/2026<script>var x=1;</script></td></tr></table>"), "Ended On: 12/15/2026");
});

Deno.test("auction signals: bid, time left or ended-on count; a testimonial saying 'auction ended' does not", () => {
  equal(auctionSignals(htmlToText(page("acc-auction-1932-ford.html"))), true);
  equal(auctionSignals(htmlToText(page("acc-sold-riviera.html"))), true);
  equal(auctionSignals(htmlToText(page("acc-buy-now-harley.html"))), false);
});

Deno.test("an ACC auction page's schema.org offer is not a declared ask (1932 Ford coupe: offer 94,000, bid 35,000)", () => {
  const html = page("acc-auction-1932-ford.html");
  const f = extractPageFacts(html);
  equal([f.declaredAsking, f.declaredAskingFrom], [94000, "schema_offer"]);
  equal(declaredAskFor(f, htmlToText(html)), null);
  const p = factsPreamble(f, null);
  equal(p.includes("Declared current asking price"), false);
  equal(p.includes("$94,000"), true);
});

Deno.test("an ACC buy-now page keeps its schema.org offer as the ask", () => {
  const html = page("acc-buy-now-harley.html");
  const f = extractPageFacts(html);
  equal(declaredAskFor(f, htmlToText(html)), 34900);
  equal(factsPreamble(f, declaredAskFor(f, htmlToText(html))).includes("Declared current asking price: $34,900"), true);
});

Deno.test("an Open Graph product price stays the declared ask", () => {
  const html = page("bhcc-active-markdown.html");
  const f = extractPageFacts(html);
  equal([f.declaredAskingFrom, declaredAskFor(f, htmlToText(html))], ["og_product", 22500]);
});
