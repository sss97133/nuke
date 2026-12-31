import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { dealerReadIsFresh, sitemapLastmods } from "./dealerSitemap.ts";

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
