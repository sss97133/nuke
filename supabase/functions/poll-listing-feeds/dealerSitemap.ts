/**
 * A dealer whose feed is its own sitemap (GMTV Garage) lists every car it ever posted, sold ones included, with the date
 * each page last changed. A car still for sale is read again every poll interval, like any dealer stock. A sold car's page
 * is read again only when the site says it changed, so 190 sold pages are not fetched four times a day for nothing.
 */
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
