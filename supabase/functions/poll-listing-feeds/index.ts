/**
 * POLL LISTING FEEDS
 *
 * Polls RSS/Atom feeds from configured sources (Craigslist, BaT, Hemmings, etc.)
 * and queues new listings into import_queue. No accounts, no subscriptions,
 * no email -- just direct feed polling.
 *
 * Called on a schedule via pg_cron or manually.
 * Each invocation processes a batch of feeds that are due for polling.
 *
 * POST body (optional):
 *   { "source": "craigslist" }  -- only poll feeds for a specific source
 *   { "feed_id": "uuid" }      -- poll a specific feed
 *   { "batch_size": 10 }       -- how many feeds to poll (default: 10)
 *   { "force": true }          -- ignore poll interval, poll now
 *
 * Fetch strategies:
 *   - Default: fetch feed_url directly and parse RSS/Atom XML.
 *   - mecum_public_index: reuse the public JSON index for bounded upcoming-lot discovery.
 *   - search_criteria.fetch_strategy = "firecrawl_html": Craigslist killed RSS,
 *     so the search page is fetched as curated HTML, listing detail URLs are
 *     extracted from the HTML/markdown, and unknown ones are POSTed to the
 *     `ingest` edge function (capped per poll). Craigslist uses one identified
 *     public request through archiveFetch, without a paid renderer or
 *     immediate access-denial retries. The static search page carries a full page of /view/d/ share links (verified
 *     2026-07-01). Failures are ALWAYS written to the feed row
 *     (last_error / error_count) -- a silent 0 is a lie.
 */

import { runCraigslistCards } from "./cards.ts";
import { cardPriority, readCardHints, type CardPriority } from "./cardPriority.ts";
import { countPreferred, orderByTaste, readUrlTaste, type TasteSummary } from "./taste.ts";
import { isWaitingCardsFeed, otherCraigslistRunActive, readWaitingCards, STOP_BEFORE_POLL_MS, waitingReadStopAt, type WaitingCardsReceipt } from "./waitingCards.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { parse } from "https://esm.sh/parse5@7.3.0";
import { firecrawlScrape } from "../_shared/firecrawl.ts";
import { firecrawlGate, ALLOWANCE_EXHAUSTED } from "../_shared/firecrawlGate.ts";
import { archiveFetch, isAwsWafChallengeHtml, isGarbageHtml } from "../_shared/archiveFetch.ts";
import { HAGERTY, hagertyArchivePage } from "../_shared/hagertyDoor.ts";
import { DEALERS, dealerListing, dealerOwnLinks, dealerPace, dealerParserVersion, dealerPreferredFirst, dealerSpecies, isDealerPlatform, type DealerPlatform } from "../_shared/dealerParser.ts";
import { dealerReadIsFresh, ownListings, rotatingAddress, sitemapLastmods } from "./dealerSitemap.ts";
import { gatewayInventoryUrls } from "../_shared/gatewayParser.ts";
import { readGatewayBrowserCapture } from "../_shared/gatewayCapture.ts";
import { fetchMecumFeedUrls } from "../_shared/mecumSearch.ts";
import { fetchCraigslistFeed, siteRefusal } from "./feedFetch.ts";
import { extractCraigslistCanonicalUrls } from "../_shared/urlNormalization.ts";
import { isGarbageMake } from "../_shared/normalizeVehicle.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { captureLedgerFields } from "./captureLedger.ts";
import { createIntakeRunReceipt } from "../_shared/extractionMetrics.ts";
import {
  ledgerWriteFor,
  planIngests,
  readLandedBatch,
  shouldLedger,
  intakeThrottle,
  selectIntakeFeeds,
  createIntakeBudget,
  type IntakeBudget,
  type IngestOutcome,
  type LedgerKnown,
} from "./ledger.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { noticeFrom, sweepCraigslistRemovals } from "./removal.ts";
import { parseKslSearchCards } from "./kslCards.ts";
import { splitByYear } from "./yearFilter.ts";
import { selectCollectingCarsReplay } from "./collectingCarsReplay.ts";
import { prepareCollectingCarsHistory } from "./collectingCarsHistory.ts";
// Native history preparation also admits bounded, explicitly configured retained discovery manifests.
import { nextYield } from "./schedule.ts";
import { ingestFailedMessage, parsedZeroMessage } from "./failureMessage.ts";
import { pollPurplewave } from "./purplewave.ts";
import { withScheduledLots } from "./scheduledLots.ts";
import { pollMcCormick } from "./mccormick.ts";
import { CC_LISTING_METHOD, CC_OBSERVATION_COLUMNS, collectingCarsReceipt, collectingCarsAdmissionMatches,
  prepareCollectingCarsLedger, planCollectingCarsIngests, collectingCarsCaptureInterval, readCollectingCarsInventory, type CollectingCarsReceipt } from "./collectingCars.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
};

// ─── RSS/Atom Parsing ─────────────────────────────────────────────

interface FeedItem {
  title: string;
  link: string;
  published: string | null;
  description: string | null;
}

function parseRSS(xml: string): FeedItem[] {
  const items: FeedItem[] = [];

  // Match <item> blocks (RSS 2.0)
  const itemRegex = /<item>([\s\S]*?)<\/item>/gi;
  let match;

  while ((match = itemRegex.exec(xml)) !== null) {
    const block = match[1];
    items.push({
      title: extractTag(block, "title"),
      link: extractTag(block, "link") || extractAttr(block, "link", "href"),
      published: extractTag(block, "pubDate") || extractTag(block, "dc:date"),
      description: extractTag(block, "description"),
    });
  }

  // If no <item> found, try <entry> (Atom format)
  if (items.length === 0) {
    const entryRegex = /<entry>([\s\S]*?)<\/entry>/gi;
    while ((match = entryRegex.exec(xml)) !== null) {
      const block = match[1];
      items.push({
        title: extractTag(block, "title"),
        link: extractAttr(block, "link", "href") || extractTag(block, "link"),
        published: extractTag(block, "published") || extractTag(block, "updated"),
        description:
          extractTag(block, "summary") || extractTag(block, "content"),
      });
    }
  }

  return items;
}

function extractTag(xml: string, tag: string): string {
  // Handle CDATA
  const cdataRegex = new RegExp(
    `<${tag}[^>]*>\\s*<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>\\s*</${tag}>`,
    "i"
  );
  const cdataMatch = xml.match(cdataRegex);
  if (cdataMatch) return cdataMatch[1].trim();

  // Handle regular content
  const regex = new RegExp(`<${tag}[^>]*>([\\s\\S]*?)</${tag}>`, "i");
  const match = xml.match(regex);
  return match ? decodeEntities(match[1].trim()) : "";
}

function extractAttr(xml: string, tag: string, attr: string): string {
  const regex = new RegExp(`<${tag}[^>]*${attr}="([^"]*)"`, "i");
  const match = xml.match(regex);
  return match ? match[1] : "";
}

function decodeEntities(str: string): string {
  return str
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&#x2F;/g, "/");
}

/**
 * Fetch an RSS/Atom feed URL with a bounded timeout and Nuke's standard bot
 * User-Agent/Accept headers, then parse it into FeedItem[]. Throws (does not
 * swallow) on abort/network failure or a non-2xx response — callers decide
 * how to surface that (failFeed() vs the outer per-feed try/catch), so this
 * stays opinion-free on error handling. Shared by both the rss_direct_ingest
 * strategy and the legacy per-feed RSS loop, which previously duplicated
 * this exact fetch+timeout+parse sequence with an unexplained 20s/15s
 * timeout mismatch between the two copies.
 */
async function fetchAndParseRssFeed(
  feedUrl: string,
  timeoutMs = 15000
): Promise<FeedItem[]> {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const response = await fetch(feedUrl, {
      signal: controller.signal,
      headers: {
        "User-Agent":
          "Mozilla/5.0 (compatible; NukeBot/1.0; vehicle-research)",
        Accept:
          "application/rss+xml, application/atom+xml, application/xml, text/xml, */*",
      },
    });
    if (!response.ok) {
      throw new Error(`HTTP ${response.status}: ${response.statusText}`);
    }
    return parseRSS(await response.text());
  } finally {
    clearTimeout(timeout);
  }
}

// ─── Listing Data Extraction ──────────────────────────────────────

function parseVehicleFromTitle(
  title: string
): Partial<{ year: number; make: string; model: string; price: number }> {
  // Try to match "YEAR MAKE MODEL" pattern
  const ymm = title.match(/(\d{4})\s+([A-Za-z]+(?:\s*-\s*[A-Za-z]+)?)\s+(.+)/);
  if (ymm) {
    const year = parseInt(ymm[1], 10);
    if (year >= 1900 && year <= 2030) {
      const rawMake = ymm[2].trim();
      // Drop a garbage-shaped make (single char / year) — unknown, not garbage. (Gate 5.)
      return {
        year,
        make: isGarbageMake(rawMake) ? undefined : rawMake,
        model: ymm[3].replace(/\s*[-–]\s*\$[\d,]+.*$/, "").trim(), // Remove price from title
      };
    }
  }

  // Just try year
  const yearMatch = title.match(/\b(19\d{2}|20[0-2]\d)\b/);
  if (yearMatch) {
    return { year: parseInt(yearMatch[1], 10) };
  }

  return {};
}

function parsePriceFromText(text: string): number | null {
  const priceMatch = text.match(/\$\s*([\d,]+)/);
  if (priceMatch) {
    const price = parseInt(priceMatch[1].replace(/,/g, ""));
    if (price > 0 && price < 100_000_000) return price;
  }
  return null;
}

function cleanListingUrl(url: string, sourceSlug: string): string {
  let cleaned = url
    .replace(/&amp;/g, "&")
    .split("#")[0]
    .replace(/\/+$/, "");

  // For Craigslist, strip tracking params but keep the listing ID
  if (sourceSlug === "craigslist") {
    // Craigslist URLs: https://city.craigslist.org/cto/d/title/12345.html
    const clMatch = cleaned.match(
      /(https?:\/\/[a-z]+\.craigslist\.org\/[a-z]+\/d\/[^?]+)/
    );
    if (clMatch) cleaned = clMatch[1];
  }

  return cleaned;
}

// ─── Firecrawl HTML Strategy (Craigslist search pages) ───────────

/** Cost bound: max NEW listings sent to `ingest` per feed per poll. */
const MAX_NEW_INGESTS_PER_POLL = 20;
// Craigslist asking prices and edits change after posting; revisit a landed listing daily while it is still listed.
const CRAIGSLIST_REVISIT = { afterMs: 24 * 3600_000, max: 5 };
// One request to a site per 2 s (owner rule); other sources keep the 250 ms pause below.
const SITE_MIN_SPACING_MS = 2000;

