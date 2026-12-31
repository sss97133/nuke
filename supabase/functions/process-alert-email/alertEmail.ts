/**
 * Pure core of process-alert-email: normalise the inbound payload, detect the source,
 * resolve click-tracking redirects and pick the listing URLs. No database access here, so
 * it is unit-testable with a fake fetch (alertEmail.test.ts).
 */

import { detectSource, type Detection, type SourceConfig } from "./sources.ts";
import {
  cleanUrl,
  hrefsFromHtml,
  isJunkUrl,
  isSkippedLink,
  SKIP_LABEL_RE,
  fetchArticlePage,
  resolveTrackingLinks,
  trimUrl,
  urlsFromText,
  isTrackingUrl,
  type ResolvedLink,
  type ResolveOptions,
} from "./links.ts";

export interface InboundEmail {
  from: string;
  to: string;
  subject: string;
  text: string;
  html: string;
  messageId: string;
  /** The mail reader cut the body (e.g. at 50,000 chars): listings past the cut are missing. */
  truncated?: boolean;
}

/** The inbox reader truncates bodies at 50,000 characters. */
export const READER_BODY_CAP = 50000;

const truthy = (v: unknown) => v === true || v === "true" || v === 1;

/**
 * A body is truncated when the caller says so (truncated / bodyTruncated), or when a body is exactly at
 * the reader's cap and ends inside a URL (the cut split a link).
 */
