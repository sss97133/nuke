import { assertEquals } from "jsr:@std/assert";
import { parseSbxListing } from "./sbxListing.ts";

// Trimmed from https://web.archive.org/web/20260419173835id_/https://sbxcars.com/listing/207/2008-international-mxt
const HTML = await Deno.readTextFile(new URL("./fixture207.html", import.meta.url));
const NOW = new Date("2026-12-09T15:00:00Z");
const URL207 = "https://sbxcars.com/listing/207/2008-international-mxt";

Deno.test("parses the archived listing: identity, miles from km, unsold with its end", () => {
  const l = parseSbxListing(HTML, URL207, NOW)!;
  assertEquals([l.listingId, l.year, l.make, l.model, l.vin], [207, 2008, "International", "MXT", "2HPSYAFK19U073010"]);
  assertEquals(l.mileageMiles, 96091);
  assertEquals([l.status, l.endedAt?.slice(0, 10), l.salePrice, l.currency], ["unsold", "2024-11-13", null, "USD"]);
  assertEquals(l.images[0], "https://i.sbxcars.com/auctions/bfb8c7b1-d9a5-4888-a48b-99b6fa15ae93/581A4111-HDR.jpg");
  assertEquals(l.url, URL207);
});

Deno.test("a sold result dated in the future is refused (no future-dated sales)", () => {
  const future = HTML.replace("Unsold", "Sold").replace("2024-11-13T18:30:00Z", "2034-11-13T18:30:00Z");
  const l = parseSbxListing(future, URL207, NOW)!;
  assertEquals([l.status, l.endedAt, l.refusedFutureEnd?.slice(0, 4), l.salePrice], ["unknown", null, "2034", null]);
});

Deno.test("the private-sales page and another lot's object are not this listing", () => {
  assertEquals(parseSbxListing("<html>SBX Cars Private Sales</html>", URL207, NOW), null);
  assertEquals(parseSbxListing(HTML, "https://sbxcars.com/listing/208/x", NOW), null);
});