/**
 * Ingest outcomes wait for one read-back of their vehicle rows (ledger.ts). A poll that is killed mid-loop would lose
 * what is waiting, so the batch is flushed after this long even if URLs remain. Slow feeds (75 s a URL) flush after
 * every URL; fast feeds flush once.
 */
const FLUSH_AFTER_MS = 30_000;

interface FeedResult {
  feed: string;
  source: string;
  items_found: number;
  new_queued?: number; // RSS path
  new_ingested?: number; // firecrawl_html path
  matched_existing?: number; // firecrawl_html path
  rejected?: number; // firecrawl_html path
  discovery?: { cards: number; written: number; error: string | null }; // KSL search cards written to source_targets
  landed_no_data?: number; // firecrawl_html path: ingest created or matched a vehicle that holds no price, images or description
  retries_due?: number; // firecrawl_html path: failed URLs whose retry came due this poll
  backing_off?: number; // firecrawl_html path: failed URLs skipped because next_attempt_at is ahead
  ingest_outcomes?: Array<{
    url: string;
    status: string;
    vehicle_id?: string | null;
    error?: string;
    reason?: string;
    enrichment_error?: string; // firecrawl_html path: ingest's report that the page extractor failed
    ledger?: string; // firecrawl_html path: the import_queue status written for this URL
    ledger_write_status?: 'acknowledged' | 'unavailable';
    ingest_attempted?: boolean;
    collecting_cars_receipt?: CollectingCarsReceipt;
    dealer_receipt?: { observation_id: string; snapshot_id: string; listing_event_id: string; observed_at: string; availability?: string };
  }>;
  error: string | null;
  deferred_reason?: string | null;
  retained_inventory?: Record<string, unknown>;
  taste?: TasteSummary; // firecrawl_html path: preferred vehicles read first
  waiting_cards?: WaitingCardsReceipt; // craigslist_waiting_cards: live cards no read has opened, soonest to leave first
}

/**
 * Extract Craigslist listing detail URLs from search-page HTML/markdown.
 * Handles both URL shapes, deduped by listing ID / share token:
 *   https://<city>.craigslist.org/<cat>/d/<slug>/<digits>.html  (canonical)
 *   https://www.craigslist.org/view/d/<slug>/<id-or-base62-token>
 * The current www search UI emits ONLY the share form with base62 tokens
 * (e.g. /view/d/las-vegas-1965-ford-mustang/8436xEWWj3kDbhbnMUV8Fi);
 * `ingest` resolves those to the canonical regional URL before dedup.
 */
function extractCraigslistListingUrls(
  html: string | null,
  markdown: string | null
): string[] {
  const haystack = `${html || ""}\n${markdown || ""}`;
  const byId = new Map<string, string>();
  let m: RegExpExecArray | null;

  // City form first -- it's the canonical shape vehicles.listing_url stores.
  for (const { id, url } of extractCraigslistCanonicalUrls(haystack)) {
    byId.set(id, cleanListingUrl(url, "craigslist"));
  }

  // View form only fills gaps -- same listing ID never yields two URLs.
  // Accepts both legacy numeric IDs and the base62 share tokens the current
  // www search UI emits.
  const viewRegex =
    /https:\/\/www\.craigslist\.org\/view\/d\/[^\/\s"'<>)\]]+\/([A-Za-z0-9]{6,})/gi;
  while ((m = viewRegex.exec(haystack)) !== null) {
    if (!byId.has(m[1])) byId.set(m[1], cleanListingUrl(m[0], "craigslist"));
  }

  return [...new Set(byId.values())];
}

/**
 * Generic listing-URL extraction for non-Craigslist firecrawl_html feeds,
 * driven by per-feed config instead of code:
 *   search_criteria.listing_url_regex  — JS regex source, run with 'gi';
 *     each full match (m[0]) is one listing URL.
 *   search_criteria.listing_url_prefix — origin prepended to relative matches
 *     (a match not starting with http). Relative match + no prefix = dropped.
 * Bounded at 500 distinct URLs — a regex that matches more than that on one
 * search page is matching navigation, not listings.
 */
function extractListingUrlsByRegex(
  html: string | null,
  markdown: string | null,
  regexSource: string,
  prefix: string | null,
  sourceSlug: string
): string[] {
  // Publisher hrefs may be relative even when the configured expression names
  // absolute stock URLs. Resolve active, same-origin anchors before applying the
  // existing expression; navigation still has to satisfy that expression.
  const resolved: string[] = [];
  if (html && prefix) {
    try {
      const base = new URL(prefix);
      if (base.protocol === "https:" || base.protocol === "http:") {
        const walk = (node: any) => {
          if (["template", "script", "svg", "noscript"].includes(node.tagName)) return;
          if (node.tagName === "a") {
            const href = node.attrs?.find((a: any) => a.name === "href")?.value;
            if (href) try {
              const u = new URL(href, base);
              if (u.origin === base.origin && !u.username && !u.password) resolved.push(u.href);
            } catch { /* invalid publisher href */ }
          }
          for (const child of node.childNodes ?? []) walk(child);
        };
        walk(parse(html));
      }
    } catch { /* invalid prefix cannot establish relative links */ }
  }
  const haystack = `${html || ""}\n${markdown || ""}\n${resolved.join("\n")}`;
  let re: RegExp;
  try {
    re = new RegExp(regexSource, "gi");
  } catch (_) {
    // Invalid regex is a config error — surface it as parsed_zero (the feed
    // row's last_error will carry it via the caller's failFeed path).
    console.error(`[poll-feeds] invalid listing_url_regex for ${sourceSlug}: ${regexSource}`);
    return [];
  }
  const out = new Set<string>();
  let m: RegExpExecArray | null;
  while ((m = re.exec(haystack)) !== null && out.size < 500) {
    // Zero-width match would loop forever — bump lastIndex like the spec does.
    if (m[0] === "") {
      re.lastIndex++;
      continue;
    }
    const raw = m[0];
    const abs = raw.startsWith("http")
      ? raw
      : prefix
        ? `${prefix.replace(/\/+$/, "")}${raw.startsWith("/") ? "" : "/"}${raw}`
        : null;
    if (abs) out.add(cleanListingUrl(abs, sourceSlug));
  }
  return [...out];
}

/** Cost bound for rss_article_hop: max articles fetched per feed per poll. */
const MAX_ARTICLE_HOPS_PER_POLL = 8;

/**
 * Poll one rss_article_hop feed (e.g. Barn Finds): the RSS items are curated
 * ARTICLES, each covering one for-sale vehicle listed elsewhere; the article
 * body carries the ORIGINAL listing URL (CL/eBay/FB). Two hops:
 *   RSS → new article URLs → fetch article → extract target listing URL via
 *   search_criteria.article_link_regex (first capture group, or m[0] if no
 *   group) → POST the TARGET to `ingest`.
 * Ledger discipline differs from the one-hop path on purpose: the ARTICLE URL
 * is ledgered once processed regardless of the target's ingest outcome —
 * curated posts age out of the RSS within a day, and a login-walled target
 * (FB) would otherwise burn a hop slot retrying forever. One shot per article.
 */
async function pollArticleHopFeed(supabase: any, feed: any, budget: IntakeBudget, allocation = MAX_ARTICLE_HOPS_PER_POLL): Promise<FeedResult> {
  const result: FeedResult = {
    feed: feed.display_name,
    source: feed.source_slug,
    items_found: 0,
    new_ingested: 0,
    matched_existing: 0,
    rejected: 0,
    ingest_outcomes: [],
    error: null,
  };

  const failFeed = async (message: string): Promise<FeedResult> => {
    result.error = message;
    console.error(`[poll-feeds] ${feed.display_name}: ${message}`);
    await supabase
      .from("listing_feeds")
      .update({
        last_polled_at: new Date().toISOString(),
        last_poll_count: result.items_found,
        error_count: (feed.error_count || 0) + 1,
        last_error: message.slice(0, 500),
        updated_at: new Date().toISOString(),
      })
      .eq("id", feed.id);
    return result;
  };

  const linkRegexSource = feed.search_criteria?.article_link_regex;
  if (!linkRegexSource) {
    return await failFeed("config_error: rss_article_hop requires search_criteria.article_link_regex");
  }
  let linkRegex: RegExp;
  try {
    linkRegex = new RegExp(linkRegexSource, "i");
  } catch (_) {
    return await failFeed(`config_error: invalid article_link_regex ${linkRegexSource}`);
  }

  let articleUrls: string[] = [];
  try {
    const items = await fetchAndParseRssFeed(feed.feed_url);
    articleUrls = [
      ...new Set(
        items.filter((i) => i.link).map((i) => cleanListingUrl(i.link, feed.source_slug))
      ),
    ];
  } catch (err: any) {
    return await failFeed(`fetch_failed: rss ${err?.message || String(err)}`);
  }
  result.items_found = articleUrls.length;
  if (articleUrls.length === 0) return await failFeed("parsed_zero");

  // Skip articles already processed (ledgered under the ARTICLE url).
  const known = new Set<string>();
  for (let i = 0; i < articleUrls.length; i += 40) {
    const chunk = articleUrls.slice(i, i + 40);
    const { data: ledgered, error: ledgerError } = await supabase
      .from("import_queue")
      .select("listing_url")
      .in("listing_url", chunk)
      .in("status", ["complete", "skipped"]);
    if (ledgerError) return await failFeed(`fetch_failed: ledger lookup: ${ledgerError.message}`);
    for (const q of ledgered || []) known.add(q.listing_url);
  }
  result.matched_existing = known.size;
  const fresh = articleUrls.filter((u) => !known.has(u)).slice(0, Math.min(MAX_ARTICLE_HOPS_PER_POLL, allocation));

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = projectSecretKey()!;

  for (const articleUrl of fresh) {
    const grant = budget.reserve(feed.source_slug);
    if (!grant) { result.deferred_reason = budget.refusal(feed.source_slug); break; }
    const attemptStarted = Date.now();
    let targetUrl: string | null = null;
    let ingestAttempted = false;
    let outcome = "no_target";
    let detail: string | undefined;
    try {
      const page = await archiveFetch(articleUrl, {
        platform: feed.source_slug,
        useFirecrawl: false,
        includeMarkdown: false,
        callerName: "poll-listing-feeds",
      });
      const m = page.html ? linkRegex.exec(page.html) : null;
      targetUrl = m ? (m[1] ?? m[0]) : null;

      if (targetUrl) {
        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), Math.min(grant.timeout_ms, Math.max(1, budget.remainingMs() - 10_000)));
        ingestAttempted = true;
        const resp = await fetch(`${supabaseUrl}/functions/v1/ingest`, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${serviceKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ url: targetUrl }),
          signal: controller.signal,
        });
        clearTimeout(timeout);
        const ingest = await resp.json().catch(() => ({
          status: "error",
          error: `ingest HTTP ${resp.status} (non-JSON body)`,
        }));
        outcome = ingest.status || "error";
        detail = ingest.error || ingest.reason;
        if (outcome === "created") result.new_ingested!++;
        else if (outcome === "matched" || outcome === "duplicate") result.matched_existing!++;
        else if (outcome === "rejected") result.rejected!++;
      }
    } catch (err: any) {
      outcome = "error";
      detail = (err?.message || String(err)).slice(0, 200);
    }

    result.ingest_outcomes!.push({
      url: targetUrl || articleUrl,
      ingest_attempted: ingestAttempted,
      status: outcome,
      ...(detail ? { error: String(detail).slice(0, 200) } : {}),
    });
    budget.record(feed.source_slug, Date.now() - attemptStarted, { status: outcome, error: detail });

    // One shot per article, whatever happened (see doc comment above).
    const { error: ledgerWriteError } = await supabase.from("import_queue").upsert(
      {
        listing_url: articleUrl,
        status: ["created", "matched", "duplicate"].includes(outcome) ? "complete" : "skipped",
        processed_at: new Date().toISOString(),
        raw_data: {
          feed_id: feed.id,
          ingested_via: "rss_article_hop",
          target_url: targetUrl,
          target_outcome: outcome,
          ...(detail ? { detail: String(detail).slice(0, 200) } : {}),
        },
      },
      { onConflict: "listing_url" }
    );
    if (ledgerWriteError) {
      console.error(`[poll-feeds] article-hop ledger write failed for ${articleUrl}: ${ledgerWriteError.message}`);
    }

    await new Promise((r) => setTimeout(r, 250));
  }

  await supabase
    .from("listing_feeds")
    .update({
      last_polled_at: new Date().toISOString(),
      last_poll_count: articleUrls.length,
      total_items_found: (feed.total_items_found || 0) + articleUrls.length,
      error_count: 0,
      last_error: null,
      updated_at: new Date().toISOString(),
    })
    .eq("id", feed.id);

  return result;
}

