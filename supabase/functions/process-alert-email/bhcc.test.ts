// Beverly Hills Car Club alert mail: listing ids are read from Pardot link tails and gallery images,
// resolved through the public sitemap, and no Pardot link is ever requested. Synthetic mail only.
import { assert, assertEquals } from "jsr:@std/assert@1";
import { clearSitemapCache, extractListings, type InboundEmail } from "./alertEmail.ts";
import { bhccListingId, detectSource } from "./sources.ts";
import type { FetchLike } from "./links.ts";

const SITEMAP = "https://www.beverlyhillscarclub.com/sitemap.xml";
const sitemapXml = `<?xml version="1.0" encoding="UTF-8"?><urlset>
<url><loc>https://www.beverlyhillscarclub.com/inventory.htm</loc></url>
<url><loc>https://www.beverlyhillscarclub.com/1971-mercedes-benz-280se-3-5-cabriolet-c-16259.htm</loc></url>
<url><loc>https://www.beverlyhillscarclub.com/1979-chevrolet-k10-c-20114.htm</loc></url>
<url><loc>https://www.beverlyhillscarclub.com/1966-mercedes-benz-230sl-c-18727.htm</loc></url>
</urlset>`;

function net(log: string[], sitemapStatus = 200): FetchLike {
  return (url: string) => {
    log.push(url);
    if (url === SITEMAP) return Promise.resolve(new Response(sitemapStatus === 200 ? sitemapXml : "no", { status: sitemapStatus }));
    return Promise.resolve(new Response("unexpected", { status: 599 }));
  };
}

const P = "https://go.pardot.com/e/111111";
const mail = (over: Partial<InboundEmail> = {}): InboundEmail => ({
  from: "Beverly Hills Car Club <sales@beverlyhillscarclub.com>",
  to: "alerts+bhcc@example.com",
  subject: "1979 Chevrolet K10 4x4, Stock# 12345",
  messageId: "synthetic-bhcc-1",
  text: "",
  html: `<a href="${P}/1979-chevrolet-k10-c-20114-htm/abc1/2/h/tok">VIEW CAR</a>
    <img src="https://www.beverlyhillscarclub.com/galleria_images/20114/20114_main_l.jpg">
    <img src="https://www.beverlyhillscarclub.com/galleria_images/20114/20114_p3_l.jpg">
    <a href="${P}/inventory-htm/abc2/2/h/tok">INVENTORY</a>
    <a href="${P}/80se-3-5-cabriolet-c-16259-htm/abc3/2/h/tok">Coming soon</a>
    <a href="${P}/9-boss-302-fastback-c-99999-htm/abc4/2/h/tok">Sold</a>
    <a href="https://go.pardot.com/unsubscribe/u/111111/deadbeef/2">Unsubscribe</a>`,
  ...over,
});

Deno.test("BHCC: detected by sender, by +bhcc tag and by name", () => {
  assertEquals(detectSource("sales@beverlyhillscarclub.com", "x").source?.slug, "beverlyhillscarclub");
  assertEquals(detectSource("someone@pardot-relay.example", "x", "me+bhcc@example.com").source?.slug, "beverlyhillscarclub");
  assertEquals(detectSource("x@example.com", "New at Beverly Hills Car Club").source?.slug, "beverlyhillscarclub");
});

Deno.test("BHCC: listing id from page, Pardot tail and gallery image; nothing else", () => {
  assertEquals(bhccListingId("https://www.beverlyhillscarclub.com/1966-mercedes-benz-230sl-c-18727.htm"), "18727");
  assertEquals(bhccListingId(`${P}/80se-3-5-cabriolet-c-16259-htm/gms9y/329987017/h/x`), "16259");
  assertEquals(bhccListingId("https://www.beverlyhillscarclub.com/galleria_images/20114/20114_main_l.jpg"), "20114");
  assertEquals(bhccListingId(`${P}/inventory-htm/gms88/1/h/x`), null);
  assertEquals(bhccListingId(`${P}/6259-htm/gms88/1/h/x`), null); // a cut id is not an id
  assertEquals(bhccListingId("https://www.beverlyhillscarclub.com/galleria_images/20114/20115_main_l.jpg"), null);
  assertEquals(bhccListingId("https://evil.example/x-c-123.htm"), null);
});

Deno.test("BHCC: ids resolve through the sitemap; Pardot is never requested", async () => {
  clearSitemapCache();
  const log: string[] = [];
  const res = await extractListings(mail(), { fetchImpl: net(log) });
  assertEquals(res.source?.slug, "beverlyhillscarclub");
  assertEquals(log, [SITEMAP]);
  assertEquals(res.urls.sort(), [
    "https://www.beverlyhillscarclub.com/1971-mercedes-benz-280se-3-5-cabriolet-c-16259.htm",
    "https://www.beverlyhillscarclub.com/1979-chevrolet-k10-c-20114.htm",
  ]);
  assertEquals(res.ids?.found, 3);
  assertEquals(res.ids?.missing, ["99999"]); // not in the sitemap: never queued
  assertEquals(res.tracking.resolved, 0);
});

Deno.test("BHCC: sitemap cached across a batch; failure queues nothing", async () => {
  clearSitemapCache();
  const log: string[] = [];
  await extractListings(mail(), { fetchImpl: net(log) });
  await extractListings(mail({ messageId: "synthetic-bhcc-2" }), { fetchImpl: net(log) });
  assertEquals(log.filter((u) => u === SITEMAP).length, 1);

  clearSitemapCache();
  const log2: string[] = [];
  const res = await extractListings(mail(), { fetchImpl: net(log2, 503) });
  assertEquals(res.urls, []);
  assertEquals(res.ids?.sitemap, "error");
  assert(log2.every((u) => u === SITEMAP));
});
