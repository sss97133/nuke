/**
 * Link handling for alert emails: extraction (text + html hrefs), cleaning, junk /
 * unsubscribe filtering, and click-tracking redirect resolution.
 *
 * Email services wrap every link in a redirect on their own domain (Klaviyo
 * ctrk.klclick1.com/l/<id>, Mailchimp us.list-manage.com/<code>, SendGrid .../ls/click,
 * Salesforce MC click.em.<brand>.com, Constant Contact rs6.net/tn.jsp, Emma t.e2ma.net, ...).
 * The listing URL only exists at the end of that redirect, so we follow it (GET, manual
 * redirects, hop limit, timeout, cap) before matching listing-URL patterns.
 */

// ─── Skipped links ────────────────────────────────────────────────

/** Never fetch, never follow, never queue: unsubscribe / opt-out / preference management. */
export const SKIP_LINK_RE = /unsubscrib|opt[-_ ]?out|preferences?|manage/i;

/**
 * Mailchimp's click-tracking domain is literally "list-manage.com", so a plain "manage" keyword
 * test would skip every Mailchimp link. Its *host* is neutralised before testing; the path and
 * query still count, and Mailchimp's own /unsubscribe, /profile and /about endpoints are skipped.
 */
const MAILCHIMP_HOST_RE = /(?:^|\.)list-manage\d*\.com$/i;
const MAILCHIMP_ACCOUNT_PATH_RE = /^\/(?:unsubscribe|profile|about|forward|vcard)(?:[/?#]|$)/i;

function skipTarget(url: string): string {
  try {
    const u = new URL(url);
    if (MAILCHIMP_HOST_RE.test(u.hostname)) {
      if (MAILCHIMP_ACCOUNT_PATH_RE.test(u.pathname)) return "unsubscribe";
      return "mailchimp-click" + u.pathname + u.search;
    }
  } catch (_) { /* not a URL; test as-is */ }
  return url;
}

export function isSkippedLink(url: string): boolean {
  const target = skipTarget(url);
  const forms = [target];
  try {
    forms.push(decodeURIComponent(target));
  } catch (_) { /* malformed escape */ }
  return forms.some((u) => SKIP_LINK_RE.test(u));
}

/** Anchor / label text that marks a link as unsubscribe or preference management. */
export const SKIP_LABEL_RE =
  /unsubscrib|opt[-_ ]?out|(?:email|subscription|notification|communication)s?\s+preferences|manage\s+(?:your\s+)?(?:email|subscriptions?|notifications?|preferences?|account)|update\s+(?:your\s+)?(?:profile|preferences|email)|no longer want/i;

/** Non-listing noise that is never worth fetching or queueing. */
export function isJunkUrl(url: string): boolean {
  const junkPatterns = [
    /unsubscribe/i,
    /email-preferences/i,
    /manage.*notifications/i,
    /\.(?:png|jpe?g|gif|svg|webp|ico|css|js|woff2?)(?:[?#]|$)/i,
    /pixel/i,
    /beacon/i,
    /fonts\.googleapis/i,
    /schema\.org/i,
    /w3\.org/i,
  ];
  return junkPatterns.some((p) => p.test(url));
}

// ─── Extraction ───────────────────────────────────────────────────

const ENTITY_MAP: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", "#x2F": "/", "#x2f": "/" };

export function decodeEntities(s: string): string {
  return s
    .replace(/&(amp|lt|gt|quot|apos|#x2f);/gi, (_, e: string) => ENTITY_MAP[e] ?? ENTITY_MAP[e.toLowerCase()] ?? _)
    .replace(/&#(\d+);/g, (_, n: string) => String.fromCodePoint(parseInt(n, 10)))
    .replace(/&#x([0-9a-f]+);/gi, (_, n: string) => String.fromCodePoint(parseInt(n, 16)));
}

/** Tracking-only query params: removed from every URL we keep (other params survive). */
const TRACKING_PARAM_RE =
  /^(?:utm_[a-z0-9_]+|_kx|_cldee|mc_cid|mc_eid|gclid|fbclid|msclkid|yclid|dclid|igshid|mkt_tok|_hsenc|_hsmi|hsctatracking|vero_id|vero_conv|ss_source|sfmc_[a-z_]+)$/i;

/** Entity-decode and strip trailing punctuation/brackets left over from "label (url)." text. */
export function trimUrl(url: string): string {
  return decodeEntities(url.trim()).replace(/[)\]}>"'.,;:!?]+$/, "");
}

/** trimUrl + drop fragment and tracking-only params (and the whole query when dropQuery). */
export function cleanUrl(url: string, opts: { dropQuery?: boolean } = {}): string {
  let u = trimUrl(url);
  try {
    const parsed = new URL(u);
    parsed.hash = "";
    parsed.pathname = parsed.pathname.replace(/\/{2,}/g, "/"); // dR LIVE redirects to //auction/<slug>
    if (opts.dropQuery) {
      parsed.search = "";
    } else {
      for (const k of [...parsed.searchParams.keys()]) {
        if (TRACKING_PARAM_RE.test(k)) parsed.searchParams.delete(k);
      }
    }
    u = parsed.toString();
  } catch (_) {
    u = u.split("#")[0].split("?utm_")[0];
  }
  return u.replace(/\/+$/, "");
}

export interface FoundLink {
  url: string;
  /** Text next to the link ("label (url)" label, or anchor text) used to spot unsubscribe links. */
  label: string;
}

/** Every http(s) URL in a plain-text body ("label (https://...)" and bare URLs), with its label. */
export function urlsFromText(text: string): FoundLink[] {
  const out: FoundLink[] = [];
  const re = /https?:\/\/[^\s"'<>]+/gi;
  let m: RegExpExecArray | null;
  let prevEnd = 0;
  while ((m = re.exec(text)) !== null) {
    // label = up to 80 chars before the link, not crossing the previous link
    const before = text.slice(Math.max(prevEnd, m.index - 80), m.index);
    out.push({ url: m[0], label: before.split(/\n/).slice(-2).join(" ") });
    prevEnd = m.index + m[0].length;
  }
  return out;
}

/** Every <a href> in an html body (quoted or bare), entities decoded; mailto:/tel:/js skipped. */
export function hrefsFromHtml(html: string): FoundLink[] {
  const out: FoundLink[] = [];
  const re = /<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))[^>]*>([\s\S]{0,300}?)<\/a>/gi;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html)) !== null) {
    const href = decodeEntities((m[1] ?? m[2] ?? m[3] ?? "").trim());
    if (/^https?:\/\//i.test(href)) out.push({ url: href, label: decodeEntities(m[4].replace(/<[^>]*>/g, " ")).replace(/\s+/g, " ").trim() });
  }
  return out;
}

// ─── Click-tracking detection ─────────────────────────────────────

/** Known email-service tracking hosts. */
const TRACKER_HOST_RES: RegExp[] = [
  /(?:^|\.)klclick\d*\.com$/i, // Klaviyo
  /^ctrk\./i, // Klaviyo custom tracking domains
  /(?:^|\.)list-manage\.com$/i, // Mailchimp
  /(?:^|\.)e2ma\.net$/i, // Emma
  /(?:^|\.)hubspotlinks\.com$/i, // HubSpot
  /(?:^|\.)hubspotemail\.net$/i,
  /(?:^|\.)sendgrid\.net$/i, // SendGrid
  /(?:^|\.)braze\.com$/i, // Braze
  /(?:^|\.)exct\.net$/i, // Salesforce Marketing Cloud
  /(?:^|\.)exacttarget\.com$/i,
  /(?:^|\.)rs6\.net$/i, // Constant Contact
  /(?:^|\.)icptrack\.com$/i,
  /(?:^|\.)constantcontact\.com$/i,
  /(?:^|\.)iterable\.com$/i, // Iterable
  /(?:^|\.)mandrillapp\.com$/i,
  /(?:^|\.)pstmrk\.it$/i, // Postmark
  /(?:^|\.)sparkpostmail\.com$/i,
  /(?:^|\.)spgo\.io$/i,
  /(?:^|\.)clickdimensions\.com$/i,
  /(?:^|\.)cmail\d*\.com$/i, // Campaign Monitor
  /(?:^|\.)createsend\d*\.com$/i,
  /(?:^|\.)mailgun\.org$/i,
  /(?:^|\.)customeriomail\.com$/i,
  /(?:^|\.)sailthru\.com$/i,
  /(?:^|\.)sendibt\d*\.com$/i, // Brevo
];

/** Brand-owned tracking subdomains: click.em.bonhams.com, elink.rmsothebys.com, url5778.brand.com, ... */
const TRACKER_LABEL_RE = /^(?:click|clicks|clk|ctrk|trk|trck|track|tracking|links?|lnk|elink|redirect|url\d+|mta\d*|trackemail)$/i;

/** Path shapes that identify a redirector regardless of host. */
const TRACKER_PATH_RES: RegExp[] = [
  /\/ls\/click(?:\?|$)/i, // SendGrid
  /\/wf\/click(?:\?|$)/i,
  /\/track\/click(?:\?|\/|$)/i, // Mailchimp / Mandrill
  /\/e3t\/Ctc\//i, // HubSpot
  /\/u\/click(?:\?|$)/i,
  /\/tn\.jsp(?:\?|$)/i, // Constant Contact
  /\/e\/c\/[A-Za-z0-9_-]{16,}/, // Emma-style
  /\/ss\/c\/[A-Za-z0-9_-]{16,}/, // Braze/Sailthru-style
  /\/(?:mpss|ear)\/c\//i,
  /\/m\/\d+\/\d+\/[0-9a-z-]{10,}\/\d+\/\d+\/[0-9a-f-]{20,}$/i, // elink.*/m/1/<n>/<hash>/<n>/<n>/<uuid>
  /\/redirect(?:\?|\/|$)/i,
];

export function isTrackingUrl(url: string): boolean {
  let u: URL;
  try {
    u = new URL(url);
  } catch (_) {
    return false;
  }
  const host = u.hostname.toLowerCase();
  if (TRACKER_HOST_RES.some((r) => r.test(host))) return true;
  if (TRACKER_LABEL_RE.test(host.split(".")[0]) && host.split(".").length >= 3) return true;
  return TRACKER_PATH_RES.some((r) => r.test(u.pathname + u.search));
}

// ─── SSRF guard ───────────────────────────────────────────────────

/** Only public http(s) hosts on the default ports; no credentials, no IP literals in private space. */
export function isFetchableUrl(url: string): boolean {
  let u: URL;
  try {
    u = new URL(url);
  } catch (_) {
    return false;
  }
  if (u.protocol !== "https:" && u.protocol !== "http:") return false;
  if (u.username || u.password) return false;
  if (u.port && u.port !== "80" && u.port !== "443") return false;
  const host = u.hostname.toLowerCase().replace(/\.$/, "");
  if (!host || host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") || host.endsWith(".internal") || host.endsWith(".localdomain")) return false;
  if (host.startsWith("[") || host.includes(":")) return false; // IPv6 literal
  const v4 = host.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (v4) {
    const [a, b] = [Number(v4[1]), Number(v4[2])];
    if (a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || a >= 224 || (a === 100 && b >= 64 && b <= 127)) return false;
  }
  if (/^\d+$/.test(host.replace(/\./g, "")) && !v4) return false; // decimal / odd IP forms
  if (!host.includes(".")) return false;
  return true;
}

// ─── Redirect resolution ──────────────────────────────────────────

export type FetchLike = (url: string, init?: RequestInit) => Promise<Response>;

export interface ResolveOptions {
  fetchImpl?: FetchLike;
  maxHops?: number;
  timeoutMs?: number;
  /** Max tracking links resolved per email. */
  maxLinks?: number;
  concurrency?: number;
  /** Wall-clock budget for the whole email, ms. */
  budgetMs?: number;
}

export interface ResolvedLink {
  original: string;
  final: string;
  hops: number;
  status: "resolved" | "direct" | "skipped" | "unsafe" | "unresolved" | "error" | "capped";
  error?: string;
}

const UA = "Mozilla/5.0 (compatible; NukeAlertBot/1.0; +https://nuke.ag)";

async function readHead(res: Response, limit: number): Promise<string> {
  try {
    const reader = res.body?.getReader();
    if (!reader) return "";
    const dec = new TextDecoder();
    let out = "";
    while (out.length < limit) {
      const { done, value } = await reader.read();
      if (done) break;
      out += dec.decode(value, { stream: true });
    }
    await reader.cancel().catch(() => {});
    return out.slice(0, limit);
  } catch (_) {
    return "";
  }
}

const META_REFRESH_RE = /<meta[^>]+http-equiv\s*=\s*["']?refresh["']?[^>]*content\s*=\s*["']?\s*\d+\s*;\s*url\s*=\s*['"]?([^"'>\s]+)/i;
const JS_REDIRECT_RE = /(?:window\.|document\.)?location(?:\.href)?\s*(?:=|\.replace\(|\.assign\()\s*["']([^"']+)["']/i;

/** Follow one tracking link to its final URL. Never fetches unsubscribe/opt-out/preference links. */
export async function resolveRedirect(url: string, opts: ResolveOptions = {}): Promise<ResolvedLink> {
  // Tracking redirects must be read hop by hop (redirect:"manual"); archiveFetch caches and snapshots pages.
  const fetchImpl = opts.fetchImpl ?? ((u: string, init?: RequestInit) => fetch(u, init)); // guardrail-allow: raw-fetch
  const maxHops = opts.maxHops ?? 5;
  const timeoutMs = opts.timeoutMs ?? 4000;
  let cur = url;
  for (let hop = 0; hop <= maxHops; hop++) {
    if (isSkippedLink(cur)) return { original: url, final: cur, hops: hop, status: "skipped" };
    if (!isFetchableUrl(cur)) return { original: url, final: cur, hops: hop, status: "unsafe" };
    let res: Response;
    try {
      res = await fetchImpl(cur, {
        method: "GET",
        redirect: "manual",
        headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml,*/*;q=0.8" },
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (e) {
      return { original: url, final: cur, hops: hop, status: "error", error: String((e as Error)?.message ?? e).slice(0, 120) };
    }
    let next: string | null = null;
    if (res.status >= 300 && res.status < 400) {
      const loc = res.headers.get("location");
      await res.body?.cancel().catch(() => {});
      if (!loc) return { original: url, final: cur, hops: hop, status: "unresolved", error: "3xx without location" };
      try {
        next = new URL(decodeEntities(loc), cur).toString();
      } catch (_) {
        return { original: url, final: cur, hops: hop, status: "error", error: "bad location" };
      }
    } else if (res.ok && /html/i.test(res.headers.get("content-type") ?? "") && isTrackingUrl(cur)) {
      // Some trackers answer 200 with a meta-refresh / JS redirect page.
      const head = await readHead(res, 16384);
      const m = head.match(META_REFRESH_RE) ?? (head.length < 4096 ? head.match(JS_REDIRECT_RE) : null);
      if (m) {
        try {
          next = new URL(decodeEntities(m[1]), cur).toString();
        } catch (_) { /* ignore */ }
      }
    } else {
      await res.body?.cancel().catch(() => {});
    }
    if (!next) {
      const status = hop === 0 && isTrackingUrl(cur) ? "unresolved" : hop === 0 ? "direct" : "resolved";
      return { original: url, final: cur, hops: hop, status };
    }
    cur = next;
    // Only chase redirects that are still email-service tracking hops; the destination page itself is never fetched.
    if (!isTrackingUrl(cur) && !isSkippedLink(cur)) return { original: url, final: cur, hops: hop + 1, status: "resolved" };
  }
  return { original: url, final: cur, hops: maxHops, status: "unresolved", error: "hop limit" };
}

/** Anchor / label text of links that are never a listing: social profiles, web view, app stores, address book. */
export const NON_LISTING_LABEL_RE =
  /^\W*(?:\[image:\s*)?(?:facebook|instagram|x|twitter|youtube|linkedin|tiktok|pinterest|threads)\s*\]?\W*$|view\s+(?:this\s+email\s+)?(?:in\s+(?:your\s+)?browser|online)|add us to your address book/i;

/** Social networks and video hosts: a tracking link that lands here is never a listing. */
const NON_LISTING_HOST_RE = /(?:^|\.)(?:facebook\.com|instagram\.com|twitter\.com|x\.com|youtube\.com|youtu\.be|linkedin\.com|tiktok\.com|pinterest\.com|threads\.net)$/i;

export function isNonListingLabel(label: string): boolean {
  return NON_LISTING_LABEL_RE.test(label.trim());
}

export function isNonListingHost(url: string): boolean {
  try {
    return NON_LISTING_HOST_RE.test(new URL(url).hostname);
  } catch (_) {
    return false;
  }
}

/** Tracking link plus the label text beside it (used to skip obvious non-listing links). */
export interface TrackingCandidate {
  url: string;
  label?: string;
}

/** Max tracking links resolved per email. */
export const DEFAULT_MAX_LINKS = 300;
/** Wall-clock budget for resolving one email's tracking links, ms (edge wall clock is several minutes). */
export const DEFAULT_BUDGET_MS = 60000;

/**
 * Resolve every tracking link in "urls" (de-duplicated, capped, bounded concurrency, time budget).
 * Links are taken in the order given (listing order in the email). A link whose label is an obvious
 * non-listing (social icon, view in browser) is not fetched; once one link resolves to a social/video
 * host, later links with that same label are not fetched either. Identical tracking URLs are resolved once.
 * Returns original -> ResolvedLink. Non-tracking URLs are not fetched.
 */
export async function resolveTrackingLinks(
  urls: (string | TrackingCandidate)[],
  opts: ResolveOptions = {},
): Promise<Map<string, ResolvedLink>> {
  const maxLinks = opts.maxLinks ?? DEFAULT_MAX_LINKS;
  const concurrency = Math.max(1, opts.concurrency ?? 8);
  const deadline = Date.now() + (opts.budgetMs ?? DEFAULT_BUDGET_MS);
  const out = new Map<string, ResolvedLink>();
  const todo: string[] = [];
  const labels = new Map<string, string>();
  const seen = new Set<string>();
  for (const c of urls) {
    const u = typeof c === "string" ? c : c.url;
    const label = typeof c === "string" ? "" : (c.label ?? "");
    if (seen.has(u)) continue;
    seen.add(u);
    if (!isTrackingUrl(u)) continue;
    if (isSkippedLink(u)) {
      out.set(u, { original: u, final: u, hops: 0, status: "skipped" });
      continue;
    }
    if (label && isNonListingLabel(label)) {
      out.set(u, { original: u, final: u, hops: 0, status: "skipped", error: "non-listing label" });
      continue;
    }
    if (todo.length >= maxLinks) {
      out.set(u, { original: u, final: u, hops: 0, status: "capped" });
      continue;
    }
    labels.set(u, label.trim());
    todo.push(u);
  }
  // labels proven to lead to social/video hosts by an earlier link in this email
  const socialLabels = new Set<string>();
  let next = 0;
  const worker = async () => {
    while (next < todo.length) {
      const u = todo[next++];
      const label = labels.get(u) ?? "";
      if (label && socialLabels.has(label)) {
        out.set(u, { original: u, final: u, hops: 0, status: "skipped", error: "label seen on social host" });
        continue;
      }
      if (Date.now() > deadline) {
        out.set(u, { original: u, final: u, hops: 0, status: "capped", error: "time budget" });
        continue;
      }
      const r = await resolveRedirect(u, opts);
      if (label && (r.status === "resolved" || r.status === "unresolved") && isNonListingHost(r.final)) socialLabels.add(label);
      out.set(u, r);
    }
  };
  await Promise.all(Array.from({ length: Math.min(concurrency, todo.length) }, worker));
  return out;
}

// ─── Article pages (opt-in per source) ────────────────────────────

export interface ArticleFetch {
  url: string;
  status: "ok" | "skipped" | "unsafe" | "error";
  httpStatus?: number;
  html: string;
  error?: string;
}

/**
 * Fetch one source article page (GET, redirects followed, timeout, size cap) so its listing
 * links can be read. Never fetches unsubscribe/opt-out/preference links or non-public hosts.
 */
export async function fetchArticlePage(url: string, opts: ResolveOptions & { maxBytes?: number } = {}): Promise<ArticleFetch> {
  const fetchImpl = opts.fetchImpl ?? ((u: string, init?: RequestInit) => fetch(u, init)); // guardrail-allow: raw-fetch
  if (isSkippedLink(url)) return { url, status: "skipped", html: "" };
  if (!isFetchableUrl(url)) return { url, status: "unsafe", html: "" };
  try {
    const res = await fetchImpl(url, {
      method: "GET",
      redirect: "follow",
      headers: { "user-agent": UA, accept: "text/html,application/xhtml+xml,*/*;q=0.8" },
      signal: AbortSignal.timeout(opts.timeoutMs ?? 8000),
    });
    if (!res.ok) {
      await res.body?.cancel().catch(() => {});
      return { url, status: "error", httpStatus: res.status, html: "", error: "HTTP " + res.status };
    }
    const html = await readHead(res, opts.maxBytes ?? 1_500_000);
    return { url, status: "ok", httpStatus: res.status, html };
  } catch (e) {
    return { url, status: "error", html: "", error: String((e as Error)?.message ?? e).slice(0, 120) };
  }
}
