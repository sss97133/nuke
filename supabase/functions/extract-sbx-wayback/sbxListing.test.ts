import { assertEquals } from "jsr:@std/assert";
import { flightPayload, parseSbxListing, plainText, textRow } from "./sbxListing.ts";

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

const chunk = (t: string) => `<script>self.__next_f.push([1,${JSON.stringify(t)}])</script>`;
const bytes = (t: string) => new TextEncoder().encode(t).length.toString(16);

Deno.test("a description kept in its own row is read from there, never stored as its pointer", () => {
  const words = JSON.stringify(flightPayload(HTML).match(/"Description":"((?:[^"\\]|\\.)*)"/)![0]).slice(1, -1);
  const pointed = HTML.replace(words, JSON.stringify('"Description":"$1e"').slice(1, -1));
  assertEquals(pointed === HTML, false);
  const first = "<p>Not this one, 1e:T3,abc</p>", text = "<p>Grey – 1 of 500 &amp; one owner \u{1F3C1}</p>";
  const rows = `\n1d:T${bytes(first)},${first}1e:T${bytes(text)},${text}1f:["$","div",null,{}]\n`;
  assertEquals(parseSbxListing(pointed + chunk(rows), URL207, NOW)!.description, "Grey – 1 of 500 & one owner \u{1F3C1}");
  assertEquals(parseSbxListing(pointed, URL207, NOW)!.description, null);
});

Deno.test("a text row cut off by the capture gives nothing", () => {
  assertEquals(textRow("1e:Tff,short", "$1e"), null);
  assertEquals(textRow('a:["x"]\n1e:T5,short2:"y"\n', "$1e"), "short");
});

Deno.test("a description is plain words, with contact details masked and the VIN kept", () => {
  assertEquals(plainText("<p>&Ouml;hlins&nbsp;&ldquo;R&rdquo;&hellip; 90&deg;, 5&sup2; caf&eacute; co&shy;upe</p>", null), "Öhlins “R”… 90°, 5² café coupe");
  assertEquals(plainText("Call 702-555-0100 or a@b.com. VIN 1234567890", "1234567890"), "Call [contact through Nuke] or [contact through Nuke]. VIN 1234567890");
});
