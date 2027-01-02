/**
 * A dealer whose feed is its own sitemap (GMTV Garage) lists every car it ever posted, sold ones included, with the date
 * each page last changed. A car still for sale is read again every poll interval, like any dealer stock. A sold car's page
 * is read again only when the site says it changed, so 190 sold pages are not fetched four times a day for nothing.
 */
import { dealerForSaleFirst, dealerListing, type DealerPlatform } from "../_shared/dealerParser.ts";
const DATED_RECHECK_MS = 5 * 24 * 3600_000; // a page whose site dates every change; inside the 168 hours an ask counts as live
const SOLD_RECHECK_MS = 30 * 24 * 3600_000; // a sold page whose sitemap entry carries no date

/** Page URL (no closing slash, as listing identities are kept) to lastmod, in ms. Empty for a page that is not a sitemap. */
export function sitemapLastmods(body: string): Map<string, number> {
  const out = new Map<string, number>();
  for (const [, entry] of body.matchAll(/<url>([\s\S]*?)<\/url>/gi)) {
    const loc = entry.match(/<loc>\s*([^<\s]+)\s*<\/loc>/i)?.[1], at = Date.parse(entry.match(/<lastmod>\s*([^<\s]+)\s*<\/lastmod>/i)?.[1] ?? "");
    if (loc && Number.isFinite(at)) out.set(loc.replace(/\/+$/, ""), at);
  }
  return out;
}

export function dealerReadIsFresh(a: { readAt: number; now: number; intervalMs: number; sold: boolean; lastmod?: number; datedPages?: boolean }): boolean {
  if (a.now - a.readAt < a.intervalMs) return true;
  if (!a.sold) return !!a.datedPages && a.lastmod !== undefined && a.lastmod <= a.readAt && a.now - a.readAt < DATED_RECHECK_MS;
  return a.lastmod === undefined ? a.now - a.readAt < SOLD_RECHECK_MS : a.lastmod <= a.readAt;
}

/** Every address on a list page or in a sitemap that is one of this site's own listings, in the page's order. */
export function ownListings(body: string, pageUrl: string, platform: DealerPlatform, newestFirst = false): string[] {
  const out = new Set<string>();
  for (const m of body.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>|\shref=(?:"([^"]+)"|'([^']+)')/gi)) {
    try {
      const u = new URL((m[1] ?? m[2] ?? m[3]).replaceAll("&amp;", "&"), pageUrl);
      if (dealerListing(u.href)?.platform === platform) out.add(u.href);
    } catch { /* not an address */ }
  }
  const urls = [...out], number = (u: string) => Number(dealerListing(u)?.stock_id) || 0;
  // A sitemap that keeps years of sold cars starts with the oldest; the site numbers its cars as they arrive.
  if (newestFirst) return urls.sort((a, b) => number(b) - number(a));
  if (!dealerForSaleFirst(platform)) return urls;
  const sold = urls.findIndex((u, i) => i > 0 && number(u) < number(urls[i - 1]));
  return sold < 0 ? urls : urls.slice(0, sold);
}

/** A marketplace whose lists run to hundreds of pages: one of them each poll, by the clock, so every page gets its turn. */
export function rotatingAddress(rotate: unknown, intervalMinutes: number, now: number): string | null {
  const pages = (Array.isArray(rotate) ? rotate : []).flatMap((r: any) => typeof r?.url === "string" && r.url.includes("{page}") && Number.isInteger(r.pages)
    ? Array.from({ length: Math.min(Math.max(r.pages, 0), 500) }, (_, i) => r.url.replace("{page}", String(i + 1))) : []);
  return pages.length ? pages[Math.floor(now / (Math.max(1, intervalMinutes) * 60_000)) % pages.length] : null;
}