/**
 * Poll one firecrawl_html feed: acquire the search page, extract
 * listing URLs, ingest unknown ones (capped), and write honest bookkeeping
 * to the feed row. Never throws; every failure lands in last_error.
 */
export async function pollFirecrawlHtmlFeed(
  supabase: any,
  feed: any,
  budget: IntakeBudget,
  allocation = MAX_NEW_INGESTS_PER_POLL,
  priority?: CardPriority,
): Promise<FeedResult> {
  const result: FeedResult = {
    feed: feed.display_name,
    source: feed.source_slug,
    items_found: 0,
    new_ingested: 0,
    matched_existing: 0,
    rejected: 0,
    landed_no_data: 0,
    ingest_outcomes: [],
    error: null,
  };

  const failFeed = async (message: string): Promise<FeedResult> => {
    result.error = message;
    console.error(`[poll-feeds] ${feed.display_name}: ${message}`);
    // Deliberately no auto-disable here: this is a curated feed, and a
    // silently-disabled feed is exactly the green lie this path exists to kill.
    await supabase
      .from("listing_feeds")
      .update({
        last_polled_at: new Date().toISOString(),
        last_poll_count: result.items_found,
        error_count: (feed.error_count || 0) + 1,
        last_error: message.slice(0, 500),
        updated_at: new Date().toISOString(),
      })
      .eq("id", feed.id);
    return result;
  };

  // Acquire listing URLs. Retained CC inventory and the existing source strategies
  // share the bounded ingest/ledger tail below (no CC sitemap/source fetch).
  //  - rss_direct_ingest: plain RSS fetch (e.g. BaT /feed/ -- publicly served,
  //    verified 2026-07-02). Item links become listing URLs and go straight
  //    through `ingest`. Bypasses import_queue entirely: nothing drains that
  //    queue (cron 420 off) and refilling it is the 2026-07-01 editorial-slop
  //    landmine.
  //  - firecrawl_html (default): Craigslist uses the archived public direct
  //    request only. Other sources retain their configured renderer/fallback.
  let urls: string[] = [];
  let htmlForCards: string | null = null;
  let blockNote = "";
  let refusedRead: string | null = null;
  let confirmedEmptySearch = false;
  const dealer: DealerPlatform | null = isDealerPlatform(feed.source_slug) ? feed.source_slug : null;
  const nativeDealer = dealer !== null, dealerVersion = dealer && dealerParserVersion(dealer);
  let dealerLastmods = new Map<string, number>(); // a dealer feed that is a sitemap: when the site says each page last changed
  const nativeCc = feed.source_slug === "collecting-cars";
  const ccHistory = nativeCc && feed.search_criteria?.fetch_strategy === "collecting_cars_history";
  let historyPage: Awaited<ReturnType<typeof prepareCollectingCarsHistory>> | null = null;
  let nativeSourceId: string | null = null;
  let ccReplayAvailable = false;
  // Its URLs come from the database, not a page, so no search page is fetched, and no score reorders them (waitingCards.ts).
  const waitingCards = feed.source_slug === "craigslist" && isWaitingCardsFeed(feed);
  const waitingStopAt = waitingCards ? waitingReadStopAt(Date.now()) : Number.POSITIVE_INFINITY;

  if (waitingCards) {
    const read = await readWaitingCards(supabase, Math.max(1, Math.min(5000, budget.remainingMs() - 15_000)));
    result.waiting_cards = read.receipt;
    if (read.receipt.error) return await failFeed(`fetch_failed: waiting cards: ${read.receipt.error}`);
    urls = read.urls;
    confirmedEmptySearch = true;
  } else if (nativeCc) {
    const [source, capability] = await Promise.all([
      supabase.from("observation_sources").select("id,supported_observations").eq("slug", "collecting-cars").maybeSingle(),
      supabase.functions.invoke("ingest", { method: "GET" }),
    ]);
    if (source.error || !source.data?.id || !source.data.supported_observations?.includes("listing")) return await failFeed("blocked: Collecting Cars listing source unavailable");
    if (capability.error || capability.data?.capabilities?.collecting_cars_native_listing !== true) return await failFeed("blocked: Collecting Cars native listing intake not deployed");
    nativeSourceId = source.data.id;
    ccReplayAvailable = capability.data?.capabilities?.collecting_cars_pinned_closed_replay === true;
    try {
      if (ccHistory) {
        const preparationSignal = AbortSignal.timeout(Math.max(1, Math.min(15_000, budget.remainingMs() - 10_000)));
        const historyDb = createClient(Deno.env.get("SUPABASE_URL")!, projectSecretKey()!, { auth: { persistSession: false, autoRefreshToken: false },
          global: { fetch: (input, init) => fetch(input, { ...init, // guardrail-allow: raw-fetch (internal Supabase SDK transport only)
            signal: init?.signal ? AbortSignal.any([preparationSignal, init.signal]) : preparationSignal }) } }); // guardrail-allow: raw-fetch (deadline-bound Supabase SDK transport)
        historyPage = await prepareCollectingCarsHistory(historyDb, feed, preparationSignal, fetch, supabase);
        urls = historyPage.urls;
        result.retained_inventory = historyPage.receipt;
        confirmedEmptySearch = true;
      } else {
        const retained = await readCollectingCarsInventory(supabase, Date.now(),
          AbortSignal.timeout(Math.max(1, Math.min(10_000, budget.remainingMs() - 10_000))));
        urls = retained.urls;
        result.retained_inventory = retained.receipt;
        confirmedEmptySearch = retained.receipt.complete;
      }
    } catch (error) { return await failFeed(error instanceof Error ? error.message : String(error)); }
  } else if (dealer) {
    const [source, capability] = await Promise.all([
      supabase.from("observation_sources").select("id,species,supported_observations").eq("slug", DEALERS[dealer].slug).maybeSingle(),
      supabase.functions.invoke("ingest", { method: "GET" }),
    ]);
    if (source.error || source.data?.species !== dealerSpecies(dealer) || !source.data.supported_observations?.includes("listing")) return await failFeed("blocked: dealer source not registered");
    if (capability.error || capability.data?.capabilities?.[dealerVersion!.replace(/_v\d+$/, "_native")] !== true) return await failFeed("blocked: native dealer intake not deployed");
    nativeSourceId = source.data.id;
    // A large site splits its sitemap: the feed row names the first file, `more_urls` the rest. One that cannot be read
    // fails the poll, so a missing part never reads as listings that are gone.
    const more: unknown = feed.search_criteria?.more_urls;
    const addresses = [feed.feed_url, ...(Array.isArray(more) ? more : []).filter((u): u is string => typeof u === "string").slice(0, 4)];
    const turn = rotatingAddress(feed.search_criteria?.rotate, feed.poll_interval_minutes, Date.now());
    if (turn && !addresses.includes(turn)) addresses.push(turn);
    for (const address of addresses) {
      const page = await archiveFetch(address, { platform: feed.source_slug, useFirecrawl: false,
        firecrawlOnBlock: false, skipCache: true, includeMarkdown: false,
        directFetchOptions: { publicOnly: true }, callerName: "poll-listing-feeds:dealer-native" });
      if (!page.html || page.error || page.archiveError || page.statusCode !== 200 || !page.snapshotId
        || isAwsWafChallengeHtml(page.html) || isGarbageHtml(page.html, feed.source_slug)) return await failFeed("blocked: dealer public inventory unavailable");
      const lastmods = sitemapLastmods(page.html);
      // A labelled site's sitemap can spell its addresses another way (www or not); the listing's identity is the one that counts.
      const own = (u: string) => dealerListing(u)?.url ?? u;
      for (const [u, at] of lastmods) dealerLastmods.set(own(u), at);
      urls.push(...(dealerOwnLinks(dealer) ? ownListings(page.html, address, dealer)
        : extractListingUrlsByRegex(page.html, null, feed.search_criteria?.listing_url_regex ?? "(?!)",
          feed.search_criteria?.listing_url_prefix ?? null, feed.source_slug)).map(own));
    }
    urls = [...new Set(urls)].slice(0, 3000);
  } else if (feed.source_slug === "gateway_classics") {
    try {
      const capture = await readGatewayBrowserCapture(supabase, feed.feed_url, true, feed.poll_interval_minutes * 60);
      const ready = new Set(capture.captured_urls);
      urls = gatewayInventoryUrls(capture.html).filter(url => ready.has(url));
      if (!urls.length) throw Error("gateway_browser_details_required");
    } catch (error) { return await failFeed(`blocked: ${error instanceof Error ? error.message : String(error)}`); }
  } else if (feed.search_criteria?.fetch_strategy === "mecum_public_index") {
    if (feed.source_slug !== "mecum") return await failFeed("config_error: mecum_public_index requires mecum");
    try {
      const discovery = await fetchMecumFeedUrls();
      urls = discovery.urls;
      confirmedEmptySearch = discovery.confirmedEmpty;
    } catch (err: any) {
      return await failFeed(`fetch_failed: ${err?.message || String(err)}`);
    }
  } else if (feed.search_criteria?.fetch_strategy === "rss_direct_ingest") {
    try {
      const items = await fetchAndParseRssFeed(feed.feed_url);
      urls = [
        ...new Set(
          items
            .filter((i) => i.link)
            .map((i) => cleanListingUrl(i.link, feed.source_slug))
        ),
      ];
      // Optional per-feed filter: an RSS feed that mixes listings with
      // editorial (or links out to third-party listing pages in the body)
      // can restrict what reaches `ingest` to links matching the configured
      // regex. Same config key as the firecrawl_html path.
      if (feed.search_criteria?.listing_url_regex) {
        try {
          const re = new RegExp(feed.search_criteria.listing_url_regex, "i");
          urls = urls.filter((u) => re.test(u));
        } catch (_) {
          return await failFeed(
            `config_error: invalid listing_url_regex ${feed.search_criteria.listing_url_regex}`
          );
        }
      }
    } catch (err: any) {
      return await failFeed(`fetch_failed: rss ${err?.message || String(err)}`);
    }
  } else {
    let html: string | null = null;
    let markdown: string | null = null;
    const fetchErrors: string[] = [];

    if (feed.source_slug === "craigslist") {
      const direct = await fetchCraigslistFeed(feed.feed_url, archiveFetch);
      if (!direct.html) return await failFeed(`fetch_failed: ${direct.error}`);
      html = direct.html;
      // A configured parser still has to prove it works, even on a source-empty page.
      confirmedEmptySearch = direct.confirmedEmpty === true && !feed.search_criteria?.listing_url_regex;
    } else if (feed.source_slug === "hagerty") {
      // One door for every Hagerty reader: no paid route, and after a refusal no request for 24 hours, by any of them.
      const { page, stop } = await hagertyArchivePage(supabase, feed.feed_url, { skipCache: true, callerName: "poll-listing-feeds" })
        .catch((e) => ({ page: { html: null, error: String(e?.message ?? e) }, stop: null }));
      html = page?.html ?? null;
      if (!html) fetchErrors.push(stop ? ALLOWANCE_EXHAUSTED : `direct: ${page?.error ?? "empty payload"}`); // a stop is a deferral
    } else {
      // Server-rendered sources (KSL, ClassicCars) carry their listing
      // links in plain HTML — fetching them through Firecrawl works but spends
      // credits for nothing. prefer_direct_fetch=true tries the free direct
      // fetch first; Firecrawl below remains the fallback for a page that did not load.
      if (feed.search_criteria?.prefer_direct_fetch === true) {
        try {
          const direct = await archiveFetch(feed.feed_url, {
            platform: feed.source_slug || "unknown",
            skipCache: true,
            useFirecrawl: false,
            includeMarkdown: false,
            directFetchOptions: { stopOnRefusal: true },
            callerName: "poll-listing-feeds",
          });
          html = direct.html;
          if (!html && direct.error)
            fetchErrors.push(`direct-first: ${direct.error}`);
          // A refusal is final: not asked again, and not by the paid route. KSL alone has an allowance of its own for that (below).
          const refusal = html || feed.source_slug === "ksl" ? null : siteRefusal(direct);
          if (refusal) return await failFeed(refusal);
        } catch (err: any) {
          fetchErrors.push(`direct-first: ${err?.message || String(err)}`);
        }
      }

      // KSL refuses the server's address, so its search page costs a Firecrawl credit per poll. Ask first, record after:
      // the "ksl-search" allowance (not the lot allowance, which is paused) covers it, and rawHtml keeps the page's
      // script payload so the search cards can be read (./kslCards.ts).
      const kslGate = feed.source_slug === "ksl" ? firecrawlGate(supabase, "ksl-search") : null;
      const kslDeferred = !html && kslGate !== null && !(await kslGate.allow());
      if (kslDeferred) fetchErrors.push(ALLOWANCE_EXHAUSTED);

      if (!html && !kslDeferred && (Deno.env.get("FIRECRAWL_API_KEY") || "").trim()) {
        try {
          const scrape = await firecrawlScrape({
            url: feed.feed_url,
            formats: kslGate ? ["rawHtml"] : ["html", "markdown"],
            onlyMainContent: false,
            // JS-heavy SPAs (Cars & Bids, Mecum) need longer render waits;
            // bot-walled sites (Hemmings, eBay) need the stealth proxy. Both
            // are per-feed config, not code.
            waitFor: feed.search_criteria?.firecrawl_wait_for ?? 3000,
            timeout: 30000,
            ...(feed.search_criteria?.firecrawl_proxy
              ? { proxy: feed.search_criteria.firecrawl_proxy }
              : {}),
          });
          html = scrape.data.html;
          markdown = scrape.data.markdown;
          if (kslGate) await kslGate.record(1, 0, "poll-listing-feeds", "ksl search page");
          if (scrape.blocked) {
            blockNote = ` (blocked: ${scrape.blockedSignals.join(", ")})`;
          }
          if (!html && !markdown) {
            refusedRead = `firecrawl: ${scrape.error || `HTTP ${scrape.httpStatus}, empty payload`}`;
            fetchErrors.push(refusedRead);
          }
        } catch (err: any) {
          refusedRead = `firecrawl: ${err?.message || String(err)}`;
          fetchErrors.push(refusedRead);
        }
      } else {
        fetchErrors.push("firecrawl: FIRECRAWL_API_KEY missing");
      }

      if (!html && !markdown) {
        try {
          const direct = await archiveFetch(feed.feed_url, {
            platform: feed.source_slug || "craigslist",
            skipCache: true, // hourly poll needs a fresh page, not yesterday's
            useFirecrawl: false,
            includeMarkdown: false,
            callerName: "poll-listing-feeds",
          });
          html = direct.html;
          if (!html && direct.error) fetchErrors.push(`direct: ${direct.error}`);
        } catch (err: any) {
          fetchErrors.push(`direct: ${err?.message || String(err)}`);
        }
      }
    }

    if (!html && !markdown && fetchErrors.includes(ALLOWANCE_EXHAUSTED)) {
      // A deferral, not a failure: nothing to count against the feed; read again next window.
      const { error: deferError } = await supabase.from("listing_feeds")
        .update({ last_polled_at: new Date().toISOString(), updated_at: new Date().toISOString() }).eq("id", feed.id);
      result.deferred_reason = "allowance_deferred";
      if (deferError) result.error = `defer_stamp_failed: ${deferError.message.slice(0, 120)}`;
      return result;
    }
    if (!html && !markdown) {
      return await failFeed(
        `fetch_failed: ${fetchErrors.join(" | ") || "empty payload"}`
      );
    }

    // A challenge is a source refusal, never a parser failure or an empty feed.
    if (blockNote || (html && isAwsWafChallengeHtml(html))) {
      return await failFeed(`blocked: source challenge${blockNote}`);
    }
    if (html && isGarbageHtml(html, feed.source_slug)) return await failFeed("fetch_failed: invalid_source_body");
    htmlForCards = html;
    // Per-feed regex config generalizes this path beyond Craigslist; feeds
    // without a listing_url_regex keep the CL extractor (the original behavior).
    urls = feed.search_criteria?.listing_url_regex
      ? extractListingUrlsByRegex(
          html,
          markdown,
          feed.search_criteria.listing_url_regex,
          feed.search_criteria.listing_url_prefix || null,
          feed.source_slug
        )
      : extractCraigslistListingUrls(html, markdown);
    if (feed.source_slug === "hagerty") {
      // The page holds 33 lots of over a hundred. Until 2026-12-31 the others had no car until days before they closed.
      const all = await withScheduledLots(supabase, HAGERTY, urls);
      urls = all.urls;
      result.retained_inventory = all.receipt;
    }
  }

  result.items_found = urls.length;

  // A feed can slice by the year in its listing slugs: only that slice is queued for (paid) ingest; the rest stay as
  // discovered-not-fetched source_targets rows with the year, so supply is still measured for free.
  const sliceMin = feed.search_criteria?.slug_year_min, sliceMax = feed.search_criteria?.slug_year_max;
  if (Number.isInteger(sliceMin) && Number.isInteger(sliceMax)) {
    const { keep, rest } = splitByYear(urls, sliceMin, sliceMax);
    urls = keep;
    if (rest.length > 0) {
      const now = new Date().toISOString();
      const slug = feed.source_slug === "carsandbids" ? "cars-and-bids" : feed.source_slug;
      // write-error-ok: a failed write is returned in result.discovery.error for the run receipt
      const { error: restError } = await supabase.from("source_targets").upsert(
        rest.slice(0, 300).map((r) => ({ source_slug: slug, listing_url: r.url, last_seen_at: now, card_year: r.year, card_observed_at: now })),
        { onConflict: "listing_url" },
      );
      result.discovery = { cards: rest.length, written: restError ? 0 : Math.min(rest.length, 300), error: restError ? restError.message.slice(0, 200) : null };
    }
  }

  // KSL: the search cards state year, seller class and created time. Record them as discovered-not-fetched source_targets
  // rows (no fetch, no ledger row, no attempt), so supply and tier share stay measurable while paid fetching is paused.
  if (feed.source_slug === "ksl" && htmlForCards) {
    const cards = parseKslSearchCards(htmlForCards).slice(0, 200);
    if (cards.length > 0) {
      const now = new Date().toISOString();
      const { error: cardError } = await supabase.from("source_targets").upsert(
        cards.map((c) => ({
          source_slug: "ksl", listing_url: c.url, last_seen_at: now,
          card_year: c.year, card_seller_type: c.seller_type, card_created_at: c.created_at, card_price: c.price, card_observed_at: now,
        })),
        { onConflict: "listing_url" },
      );
      result.discovery = { cards: cards.length, written: cardError ? 0 : cards.length, error: cardError ? cardError.message.slice(0, 200) : null };
    }
  }

  if (urls.length === 0 && (!confirmedEmptySearch || blockNote)) {
    return await failFeed(parsedZeroMessage(blockNote, refusedRead));
  }

  console.log(
    `[poll-feeds] ${feed.display_name}: ${urls.length} listing URLs on search page`
  );

  // Decide which URLs to hand to `ingest`. Two lookups, both needed:
  //  - vehicles.listing_url stores the CANONICAL regional URL, so it only
  //    matches if a feed ever emits that form directly.
  //  - import_queue.listing_url is THIS poller's ledger of share URLs already
  //    pushed through ingest (written below after each settled outcome).
  //    Without it, the share-vs-canonical mismatch made every listing look
  //    unknown and the 20-cap burned on the same page-top URLs each poll —
  //    the page tail never drained (found 2026-07-02: 24 ingested in 24h
  //    instead of ~150).
  // A ledger row decides before vehicles.listing_url does: a `failed` row is
  // skipped while its backoff runs and retried when due, even though its husk
  // is already on vehicles. ledger.ts has the whole policy.
  // Chunked: 150+ long share URLs in one .in() overflows the request line
  // (HTTP/2 stream error), so query in batches of 40.
  const onVehicles = new Set<string>();
  const ledgerRows = new Map<string, LedgerKnown>();
  let taste = new Map<string, number>();
  const nativeLedger = new Map<string, any>();
  // A Craigslist search page lists ~350 posts: nine chunks of two lookups each, one after another, cost several seconds of a
  // 110 s run per feed (measured 2026-10-15: 9 feeds finished per run). The chunks are independent, so they go in waves of four.
  const chunks: string[][] = [];
  for (let i = 0; i < urls.length; i += 40) chunks.push(urls.slice(i, i + 40));
  for (let w = 0; w < chunks.length; w += 4) {
    const wave = await Promise.all(chunks.slice(w, w + 4).map(async (chunk) => {
      // Independent tables, neither query depends on the other's result: run them together too.
      const [known, ledgered] = await Promise.all([
        supabase.from("vehicles").select("listing_url").in("listing_url", chunk),
        supabase
          .from("import_queue")
          .select(nativeDealer || nativeCc ? "listing_url, status, vehicle_id, attempts, max_attempts, next_attempt_at, failure_category, error_message, processed_at, raw_data" : "listing_url, status, vehicle_id, attempts, max_attempts, next_attempt_at, failure_category, processed_at, vin_held_by:revision_detail->>vin_held_by_vehicle_id")
          .in("listing_url", chunk)
          // A lot in revision is known too. Without its row it read as new and was asked for again every day.
          .in("status", nativeDealer || nativeCc ? ["complete", "skipped", "failed"] : ["complete", "skipped", "failed", "revision"]),
      ]);
      return { known, ledgered };
    }));
    for (const { known, ledgered } of wave) {
      if (known.error) return await failFeed(`fetch_failed: known-url lookup: ${known.error.message}`);
      if (ledgered.error) return await failFeed(`fetch_failed: ledger lookup: ${ledgered.error.message}`);
      for (const v of known.data || []) onVehicles.add(v.listing_url);
      for (const q of ledgered.data || []) { ledgerRows.set(q.listing_url, q); if (nativeDealer || nativeCc) nativeLedger.set(q.listing_url, q.raw_data ?? {}); }
    }
  }
  if (nativeDealer) {
    const receipts = [...nativeLedger.entries()].filter(([_url, raw]) => raw.dealer_receipt?.observation_id);
    const admitted = new Map<string, any>();
    for (let i = 0; i < receipts.length; i += 40) {
      const read = await supabase.from("vehicle_observations").select("id,vehicle_id,source_id,source_url,raw_source_ref,observed_at,extraction_method,is_superseded")
        .eq("source_id", nativeSourceId).in("id", receipts.slice(i, i + 40).map(([_u, r]) => r.dealer_receipt.observation_id));
      if (read.error) return await failFeed("readback_error: dealer canonical progress unavailable");
      for (const o of read.data ?? []) admitted.set(o.id, o);
    }
    const proved = new Map<string, number>();
    onVehicles.clear();
    for (const url of urls) {
      const raw = nativeLedger.get(url), receipt = raw?.dealer_receipt, o = admitted.get(receipt?.observation_id);
      const clock = Date.parse(o?.observed_at ?? "");
      const valid = o && o.is_superseded === false && o.vehicle_id === ledgerRows.get(url)?.vehicle_id && o.source_id === nativeSourceId && o.source_url === url && o.extraction_method === dealerVersion
        && o.raw_source_ref === `listing_page_snapshots:${receipt.snapshot_id}` && Number.isFinite(clock) && clock <= Date.now();
      const fresh = valid && dealerReadIsFresh({ readAt: clock, now: Date.now(), intervalMs: feed.poll_interval_minutes * 60_000,
        sold: receipt.availability === "sold", lastmod: dealerLastmods.get(url), datedPages: dealerPreferredFirst(dealer!) });
      if (valid) proved.set(url, clock);
      if (fresh) onVehicles.add(url);
      const prior = ledgerRows.get(url);
      if (!fresh && (prior?.status === "complete" || (prior?.status === "skipped" && raw?.dealer_native_version !== dealerVersion))) ledgerRows.delete(url);
    }
    // Missing canonical evidence first, then oldest source reads. Existing failed
    // backoff and terminal native rejections remain with the ordinary planner.
    urls.sort((a, b) => Number(proved.has(a)) - Number(proved.has(b)) || (proved.get(a) ?? 0) - (proved.get(b) ?? 0));
    // A marketplace holds far more than one poll reads, so its preferred vehicles go first, read before or not.
    if (dealerPreferredFirst(dealer!) && budget.remainingMs() > 20_000) {
      const read = await readUrlTaste(supabase, urls, Math.min(3000, budget.remainingMs() - 15_000));
      if (read.taste.size > 0) urls = orderByTaste(urls, read.taste);
      result.taste = { scored: read.taste.size, preferred_found: countPreferred(urls, read.taste), error: read.error };
      taste = read.taste;
    }
  }
  const ccRefreshes = new Map<string, number>();
  if (nativeCc) {
    // Board-created shells do not prove full native listing capture. Validate the
    // retained admission receipt before skipping a URL; leave failed backoff intact.
    onVehicles.clear();
    const ids = [...new Set([...nativeLedger.values()].map(raw => collectingCarsReceipt(raw.collecting_cars_receipt)?.observation_id).filter(Boolean))];
    const admitted = new Map<string, any>();
    for (let i = 0; i < ids.length; i += 40) {
      const read = await supabase.from("vehicle_observations").select(CC_OBSERVATION_COLUMNS).in("id", ids.slice(i, i + 40))
        .abortSignal(AbortSignal.timeout(Math.max(1, Math.min(5000, budget.remainingMs() - 10_000))));
      if (read.error || !Array.isArray(read.data)) return await failFeed("retained_listing_admission_lookup_failed");
      for (const row of read.data) admitted.set(row.id, row);
    }
    const proved = prepareCollectingCarsLedger(urls, ledgerRows, nativeLedger, admitted, nativeSourceId!, ccHistory ? Infinity : collectingCarsCaptureInterval(feed.search_criteria), Date.now(), ccRefreshes);
    result.retained_inventory = { ...result.retained_inventory, eligible_after_year_filter: urls.length, current_full_listing_receipts: proved.size };
  }
  // Preferred vehicles first: when the page holds more listings than this poll
  // reads, order it by the taste of each URL's year, make and model so the cap
  // goes to preferred vehicles. Native dealer and CC pages keep their own order.
  // A failed score read keeps the page order.
  const readCap = Math.min(MAX_NEW_INGESTS_PER_POLL, allocation);
  if (!nativeDealer && !nativeCc && !waitingCards && readCap > 0 && urls.length > readCap && budget.remainingMs() > 20_000) {
    const read = await readUrlTaste(supabase, urls, Math.min(3000, budget.remainingMs() - 15_000));
    taste = read.taste;
    if (taste.size > 0) urls = orderByTaste(urls, taste);
    result.taste = { scored: taste.size, preferred_found: countPreferred(urls, taste), error: read.error };
  }
  const cardPick = feed.source_slug === "craigslist" && !feed.search_criteria?.listing_url_regex && !waitingCards ? priority : undefined;
  if (cardPick && allocation > 0 && urls.length > allocation) await cardPick.prepare(budget.remainingMs());
  // CC reserves the first slot for a due retry and keeps uncaptured lots ahead of refreshes.
  const pace = nativeDealer ? dealerPace(dealer!) : { everyMs: 250, pages: Infinity };
  const plan = nativeCc
    ? planCollectingCarsIngests(urls, ledgerRows, ccRefreshes, new Date(), Math.min(MAX_NEW_INGESTS_PER_POLL, allocation))
    : planIngests(urls, onVehicles, ledgerRows, new Date(), Math.min(MAX_NEW_INGESTS_PER_POLL, allocation, pace.pages),
    // The waiting-card reader spends its reads on first reads only; revisits stay with the search feeds.
    feed.source_slug === "craigslist" && !waitingCards ? { ...CRAIGSLIST_REVISIT, max: Math.min(CRAIGSLIST_REVISIT.max, budget.revisitAllowance()) } : null,
    cardPick?.choose);
  budget.spendRevisits(plan.revisits ?? 0);
  if (result.taste) result.taste.preferred_planned = countPreferred(plan.toIngest, taste);
  result.matched_existing = nativeCc
    ? Number(result.retained_inventory?.current_full_listing_receipts ?? 0)
    : plan.settled + plan.backoff;
  result.retries_due = plan.retries;
  result.backing_off = plan.backoff;
  const toIngest = plan.toIngest;

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = projectSecretKey()!;

  // Ledger the settled outcome so future polls skip this share URL (vehicles
  // stores the canonical form, which never matches the share form — see the
  // lookup above). Attempted errors retain an unknown-outcome failed receipt and backoff.
  // Structural rejects (editorial / not-a-vehicle / implausible-year / quality-gate)
  // are skipped; identity-insufficient and enrichment-failed rejects use the failed retry schedule.
  // "quality_gate_reject" covers deterministic gate rejects (e.g.
  // vin_make_mismatch) added 2026-07-07 — the same URL fails the same way
  // every time, so without this it burns a MAX_NEW_INGESTS_PER_POLL slot on
  // every future poll forever.
  //
  // `complete` only when the vehicle row holds a price, an image or a
  // description. For venues whose URL slug carries the identity, `ingest`
  // creates the vehicle even when the page extractor fails, reports the
  // failure in `enrichment_error` and still returns "created", so the status
  // alone proves nothing. Outcomes wait here for one read-back of their
  // vehicle rows (one IN query per flush); a row that landed nothing, or whose
  // read-back failed, is `failed` with the reason (ledger.ts).
  const waiting: Array<{
    url: string;
    ingest: IngestOutcome & { collecting_cars_receipt?: CollectingCarsReceipt; dealer_receipt?: NonNullable<FeedResult["ingest_outcomes"]>[number]["dealer_receipt"] };
    entry: NonNullable<FeedResult["ingest_outcomes"]>[number];
  }> = [];
  let lastFlushAt = Date.now();
  const flushLedger = async () => {
    if (waiting.length === 0) return;
    const batch = await readLandedBatch(
      supabase,
      [...new Set(waiting.map((w) => w.ingest.vehicle_id).filter((id): id is string => !!id))]
    );
    for (const w of waiting) {
      const write = ledgerWriteFor({
        url: w.url,
        feedId: feed.id,
        ingest: w.ingest,
        batch,
        prev: ledgerRows.get(w.url),
        now: new Date(),
      });
      if (!write) continue;
      // Craigslist: post_id, posted_at, updated_at, attributes and capture_landing travel on the ledger row
      // (captureLedger.ts); empty for every other source.
      const captureFields = captureLedgerFields(w.ingest);
      if (nativeDealer) {
        write.row.raw_data = { ...((write.row.raw_data as Record<string, unknown> | undefined) ?? {}),
          dealer_native_version: dealerVersion, ...(w.ingest.dealer_receipt ? { dealer_receipt: w.ingest.dealer_receipt } : {}) };
      }
      if (nativeCc) {
        if (write.status === "skipped" && w.ingest.collecting_cars_noncar) {
          Object.assign(write.row, { error_message: null, failure_category: null, next_attempt_at: null });
        }
        write.row.raw_data = { ...((write.row.raw_data as Record<string, unknown> | undefined) ?? {}),
          collecting_cars_native_version: CC_LISTING_METHOD,
          ...(w.ingest.collecting_cars_noncar ? { collecting_cars_noncar: w.ingest.collecting_cars_noncar } : {}),
          ...(historyPage?.identities.get(w.url) ? { collecting_cars_history_identity: historyPage.identities.get(w.url) } : {}),
          ...(w.ingest.collecting_cars_receipt ? { collecting_cars_receipt: w.ingest.collecting_cars_receipt } : {}) };
      }
      if (Object.keys(captureFields).length > 0) {
        write.row.raw_data = { ...((write.row.raw_data as Record<string, unknown> | undefined) ?? {}), ...captureFields };
      }
      if (write.status === "failed" && w.ingest.status !== "error") result.landed_no_data!++;
      const { error: ledgerWriteError, data: ledgerReceipt } = await supabase
        .from("import_queue")
        .upsert(write.row, { onConflict: "listing_url" }).select('id,status,listing_url');
      if (ledgerWriteError || !Array.isArray(ledgerReceipt) || ledgerReceipt.length !== 1
        || !ledgerReceipt[0].id || ledgerReceipt[0].status !== write.status || ledgerReceipt[0].listing_url !== w.url) {
        w.entry.ledger_write_status = 'unavailable';
        // Non-fatal, but say so — a silent ledger gap re-burns cap slots.
        console.error(
          `[poll-feeds] ledger write unacknowledged for ${w.url}`
        );
      } else {
        w.entry.ledger = write.status;
        w.entry.ledger_write_status = 'acknowledged';
      }
    }
    waiting.length = 0;
    lastFlushAt = Date.now();
  };

  let replayPreflightMs = 0, replayPreflightFailures = 0;
  // The sitemap was this site's last request, so a site that asks for more than the usual pause gets it before its first page too.
  if (toIngest.length > 0 && pace.everyMs > 250) await new Promise((r) => setTimeout(r, pace.everyMs));
  for (const url of toIngest) {
    let ccPin: { snapshot_id: string; expected_sha256: string } | undefined;
    if (historyPage?.freshClassificationUrls.has(url)) {
      const priorIdentity = nativeLedger.get(url)?.collecting_cars_history_identity;
      if (Number.isSafeInteger(priorIdentity?.auctionId) && priorIdentity.auctionId > 0
        && ["sold", "unsold", "live", "upcoming", "comingsoon"].includes(priorIdentity.stage)) {
        historyPage.identities.set(url, priorIdentity);
        historyPage.freshClassificationUrls.delete(url);
      } else if (String((ledgerRows.get(url) as { error_message?: string } | undefined)?.error_message ?? "").startsWith("cc_replay_preflight:")) {
        // Target rediscovery must not erase a prior custody refusal's missing identity.
        historyPage.freshClassificationUrls.delete(url);
      }
    }
    if (historyPage && !historyPage.freshClassificationUrls.has(url)) {
      const availableMs = Math.floor(Math.min(10_000, 20_000 - replayPreflightMs, budget.remainingMs() - 10_000));
      if (availableMs <= 0 || budget.refusal(feed.source_slug)) { result.deferred_reason = "cc_replay_preflight_budget"; break; }
      const preflightSignal = AbortSignal.timeout(availableMs), preflightStarted = Date.now();
      // supabase-js 2.45.4 Storage.download ignores per-call fetch parameters.
      // Bind its actual authenticated transport, as well as metadata reads, to the same deadline.
      const replayDb = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false },
        global: { fetch: (input, init) => fetch(input, { ...init,
          signal: init?.signal ? AbortSignal.any([preflightSignal, init.signal]) : preflightSignal }) } }); // guardrail-allow: raw-fetch (deadline-bound Supabase SDK transport)
      const selection = await selectCollectingCarsReplay(replayDb, url, historyPage.identities.get(url), ccReplayAvailable, preflightSignal);
      replayPreflightMs += Date.now() - preflightStarted;
      if (selection.mode === "deferred") { result.deferred_reason = selection.reason; break; }
      if (selection.mode === "failed") {
        replayPreflightFailures++;
        const ingest: IngestOutcome = { status: "error", error: `cc_replay_preflight: ${selection.reason}` };
        const entry = { url, status: "error", ingest_attempted: false, error: String(ingest.error) };
        result.ingest_outcomes!.push(entry);
        waiting.push({ url, ingest, entry });
        await flushLedger();
        continue;
      }
      if (selection.mode === "pinned") ccPin = selection.pin;
    }
    // The waiting-card reader leaves the site to poll-craigslist at its minute (waitingCards.ts).
    if (waitingCards && Date.now() >= waitingStopAt) { result.deferred_reason = "craigslist_poll_next"; break; }
    const grant = budget.reserve(feed.source_slug);
    if (!grant) { result.deferred_reason = budget.refusal(feed.source_slug); break; }
    const attemptStarted = Date.now();
    let timeout: ReturnType<typeof setTimeout> | undefined;
    try {
      const controller = new AbortController();
      // ingest's own enrichment call (tryAutoEnrich) uses a 75s internal
      // timeout (ingest/index.ts), so a shorter caller-side timeout here
      // aborts mid-enrichment on any listing taking 30-75s to extract,
      // reports an unknown request outcome and spends a retry. Retain the
      // existing allowance when enough time remains, instead of cutting it short.
      // A waiting-card read gives up at the poll-craigslist minute rather than run on into that poll (waitingCards.ts).
      timeout = setTimeout(() => controller.abort(), waitingCards
        ? Math.max(1, Math.min(grant.timeout_ms, waitingStopAt + STOP_BEFORE_POLL_MS - Date.now()))
        : grant.timeout_ms);

      const resp = await fetch(`${supabaseUrl}/functions/v1/ingest`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${serviceKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ url, ...(nativeDealer ? { enrich: false } : {}), ...(ccPin ? { cc_snapshot: ccPin } : {}) }),
        signal: controller.signal,
      });

      clearTimeout(timeout);

      const ingest = (await resp.json().catch(() => ({
        status: "error",
        error: `ingest HTTP ${resp.status} (non-JSON body)`,
      }))) as IngestOutcome & { collecting_cars_receipt?: CollectingCarsReceipt; dealer_receipt?: NonNullable<FeedResult["ingest_outcomes"]>[number]["dealer_receipt"] };
      if (nativeDealer && ["created", "matched", "duplicate"].includes(ingest.status ?? "") &&
        (!ingest.vehicle_id || !ingest.dealer_receipt?.observation_id || !ingest.dealer_receipt.snapshot_id || !ingest.dealer_receipt.listing_event_id || !ingest.dealer_receipt.observed_at)) {
        ingest.status = "error"; ingest.error = "dealer canonical admission unacknowledged";
      }
      if (nativeCc && !resp.ok) {
        ingest.status = "error";
        const detail = typeof ingest.error === "string" ? ingest.error.slice(0, 300) : "";
        ingest.error = `Collecting Cars ingest HTTP ${resp.status}${detail ? `: ${detail}` : ""}`;
        delete ingest.collecting_cars_receipt;
      }
      if (nativeCc && ["created", "matched", "duplicate"].includes(ingest.status ?? "")) {
        const receipt = collectingCarsReceipt(ingest.collecting_cars_receipt);
        const admission = receipt && ingest.vehicle_id ? await supabase.from("vehicle_observations")
          .select(CC_OBSERVATION_COLUMNS).eq("id", receipt.observation_id)
          .abortSignal(AbortSignal.timeout(Math.max(1, Math.min(5000, budget.remainingMs() - 10_000)))).maybeSingle() : null;
        if (!receipt || !ingest.vehicle_id || admission?.error || !collectingCarsAdmissionMatches(receipt,
          admission?.data, url, ingest.vehicle_id, nativeSourceId!)) {
          ingest.status = "error"; ingest.error = "Collecting Cars full listing admission unacknowledged";
          delete ingest.collecting_cars_receipt;
        } else ingest.collecting_cars_receipt = receipt;
      }
      const status = ingest.status || "error";
      ingest.status = status;

      const outcomeEntry: NonNullable<FeedResult["ingest_outcomes"]>[number] = {
        url,
        status,
        ingest_attempted: true,
        ...(nativeDealer && ingest.dealer_receipt ? { dealer_receipt: ingest.dealer_receipt } : {}),
        ...(nativeCc && ingest.collecting_cars_receipt ? { collecting_cars_receipt: ingest.collecting_cars_receipt } : {}),
        vehicle_id: ingest.vehicle_id ?? null,
        ...(ingest.error ? { error: String(ingest.error).slice(0, 200) } : {}),
        ...(ingest.reason ? { reason: String(ingest.reason).slice(0, 200) } : {}),
        ...(ingest.enrichment_error
          ? { enrichment_error: String(ingest.enrichment_error).slice(0, 200) }
          : {}),
      };
      result.ingest_outcomes!.push(outcomeEntry);
      budget.record(feed.source_slug, Date.now() - attemptStarted, ingest);

      if (status === "created") result.new_ingested!++;
      else if (status === "matched" || status === "duplicate")
        result.matched_existing!++;
      else if (status === "rejected") result.rejected!++;

      if (shouldLedger(ingest)) waiting.push({ url, ingest, entry: outcomeEntry });
    } catch (err: any) {
      const ingest: IngestOutcome = { status: "error", error: err?.message || String(err) };
      budget.record(feed.source_slug, Date.now() - attemptStarted, ingest);
      const entry = {
        url,
        status: "error",
        ingest_attempted: true,
        error: (err?.message || String(err)).slice(0, 200),
      };
      result.ingest_outcomes!.push(entry);
      waiting.push({ url, ingest, entry });
    } finally {
      clearTimeout(timeout);
    }

    if (Date.now() - lastFlushAt >= FLUSH_AFTER_MS) await flushLedger();

    // Small delay between ingests to be polite; a Craigslist ingest is a live page fetch, so keep it to 1 per 2 s.
    const everyMs = feed.source_slug === "craigslist" ? SITE_MIN_SPACING_MS : pace.everyMs;
    const spacing = url === toIngest.at(-1) ? 250 : Math.max(250, everyMs - (Date.now() - attemptStarted));
    await new Promise((r) => setTimeout(r, spacing));
  }
  await flushLedger();
  if (historyPage) {
    try {
      await historyPage.finish(ledgerRows, result.ingest_outcomes ?? []);
      result.retained_inventory = { ...result.retained_inventory, ...historyPage.receipt, replay_preflight_failures: replayPreflightFailures, replay_preflight_ms: replayPreflightMs };
    } catch (error) { return await failFeed(error instanceof Error ? error.message : String(error)); }
  }

  // If every attempted ingest errored, that's a failure too -- say so.
  const actualAttempts = result.ingest_outcomes!.filter(o => o.ingest_attempted !== false);
  const ingestErrors = actualAttempts.filter(o => o.status === "error").length;
  const attempted = actualAttempts.length;
  const hold = budget.refusal(feed.source_slug);
  if (["billing", "rate_limited", "blocked", "timeout"].includes(hold || "")) return await failFeed(`intake_backoff: ${hold}`);
  if (attempted > 0 && ingestErrors === attempted) {
    return await failFeed(
      ingestFailedMessage(ingestErrors, attempted, actualAttempts.find(o => o.status === "error")?.error)
    );
  }

  if (replayPreflightFailures > 0 && attempted === 0) return await failFeed(`replay_preflight_failed: ${replayPreflightFailures} unresolved retained listings; no ingest calls`);

  if (nativeDealer && attempted > 0 && !result.ingest_outcomes!.some(o => o.dealer_receipt?.observation_id)) {
    return await failFeed("canonical_admission_failed: no dealer observation acknowledged");
  }

  // Success path bookkeeping.
  await supabase
    .from("listing_feeds")
    .update({
      last_polled_at: new Date().toISOString(),
      last_poll_count: urls.length,
      total_items_found: (feed.total_items_found || 0) + urls.length,
      error_count: 0,
      last_error: null,
      updated_at: new Date().toISOString(),
      // Craigslist: the feed's poll interval follows its rate of new posts (schedule.ts). Not the waiting-card reader: its
      // cron sets its cadence, and an adaptive interval (10 minutes at least, 6 hours when empty) would skip its runs.
      ...(feed.source_slug === "craigslist" && !waitingCards ? (() => {
        const hoursSince = feed.last_polled_at ? (Date.now() - Date.parse(feed.last_polled_at)) / 3_600_000 : null;
        const y = nextYield(feed.new_rate_per_hour === null || feed.new_rate_per_hour === undefined ? null : Number(feed.new_rate_per_hour), plan.fresh, hoursSince);
        return { new_rate_per_hour: y.rate, last_new_count: plan.fresh, poll_interval_minutes: y.interval_minutes };
      })() : {}),
    })
    .eq("id", feed.id);

  return result;
}

