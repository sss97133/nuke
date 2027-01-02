import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { dealerReadIsFresh, ownListings, rotatingAddress, sitemapLastmods } from "./dealerSitemap.ts";

const day = 24 * 3600_000, now = Date.parse("2026-12-25T12:00:00Z"), intervalMs = 6 * 3600_000;
Deno.test("sitemap entries give each page's last change; any other page gives none", () => {
  const map = sitemapLastmods(`<?xml version="1.0"?><urlset><url><loc>https://www.gmtvgarage.com/listings/a/</loc><lastmod>2026-02-06T14:00:00+00:00</lastmod></url>
    <url><loc>https://www.gmtvgarage.com/listings/b/</loc></url></urlset>`);
  assertEquals([...map], [["https://www.gmtvgarage.com/listings/a", Date.parse("2026-02-06T14:00:00Z")]]);
  assertEquals(sitemapLastmods("<html><a href='/vehicles/1'>x</a></html>").size, 0);
});
Deno.test("a car for sale is read again each interval; a sold one only when its page changed", () => {
  const read = (o: Partial<Parameters<typeof dealerReadIsFresh>[0]>) => dealerReadIsFresh({ readAt: now - day, now, intervalMs, sold: false, ...o });
  assertEquals(read({}), false);
  assertEquals(read({ readAt: now - 3600_000 }), true);
  assertEquals(read({ sold: true, lastmod: now - 5 * day }), true);
  assertEquals(read({ sold: true, lastmod: now - 3600_000 }), false);
  assertEquals(read({ sold: true }), true);
  assertEquals(read({ sold: true, readAt: now - 31 * day }), false);
});

Deno.test("a list page or a sitemap gives the site's own cars, in order and once; a card's menu link and another site's car are not", () => {
  const at = "https://www.mohrimports.com/inventory.html", car = "https://www.mohrimports.com/for-sale/ford/2006-ford-gt/1828.html";
  assertEquals(ownListings(`<a href="/for-sale/ford/2006-ford-gt/1828.html">x</a><a href='${car}'>y</a><a href="/cars-sold/ford/2006-ford-gt/1824.html">sold</a><a href="/inventory/2">2</a>`, at, "mohr_imports"), [car]);
  const shop = "https://autogroup.theshopclubs.com/inventory/buick/riviera/952489/";
  assertEquals(ownListings(`<urlset><url><loc> ${shop} </loc></url><url><loc>https://autogroup.theshopclubs.com/inventory/</loc></url><url><loc>${car}</loc></url></urlset>`, "https://autogroup.theshopclubs.com/x.xml", "the_shop_clubs"), [shop]);
});

Deno.test("list pages take turns by the clock, one a poll, and come round again", () => {
  const rotate = [{ url: "https://a.test/chevrolet?page={page}", pages: 2 }, { url: "https://a.test/gmc?page={page}", pages: 1 }], poll = 60 * 60_000;
  assertEquals([0, 1, 2, 3].map((n) => rotatingAddress(rotate, 60, n * poll)), ["https://a.test/chevrolet?page=1", "https://a.test/chevrolet?page=2", "https://a.test/gmc?page=1", "https://a.test/chevrolet?page=1"]);
  assertEquals([rotatingAddress(undefined, 60, 0), rotatingAddress([{ url: "https://a.test/", pages: 3 }], 60, 0)], [null, null]);
});

Deno.test("a sitemap that keeps old sold cars can be read newest first", () => {
  const u = (n: number) => `https://www.autosportdesigns.com/used-vehicle-1989-ferrari-328gts-c-${n}/`, xml = [222, 2509, 31].map((n) => `<loc>${u(n)}</loc>`).join("");
  assertEquals(ownListings(xml, "https://www.autosportdesigns.com/sitemap.xml", "autosport_designs", true), [2509, 222, 31].map(u));
  assertEquals(ownListings(xml, "https://www.autosportdesigns.com/sitemap.xml", "autosport_designs"), [222, 2509, 31].map(u));
  const gtx = "https://www.motorvault.com/1968-chevrolet-corvette-427/390-convertible";
  assertEquals(ownListings(`<a href="/1968-chevrolet-corvette-427/390-convertible">1968 STINGRAY</a><a href="/mv-bat">x</a>`, "https://www.motorvault.com/", "motor_vault"), [gtx]);
});

Deno.test("Garage Kept Motors: the sitemap's second run of numbers is its sold cars, and they are left out", () => {
  const u = (n: number) => `https://www.garagekeptmotors.com/used-vehicle-1968-chevrolet-camaro-c-${n}/`, xml = [14, 204, 3529, 1, 2, 3528].map((n) => `<loc>${u(n)}</loc>`).join("");
  assertEquals(ownListings(xml, "https://www.garagekeptmotors.com/sitemap.xml", "garage_kept_motors"), [14, 204, 3529].map(u));
});
