import { parse } from "https://esm.sh/parse5@7.3.0";

/**
 * Pure helpers for onboarding a dealer's own website as a registered
 * schema.org dealer feed (onboard-dealer-feeds). Nothing here fetches or writes.
 */

const attr = (n: any, k: string): string | undefined => n.attrs?.find((a: any) => a.name === k)?.value;
const textOf = (n: any): string => ["script", "style", "template", "svg", "noscript"].includes(n.tagName) ? ""
  : String(n.value ?? (n.childNodes ?? []).map(textOf).join(" ")).replace(/\s+/g, " ").trim();

export interface Anchor { href: string; text: string }

/** Same-origin https anchors of a page, resolved against the page URL, hash removed. */
export function sameOriginAnchors(html: string, pageUrl: string): Anchor[] {
  const base = new URL(pageUrl), out: Anchor[] = [], seen = new Set<string>();
  const walk = (n: any) => {
    if (["template", "script", "svg", "noscript"].includes(n.tagName)) return;
    if (n.tagName === "a") {
      const href = attr(n, "href");
      if (href) try {
        const u = new URL(href, base); u.hash = "";
        if (u.protocol === "https:" && u.hostname === base.hostname && !u.username && !u.password && !seen.has(u.href)) {
          seen.add(u.href); out.push({ href: u.href, text: textOf(n).slice(0, 80) });
        }
      } catch { /* invalid publisher href */ }
    }
    for (const c of n.childNodes ?? []) walk(c);
  };
  walk(parse(html));
  return out;
}

const INVENTORY_WORDS = /\b(inventory|vehicles|cars[- ]for[- ]sale|for[- ]sale|showroom|our[- ]cars|current[- ]stock|in[- ]stock|used[- ](cars|vehicles)|classic[- ]cars|available)\b/i;
const NOT_LISTING = /(blog|news|article|event|press|tag|category|author|page\/\d|wp-content|wp-json|feed|login|account|cart|privacy|terms|contact|about|financ|careers|service|parts|sold-?archive|\.(jpe?g|png|gif|webp|pdf|xml|css|js)$)/i;

/** Index candidates: the page itself first, then links that read as an inventory page. */
export function inventoryIndexCandidates(pageUrl: string, anchors: Anchor[], max = 3): string[] {
  const scored = anchors
    .filter(a => INVENTORY_WORDS.test(a.text) || INVENTORY_WORDS.test(new URL(a.href).pathname.replace(/[-_/]/g, " ")))
    .filter(a => !/\b(sold|archive|consign|sell|financ|service)\b/i.test(a.text + " " + a.href))
    .map(a => ({ href: a.href, score: (/inventory|for-sale|vehicles/i.test(a.href) ? 2 : 0) + (INVENTORY_WORDS.test(a.text) ? 1 : 0) - new URL(a.href).pathname.split("/").length * 0.1 }))
    .sort((x, y) => y.score - x.score);
  return [pageUrl, ...new Set(scored.map(s => s.href))].slice(0, max + 1);
}

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const idLike = (seg: string) => /\d{3,}/.test(seg) || /(?:^|-)(?:19|20)\d{2}-[a-z0-9]/i.test(seg);

export interface ListingPattern { regex: string; keys: string[]; urls: string[] }

/**
 * Infer the detail-page pattern of a dealer's listings from one index page's
 * links: the largest family of same-shape paths whose varying segment reads
 * as a listing key (a number of three or more digits, or a year-led slug).
 * Group 1 of the returned expression is that key. Fewer than three distinct
 * listings establish nothing.
 */
export function inferListingPattern(pageUrl: string, anchors: Anchor[]): ListingPattern | null {
  const host = new URL(pageUrl).hostname;
  const families = new Map<string, { segs: string[][]; urls: string[]; query: string | null }>();
  for (const a of anchors) {
    const u = new URL(a.href);
    if (NOT_LISTING.test(u.pathname)) continue;
    const segs = u.pathname.replace(/\/$/, "").split("/").filter(Boolean);
    if (!segs.length) continue;
    // A path that differs only by one query value (?id=123) is a family keyed by that parameter.
    const qp = [...u.searchParams.keys()];
    const query = qp.length === 1 && /^\d{3,}$/.test(u.searchParams.get(qp[0]) ?? "") ? qp[0] : null;
    if (qp.length && !query) continue;
    const shape = `${segs.length}|${segs.map(s => idLike(s) ? "*" : s).join("/")}|${query ?? ""}`;
    const f = families.get(shape) ?? { segs: [], urls: [], query };
    f.segs.push(segs); f.urls.push(`https://${host}${u.pathname}${u.search}`);
    families.set(shape, f);
  }
  let best: ListingPattern | null = null;
  for (const f of families.values()) {
    const n = f.segs[0].length;
    const keyCol = f.query ? -1 : [...Array(n).keys()].find(i => f.segs.every(s => idLike(s[i])) && new Set(f.segs.map(s => s[i])).size === f.segs.length);
    if (keyCol === undefined) continue;
    const parts = [...Array(n).keys()].map(i => {
      const vals = new Set(f.segs.map(s => s[i]));
      if (i === keyCol) return f.segs.every(s => /^\d+$/.test(s[i])) ? "(\\d+)" : "([^/?#]+)";
      return vals.size === 1 ? escapeRe([...vals][0]) : "[^/?#]+";
    });
    let regex = `^https://${escapeRe(host)}/${parts.join("/")}/?`;
    let keys: string[];
    if (f.query) {
      regex += `\\?${escapeRe(f.query)}=(\\d+)$`;
      keys = f.urls.map(u => new URL(u).searchParams.get(f.query!)!);
    } else {
      regex += "$";
      keys = f.segs.map(s => s[keyCol as number]);
    }
    const distinct = [...new Set(keys)];
    if (distinct.length < 3) continue;
    if (!best || distinct.length > best.keys.length) best = { regex, keys: distinct, urls: [...new Set(f.urls)] };
  }
  return best;
}

/** observation_sources slug for a dealer host: the host without www, dots to hyphens. */
export function dealerSourceSlug(host: string): string {
  return host.toLowerCase().replace(/^www\./, "").replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
}
/** listing_feeds source_slug (the platform key) for a dealer host. */
export function dealerFeedSlug(host: string): string {
  return "dlr_" + host.toLowerCase().replace(/^www\./, "").replace(/[^a-z0-9]+/g, "_").replace(/^_|_$/g, "");
}