export function isTruncatedBody(body: Record<string, unknown>, text: string, html: string): boolean {
  if (["truncated", "bodyTruncated", "body_truncated", "textTruncated"].some((k) => truthy(body[k]))) return true;
  for (const b of [text, html]) {
    if (b.length >= READER_BODY_CAP && /https?:\/\/[^\s"'<>]*$/.test(b)) return true;
  }
  return false;
}

const str = (v: unknown): string => (typeof v === "string" ? v : v == null ? "" : String(v));
const first = (o: Record<string, unknown>, keys: string[]): string => {
  for (const k of keys) if (o[k] != null && o[k] !== "") return str(o[k]);
  return "";
};

/** Accepts the routine's JSON ({from,to,subject,text,html?,messageId}), Postmark and generic shapes. */
export function normalizeInbound(body: Record<string, unknown>): InboundEmail {
  return {
    from: first(body, ["From", "from", "sender"]),
    to: first(body, ["To", "to", "recipient"]),
    subject: first(body, ["Subject", "subject"]),
    text: first(body, ["TextBody", "text", "body_plain", "stripped_text", "body"]),
    html: first(body, ["HtmlBody", "html", "htmlBody", "html_body", "body_html"]),
    messageId: first(body, ["MessageID", "messageId", "message_id", "Message-Id"]),
    truncated: isTruncatedBody(body, first(body, ["TextBody", "text", "body_plain", "stripped_text", "body"]),
      first(body, ["HtmlBody", "html", "htmlBody", "html_body", "body_html"])),
  };
}

// ─── Hints ────────────────────────────────────────────────────────

export function parseYearMakeModel(
  subject: string,
  text: string,
): Partial<{ year: number; make: string; model: string; title: string; price: number }> {
  const patterns = [
    /(\d{4})\s+([A-Z][a-z]+(?:\s*-\s*[A-Z][a-z]+)?)\s+([A-Za-z0-9][\w\s-]+)/,
    /(\d{4})\s+(\w+)\s+(\w+)/,
  ];
  for (const pattern of patterns) {
    const match = subject.match(pattern);
    if (match) {
      const year = parseInt(match[1], 10);
      if (year >= 1900 && year <= 2030) {
        return { year, make: match[2], model: match[3].trim(), title: match[0].trim() };
      }
    }
  }
  const priceMatch = (subject + " " + text.slice(0, 500)).match(/\$([0-9,]+)/);
  const price = priceMatch ? parseInt(priceMatch[1].replace(/,/g, ""), 10) : undefined;
  if (price && price > 100 && price < 100_000_000) return { price };
  return {};
}

// ─── Extraction ───────────────────────────────────────────────────

export interface ArticleSummary {
  /** distinct article pages the source's resolved links landed on */
  found: number;
  fetched: number;
  failed: number;
  capped: number;
  listings: number;
}

/** Max article pages fetched per email (each article is fetched once). */
export const MAX_ARTICLE_FETCHES = 6;

export interface IdSummary {
  /** distinct listing ids named in the mail */
  found: number;
  /** ids the sitemap lists (queued) */
  resolved: number;
  /** ids the sitemap does not list (not queued) */
  missing: string[];
  sitemap: "ok" | "error" | "unsafe" | "skipped" | "empty";
}

/** Sitemap index per source, reused for 10 minutes so a batch of mail fetches it once. */
const sitemapCache = new Map<string, { at: number; index: Map<string, string> }>();
const SITEMAP_TTL_MS = 10 * 60 * 1000;

/** Test hook: forget cached sitemaps. */
export function clearSitemapCache(): void {
  sitemapCache.clear();
}

async function sitemapIndex(
  source: SourceConfig,
  opts: ResolveOptions,
): Promise<{ status: IdSummary["sitemap"]; index: Map<string, string> }> {
  const r = source.idResolver!;
  const hit = sitemapCache.get(r.sitemapUrl);
  if (hit && Date.now() - hit.at < SITEMAP_TTL_MS) return { status: "ok", index: hit.index };
  const got = await fetchArticlePage(r.sitemapUrl, { fetchImpl: opts.fetchImpl, maxBytes: 8_000_000, timeoutMs: 15000 });
  if (got.status !== "ok") return { status: got.status === "unsafe" || got.status === "skipped" ? got.status : "error", index: new Map() };
  const index = new Map<string, string>();
  for (const m of got.html.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/gi)) {
    const url = cleanUrl(decodeLoc(m[1]), { dropQuery: true });
    if (!source.urlPatterns.some((p) => p.test(url))) continue;
    const id = r.idOf(url);
    if (id && !index.has(id)) index.set(id, url);
  }
  if (index.size === 0) return { status: "empty", index };
  sitemapCache.set(r.sitemapUrl, { at: Date.now(), index });
  return { status: "ok", index };
}

const decodeLoc = (s: string) => s.replace(/&amp;/g, "&").trim();

/** Every src="..." in the html (images carry listing ids for some sources). */
function srcsFromHtml(html: string): string[] {
  const out: string[] = [];
  for (const m of (html || "").matchAll(/\bsrc\s*=\s*["']([^"']+)["']/gi)) out.push(m[1].replace(/&amp;/g, "&"));
  return out;
}

const GENERIC_LISTING_RE = /(?:listing|vehicle|auction|item|detail|classified|\/cars\/|\/auto\/|\/motors\/|\/for-sale\/)/i;
const NOT_A_LISTING_RE = /\/(?:blogs?|news|stories|articles?|magazine|press|about|careers|help|support|faq|terms|privacy|contact)(?:[/?#-]|$)/i;

export interface TrackingSummary {
  links: number;
  resolved: number;
  unresolved: number;
  skipped: number;
  capped: number;
  errors: number;
}

export interface ExtractResult {
  source: SourceConfig | null;
  detectedBy: Detection["by"];
  tag: string | null;
  urls: string[];
  /** listing url -> the tracking url it was resolved from (only for resolved ones) */
  resolvedFrom: Record<string, string>;
  tracking: TrackingSummary;
  /** final URLs (query stripped) that were reachable but matched no listing pattern, for debugging */
  unmatched: string[];
  /** Article pages followed (opt-in sources only): fetched count, listing links found on them. */
  articles: ArticleSummary;
  /** Listing ids read from the mail and resolved through the source's sitemap (idResolver sources only). */
  ids?: IdSummary;
  hints: Partial<{ year: number; make: string; model: string; price: number; title: string }>;
}

export async function extractListings(email: InboundEmail, opts: ResolveOptions = {}): Promise<ExtractResult> {
  const det = detectSource(email.from, email.subject, email.to);
  const source = det.source;

  // 1. candidates: html hrefs first (authoritative anchors), then every URL in the text body
  const seen = new Set<string>();
  const candidates: string[] = [];
  const labels = new Map<string, string>();
  for (const { url: raw, label } of [...hrefsFromHtml(email.html), ...urlsFromText(email.text)]) {
    const u = trimUrl(raw);
    if (!u || seen.has(u) || isSkippedLink(u) || SKIP_LABEL_RE.test(label)) continue;
    seen.add(u);
    candidates.push(u);
    labels.set(u, label);
  }

  // 2. resolve click-tracking redirects (never follows unsubscribe/opt-out/preferences links)
  // Sources resolved by listing id (idResolver) never have their tracking links requested.
  const resolved: Map<string, ResolvedLink> = source?.idResolver
    ? new Map()
    : await resolveTrackingLinks(candidates.map((url) => ({ url, label: labels.get(url) ?? "" })), opts);
  const tracking: TrackingSummary = { links: resolved.size, resolved: 0, unresolved: 0, skipped: 0, capped: 0, errors: 0 };
  const finals: { url: string; from?: string }[] = [];
  for (const u of candidates) {
    const r: ResolvedLink | undefined = resolved.get(u);
    if (!r) {
      if (!isJunkUrl(u)) finals.push({ url: u });
      continue;
    }
    if (r.status === "resolved") {
      tracking.resolved++;
      if (!isSkippedLink(r.final) && !isJunkUrl(r.final)) finals.push({ url: r.final, from: u });
    } else if (r.status === "skipped") tracking.skipped++;
    else if (r.status === "capped") tracking.capped++;
    else if (r.status === "error" || r.status === "unsafe") tracking.errors++;
    else tracking.unresolved++;
  }

  // 3. listing-URL matching (source patterns; generic fallback only when the source is unknown)
  const urls: string[] = [];
  const resolvedFrom: Record<string, string> = {};
  const unmatched: string[] = [];
  const ctx = { from: email.from, to: email.to, subject: email.subject, tag: det.tag };
  for (const { url, from } of finals) {
    const probe = cleanUrl(url);
    let keep: string | null = null;
    if (source) {
      if (source.urlPatterns.some((p) => p.test(probe)) && (!source.contextGate || source.contextGate(probe, ctx))) {
        keep = cleanUrl(url, { dropQuery: source.dropQuery });
      }
    } else if (GENERIC_LISTING_RE.test(probe) && !NOT_A_LISTING_RE.test(probe) && !isTrackingUrl(probe)) {
      keep = probe;
    }
    if (keep) {
      if (!urls.includes(keep)) {
        urls.push(keep);
        if (from) resolvedFrom[keep] = from;
      }
    } else if (unmatched.length < 25 && !isTrackingUrl(probe)) {
      const bare = cleanUrl(url, { dropQuery: true });
      if (!unmatched.includes(bare)) unmatched.push(bare);
    }
  }

  // 3b. opt-in article follow: for a known source, a resolved link that is that source's article page
  // (e.g. a ClassicCars.com journal "Pick of the Day") is fetched once, and the listing links on it are kept.
  const articles: ArticleSummary = { found: 0, fetched: 0, failed: 0, capped: 0, listings: 0 };
  if (source?.articlePatterns?.length) {
    const isListing = (u: string) => source.urlPatterns.some((p) => p.test(u)) && (!source.contextGate || source.contextGate(u, ctx));
    const pages: { url: string; from?: string }[] = [];
    for (const { url, from } of finals) {
      const probe = cleanUrl(url);
      if (isListing(probe) || !source.articlePatterns.some((p) => p.test(probe))) continue;
      const page = cleanUrl(url, { dropQuery: true });
      if (!pages.some((p) => p.url === page)) pages.push({ url: page, from });
    }
    articles.found = pages.length;
    for (const page of pages) {
      if (articles.fetched >= MAX_ARTICLE_FETCHES) {
        articles.capped++;
        continue;
      }
      articles.fetched++;
      const got = await fetchArticlePage(page.url, { fetchImpl: opts.fetchImpl });
      if (got.status !== "ok") {
        articles.failed++;
        continue;
      }
      for (const { url: href, label } of hrefsFromHtml(got.html)) {
        const probe = cleanUrl(href);
        if (isSkippedLink(probe) || SKIP_LABEL_RE.test(label) || isJunkUrl(probe) || !isListing(probe)) continue;
        const keep = cleanUrl(href, { dropQuery: source.dropQuery });
        if (!urls.includes(keep)) {
          urls.push(keep);
          resolvedFrom[keep] = page.from ?? page.url;
          articles.listings++;
        }
      }
    }
  }

  // 3c. opt-in listing ids: mail that names listings only by id behind a redirector that is never followed.
  // Ids come from every link and image of the mail; only ids the source's public sitemap lists are queued.
  let ids: IdSummary | undefined;
  if (source?.idResolver) {
    const found: string[] = [];
    for (const u of [...candidates, ...srcsFromHtml(email.html)]) {
      const id = source.idResolver.idOf(trimUrl(u));
      if (id && !found.includes(id)) found.push(id);
    }
    ids = { found: found.length, resolved: 0, missing: [], sitemap: "skipped" };
    if (found.length > 0) {
      const sm = await sitemapIndex(source, opts);
      ids.sitemap = sm.status;
      for (const id of found) {
        const url = sm.index.get(id);
        if (!url) {
          ids.missing.push(id);
          continue;
        }
        ids.resolved++;
        if (!urls.includes(url)) {
          urls.push(url);
          resolvedFrom[url] = "listing id " + id;
        }
      }
    }
  }

  // 4. hints: a subject-derived title/year/make/price only describes a single-listing mail
  const hints = urls.length === 1 ? (source?.parseHints ? source.parseHints(email.subject, email.text) : parseYearMakeModel(email.subject, email.text)) : {};

  return { source, detectedBy: det.by, tag: det.tag, urls, resolvedFrom, tracking, unmatched, hints, articles, ...(ids ? { ids } : {}) };
}