// ─── Main Handler ──────────────────────────────────────────────────

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const startTime = Date.now();
  let runReceipt: Awaited<ReturnType<typeof createIntakeRunReceipt>> | undefined;

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL")!,
      projectSecretKey()!
    );

    // Parse options
    let source: string | null = null;
    let excludeSource: string | null = null;
    let feedId: string | null = null;
    let batchSize = 10;
    let force = false;
    let body: Record<string, any> = {};

    try {
      body = await req.json();
      source = body.source || null;
      feedId = body.feed_id || null;
      batchSize = body.batch_size ?? 10;
      force = body.force || false;
      excludeSource = typeof body.exclude_source === "string" ? body.exclude_source : null;
    } catch (_) {
      /* no body is fine */
    }

    // Craigslist asks from the stored search cards (./cards.ts): no Craigslist request, its own config and cursor.
    if (body?.action === "cards") {
      const { data: cfgRow, error: cfgError } = await supabase.from("platform_config")
        .select("config_value").eq("config_key", "craigslist_cards").maybeSingle();
      if (cfgError) throw new Error("craigslist_cards config unavailable");
      const report = await runCraigslistCards({
        supabase,
        gate: async () => {
          const r = await supabase.rpc("firecrawl_io_gate");
          return r.error || !r.data ? { open: false, error: r.error?.message ?? "no answer" } : r.data;
        },
        ingest: async (input) => {
          const r = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/ingest`, { // guardrail-allow: raw-fetch (our own function)
            method: "POST", headers: { Authorization: `Bearer ${projectSecretKey()}`, apikey: projectSecretKey()!, "Content-Type": "application/json" },
            body: JSON.stringify(input), signal: AbortSignal.timeout(40_000),
          });
          return await r.json().catch(() => ({ status: "error", error: `ingest HTTP ${r.status} (non-JSON body)` }));
        },
      }, cfgRow?.config_value ?? {});
      return new Response(JSON.stringify(report), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    const { data: control, error: controlError } = await supabase.from("platform_config")
      .select("config_value").eq("config_key", "source_intake").maybeSingle();
    if (controlError) throw new Error("Intake throttle unavailable; no source work started");
    const throttle = intakeThrottle(control?.config_value ?? {});
    if (!Number.isInteger(batchSize) || batchSize < 0 || batchSize > 100) throw new Error("batch_size must be an integer from 0 to 100");
    batchSize = Math.min(batchSize, throttle.max_feeds);
    const budget = createIntakeBudget(throttle, startTime);
    runReceipt = await createIntakeRunReceipt(supabase, startTime);
    if (!throttle.enabled || batchSize === 0 || throttle.max_ingests === 0) {
      await runReceipt.select([], true, throttle);
      await runReceipt.finish('throttled', 'controls_zero');
      return new Response(JSON.stringify({ success: true, feeds_polled: 0, status: "throttled",
        receipt_id: runReceipt.id, throttle: budget.snapshot() }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    // Read bounded enabled-feed metadata, including each source's latest
    // visit. Filtering before grouping hides that visit and lets a source
    // with hundreds of old metro feeds stay first forever.
    // PostgREST caps a response at 1,000 rows: requesting 2,001 at once can
    // silently look complete. Page below that cap, retaining the existing
    // 2,000-candidate bound plus one sentinel. The id breaks equal-clock ties.
    const feeds: any[] = [];
    const metadataLimit = 2001;
    const metadataPageSize = 500;
    for (let offset = 0; offset < metadataLimit; offset += metadataPageSize) {
      const pageSize = Math.min(metadataPageSize, metadataLimit - offset);
      let query = supabase
        .from("listing_feeds")
        .select("*")
        .eq("enabled", true)
        .order("last_polled_at", { ascending: true, nullsFirst: true })
        .order("id", { ascending: true })
        .range(offset, offset + pageSize - 1);

      if (feedId) {
        query = query.eq("id", feedId);
      } else if (source) {
        query = query.eq("source_slug", source);
      } else if (excludeSource) {
        // One site, one pacing clock: the general job leaves Craigslist to its own job.
        query = query.neq("source_slug", excludeSource);
      }

      const { data: page, error: feedError } = await query;
      if (feedError || !Array.isArray(page)) {
        throw new Error(`Failed to fetch feeds: ${feedError?.message ?? "invalid metadata response"}`);
      }
      // The waiting-card feed is read only when its own job names it (waitingCards.ts).
      feeds.push(...(feedId ? page : page.filter((f: any) => !isWaitingCardsFeed(f))));
      if (page.length < pageSize) break;
    }

    if (feeds.length === 0) {
      await runReceipt.select([], true, throttle);
      await runReceipt.finish('completed', 'no_due_targets');
      return new Response(
        JSON.stringify({
          success: true,
          message: "No feeds due for polling",
          feeds_polled: 0,
          receipt_id: runReceipt.id,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // Honor each feed's interval/backoff and rotate sources fairly.
    const dueFeeds = selectIntakeFeeds(feeds.slice(0, 2000), batchSize, throttle, Date.now(), force);
    await runReceipt.select(dueFeeds, feeds.length <= 2000, throttle);
    budget.shareAcrossSources(new Set(dueFeeds.map((f: any) => f.source_slug)).size);

    // The waiting-card reader never reads while another Craigslist run is reading (waitingCards.ts): it waits for its next turn.
    if (feedId && dueFeeds.some(isWaitingCardsFeed) && await otherCraigslistRunActive(supabase, runReceipt.id, Date.now())) {
      await runReceipt.finish('completed', 'craigslist_run_in_progress');
      return new Response(JSON.stringify({ success: true, feeds_polled: 0, status: "deferred",
        message: "Another Craigslist run is reading; the waiting-card reader waits for its next turn", receipt_id: runReceipt.id }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    if (dueFeeds.length === 0) {
      await runReceipt.finish('completed', 'no_due_targets');
      return new Response(
        JSON.stringify({
          success: true,
          message: "No feeds due for polling (per-feed interval)",
          feeds_polled: 0,
          receipt_id: runReceipt.id,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    console.log(`[poll-feeds] Polling ${dueFeeds.length} feeds...`);

    const results: FeedResult[] = [];

    // Removal sweep, first: the Craigslist-only job reserves the first part of every run for asking landed posts whether
    // they still exist (a 404 or a notice page ends the listing). 12 a run at one request per 2 s is about 1,700 checks
    // a day at a 10-minute cadence, against about 600 new posts a day: every post is checked about 3 times a day, oldest
    // check first. Feeds then use what is left of the run.
    let removals: Awaited<ReturnType<typeof sweepCraigslistRemovals>> | null = null;
    if (source === "craigslist" && !feedId) {
      removals = await sweepCraigslistRemovals({
        supabase,
        remainingMs: () => budget.remainingMs(),
        sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
        probe: async (url) => {
          const r = await archiveFetch(url, {
            platform: "craigslist", skipCache: true, useFirecrawl: false, includeMarkdown: false,
            directFetchOptions: { publicOnly: true }, callerName: "poll-listing-feeds",
          } as any);
          return { status: r.statusCode, observed_at: new Date().toISOString(), snapshot_id: r.snapshotId, notice: noticeFrom(r.html), html: r.html };
        },
      // 12 checks, but at most 30 s of the run: measured 2026-10-15, an uncapped sweep took the whole 110 s and 94-99 of 100
      // feeds were deferred at the worker deadline.
      }, 12, 24 * 3600_000, 2000, 30_000);
    }


    const priority = source === "craigslist" && !feedId && !force
      ? cardPriority(at => readCardHints(supabase, at)) : undefined;
    let totalQueued = 0;
    let totalFound = 0;
    let totalIngested = 0;

    // Stay safely under the platform's edge-function wall-clock ceiling.
    // Sequential per-feed processing with an 85s-per-URL ceiling and up to
    // MAX_NEW_INGESTS_PER_POLL=20 URLs/feed has no upper bound today — a
    // busy multi-feed poll (single-feed bursts have already been observed
    // near 190s in production) can run long enough to be killed mid-loop.
    // A kill mid-loop is safe (each feed's last_polled_at/error_count is
    // only written at the clean end of its own processing, so an unfinished
    // feed simply stays "due" and gets picked up next cron tick), but
    // stopping intentionally, before the platform does it forcibly, is
    // strictly better — and this codebase has already paid for this exact
    // failure mode once (docs/library/technical/extraction-playbook.md
    // FAILURE 14: edge-function batch size too large -> 504).
    // Must stay UNDER the platform's real ceiling, which is a 150s idle timeout —
    // measured 2026-07-26, not theorized: a single-feed poll returned
    // "Request idle timeout limit (150s) reached". The previous 240_000 budget
    // was above that ceiling, so it could never fire: the platform always killed
    // the invocation first.
    const FEED_LOOP_TIME_BUDGET_MS = 110_000;

    for (const [feedIndex, feed] of dueFeeds.entries()) {
      if (Date.now() - startTime > FEED_LOOP_TIME_BUDGET_MS) {
        console.log(`[poll-feeds] Time budget exceeded (${Date.now() - startTime}ms) — stopping early, ${dueFeeds.length - results.length} feed(s) deferred to next cron tick`);
        break;
      }
      const refusal = budget.refusal(feed.source_slug);
      if (refusal) {
        const deferred = { feed: feed.display_name, source: feed.source_slug, items_found: 0, error: null, deferred_reason: refusal };
        results.push(deferred);
        await runReceipt.record(feed.id, deferred);
        continue;
      }
      await runReceipt.begin(feed.id);
      const resultIndex = results.length;
      const allocation = budget.feedAllowance(dueFeeds.length - feedIndex, MAX_NEW_INGESTS_PER_POLL);
      try {

      // CLAIM BEFORE WORK. Stamp last_polled_at up front so a mid-feed kill
      // cannot wedge the queue. Feeds are selected `ORDER BY last_polled_at ASC
      // NULLS FIRST`, so a feed that always outlives the invocation would, under
      // write-at-clean-end, stay at the head of that ordering forever and block
      // every feed behind it. That is not hypothetical: the 2026-07-13 widening
      // (2 -> 441 feeds) put five never-polled feeds at the head, the first of
      // them exceeded the 150s ceiling on its own, and the whole artery — all
      // 416 Craigslist metros included — polled nothing for 13 days. The CL
      // Lake Havasu 928 was missed inside that window.
      // A crashed feed now simply waits out its own poll_interval_minutes.
      await supabase
        .from("listing_feeds")
        .update({ last_polled_at: new Date().toISOString() })
        .eq("id", feed.id);
      // Curated direct-ingest strategies (Craigslist HTML via Firecrawl, BaT
      // RSS). Both bypass the legacy import_queue path entirely and route
      // through `ingest` with the share-URL ledger.
      if (feed.source_slug === "mccormicks" && feed.search_criteria?.fetch_strategy === "mccormick_live") {
        const nativeResult = await pollMcCormick(supabase, feed, budget, allocation);
        results.push(nativeResult);
        totalFound += nativeResult.items_found;
        totalIngested += nativeResult.new_ingested;
        continue;
      }
      if (feed.source_slug === "purplewave" && feed.search_criteria?.fetch_strategy === "purplewave_public_json") {
        const nativeResult = await pollPurplewave(supabase, feed, budget, allocation);
        results.push(nativeResult);
        totalFound += nativeResult.items_found;
        totalIngested += nativeResult.new_ingested;
        continue;
      }
      if (feed.search_criteria?.fetch_strategy === "rss_article_hop") {
        const hopResult = await pollArticleHopFeed(supabase, feed, budget, allocation);
        results.push(hopResult);
        totalFound += hopResult.items_found;
        totalIngested += hopResult.new_ingested || 0;
        await new Promise((r) => setTimeout(r, 500));
        continue;
      }

      if (
        ["firecrawl_html", "rss_direct_ingest", "mecum_public_index", "dealer_sitemap", "craigslist_waiting_cards"].includes(
          feed.search_criteria?.fetch_strategy
        ) || (feed.source_slug === "collecting-cars" && feed.search_criteria?.fetch_strategy === "collecting_cars_history")
      ) {
        const fcResult = await pollFirecrawlHtmlFeed(supabase, feed, budget, allocation, priority);
        results.push(fcResult);
        totalFound += fcResult.items_found;
        totalIngested += fcResult.new_ingested || 0;

        // Small delay between feeds to be polite; Craigslist search pages are one site, so one request per 2 s.
        await new Promise((r) => setTimeout(r, feed.source_slug === "craigslist" ? SITE_MIN_SPACING_MS : 500));
        continue;
      }

      try {
        console.log(`[poll-feeds] Fetching: ${feed.display_name} (${feed.feed_url.slice(0, 80)}...)`);

        const items = await fetchAndParseRssFeed(feed.feed_url);

        console.log(`[poll-feeds] ${feed.display_name}: ${items.length} items in feed`);
        totalFound += items.length;

        // Build import_queue rows
        const rows = items
          .filter((item) => item.link && budget.reserve(feed.source_slug))
          .map((item) => {
            const url = cleanListingUrl(item.link, feed.source_slug);
            const hints = parseVehicleFromTitle(item.title || "");
            const price =
              parsePriceFromText(item.title || "") ||
              parsePriceFromText(item.description || "");

            return {
              listing_url: url,
              listing_title: (item.title || "").slice(0, 500) || null,
              listing_year: hints.year || null,
              listing_make: hints.make || null,
              listing_model: hints.model || null,
              listing_price: price || null,
              status: "pending",
              priority: 3, // Standard priority for feed items
              raw_data: {
                feed_source: feed.source_slug,
                feed_name: feed.display_name,
                feed_id: feed.id,
                feed_published: item.published || null,
                ingested_via: "feed_poll",
                ingested_at: new Date().toISOString(),
              },
            };
          });

        if (rows.length > 0) {
          // Upsert in chunks of 50 to avoid payload limits
          let newCount = 0;
          for (let i = 0; i < rows.length; i += 50) {
            const chunk = rows.slice(i, i + 50);
            const { data: inserted, error: insertError } = await supabase
              .from("import_queue")
              .upsert(chunk, {
                onConflict: "listing_url",
                ignoreDuplicates: true,
              })
              .select("id");

            if (insertError) {
              console.error(
                `[poll-feeds] Insert error for ${feed.display_name}: ${insertError.message}`
              );
            } else {
              newCount += inserted?.length || 0;
            }
          }

          totalQueued += newCount;

          results.push({
            feed: feed.display_name,
            source: feed.source_slug,
            items_found: items.length,
            new_queued: newCount,
            error: null,
          });

          // Update feed metadata
          await supabase
            .from("listing_feeds")
            .update({
              last_polled_at: new Date().toISOString(),
              last_poll_count: newCount,
              total_items_found: (feed.total_items_found || 0) + newCount,
              error_count: 0,
              last_error: null,
              updated_at: new Date().toISOString(),
            })
            .eq("id", feed.id);
        } else {
          results.push({
            feed: feed.display_name,
            source: feed.source_slug,
            items_found: items.length,
            new_queued: 0,
            error: null,
          });

          await supabase
            .from("listing_feeds")
            .update({
              last_polled_at: new Date().toISOString(),
              last_poll_count: 0,
              error_count: 0,
              last_error: null,
              updated_at: new Date().toISOString(),
            })
            .eq("id", feed.id);
        }
      } catch (feedErr: any) {
        console.error(
          `[poll-feeds] Error polling ${feed.display_name}: ${feedErr.message}`
        );

        results.push({
          feed: feed.display_name,
          source: feed.source_slug,
          items_found: 0,
          new_queued: 0,
          error: feedErr.message,
        });

        // Update error count
        await supabase
          .from("listing_feeds")
          .update({
            last_polled_at: new Date().toISOString(),
            error_count: (feed.error_count || 0) + 1,
            last_error: feedErr.message,
            updated_at: new Date().toISOString(),
          })
          .eq("id", feed.id);

        // Auto-disable feeds with too many consecutive errors
        if ((feed.error_count || 0) >= 10) {
          console.log(
            `[poll-feeds] Disabling ${feed.display_name} after 10 consecutive errors`
          );
          await supabase
            .from("listing_feeds")
            .update({ enabled: false })
            .eq("id", feed.id);
        }
      }

      // Small delay between feeds to be polite
      await new Promise((r) => setTimeout(r, 500));
      } finally {
        const result = results[resultIndex];
        if (result) await runReceipt.record(feed.id, result);
      }
    }

    const elapsed = Date.now() - startTime;
    console.log(
      `[poll-feeds] Done. ${dueFeeds.length} feeds polled, ${totalFound} items found, ${totalQueued} new queued, ${totalIngested} new ingested in ${elapsed}ms`
    );

    await runReceipt.finish('completed');
    return new Response(
      JSON.stringify({
        success: true,
        receipt_id: runReceipt.id,
        feeds_polled: results.filter(r => !r.deferred_reason || r.items_found > 0 || r.error).length,
        feeds_selected: dueFeeds.length,
        feed_selection_complete: feeds.length <= 2000,
        throttle: budget.snapshot(),
        removals,
        craigslist_card_priority: priority?.status(),
        total_items_found: totalFound,
        total_new_queued: totalQueued,
        total_new_ingested: totalIngested,
        elapsed_ms: elapsed,
        results,
      }),
      { headers: { ...corsHeaders, "Content-Type": "application/json" } }
    );
  } catch (error: any) {
    if (runReceipt) {
      try { await runReceipt.finish('failed', 'worker_failed'); }
      catch { console.error('[poll-feeds] intake progress unavailable; source work stopped'); }
    }
    console.error("[poll-feeds] Error:", error);
    return new Response(
      JSON.stringify({ success: false, error: error instanceof Error ? error.message : String(error) }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }
});
