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
