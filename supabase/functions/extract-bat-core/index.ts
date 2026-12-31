// identifier claims: redeploy after #2477 deploy run 39842460458 stopped before the functions step.
/**
 * extract-bat-core
 *
 * Version: 4.8.0 — a lot sold after its reserve was not met keeps the auction's own result beside the sale, and a
 *   reserve-not-met capture from inside the deal window is read again instead of replayed (2026-12-30)
 * Version: 4.7.1 — compare gallery hashes only with external BaT links (2026-12-21)
 * Version: 4.7.0 — stored BaT pages are gzip (.html.gz, storage_encoding gzip), read through the shared
 *   snapshot storage reader (2026-12-16)
 * Version: 4.6.0 — every direct BaT fetch keeps its full page as a listing-snapshots storage object; the snapshot row
 *   carries html_storage_path, html_sha256 and content_length, html stays NULL (2026-12-16)
 * Version: 4.5.13 — a unique clash on a fill-if-empty field skips only the field its constraint names (listing_url was retried forever as discovery_url) (2026-12-01)
 * Version: 4.5.9 — read every publisher category; a Parts + Race Cars bundle remains a vehicle.
 *   Re-extraction corrects the same canonical lot and records the category decision in its fetch receipt.
 * Version: 4.5.8 — vehicles.description stores the full post body (was a 480-char summary + "…"); a stored legacy
 *   cut of the same body is replaced, never a longer/different text; sets description_truncated / description_length_source (2026-10-25)
 * Version: 4.5.2 — the lot's own "Private Party or Dealer" line lands in auction_events.seller_type (raw text in raw_data.party_type_raw) (2026-10-20)
 * Version: 4.5.1 — a withdrawn lot is closed: outcome 'cancelled', end = its "Withdrawn on" stamp (2026-10-15)
 * Version: 4.5.0 — an end event only once the auction is over; the lot's own end, never the widget's (2026-10-15)
 * - A running lot gets no auction_sold / auction_reserve_not_met / auction_ended row and no end-dated mileage reading
 *   (auctionClose.ts): every live read had written "BaT ended • bid to $<current bid>" dated the scheduled end.
 * - Closing reads retire the listing's earlier auction_ended rows through supersede_timeline_events (kept whole).
 * - The end comes from the lot's own countdown or result stamp (readOwnAuctionEnd): a closed page's first
 *   data-auction-ends belongs to the "Current BaT Auctions" widget, and dated May 2026 sales 2026-10-15.
 * Version: 4.4.0 — the Chassis/VIN line is read by _shared/batChassis.ts: a short or I/O/Q/separator chassis lands (2026-10-06)
 * - The Listing Details "Chassis:" line used to need 11-17 characters of the VIN alphabet; 18% of the lots that state
 *   one (short pre-1981 and import chassis) and every chassis with I, O, Q or a separator were left VIN-less.
 *   Identity lookups (find_vehicle_by_vin, the INSERT) still trust only that old 11-17 region: isIdentityGradeVin().
 * Version: 4.3.0 — continuous public closing-auction events through canonical intake (2026-10-04)
 * - listing_page_snapshots gets a fetch RECEIPT (url, fetched_at, sha256, length, status), never the page.
 *   The DB is an index of BaT's public data, not a copy of it (17 GB / 711K stored pages before this).
 * - Price = the lot page's own auction record ("Sold on … for $X to buyer" in the comments JSON,
 *   _shared/batAuctionRecord.ts). For "sold after reserve not met" lots the stats table and the
 *   listings-filter catalog carry the HIGH BID; the record has the price paid (2,554 lots).
 * - Buyer is written only on a sold lot. A 17-character VIN must pass its check digit or it is not written.
 * - A sale field that already holds a DIFFERENT value is superseded through
 *   correct_vehicle_sale_provenance_batch (original + this page kept as the citation), never overwritten.
 * - Bid / comment counts are aggregates from the comments JSON; no comment text is stored here.
 *
 * Free-mode BaT core extractor:
 * - Fetch HTML directly (no Firecrawl)
 * - Keep the fetched page in the listing-snapshots bucket; listing_page_snapshots gets the pointer (html stays NULL)
 * - Extract clean title/year/make/model (avoid SEO chrome like "for sale on BaT Auctions")
 * - Extract BaT Essentials (seller/location/lot + key specs)
 * - Extract description + images
 * - Upsert vehicles + vehicle_images + vehicle_events + auction_events
 *
 * Comments/bids are handled separately by extract-auction-comments and stored in auction_comments.
 */

import { indexBatGallery } from "./galleryHashes.ts";
import { uniqueConflictFields } from "./uniqueConflict.ts";
import { fullDescriptionText, shouldReplaceDescription } from "./descriptionText.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { batListingClassification, listingKindUpdate } from "./listingKind.ts";
import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";
import { decideLotAttribution, mergeEventMetadata, monitorForSeller, type BatEventRow } from "./sellerAttribution.ts";
import { parseLocation } from "../_shared/parseLocation.ts";
import { normalizeVehicleFields } from "../_shared/normalizeVehicle.ts";
import { qualityGate } from "../_shared/extractionQualityGate.ts";
import { batchUpsertWithProvenance, quarantineRecord, type ProvenanceMetadata } from "../_shared/batUpsertWithProvenance.ts";
import { writeObservation } from "../_shared/observationWriter.ts";
import { readCommentsJson, readOwnAuctionEnd, summarizeAuction, vinCheckDigitOk, buildAuctionCommentRows, linkAuctionCommentIdentities, sha256Hex } from "../_shared/batAuctionRecord.ts";
import { parseBatIdentityFromUrl, parseBatIdentityFromTitle, readBatTaxonomy } from "../_shared/batParser.ts";
import { readBatPartyLine, type BatSellerType } from "../_shared/batSellerType.ts";
import { chassisFromListItemText, isIdentityGradeVin } from "../_shared/batChassis.ts";
import { authenticateWriter, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { sourceReadClock } from "./sourceReadClock.ts";
import { batPageMoney, type Corrections, correctSaleWhole, moneyText, stateSaleCurrency } from "./pageCurrency.ts";
import { staleClosedSnapshot } from "./staleSnapshot.ts";
import { fileBoardRecord, liveBatVehicle, resolveBatVehicleIdentity, withholdTakenVin } from "./vehicleIdentity.ts";
import { deletedVinHolder, findVinHolder, heldVinObservation, reportHeldVin, writeWithoutHeldVin } from "../_shared/vinHolder.ts";
import { auctionClose, planEndRows, writtenBeforeItsEnd, wrongCurrency, END_EVENT_TYPES, type EndRow } from "./auctionClose.ts";
import { recordListingDescription } from "./descriptionObservation.ts";
import { loadDescriptionInput, descriptionInputFingerprint, descriptionPreview } from "../discover-description-data/descriptionInput.ts";
import { handoffBatLiveCollection } from "./liveStream.ts";
import { admitBatHtmlRecovery, findBatHtmlRecoveryMonitor } from "./batHtmlRecovery.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { retainFetchedCapture, type CaptureAcknowledgement } from "../_shared/archiveFetch.ts";
import { saveBatPageSnapshot } from "./batPageRetention.ts";
import { landIdentifierClaims } from "../_shared/landIdentifierClaims.ts";
declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void };

// Extractor versioning - update on each significant change
const EXTRACTOR_VERSION = 'extract-bat-core:4.8.0';

// Shared column list for the four vehicle-existence lookups below
// (discovery_url / bat_auction_url / listing_url / update-existing-vehicle
// branches). Was hand-duplicated identically in all four places — a single
// source of truth means a future column addition can't silently drift and
// produce inconsistent read-back data across the branches.
const VEHICLE_MATCH_COLUMNS =
  "id, year, make, model, listing_title, bat_listing_title, vin, description, description_source, discovery_url, listing_url, listing_source, listing_location, city, state, listing_kind, bat_seller, bat_buyer, bat_location, bat_lot_number, bat_views, bat_watchers, bat_bids, bat_comments, mileage, mileage_source, color, color_source, interior_color, transmission, transmission_source, drivetrain, engine_size, engine_source, body_style, sale_price, sale_price_currency, high_bid, auction_end_date, reserve_status, sale_status, sale_date, auction_outcome, winning_bid, platform_source";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};


function normalizeUrl(raw: string): string {
  try {
    const u = new URL(raw);
    u.hash = "";
    u.search = "";
    if (!u.pathname.endsWith("/")) u.pathname = `${u.pathname}/`;
    return u.toString();
  } catch {
    const base = String(raw || "").split("#")[0].split("?")[0];
    return base.endsWith("/") ? base : `${base}/`;
  }
}

function canonicalUrl(raw: string): string {
  try {
    const u = new URL(raw);
    u.hash = "";
    u.search = "";
    // Keep canonical URLs without trailing slash (matches much of existing DB)
    if (u.pathname.endsWith("/")) u.pathname = u.pathname.slice(0, -1);
    return u.toString();
  } catch {
    const base = String(raw || "").split("#")[0].split("?")[0];
    return base.endsWith("/") ? base.slice(0, -1) : base;
  }
}

function titleCaseToken(s: string): string {
  const t = String(s || "").trim();
  if (!t) return t;
  if (t.length <= 2) return t.toUpperCase();
  return t.charAt(0).toUpperCase() + t.slice(1).toLowerCase();
}

function decodeBasicEntities(text: string): string {
  return String(text || "")
    .replace(/&nbsp;/g, " ")
    .replace(/&#038;/g, "&")
    .replace(/&#039;/g, "'")
    .replace(/&amp;/g, "&")
    .replace(/&quot;/g, '"')
    .replace(/&#(\d+);/g, (_m, code) => {
      try {
        return String.fromCharCode(parseInt(String(code), 10));
      } catch {
        return _m;
      }
    })
    .replace(/&#x([a-fA-F0-9]+);/g, (_m, code) => {
      try {
        return String.fromCharCode(parseInt(String(code), 16));
      } catch {
        return _m;
      }
    });
}

function normalizeBatImageUrl(raw: string): string {
  const s = decodeBasicEntities(String(raw || "").trim());
  if (!s) return "";
  return s
    .split("#")[0]
    .split("?")[0]
    // BaT / WP variants
    .replace(/-scaled\.(jpg|jpeg|png|webp)$/i, ".$1")
    .replace(/-\d+x\d+\.(jpg|jpeg|png|webp)$/i, ".$1")
    .replace(/-scaled\./g, ".")
    .trim();
}

function stripTags(htmlText: string): string {
  return decodeBasicEntities(String(htmlText || "").replace(/<[^>]+>/g, " "))
    .replace(/\s+/g, " ")
    .trim();
}

function cleanBatTitle(raw: string): string {
  let t = stripTags(raw);
  t = t
    .replace(/\s+for sale on BaT Auctions.*$/i, "")
    .replace(/\s+on BaT Auctions.*$/i, "")
    .replace(/\s*\|.*Bring a Trailer.*$/i, "")
    .replace(/\s*\(Lot #[\d,]+\).*$/i, "")
    .trim();
  return t;
}

async function trySaveHtmlSnapshot(args: {
  supabase: any;
  listingUrl: string;
  httpStatus: number | null;
  success: boolean;
  errorMessage: string | null;
  html: string | null;
  fetchedAt?: string | null;
  metadata?: Record<string, unknown>;
}): Promise<void> {
  // GB-31: keep the fetched page as a listing-snapshots storage object; the row carries only the pointer.
  await saveBatPageSnapshot({ ...args, extractorVersion: EXTRACTOR_VERSION, sha256Hex });
}

async function fetchHtmlDirect(url: string): Promise<{ html: string; status: number; userAgent: string }> {
  const userAgents = [
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
    "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:121.0) Gecko/20100101 Firefox/121.0",
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.1 Safari/605.1.15",
  ];
  const userAgent = userAgents[Math.floor(Math.random() * userAgents.length)];

  // small jitter to reduce obvious bot patterns
  const delayMs = Math.random() * 500 + 200;
  await new Promise((r) => setTimeout(r, delayMs));

  // BaT serves listing HTML from a cache that ran 20+ min behind the page on 2026-12-02 (16:41Z: a plain fetch showed
  // 27 comments and 4,242 views; the same URL with a unique query string and no-cache showed 28 and 4,274, the 28th the
  // seller's reply). The network request carries a unique query string and no-cache headers; every stored URL stays
  // the canonical one the caller passed.
  const fetchUrl = `${url}${url.includes("?") ? "&" : "?"}_nk=${Date.now()}`;

  // Use manual redirect to detect rate limiting/auth redirects
  const resp = await fetch(fetchUrl, {
    redirect: "manual",
    headers: {
      "Cache-Control": "no-cache",
      "Pragma": "no-cache",
      "User-Agent": userAgent,
      "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8",
      "Accept-Language": "en-US,en;q=0.5",
      "Accept-Encoding": "gzip, deflate, br",
      "Connection": "keep-alive",
      "Upgrade-Insecure-Requests": "1",
      "Referer": "https://www.google.com/",
    },
    signal: AbortSignal.timeout(30000),
  });

  // Detect redirects - usually means rate limit or auth required
  if (resp.status === 301 || resp.status === 302 || resp.status === 303 || resp.status === 307 || resp.status === 308) {
    const location = resp.headers.get("location") || "";
    if (location.includes("/account/login") || location.includes("/login")) {
      throw new Error(`RATE_LIMITED: Redirected to login (${resp.status})`);
    }
    if (location.includes("cloudflare") || location.includes("challenge")) {
      throw new Error(`BLOCKED: Cloudflare challenge (${resp.status})`);
    }
    throw new Error(`REDIRECT: ${resp.status} to ${location.slice(0, 100)}`);
  }

  if (!resp.ok) throw new Error(`HTTP ${resp.status}: ${resp.statusText}`);
  const html = await resp.text();
  if (!html || html.length < 1000) throw new Error(`Insufficient HTML (${html?.length || 0} chars)`);

  // Detect if we got a login/error page instead of listing
  if (html.includes('id="login-form"') || html.includes('action="/account/login"')) {
    throw new Error(`RATE_LIMITED: Got login page instead of listing`);
  }
  if (html.includes("Access Denied") || html.includes("403 Forbidden")) {
    throw new Error(`BLOCKED: Access denied in response`);
  }
  if (!html.includes("bringatrailer.com/listing/") && !html.includes("listing-essentials")) {
    throw new Error(`INVALID_PAGE: Response doesn't appear to be a BaT listing`);
  }

  return { html, status: resp.status, userAgent };
}

function extractTitleIdentity(html: string, listingUrl: string): { title: string | null; year: number | null; make: string | null; model: string | null } {
  const h = String(html || "");
  const urlIdentity = parseBatIdentityFromUrl(listingUrl);

  const h1 = h.match(/<h1[^>]*class=["'][^"']*post-title[^"']*["'][^>]*>([^<]+)<\/h1>/i);
  const og = h.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']/i);
  const titleTag = h.match(/<title[^>]*>([^<]+)<\/title>/i);
  const raw = (h1?.[1] || og?.[1] || titleTag?.[1] || "").trim();

  if (!raw) return { title: urlIdentity.title, year: urlIdentity.year, make: urlIdentity.make, model: urlIdentity.model };

  const cleanedTitle = cleanBatTitle(raw);
  const yearMatch = cleanedTitle.match(/\b(19|20)\d{2}\b/);
  const year = yearMatch?.[0] ? parseInt(yearMatch[0], 10) : null;

  // v4.1 (2026-09-27): BaT's own Make link on the page is the make (readBatTaxonomy), the slug's make the
  // fallback; the title's decoration never is ("Coyote-Powered …", "38-Years-Owned, …", "Pair of …" stood as
  // makes on 69 rows). The model is the title after the make — which also reads a year-less title once the make
  // is known ("Coyote-Powered Ford Mustang GT Fastback by Revology" → Mustang GT Fastback by Revology).
  const taxonomy = readBatTaxonomy(h);
  const fromTitle = parseBatIdentityFromTitle(cleanedTitle, taxonomy.make ?? urlIdentity.make);
  const make = taxonomy.make ?? urlIdentity.make ?? fromTitle.make;
  let model = fromTitle.model ?? urlIdentity.model;

  // Guard against SEO chrome pollution
  const modelLower = String(model || "").toLowerCase();
  if (modelLower.includes("for sale on bat auctions") || modelLower.includes("bring a trailer") || modelLower.includes("|")) {
    model = urlIdentity.model;
  }

  return {
    title: cleanedTitle || urlIdentity.title,
    year: year || urlIdentity.year,
    make,
    model,
  };
}

function extractEssentials(html: string): {
  seller_username: string | null;
  /** BaT's own "Private Party or Dealer" line as stated, and its normalized value (_shared/batSellerType.ts) */
  party_type_raw: string | null;
  seller_type: BatSellerType | null;
  buyer_username: string | null;
  location: string | null;
  lot_number: string | null;
  listing_category: string | null;
  vin: string | null;
  mileage: number | null;
  mileage_claim: string | null; // BaT's qualifier on the reading: "shown", "shown, TMU", "TMU"
  exterior_color: string | null;
  interior_color: string | null;
  transmission: string | null;
  drivetrain: string | null;
  engine: string | null;
  body_style: string | null;
  reserve_status: string | null;
  auction_end_date: string | null; // YYYY-MM-DD
  auction_end_at: string | null; // ISO timestamp (UTC) when available
  auction_end_source: string | null; // data-ends | result_stamp | countdown | auction_record
  auction_closed_at: string | null; // the closed page's own result stamp; null while the lot runs
  auction_withdrawn: boolean; // the result line says "Withdrawn on <date>": no sale, no reserve result
  bid_count: number;
  comment_count: number;
  view_count: number;
  watcher_count: number;
  sale_price: number | null;
  high_bid: number | null;
} {
  const h = String(html || "");

  // Highest-signal title strings (low noise vs full page text).
  const titleText =
    (() => {
      const m = h.match(/<title[^>]*>([^<]+)<\/title>/i);
      return m?.[1] ? stripTags(m[1]) : null;
    })() ||
    (() => {
      const m = h.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']/i);
      return m?.[1] ? stripTags(m[1]) : null;
    })() ||
    null;

  // Seller (from essentials)
  const essentialsIdx = h.indexOf('<div class="essentials"');
  // CRITICAL: Limit the essentials slice to 50KB to prevent comment pollution.
  // Comments section typically starts after ~20-30KB of essentials + description.
  const win = essentialsIdx >= 0 ? h.slice(essentialsIdx, essentialsIdx + 50000) : h;
  const winText = stripTags(win).replace(/\s+/g, " ").trim();
  const fullText = stripTags(h).replace(/\s+/g, " ").trim();
  // NOTE: Some outcome/price strings (e.g. "Sold for $X") can live outside the essentials block.
  // Use a combined view to avoid misclassifying sold listings as RNM/ended.
  const text = `${winText} ${fullText} ${titleText || ""}`.replace(/\s+/g, " ").trim();

  // Parse the "Auction Result" table (listing stats). This is the highest-signal source for:
  // - Sold vs Reserve Not Met
  // - Winning bid / sold price
  // - Buyer username ("Sold to <a...>user</a>" or "by <a...>user</a>")
  const listingStatsHtml = (() => {
    const m =
      h.match(/<table[^>]*id=["']listing-bid["'][^>]*>[\s\S]*?<\/table>/i) ||
      h.match(/<table[^>]*class=["'][^"']*listing-stats[^"']*["'][^>]*>[\s\S]*?<\/table>/i);
    return m?.[0] ? String(m[0]) : "";
  })();

  const pickRowHtml = (labelRe: string): string | null => {
    if (!listingStatsHtml) return null;
    const re = new RegExp(
      `<tr[^>]*>[\\s\\S]*?<td[^>]*listing-stats-label[^>]*>\\s*${labelRe}\\s*<\\/td>[\\s\\S]*?<\\/tr>`,
      "i",
    );
    const m = listingStatsHtml.match(re);
    return m?.[0] ? String(m[0]) : null;
  };

  const parseMoney = (raw: string | null): number | null => {
    const s = String(raw || "").trim().toLowerCase();
    if (!s) return null;
    // CRITICAL: Strip trailing k/m ONLY if preceded by a small number (like "48k" not "48000m").
    // HTML noise like "$48,000 markup" was being parsed as "48000m" -> 48 billion.
    const normalized = s.replace(/,/g, "").replace(/\s+/g, "");
    const m = normalized.match(/^([0-9]+(?:\.[0-9]+)?)([km])?$/i);
    if (!m?.[1]) return null;
    const n = parseFloat(m[1]);
    if (!Number.isFinite(n) || n <= 0) return null;
    const suffix = m[2]?.toLowerCase();
    // Only apply k/m multiplier if the base number is small (real shorthand like "48k" or "1.2m")
    // If base number > 1000, the "m" or "k" is likely HTML noise, not a multiplier
    const multiplier = suffix === "k" && n < 1000 ? 1000 : suffix === "m" && n < 100 ? 1_000_000 : 1;
    const result = Math.round(n * multiplier);
    // Sanity check: no vehicle auction has exceeded $100M; reject absurd values
    if (result > 100_000_000) return null;
    return result;
  };

  const parseMoneyFromRow = (rowHtml: string | null): number | null => {
    if (!rowHtml) return null;
    const strong = rowHtml.match(/<strong>\s*(?:USD\s*)?\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)\s*<\/strong>/i);
    if (strong?.[1]) return parseMoney(strong[1]);
    const anyDollar = rowHtml.match(/\$\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)/i);
    if (anyDollar?.[1]) return parseMoney(anyDollar[1]);
    return null;
  };

  const parseBuyerFromRow = (rowHtml: string | null): string | null => {
    if (!rowHtml) return null;
    const soldTo = rowHtml.match(/Sold\s+to\s*<a[^>]*\/member\/[^"'>]+\/?["'][^>]*>([^<]+)<\/a>/i);
    if (soldTo?.[1]) return stripTags(soldTo[1]) || null;
    const byUser = rowHtml.match(/\bby\s*<a[^>]*\/member\/[^"'>]+\/?["'][^>]*>([^<]+)<\/a>/i);
    if (byUser?.[1]) return stripTags(byUser[1]) || null;
    return null;
  };

  const soldRow = pickRowHtml("Sold");
  const winningBidRow = pickRowHtml("Winning\\s+Bid");
  const highBidRow = pickRowHtml("High\\s+Bid");
  const currentBidRow =
    (listingStatsHtml.match(/<tr[^>]*id=["']current-bid-row["'][^>]*>[\s\S]*?<\/tr>/i)?.[0] ?? null) ||
    pickRowHtml("Current\\s+Bid");

  const soldPriceFromStats = parseMoneyFromRow(soldRow) || parseMoneyFromRow(winningBidRow);
  const buyerFromStats = parseBuyerFromRow(soldRow) || parseBuyerFromRow(winningBidRow);
  const bidFromStats = parseMoneyFromRow(highBidRow) || parseMoneyFromRow(currentBidRow);
  const statsHasReserveNotMet =
    /\bReserve\s+Not\s+Met\b/i.test(String(highBidRow || "")) ||
    /\(\s*Reserve\s+Not\s+Met\s*\)/i.test(String(highBidRow || ""));

  const sellerMatch =
    win.match(/<strong>Seller<\/strong>:\s*<a[^>]*href=["'][^"']*\/member\/([^"\/]+)\/?["'][^>]*>([^<]+)<\/a>/i) ||
    win.match(/<strong>Seller<\/strong>:\s*<a[^>]*>([^<]+)<\/a>/i);
  const seller_username = sellerMatch ? stripTags(String(sellerMatch[2] || sellerMatch[1] || "")) || null : null;

  // Buyer (sold to)
  const buyerHtmlMatch =
    h.match(/Sold\s+to\s*<strong>([^<]+)<\/strong>/i) ||
    h.match(/to\s*<strong>([^<]+)<\/strong>\s*for\s*(?:USD\s*)?\$?/i);
  let buyer_username = buyerFromStats || (buyerHtmlMatch?.[1] ? stripTags(buyerHtmlMatch[1]) : null);

  if (!buyer_username) {
    const buyerTextMatch =
      // Common on sold listings: "Winning Bid USD $76,500 by Shabam8790"
      text.match(/\bWinning\s+Bid\b[\s\S]{0,80}?\bby\s+([A-Za-z0-9_]{2,})\b/i) ||
      // "Sold on 2/3/22 for $76,500 to Shabam8790"
      text.match(/\bSold\s+on\b[\s\S]{0,120}?\bto\s+([A-Za-z0-9_]{2,})\b/i) ||
      // "This Listing Sold by FantasyJunction to Shabam8790 for USD $76,500.00"
      text.match(/\bSold\b[\s\S]{0,120}?\bto\s+([A-Za-z0-9_]{2,})\b[\s\S]{0,120}?\bfor\b/i) ||
      // "to Shabam8790 for USD $76,500"
      text.match(/\bto\s+([A-Za-z0-9_]{2,})\b[\s\S]{0,80}?\bfor\s+(?:USD\s*)?\$?[\d,]+/i);
    buyer_username = buyerTextMatch?.[1] ? String(buyerTextMatch[1]).trim() : null;
  }

  // Location
  const locationMatch =
    win.match(/<strong>Location<\/strong>:\s*<a[^>]*>([^<]+)<\/a>/i) ||
    h.match(/"location"[:\s]*"([^"]+)"/i);
  const location = locationMatch?.[1] ? stripTags(locationMatch[1]) : null;

  // Lot number
  const lotMatch = win.match(/<strong>Lot<\/strong>\s*#([0-9,]+)/i);
  const lot_number = lotMatch?.[1] ? lotMatch[1].replace(/,/g, "").trim() : null;

  // Listing category (BaT taxonomy, e.g. "Parts", "Motorcycles", "Truck & 4x4")
  const categoryMatch =
    win.match(/<strong[^>]*class=["'][^"']*group-title-label[^"']*["'][^>]*>\s*Category\s*<\/strong>\s*([^<]+)/i) ||
    h.match(/<strong[^>]*class=["'][^"']*group-title-label[^"']*["'][^>]*>\s*Category\s*<\/strong>\s*([^<]+)/i);
  const listing_category = categoryMatch?.[1] ? stripTags(categoryMatch[1]).trim() : null;

  // Reserve status
  let reserve_status: string | null = null;
  // IMPORTANT: Do NOT scan the entire page HTML for reserve phrases (sidebar/recommended auctions can contain
  // "reserve not met" and pollute the result). Keep this scoped to essentials + title.
  const reserveScope = `${winText} ${titleText || ""}`;
  if (reserveScope.includes("no-reserve") || /\bNo Reserve\b/i.test(reserveScope)) reserve_status = "no_reserve";
  if (/\bReserve Not Met\b/i.test(reserveScope) || /reserve-not-met/i.test(reserveScope)) reserve_status = "reserve_not_met";
  if (/\bReserve Met\b/i.test(reserveScope)) reserve_status = "reserve_met";
  if (statsHasReserveNotMet) reserve_status = "reserve_not_met";

  // Auction end: the lot's own countdown while it runs, its own result stamp once closed — never the countdown of
  // another lot in the page's "Current BaT Auctions" widget (readOwnAuctionEnd, _shared/batAuctionRecord.ts).
  const ownEnd = readOwnAuctionEnd(h);
  const auction_end_at: string | null = ownEnd.endsAt ?? ownEnd.closedAt;
  const auction_end_date: string | null = auction_end_at ? auction_end_at.slice(0, 10) : ownEnd.endsDate;
  const auction_end_source: string | null = ownEnd.endsFrom ?? (ownEnd.closedAt ? "result_stamp" : null);
  const auction_closed_at: string | null = ownEnd.closedAt;
  const auction_withdrawn = ownEnd.withdrawn;

  // Bid/comment/view/watcher counts
  const bidCountMatch = h.match(/"type":"bat-bid"/g);
  const bid_count = bidCountMatch ? bidCountMatch.length : 0;

  const commentHeaderMatch = h.match(/<span class="info-value">(\d+)<\/span>\s*<span class="info-label">Comments<\/span>/i);
  const comment_count = commentHeaderMatch?.[1] ? parseInt(commentHeaderMatch[1], 10) : 0;

  const viewMatch = h.match(/data-stats-item="views">([0-9,]+)/i);
  const view_count = viewMatch?.[1] ? parseInt(viewMatch[1].replace(/,/g, ""), 10) : 0;

  const watcherMatch = h.match(/data-stats-item="watchers">([0-9,]+)/i);
  const watcher_count = watcherMatch?.[1] ? parseInt(watcherMatch[1].replace(/,/g, ""), 10) : 0;

  // Sale/high bid
  const hasGotAway = /got\s+away|did\s+not\s+sell|no\s+sale|not\s+sold|reserve\s+not\s+met/i.test(
    `${winText} ${titleText || ""}`.toLowerCase()
  );
  let sale_price: number | null = null;
  let high_bid: number | null = null;

  // Highest-signal: the Auction Result table.
  // CRITICAL: If stats show "Reserve Not Met", there is NO sale price - only a high bid.
  if (soldPriceFromStats && !statsHasReserveNotMet) {
    sale_price = soldPriceFromStats;
    high_bid = soldPriceFromStats;
  } else if (soldPriceFromStats && statsHasReserveNotMet) {
    // RNM: the "sold" value is actually just the high bid
    high_bid = soldPriceFromStats;
  } else if (bidFromStats) {
    high_bid = bidFromStats;
  }

  const bidToMatch = text.match(/Bid\s+to\s+(?:USD\s*)?\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)/i);
  if (!sale_price && bidToMatch?.[1]) {
    const n = parseMoney(bidToMatch[1]);
    if (n !== null && Number.isFinite(n) && n > 0) high_bid = n;
  }

  // SOLD signals (prefer title for low-noise extraction).
  // CRITICAL: Do NOT extract sold prices if stats table shows RNM.
  const titleSoldMatch = titleText
    ? titleText.match(/\bsold\s+(?:for|to)\s+\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)/i)
    : null;
  if (!sale_price && !statsHasReserveNotMet && titleSoldMatch?.[1]) {
    const n = parseMoney(titleSoldMatch[1]);
    if (n !== null && Number.isFinite(n) && n > 0) {
      sale_price = n;
      high_bid = high_bid || n;
    }
  }

  // CRITICAL: Do NOT search for "sold" text patterns if the stats table explicitly shows RNM.
  // The stats table is the highest-signal source; text searches can be polluted by user comments
  // referencing OTHER vehicles' sale prices.
  if (!sale_price && !statsHasReserveNotMet) {
    const soldPatterns = [
      /Sold\s+(?:for|to)\s+(?:USD\s*)?\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)/i,
      // "Sold on 2/3/22 for $76,500 to ..."
      /Sold\s+on\b[\s\S]{0,120}?\bfor\s+(?:USD\s*)?\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)/i,
      /Sold\s+(?:USD\s*)?\$?\s*([0-9,.]+(?:\.[0-9]+)?\s*[kKmM]?)\s+(?:on|for)/i,
    ];
    // CRITICAL: Only search essentials + title for sold price, NOT full page text (which includes
    // user comments that may reference other vehicles' sale prices). Comments like "Another 300F
    // sold for $437,250 at Robson auction" will pollute the extraction.
    const soldSearchScope = `${winText} ${titleText || ""}`;
    for (const p of soldPatterns) {
      const m = soldSearchScope.match(p);
      if (m?.[1]) {
        const n = parseMoney(m[1]);
        if (n !== null && Number.isFinite(n) && n > 0) {
          sale_price = n;
          high_bid = high_bid || n;
          break;
        }
      }
    }
  }

  // CRITICAL SAFETY CHECK: If the stats table explicitly shows "Reserve Not Met",
  // the listing did NOT sell, regardless of any "sold for $X" text we found elsewhere.
  // This prevents comment pollution (e.g., users mentioning other vehicles' sale prices).
  if (statsHasReserveNotMet) {
    sale_price = null; // Force clear any polluted sale price
    reserve_status = "reserve_not_met"; // Force correct status
  }

  // If we have a GENUINE sold price (from stats table or essentials), the listing cannot be RNM.
  // However, if we parsed sale_price from general text (which may include comment pollution),
  // don't override an explicit "Reserve Not Met" marker from the auction result table.
  // Only override reserve_status if we have HIGH-CONFIDENCE sale data (soldPriceFromStats).
  const hasHighConfidenceSale = Boolean(soldPriceFromStats);

  if (sale_price && hasHighConfidenceSale && reserve_status === "reserve_not_met") {
    // Stats table says sold + price, but we detected RNM - trust the sold signal
    const hasNoReserve = reserveScope.includes("no-reserve") || /\bNo Reserve\b/i.test(reserveScope);
    reserve_status = hasNoReserve ? "no_reserve" : "reserve_met";
  }
  if (sale_price && hasHighConfidenceSale && !reserve_status) {
    const hasNoReserve = reserveScope.includes("no-reserve") || /\bNo Reserve\b/i.test(reserveScope);
    reserve_status = hasNoReserve ? "no_reserve" : "reserve_met";
  }

  // Listing Details list items (VIN/chassis, mileage, colors, transmission, engine)
  let vin: string | null = null;
  let mileage: number | null = null;
  let mileage_claim: string | null = null;
  let exterior_color: string | null = null;
  let interior_color: string | null = null;
  let transmission: string | null = null;
  let drivetrain: string | null = null;
  let engine: string | null = null;
  let body_style: string | null = null;

  const detailsUlMatch = win.match(/<strong>Listing Details<\/strong>[\s\S]*?<ul>([\s\S]*?)<\/ul>/i);
  if (detailsUlMatch?.[1]) {
    const ulHtml = detailsUlMatch[1];
    const liRe = /<li[^>]*>([\s\S]*?)<\/li>/gi;
    let m: RegExpExecArray | null;
    const items: string[] = [];
    while ((m = liRe.exec(ulHtml)) !== null) {
      const t = stripTags(m[1]);
      if (t) items.push(t);
    }

    for (const t of items) {
      if (!vin) {
        // _shared/batChassis.ts: a 17-character VIN, or a 5-16 character chassis. A 17-character VIN that fails its check
        // digit is handed on as stated, so the vinCheckDigitOk guard below still nulls it and keeps its receipt.
        const chassis = chassisFromListItemText(t);
        if (chassis) vin = chassis.value ?? (chassis.rejected === "check_digit" ? chassis.candidate : null);
      }
      if (!mileage) {
        const milesMatch =
          t.match(/\b([0-9,]+)\s*Miles?\b/i) ||
          t.match(/\b~\s*([0-9,]+)\s*Miles?\b/i);
        const milesKMatch =
          t.match(/\b(\d+(?:\.\d+)?)\s*k\s*Miles?\b/i) ||
          t.match(/\b(\d+(?:\.\d+)?)k\s*Miles?\b/i);

        if (milesMatch?.[1]) {
          const n = parseInt(milesMatch[1].replace(/,/g, ""), 10);
          if (Number.isFinite(n) && n > 0 && n < 10000000) mileage = n;
        } else if (milesKMatch?.[1]) {
          const n = Math.round(parseFloat(milesKMatch[1]) * 1000);
          if (Number.isFinite(n) && n > 0 && n < 10000000) mileage = n;
        }
      }
      // BaT's qualifier on the reading: "10k Miles Shown, TMU" = the odometer shows 10k and the true total is
      // unknown; "Miles Shown" = the reading, not verified. A plain "Miles" line carries no qualifier.
      if (!mileage_claim && t.length <= 80 && /\b(?:miles?|kilometers?|km|TMU)\b/i.test(t) &&
          /\b(?:TMU|true mileage unknown|shown|indicated)\b/i.test(t)) {
        const tmu = /\bTMU\b|true mileage unknown/i.test(t);
        const shown = /\b(?:shown|indicated)\b/i.test(t);
        mileage_claim = tmu ? (shown ? "shown, TMU" : "TMU") : "shown";
      }
      if (!transmission) {
        const looksLikeTransmission =
          t.length <= 80 &&
          !/(miles|paint|upholstery|chassis|vin|engine)\b/i.test(t) &&
          (
            /\btransmission\b/i.test(t) ||
            /\btransaxle\b/i.test(t) ||
            /\bgearbox\b/i.test(t) ||
            /\bcvt\b/i.test(t) ||
            /\bdct\b/i.test(t) ||
            /\bdual[-\s]?clutch\b/i.test(t) ||
            (
              /\b(manual|automatic)\b/i.test(t) &&
              (/\b(\d{1,2}-speed|four-speed|five-speed|six-speed|seven-speed|eight-speed|nine-speed|ten-speed)\b/i.test(t) || /\btransaxle\b/i.test(t))
            )
          );
        if (looksLikeTransmission) {
          // Strip redundant trailing "Transmission" word
          transmission = t.replace(/\s+Transmission\s*$/i, '').trim();
        }
      }
      if (!drivetrain) {
        const dm = t.match(/\b(AWD|4WD|RWD|FWD|4x4)\b/i);
        if (dm?.[1]) {
          const raw = dm[1].toUpperCase();
          drivetrain = raw === "4X4" ? "4WD" : raw;
        } else {
          const s = t.toLowerCase();
          if (s.includes("rear-wheel drive") || s.includes("rear wheel drive")) drivetrain = "RWD";
          else if (s.includes("front-wheel drive") || s.includes("front wheel drive")) drivetrain = "FWD";
          else if (s.includes("all-wheel drive") || s.includes("all wheel drive")) drivetrain = "AWD";
          else if (
            s.includes("four-wheel drive") ||
            s.includes("four wheel drive") ||
            s.includes("4-wheel drive") ||
            s.includes("4 wheel drive") ||
            s.includes("4x4")
          ) {
            drivetrain = "4WD";
          }
        }
      }
      if (!engine) {
        const looksLikeEngine =
          (
            /\b\d+(?:\.\d+)?-?\s*Liter\b/i.test(t) ||
            /\b\d+(?:\.\d+)?\s*L\b/i.test(t) ||
            /\bV\d\b/i.test(t) ||
            /\b[0-9,]{3,5}\s*cc\b/i.test(t) ||
            /\b\d{2,3}\s*ci\b/i.test(t) ||
            /\bcubic\s+inch\b/i.test(t) ||
            /\bflat[-\s]?four\b/i.test(t) ||
            /\bflat[-\s]?six\b/i.test(t) ||
            /\binline[-\s]?(?:three|four|five|six)\b/i.test(t) ||
            /\binline[-\s]?\d\b/i.test(t) ||
            /\bv-?twin\b/i.test(t)
          ) && !/exhaust|wheels|brakes/i.test(t);
        if (looksLikeEngine) engine = t;
      }
      if (!exterior_color) {
        const paintMatch = t.match(/^(.+?)\s+Paint\b/i);
        if (paintMatch?.[1] && paintMatch[1].trim().length <= 60 && paintMatch[1].trim().split(/\s+/).length <= 6) exterior_color = paintMatch[1].trim();
        if (!exterior_color) {
          const repMatch = t.match(/\bRepainted\s+in\s+(.+)\b/i);
          if (repMatch?.[1] && repMatch[1].trim().length <= 60) exterior_color = repMatch[1].trim();
        }
        if (!exterior_color) {
          const finMatch = t.match(/\bFinished\s+in\s+(.+)\b/i);
          if (finMatch?.[1] && finMatch[1].trim().length <= 60) exterior_color = finMatch[1].trim();
        }
      }
      if (!interior_color) {
        const upMatch = t.match(/^(.+?)\s+Upholstery\b/i);
        if (upMatch?.[1]) interior_color = upMatch[1].trim();
      }
    }
  }

  // Outcome-based reserve status (fallback)
  if (!reserve_status && hasGotAway) reserve_status = "reserve_not_met";
  if (!reserve_status && sale_price) reserve_status = "reserve_met";

  const partyLine = readBatPartyLine(win);

  return {
    seller_username,
    party_type_raw: partyLine.party_type_raw,
    seller_type: partyLine.seller_type,
    buyer_username,
    location,
    lot_number,
    listing_category,
    vin,
    mileage,
    mileage_claim,
    exterior_color,
    interior_color,
    transmission,
    drivetrain,
    engine,
    body_style,
    reserve_status,
    auction_end_date,
    auction_end_at,
    auction_end_source,
    auction_closed_at,
    auction_withdrawn,
    bid_count,
    comment_count,
    view_count,
    watcher_count,
    sale_price,
    high_bid,
  };
}

function extractDescription(html: string): string | null {
  const h = String(html || "");
  const excerptMatch =
    h.match(/<div[^>]*class=["'][^"']*post-excerpt[^"']*["'][^>]*>([\s\S]*?)<\/div>/i) ||
    h.match(/<div[^>]*class=["'][^"']*post-content[^"']*["'][^>]*>([\s\S]*?)<\/div>/i);
  if (excerptMatch?.[1]) {
    const t = stripTags(excerptMatch[1]);
    if (t && t.length > 40) return t;
  }
  const metaMatch =
    h.match(/<meta[^>]*property=["']og:description["'][^>]*content=["']([^"']+)["']/i) ||
    h.match(/<meta[^>]*name=["']description["'][^>]*content=["']([^"']+)["']/i);
  if (metaMatch?.[1]) {
    const t = stripTags(metaMatch[1]);
    if (t && t.length > 40) return t;
  }
  return null;
}

function titleCaseWords(raw: string): string {
  const s = String(raw || "").trim();
  if (!s) return s;
  return s
    .split(/\s+/)
    .filter(Boolean)
    .map(titleCaseToken)
    .join(" ")
    .replace(/\s+/g, " ")
    .trim();
}

function inferBodyStyleFromTitle(title: string | null): string | null {
  const t = String(title || "").toLowerCase();
  if (!t) return null;
  if (/\bcoupe\b|\bcoupé\b/.test(t)) return "Coupe";
  if (/\bconvertible\b|\bcabriolet\b/.test(t)) return "Convertible";
  if (/\broadster\b/.test(t)) return "Roadster";
  if (/\bsedan\b/.test(t)) return "Sedan";
  if (/\bwagon\b|\bestate\b/.test(t)) return "Wagon";
  if (/\bhatchback\b/.test(t)) return "Hatchback";
  if (/\bpickup\b|\btruck\b|\bcrew cab\b|\bregular cab\b|\bextended cab\b/.test(t)) return "Truck";
  if (/\bsuv\b|\bsuburban\b|\btahoe\b|\byukon\b|\bwagoneer\b|\bblazer\b|\bbronco\b/.test(t)) return "SUV";
  if (/\bvan\b/.test(t)) return "Van";
  if (/\brv\b|\bmotor\s*home\b|\bmotor\s*coach\b/.test(t)) return "RV";
  return null;
}

function inferColorsFromDescription(desc: string | null): { exterior_color: string | null; interior_color: string | null } {
  const d = String(desc || "").replace(/\s+/g, " ").trim();
  if (!d) return { exterior_color: null, interior_color: null };

  let exterior: string | null = null;
  let interior: string | null = null;

  // Exterior color heuristics
  const exteriorPatterns: RegExp[] = [
    /\brefinished\s+in\s+([A-Za-z][A-Za-z\s/-]{2,50}?)(?=\s+(?:over|with|and)\b|[.,;]|$)/i,
    /\bfinished\s+in\s+([A-Za-z][A-Za-z\s/-]{2,50}?)(?=\s+(?:over|with|and)\b|[.,;]|$)/i,
    /\brepainted\s+in\s+([A-Za-z][A-Za-z\s/-]{2,50}?)(?=\s+(?:over|with|and)\b|[.,;]|$)/i,
    /\bpainted\s+(?:in\s+)?([A-Za-z][A-Za-z\s/-]{2,50}?)(?=\s+(?:over|with|and)\b|[.,;]|$)/i,
  ];
  for (const re of exteriorPatterns) {
    const m = d.match(re);
    if (m?.[1]) {
      const v = m[1].trim();
      if (v.length >= 2 && v.length <= 60) {
        exterior = titleCaseWords(v);
        break;
      }
    }
  }

  // Interior color heuristics
  const interiorPatterns: RegExp[] = [
    /\bover\s+(?:a\s+)?(?:refreshed|retrimmed|refurbished|reupholstered|redone|replacement)?\s*([A-Za-z][A-Za-z\s/-]{2,40}?)\s+(?:leather|vinyl|cloth|interior|upholstery)\b/i,
    /\b([A-Za-z][A-Za-z\s/-]{2,40}?)\s+(?:leather|vinyl|cloth)\s+interior\b/i,
    /\binterior\s+is\s+(?:trimmed|finished|upholstered)\s+in\s+([A-Za-z][A-Za-z\s/-]{2,40}?)(?=\s+(?:leather|vinyl|cloth|upholstery)\b|[.,;]|$)/i,
  ];
  for (const re of interiorPatterns) {
    const m = d.match(re);
    if (m?.[1]) {
      const v = m[1].trim();
      if (v.length >= 2 && v.length <= 60) {
        interior = titleCaseWords(v);
        break;
      }
    }
  }

  return { exterior_color: exterior, interior_color: interior };
}

function upgradeBatImageUrl(url: string): string {
  if (!url || typeof url !== "string" || !url.includes("bringatrailer.com")) return url;
  return url
    .replace(/&#038;/g, "&")
    .replace(/&#039;/g, "'")
    .replace(/&amp;/g, "&")
    .replace(/&quot;/g, '"')
    .replace(/[?&]w=\d+/g, "")
    .replace(/[?&]h=\d+/g, "")
    .replace(/[?&]resize=[^&]*/g, "")
    .replace(/[?&]fit=[^&]*/g, "")
    .replace(/[?&]quality=[^&]*/g, "")
    .replace(/[?&]strip=[^&]*/g, "")
    .replace(/[?&]+$/, "")
    .replace(/-scaled\.(jpg|jpeg|png|webp)$/i, ".$1")
    .replace(/-\d+x\d+\.(jpg|jpeg|png|webp)$/i, ".$1")
    .trim();
}

function extractImages(html: string): string[] {
  const h = String(html || "");
  const urls: string[] = [];
  try {
    const idx = h.indexOf('id="bat_listing_page_photo_gallery"');
    if (idx >= 0) {
      const win = h.slice(idx, idx + 5000000);
      const m = win.match(/data-gallery-items=(?:"([^"]+)"|'([^']+)')/i);
      const encoded = (m?.[1] || m?.[2] || "").trim();
      if (encoded) {
        const jsonText = encoded.replace(/&quot;/g, '"').replace(/&#038;/g, "&").replace(/&amp;/g, "&");
        let items: any[];
        try { items = JSON.parse(jsonText); } catch { items = []; }
        if (Array.isArray(items)) {
          for (const it of items) {
            let u = it?.full?.url || it?.original?.url || it?.large?.url || it?.small?.url;
            if (typeof u === "string" && u.trim()) {
              u = upgradeBatImageUrl(u);
              const normalized = u.split("#")[0].split("?")[0].replace(/-scaled\./g, ".").trim();
              if (
                normalized.includes("bringatrailer.com/wp-content/uploads/") &&
                !normalized.endsWith(".svg") &&
                !normalized.endsWith(".pdf")
              ) {
                urls.push(normalized);
              }
            }
          }
        }
      }
    }
  } catch {
    // ignore
  }
  return Array.from(new Set(urls));
}


async function trySaveExtractionMetadata(args: {
  supabase: any;
  vehicleId: string;
  fieldName: string;
  fieldValue: string;
  sourceUrl: string;
  extractionMethod: string;
  scraperVersion: string;
  confidenceScore: number; // 0..1
  validationStatus: "unvalidated" | "valid" | "invalid" | "conflicting" | "low_confidence";
  rawExtractionData?: Record<string, any>;
}): Promise<void> {
  try {
    const v = String(args.fieldValue || "").trim();
    if (!v) return;

    // Deduplicate: if the latest row matches exactly, skip.
    const { data: lastRow } = await args.supabase
      .from("extraction_metadata")
      .select("field_value, extracted_at")
      .eq("vehicle_id", args.vehicleId)
      .eq("field_name", args.fieldName)
      .eq("source_url", args.sourceUrl)
      .order("extracted_at", { ascending: false, nullsFirst: false })
      .limit(1)
      .maybeSingle();

    const lastVal = String((lastRow as any)?.field_value || "").trim();
    if (lastVal && lastVal === v) return;

    await args.supabase.from("extraction_metadata").insert({
      vehicle_id: args.vehicleId,
      field_name: args.fieldName,
      field_value: v,
      extraction_method: args.extractionMethod,
      scraper_version: args.scraperVersion,
      source_url: args.sourceUrl,
      confidence_score: Math.max(0, Math.min(1, Number(args.confidenceScore) || 0)),
      validation_status: args.validationStatus,
      extracted_at: new Date().toISOString(),
      raw_extraction_data: args.rawExtractionData || {},
    });
  } catch (e: any) {
    console.warn(`extraction_metadata insert failed (non-fatal): ${e?.message || String(e)}`);
  }
}

async function tryUpsertAuctionTimelineEvent(args: {
  supabase: any;
  vehicleId: string;
  eventType: "auction_listed" | "auction_sold" | "auction_reserve_not_met" | "auction_ended";
  eventDateYmd: string; // YYYY-MM-DD
  title: string;
  description?: string | null;
  source: string;
  sourceUrl: string;
  costAmount?: number | null;
  /** as the page states it, never assumed */
  costCurrency?: string | null;
  metadata?: Record<string, any>;
}): Promise<void> {
  try {
    const ymd = String(args.eventDateYmd || "").slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return;

    // Idempotency: one auction result per (vehicle, source_url, event_type, event_date)
    const { count } = await args.supabase
      .from("timeline_events")
      .select("id", { count: "exact", head: true })
      .eq("vehicle_id", args.vehicleId)
      .eq("event_type", args.eventType)
      .eq("event_date", ymd)
      .contains("metadata", { source_url: args.sourceUrl });

    if ((count || 0) > 0) return;

    await args.supabase.from("timeline_events").insert({
      vehicle_id: args.vehicleId,
      user_id: null,
      event_type: args.eventType,
      source: args.source,
      title: args.title,
      description: args.description || null,
      event_date: ymd,
      cost_amount: typeof args.costAmount === "number" && Number.isFinite(args.costAmount) ? args.costAmount : null,
      cost_currency: typeof args.costAmount === "number" ? args.costCurrency ?? null : null,
      metadata: {
        ...(args.metadata || {}),
        source_url: args.sourceUrl,
      },
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
      confidence_score: 85,
      data_source: "extract-bat-core",
      // Must satisfy timeline_events_source_type_check
      source_type: "system",
    });
  } catch (e: any) {
    console.warn(`timeline_events insert failed (non-fatal): ${e?.message || String(e)}`);
  }
}

// The end event of one listing, written once the auction is over (auctionClose). An auction_ended row the listing
// got while it ran, on another day, or beside its result is retired through supersede_timeline_events with this row
// as its replacement — kept whole in superseded_rows, never edited (planEndRows, ./auctionClose.ts).
async function writeAuctionEndEvent(args: {
  supabase: any;
  vehicleId: string;
  eventType: "auction_sold" | "auction_reserve_not_met" | "auction_ended";
  eventDateYmd: string;
  title: string;
  description: string | null;
  sourceUrl: string;
  costAmount: number | null;
  /** as the page states it, never assumed */
  costCurrency: string | null;
  metadata: Record<string, any>;
  readAt: string | null;
  readBasis: string;
}): Promise<{ id: string | null; inserted: boolean; retired: number; error: string | null }> {
  const ymd = String(args.eventDateYmd || "").slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return { id: null, inserted: false, retired: 0, error: `end event date ${ymd || "missing"}` };
  const { data: rows, error: readError } = await args.supabase
    .from("timeline_events")
    .select("id, event_type, event_date, created_at, metadata, data_source, cost_amount, cost_currency")
    .eq("vehicle_id", args.vehicleId)
    .in("event_type", END_EVENT_TYPES as unknown as string[])
    .contains("metadata", { source_url: args.sourceUrl })
    .limit(50);
  if (readError) return { id: null, inserted: false, retired: 0, error: `end event lookup failed: ${readError.message}` };
  const plan = planEndRows((rows ?? []) as EndRow[], { eventType: args.eventType, eventDate: ymd, currency: args.costCurrency });
  let id = plan.keepId;
  let inserted = false;
  if (!id) {
    const { data, error } = await args.supabase.from("timeline_events").insert({
      vehicle_id: args.vehicleId,
      user_id: null,
      event_type: args.eventType,
      source: "bat",
      title: args.title,
      description: args.description,
      event_date: ymd,
      cost_amount: typeof args.costAmount === "number" && Number.isFinite(args.costAmount) ? args.costAmount : null,
      cost_currency: typeof args.costAmount === "number" ? args.costCurrency ?? null : null,
      metadata: { ...args.metadata, source_url: args.sourceUrl, read_at: args.readAt, read_basis: args.readBasis },
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
      confidence_score: 85,
      data_source: "extract-bat-core",
      source_type: "system",
    }).select("id").single();
    if (error) return { id: null, inserted: false, retired: 0, error: `end event insert failed: ${error.message}` };
    id = String(data.id);
    inserted = true;
  }
  if (!plan.retire.length) return { id, inserted, retired: 0, error: null };
  const { data: result, error: retireError } = await args.supabase.rpc("supersede_timeline_events", {
    p_rows: plan.retire.map((r) => ({
      event_id: r.id,
      expected_vehicle_id: args.vehicleId,
      expected_event_type: r.event_type,
      replacement_event_id: id,
      source: { type: "listing_page", ref: args.sourceUrl, read_at: args.readAt, basis: args.readBasis },
      reason: writtenBeforeItsEnd(r)
        ? "BaT end event written while the auction was still running: its date was the scheduled end and its amount the bid at that read, not a result"
        : wrongCurrency(r, args.costCurrency)
        ? `BaT end event labelled its amount ${r.cost_currency}; the lot page states ${args.costCurrency}`
        : `BaT end event replaced by this listing's ${args.eventType} on ${ymd}, read after the close`,
    })),
    p_asserted_by: EXTRACTOR_VERSION,
  });
  if (retireError) return { id, inserted, retired: 0, error: `end event supersession failed: ${retireError.message}` };
  return { id, inserted, retired: Number(result?.retired ?? 0), error: null };
}

async function tryUpsertMileageTimelineEvent(args: {
  supabase: any;
  vehicleId: string;
  eventDateYmd: string; // YYYY-MM-DD
  mileage: number;
  source: string;
  sourceUrl: string;
  metadata?: Record<string, any>;
}): Promise<void> {
  try {
    const ymd = String(args.eventDateYmd || "").slice(0, 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return;
    if (!Number.isFinite(args.mileage) || args.mileage <= 0) return;

    const { count } = await args.supabase
      .from("timeline_events")
      .select("id", { count: "exact", head: true })
      .eq("vehicle_id", args.vehicleId)
      .eq("event_type", "mileage_reading")
      .eq("event_date", ymd)
      .contains("metadata", { source_url: args.sourceUrl });

    if ((count || 0) > 0) return;

    await args.supabase.from("timeline_events").insert({
      vehicle_id: args.vehicleId,
      user_id: null,
      event_type: "mileage_reading",
      source: args.source,
      title: `Mileage: ${Math.round(args.mileage).toLocaleString()} miles`,
      description: "Odometer reading captured from listing details.",
      event_date: ymd,
      mileage_at_event: Math.round(args.mileage),
      metadata: {
        ...(args.metadata || {}),
        source_url: args.sourceUrl,
      },
      created_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
      confidence_score: 90,
      data_source: "extract-bat-core",
      // Must satisfy timeline_events_source_type_check
      source_type: "system",
    });
  } catch (e: any) {
    console.warn(`timeline_events mileage insert failed (non-fatal): ${e?.message || String(e)}`);
  }
}

Deno.serve(async (req) => {
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open
  // (2026-11-25). First, so the auth timing below still measures requireWriteAuth alone.
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  const nativeRequestStartedAt = new Date().toISOString(), nativeAuthStarted = performance.now();
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  const nativeFirstAuthMs = performance.now() - nativeAuthStarted;
  if (denied) return denied;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  try {
    const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
    const serviceRoleKey = (projectSecretKey() ?? "").trim();
    if (!supabaseUrl) throw new Error("Missing SUPABASE_URL");
    if (!serviceRoleKey) throw new Error("Missing SUPABASE_SERVICE_ROLE_KEY");

    const body = await req.json().catch(() => ({}));
    // The established rows-only policy remains the default. Retention is an explicit service-only canary.
    if (body.retain_terminal_evidence !== undefined) {
      if (typeof body.retain_terminal_evidence !== "boolean") throw new Error("retain_terminal_evidence must be boolean");
      const writer = await authenticateWriter(req);
      if (!writer.ok || writer.caller.kind !== "service_role") return new Response(JSON.stringify({ error: "Terminal retention requires service role" }),
        { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    if (body?.mode === "live_stream") {
      const roleStarted = performance.now();
      const writer = await authenticateWriter(req);
      const authMs = nativeFirstAuthMs + performance.now() - roleStarted;
      if (!writer.ok || writer.caller.kind !== "service_role") {
        return new Response(JSON.stringify({ error: "Live collection requires service role" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      if (Object.keys(body).some(k => !["mode", "dry_run"].includes(k))
        || (body.dry_run !== undefined && typeof body.dry_run !== "boolean")) throw new Error("Invalid live stream selectors");
      const result = await handoffBatLiveCollection(supabaseUrl, serviceRoleKey, body.dry_run === true,
        { requestAt: nativeRequestStartedAt, authMs });
      return new Response(JSON.stringify(result),
        { status: body.dry_run === true ? 200 : 202, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    if (body?.mode === "description_source") {
      const writer = await authenticateWriter(req);
      if (!writer.ok || writer.caller.kind !== "service_role") {
        return new Response(JSON.stringify({ error: "Protected description source requires service role" }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      const allowed = new Set(["mode", "vehicle_id", "snapshot_id", "expected_capture_sha256", "dry_run"]);
      if (req.method !== "POST" || Object.keys(body).some(key => !allowed.has(key)) ||
          typeof body.vehicle_id !== "string" || typeof body.snapshot_id !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(body.vehicle_id) ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(body.snapshot_id) ||
          typeof body.expected_capture_sha256 !== "string" || !/^[0-9a-f]{64}$/i.test(body.expected_capture_sha256) ||
          (body.dry_run !== undefined && typeof body.dry_run !== "boolean")) {
        return new Response(JSON.stringify({ error: "One vehicle, pinned snapshot/hash and boolean dry_run only" }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      const supabase = createClient(supabaseUrl, serviceRoleKey, {
        global: { headers: { "X-Nuke-Writer": "extract-bat-core" } },
      });
      const publicParent = async () => {
        const { data, error } = await supabase.from("vehicles")
          .select("id,listing_url,discovery_url,origin_metadata").eq("id", body.vehicle_id)
          .eq("is_public", true).is("deleted_at", null)
          .or("listing_kind.is.null,listing_kind.neq.non_vehicle_item").maybeSingle();
        if (error || !data || data.id !== body.vehicle_id) throw new Error("Public description parent unavailable");
        const source = new URL(data.listing_url || data.discovery_url || "");
        if (!["http:", "https:"].includes(source.protocol) ||
            !["bringatrailer.com", "www.bringatrailer.com"].includes(source.hostname) ||
            !source.pathname.startsWith("/listing/")) throw new Error("Public BaT listing source unknown");
        return data;
      };
      const pin = { id: body.snapshot_id, sha256: body.expected_capture_sha256 };
      let input = await loadDescriptionInput(supabase, await publicParent(), new Date().toISOString(), pin);
      if (input.custody !== "protected_snapshot" || input.sourceRef !== `listing_page_snapshots:${pin.id}`) {
        throw new Error("Pinned protected description source unavailable; no fallback");
      }
      const textFingerprint = await descriptionInputFingerprint(input);
      const dryRun = body.dry_run !== false;
      if (!dryRun) {
        const current = await loadDescriptionInput(supabase, await publicParent(), new Date().toISOString(), pin);
        if (current.sourceRef !== input.sourceRef || current.sourceUrl !== input.sourceUrl ||
            current.capturedAt !== input.capturedAt || current.ingestedAt !== input.ingestedAt ||
            current.captureSha256 !== input.captureSha256 || current.textField !== input.textField ||
            await descriptionInputFingerprint(current) !== textFingerprint) {
          throw new Error("Protected description source changed during admission; intake refused");
        }
        input = current;
      }
      // The native archive path keeps its distinct parser label. Downstream
      // deterministic admission accepts it only with protected snapshot custody.
      const receipt = await recordListingDescription(supabase, {
        vehicleId: body.vehicle_id, sourceUrl: input.sourceUrl, text: input.text,
        capturedAt: input.capturedAt || null, extractorVersion: EXTRACTOR_VERSION,
        captureBasis: "snapshot", captureSha256: input.captureSha256 || "", snapshotId: pin.id,
        snapshotCustody: { vehicleId: body.vehicle_id, matched: true, sha256: input.captureSha256 },
        sourceTextField: input.textField, sourceArchiveIngestedAt: input.ingestedAt,
        dryRun, strictReceipt: true,
      });
      if (receipt.status !== (dryRun ? "preview" : "recorded")) {
        throw new Error(`Protected description ${receipt.status}: ${receipt.reason || "No receipt"}`);
      }
      return new Response(JSON.stringify({ success: true, mode: body.mode, dry_run: dryRun,
        property_projection_profile: "retained_archived_description_v1",
        vehicle_id: body.vehicle_id, snapshot_id: pin.id, ...descriptionPreview(input),
        input_sha256: textFingerprint, description_receipt: receipt, model_calls: 0,
        writes: dryRun || receipt.duplicate ? 0 : 1,
        admission_basis: "service-verified protected capture with repeated checks; multi-request, not atomic" }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      global: { headers: { "X-Nuke-Writer": "extract-bat-core" } },
    });

    const inputUrl = String(body?.url || body?.auction_url || "").trim();
    const providedVehicleId = body?.vehicle_id ? String(body.vehicle_id) : null;

    if (!inputUrl || !inputUrl.includes("bringatrailer.com/listing/")) {
      return new Response(JSON.stringify({ error: "Invalid BaT listing URL" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const listingUrlNorm = normalizeUrl(inputUrl);
    const listingUrlCanonical = canonicalUrl(inputUrl);
    const urlCandidates = Array.from(
      new Set([
        inputUrl,
        listingUrlNorm,
        listingUrlCanonical,
        listingUrlCanonical.endsWith("/") ? listingUrlCanonical.slice(0, -1) : `${listingUrlCanonical}/`,
      ].filter(Boolean))
    );

    // v4: phase timings (ms) in the response and the log — the per-lot cost has to be measurable
    const phaseStart = Date.now();
    let phaseLast = phaseStart;
    const timings: Record<string, number> = {};
    const mark = (k: string) => { const now = Date.now(); timings[k] = (timings[k] ?? 0) + (now - phaseLast); phaseLast = now; };
    let html = "";
    let httpStatus: number | null = null;
    let userAgent = "";
    let htmlSource: "snapshot" | "direct" = "direct";
    let sourceFetchedAt: string | null = null;
    let descriptionSnapshotId: string | null = null;
    let descriptionSnapshotCustody: { vehicleId?: string; matched?: boolean; sha256?: string | null } | undefined;
    let terminalCapture: CaptureAcknowledgement | { status: "not_requested" | "not_terminal" | "cached_capture_unassessed" } = { status: "not_requested" };

    // Prefer existing DB snapshots (reduces BaT load + avoids bans). Can be disabled per-request.
    const preferSnapshot = body?.prefer_snapshot === false ? false : true;
    if (preferSnapshot) {
      try {
        const { data: snap, error: snapErr } = await supabase
          .from("listing_page_snapshots")
          .select("id, html, http_status, fetched_at, html_sha256, metadata")
          .eq("platform", "bat")
          .eq("success", true)
          .eq("http_status", 200)
          .in("listing_url", urlCandidates)
          .order("fetched_at", { ascending: false, nullsFirst: false })
          .order("created_at", { ascending: false })
          .limit(1)
          .maybeSingle();

        const staleReason = !snapErr && snap?.html ? staleClosedSnapshot(String(snap.html), Date.now(), snap.fetched_at ?? null) : null;
        if (staleReason) console.log(`extract-bat-core: snapshot skipped for ${listingUrlCanonical}: ${staleReason}`);
        if (!snapErr && !staleReason && snap?.html && String(snap.html).length > 1000) {
          html = String(snap.html);
          httpStatus = typeof (snap as any)?.http_status === "number" ? (snap as any).http_status : 200;
          userAgent = `snapshot:${String((snap as any)?.id || "")}`;
          htmlSource = "snapshot";
          sourceFetchedAt = typeof snap.fetched_at === "string" ? snap.fetched_at : null;
          descriptionSnapshotId = String(snap.id);
          descriptionSnapshotCustody = { vehicleId: snap.metadata?.vehicle_id,
            matched: snap.metadata?.vehicle_matched, sha256: snap.html_sha256 };
          console.log(`extract-bat-core: using snapshot for ${listingUrlCanonical}`);
        }
      } catch (e: any) {
        console.warn(`extract-bat-core: snapshot lookup failed (non-fatal): ${e?.message || String(e)}`);
      }
    }
    if (!html) {
      console.log(`extract-bat-core: fetching ${listingUrlNorm}`);
      try {
        const fetched = await fetchHtmlDirect(listingUrlNorm);
        sourceFetchedAt = new Date().toISOString();
        html = fetched.html;
        httpStatus = fetched.status;
        userAgent = fetched.userAgent;
        htmlSource = "direct";
      } catch (e: any) {
        await trySaveHtmlSnapshot({
          supabase,
          listingUrl: listingUrlNorm,
          httpStatus: null,
          success: false,
          errorMessage: e?.message ? String(e.message) : "Direct fetch failed",
          html: null,
          metadata: { extractor: "extract-bat-core", mode: "free" },
        });
        throw e;
      }

      // The opt-in path retains the same response below, after terminal status is known.
      if (!body.retain_terminal_evidence) await trySaveHtmlSnapshot({
        supabase,
        listingUrl: listingUrlNorm,
        httpStatus,
        success: true,
        fetchedAt: sourceFetchedAt,
        errorMessage: null,
        html,
        metadata: { extractor: "extract-bat-core", mode: "free", user_agent: userAgent, listing_classification: batListingClassification(html) },
      });
    }

    mark("fetch_or_snapshot");
    const identity = extractTitleIdentity(html, listingUrlCanonical);
    const essentials = extractEssentials(html);

    // v4: the page's own auction record is the price authority. The stats table / title say
    // "Bid to $23,000 (Reserve Not Met)" on a lot whose record says "Sold on 04/11/2025 for
    // $24,000 to nocera76" (seller accepted after the close) — the record wins.
    const auction = summarizeAuction(html);
    if (body.retain_terminal_evidence) {
      terminalCapture = htmlSource === "snapshot" ? { status: "cached_capture_unassessed" }
        : !auction.parsed || !(auction.sold || auction.reserveNotMet) ? { status: "not_terminal" }
        : await retainFetchedCapture(supabase, { platform: "bat", url: listingUrlNorm, html, httpStatus,
          fetchedAt: sourceFetchedAt!, metadata: { extractor: "extract-bat-core", extractor_version: EXTRACTOR_VERSION,
            capture_scope: "terminal_result_canary_v1" } });
      // Retention failure is visible without blocking independent testimony and native stream intake.
      if (terminalCapture.status === "failed" || terminalCapture.status === "unavailable")
        console.warn(`extract-bat-core terminal evidence: ${terminalCapture.reason}`);
      if (htmlSource === "direct" && terminalCapture.status === "not_terminal") await trySaveHtmlSnapshot({
        supabase, listingUrl: listingUrlNorm, httpStatus, success: true, fetchedAt: sourceFetchedAt,
        errorMessage: null, html, metadata: { extractor: "extract-bat-core", mode: "free", user_agent: userAgent, listing_classification: batListingClassification(html) },
      });
    }
    // the comments JSON, parsed once: the first comment or bid is the auction's public start, the sale /
    // reserve-not-met record its close (Skylar: interactions on the timeline at their precise moments)
    const rawComments: any[] = readCommentsJson(html) ?? [];
    // the lot's currency, only when its page states it, and the record's own amount: a EUR sale is not read off the title
    const pageMoney = batPageMoney(html, rawComments);
    const firstActivityAt: string | null = (() => {
      let min = Infinity;
      for (const c of rawComments) { const t = Number(c?.timestamp); if (Number.isFinite(t) && t > 0 && t < min) min = t; }
      return Number.isFinite(min) ? new Date(min * 1000).toISOString() : null;
    })();
    if (auction.parsed) {
      if (auction.sold) {
        essentials.sale_price = auction.saleAmount ?? pageMoney.saleAmount ?? essentials.sale_price;
        essentials.buyer_username = auction.buyer ?? essentials.buyer_username;
        essentials.high_bid = auction.highBid ?? essentials.high_bid ?? essentials.sale_price;
        essentials.reserve_status = auction.soldAfterReserveNotMet
          ? "reserve_not_met"
          : (essentials.reserve_status === "reserve_not_met" ? "reserve_met" : essentials.reserve_status);
      } else if (auction.reserveNotMet) {
        essentials.sale_price = null;
        essentials.buyer_username = null;
        essentials.high_bid = auction.highBid ?? auction.reserveNotMetAmount ?? essentials.high_bid;
        essentials.reserve_status = "reserve_not_met";
      } else {
        // no closing record (live auction, or a comments payload without one): never assert a sale
        essentials.sale_price = null;
        essentials.buyer_username = null;
        if (auction.highBid) essentials.high_bid = auction.highBid;
      }
      if (auction.bidCount) essentials.bid_count = auction.bidCount;
      if (auction.commentCount) essentials.comment_count = auction.commentCount;
      // a closed page carries no data-ends; the sale / reserve-not-met record is stamped at the close
      if (!essentials.auction_end_date && auction.recordAt) {
        essentials.auction_end_at = auction.recordAt;
        essentials.auction_end_date = auction.recordAt.slice(0, 10);
        essentials.auction_end_source = "auction_record";
      }
    }
    // buyer only on a sold lot
    const saleNow = Number(essentials.sale_price) > 0;
    if (!saleNow) essentials.buyer_username = null;
    // a 17-character VIN must pass its check digit; a failing one is kept as a receipt, never written
    const vinRejected = vinCheckDigitOk(essentials.vin) === false ? String(essentials.vin) : null;
    if (vinRejected) essentials.vin = null;
    let saleSupersession: any = null;
    let auctionEventId: string | null = null;
    let commentsWritten = 0;
    let commentsWriteError: string | null = null;
    let bidsWritten = 0;

    const batCategory = essentials.listing_category ? String(essentials.listing_category).trim() : null;
    const listingClassification = batListingClassification(html);
    const listingKind = listingClassification.kind ?? "vehicle";
    const descriptionRaw = extractDescription(html);
    const description = fullDescriptionText(descriptionRaw);
    const images = extractImages(html);
    const inferredBodyStyle = inferBodyStyleFromTitle(identity.title);
    const bestBodyStyle =
      (batCategory && batCategory.toLowerCase() === "motorcycles")
        ? "Motorcycle"
        : (essentials.body_style || inferredBodyStyle);
    const inferredColors = inferColorsFromDescription((descriptionRaw || description) ?? null);
    const bestExteriorColor = essentials.exterior_color || inferredColors.exterior_color;
    const bestInteriorColor = essentials.interior_color || inferredColors.interior_color;
    const bestListingLocation = essentials.location || null;
    const parsedLocation = parseLocation(essentials.location);

    mark("parse");
    // Resolve existing vehicle
    let vehicleId: string | null = providedVehicleId;
    let existing: any | null = null;
    if (!vehicleId) {
      const { data } = await supabase
        .from("vehicles")
        .select(VEHICLE_MATCH_COLUMNS)
        .in("discovery_url", urlCandidates)
        .limit(1)
        .maybeSingle();
      if (data?.id) {
        existing = data;
        vehicleId = String(data.id);
      }
    }
    if (!vehicleId) {
      const { data } = await supabase
        .from("vehicles")
        .select(VEHICLE_MATCH_COLUMNS)
        .in("bat_auction_url", urlCandidates)
        .limit(1)
        .maybeSingle();
      if (data?.id) {
        existing = data;
        vehicleId = String(data.id);
      }
    }
    // Also resolve by vehicles.listing_url — rows created through the `ingest`
    // front door store the canonical URL THERE (not discovery_url /
    // bat_auction_url), and idx_vehicles_listing_url_unique makes a blind
    // insert crash with a duplicate-key error (hit 2026-07-02).
    if (!vehicleId) {
      const { data } = await supabase
        .from("vehicles")
        .select(VEHICLE_MATCH_COLUMNS)
        .in("listing_url", urlCandidates)
        .limit(1)
        .maybeSingle();
      if (data?.id) {
        existing = data;
        vehicleId = String(data.id);
      }
    }
    // Also check by VIN to prevent duplicate key constraint violations.
    // v4: through find_vehicle_by_vin() — `vin = $1` matched none of the four VIN indexes (all partial or
    // on upper(vin)) and cost a 920K-row seq scan per new lot (16–60 s measured 2026-09-27); the function
    // reads idx_vehicles_vin_norm_trim. The column filter stays as a loud fallback only.
    // Only the region this lookup always trusted (11-17 characters of the VIN alphabet) may pick a vehicle: a 5-10
    // character chassis is shared between makes, and resolving by it would fold two cars into one row.
    let byVinOnly = false;
    if (!vehicleId && isIdentityGradeVin(essentials.vin)) {
      const { data: byVin, error: byVinErr } = await supabase.rpc("find_vehicle_by_vin", { p_vin: essentials.vin });
      if (!byVinErr && byVin) {
        vehicleId = String(byVin);
      } else if (byVinErr) {
        console.warn(`find_vehicle_by_vin unavailable (${byVinErr.message}); falling back to the column filter (slow)`);
        const holder = await findVinHolder(supabase, essentials.vin);
        if (holder.kind === "error") throw new Error(`vin lookup failed: ${holder.message}`);
        if (holder.kind === "live") vehicleId = holder.id;
      }
      byVinOnly = !!vehicleId;
    }

    // The URL lookups above also read deleted and merged rows (vehicles_discovery_url_unique counts them).
    const liveId = await liveBatVehicle(supabase, {
      foundId: vehicleId, byVinOnly, urls: urlCandidates, url: listingUrlCanonical, vin: isIdentityGradeVin(essentials.vin) ? essentials.vin : null,
    });
    if (liveId !== vehicleId) existing = null;
    vehicleId = liveId;
    let vinHeldBy: string | null = null; // the deleted vehicle that has this lot's VIN: the lot lands without the column
    let vinWithheld = false; // another vehicle, live or deleted, has it: kept as evidence, never sent to the column again

    const identityResolution = await resolveBatVehicleIdentity(supabase, {
      vehicleId, vin: essentials.vin, sourceUrl: listingUrlCanonical, comments: rawComments,
    });
    if (identityResolution.redirectedFrom) existing = null;
    vehicleId = identityResolution.vehicleId;
    mark("resolve_vehicle");
    let streamOwnsAuction = false;
    if (vehicleId) {
      const monitorOwners = [...new Set([vehicleId, identityResolution.redirectedFrom].filter(Boolean))];
      const { data: liveMonitors, error: liveMonitorError } = await supabase.from("monitored_auctions")
        .select("stream_state").in("vehicle_id", monitorOwners).in("external_auction_url", urlCandidates).limit(3);
      if (liveMonitorError) throw Error(`BaT native stream ownership unavailable: ${liveMonitorError.message}`);
      if (!Array.isArray(liveMonitors) || liveMonitors.length > 2) throw Error('BaT native stream ownership ambiguous');
      streamOwnsAuction = (liveMonitors ?? []).some((monitor: any) => {
        const state = monitor.stream_state;
        return Object.values(state?.sessions || {}).some((s: any) => s.connected && Date.parse(s.at) > Date.now() - 15000)
          || (state?.last_frame_received_at && Date.parse(state.last_frame_received_at) > Date.parse(sourceFetchedAt || ""));
      });
    }
    const boardRecordFiled = identityResolution.redirectedFrom
      ? await fileBoardRecord(supabase, { boardId: identityResolution.redirectedFrom, vin: String(essentials.vin), url: listingUrlCanonical })
      : false;
    const createdIds: string[] = [];
    const updatedIds: string[] = [];

    const isPolluted = (s: any): boolean => {
      const t = String(s || "").toLowerCase();
      if (!t) return false;
      return t.includes("for sale on bat auctions") || t.includes("|  bring a trailer") || t.includes("| bring a trailer");
    };

    if (!vehicleId) {
      // Create new vehicle
      const insertPayload: any = {
        year: identity.year || null,
        make: identity.make || null,
        model: identity.model || null,
        // an identity-grade VIN goes in the INSERT as before; any other chassis lands right after it (below), so a same-make
        // unique conflict on a short chassis can never fail the lot
        vin: isIdentityGradeVin(essentials.vin) ? essentials.vin : null,
        description: description || null,
        description_source: description ? "source_imported" : null,
        description_truncated: description ? false : null,
        description_length_source: description ? "full_post_body" : null,
        listing_title: identity.title || null,
        listing_url: listingUrlCanonical,
        listing_source: "bat",
        listing_kind: listingKind,
        discovery_url: listingUrlCanonical,
        discovery_source: "bat_core",
        platform_source: "bringatrailer", // C7: the platform key (source_registry.slug); the live pull schedules on it
        profile_origin: "url_scraper",
        import_method: "scraper",
        is_public: true,
        bat_auction_url: listingUrlCanonical,
        bat_listing_title: identity.title || null,
        bat_seller: essentials.seller_username || null,
        bat_buyer: essentials.buyer_username || null,
        bat_location: essentials.location || null,
        listing_location: parsedLocation.clean,
        // city / state as their own columns: marketplace_metro_pulse and the EXPLORE metro map roll up
        // by them (the July line persisted them; the public-history rewrite dropped it — drift audit 2026-09-27)
        city: parsedLocation.city,
        state: parsedLocation.state,
        listing_location_raw: parsedLocation.raw,
        listing_location_source: 'bat',
        listing_location_confidence: parsedLocation.confidence,
        listing_location_observed_at: new Date().toISOString(),
        bat_lot_number: essentials.lot_number || null,
        bat_bids: essentials.bid_count || 0,
        bat_comments: essentials.comment_count || 0,
        bat_views: essentials.view_count || 0,
        bat_watchers: essentials.watcher_count || 0,
        reserve_status: essentials.reserve_status || null,
        auction_end_date: essentials.auction_end_date || null,
        sale_price: essentials.sale_price || null,
        high_bid: essentials.high_bid || null,
        // v4: a consummated sale is a STATUS (clean_vehicle_prices.is_sold reads sale_status)
        sale_status: saleNow ? "sold" : (essentials.reserve_status === "reserve_not_met" ? "not_sold" : null),
        auction_outcome: saleNow ? "sold" : (essentials.reserve_status === "reserve_not_met" ? "reserve_not_met" : null),
        sale_date: saleNow ? (essentials.auction_end_date || null) : null,
        mileage: essentials.mileage || null,
        color: bestExteriorColor || null,
        interior_color: bestInteriorColor || null,
        transmission: essentials.transmission || null,
        drivetrain: essentials.drivetrain || null,
        engine_size: essentials.engine || null,
        body_style: bestBodyStyle || null,
        // Set primary image from extracted gallery
        primary_image_url: images.length > 0 ? images[0] : null,
        extractor_version: EXTRACTOR_VERSION,
        source: 'bat',
      };

      // Normalize fields (transmission, trim, model, body_style, colors)
      normalizeVehicleFields(insertPayload);

      // Quality gate: validate extraction before writing new vehicle
      const gateResult = qualityGate(insertPayload, { source: 'bat', sourceType: 'auction' });
      if (gateResult.action === 'reject') {
        console.warn(`[quality-gate] REJECTED new vehicle (score=${gateResult.score}): ${gateResult.issues.join(', ')}`);
        await quarantineRecord(supabase, null, listingUrlCanonical, EXTRACTOR_VERSION, gateResult.score, gateResult.issues);
        return new Response(JSON.stringify({
          ok: false,
          error: 'quality_gate_reject',
          score: gateResult.score,
          issues: gateResult.issues,
          listing_url: listingUrlCanonical,
        }), { status: 422, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
      // Apply cleaned data from quality gate (strips HTML, nulls polluted fields, normalizes make)
      Object.assign(insertPayload, gateResult.cleaned);
      stateSaleCurrency(insertPayload, pageMoney.currency);

      const { result: { data: inserted, error }, heldBy } = await writeWithoutHeldVin(supabase, insertPayload,
        (row) => supabase.from("vehicles").insert(row).select("id").maybeSingle());
      vinHeldBy = heldBy;
      if (error) throw new Error(`vehicles insert failed: ${error?.message || error}`);
      if (!inserted?.id) throw new Error("vehicles insert succeeded but no ID returned");
      vehicleId = String(inserted.id);
      createdIds.push(vehicleId);
      if (essentials.vin && !isIdentityGradeVin(essentials.vin)) {
        // a unique conflict here only means another row of the same make already holds this chassis; the lot stays VIN-less
        const { error: chassisErr } = await supabase.from("vehicles").update({ vin: essentials.vin }).eq("id", vehicleId);
        vinHeldBy = await deletedVinHolder(supabase, chassisErr, essentials.vin);
        vinWithheld = uniqueConflictFields(chassisErr, { vin: essentials.vin }).includes("vin");
        if (chassisErr) console.warn(`chassis ${essentials.vin} not landed on ${vehicleId}: ${chassisErr.message || chassisErr}`);
      }
    } else {
      // Update existing vehicle (conservative: only fill missing or polluted fields)
      if (!existing) {
        const { data } = await supabase
          .from("vehicles")
          .select(VEHICLE_MATCH_COLUMNS)
          .eq("id", vehicleId)
          .maybeSingle();
        existing = data || null;
      }

      const updatePayload: any = {
        bat_auction_url: listingUrlCanonical,
        discovery_url: existing?.discovery_url || listingUrlCanonical,
        listing_url: existing?.listing_url || listingUrlCanonical,
        listing_source: existing?.listing_source || "bat",
        platform_source: existing?.platform_source || "bringatrailer", // C7: fill the platform key when missing
        // Re-read all source categories; correct prior Parts-only classification
        // only for this canonical presentation, never a different source/lot.
        ...listingKindUpdate(listingClassification, existing?.listing_url || existing?.discovery_url, listingUrlCanonical),
        updated_at: new Date().toISOString(),
        extractor_version: EXTRACTOR_VERSION,
      };

      const makeLower = String(existing?.make || "").toLowerCase();
      const modelLower = String(existing?.model || "").toLowerCase();
      const modelIsPolluted =
        modelLower.includes("for sale on bat auctions") ||
        modelLower.includes("bring a trailer") ||
        modelLower.includes("|") ||
        modelLower.includes("auction preview") ||
        // Slug-parse garbage from the pre-2026-07-02 ingest fallback: "f"
        // (hyphen-truncated F-100), "benz sl500" (multi-word-make echo). A
        // present-but-garbage model must lose to a clean re-extraction.
        // Length threshold is <=1, NOT <=2: real 2-char model names are
        // common across this exact dataset (Audi A4/A6/A8/Q5/Q7/R8, BMW
        // M3/M5/X3/X5/Z4/TT, Ford GT, and K5 — Nuke's own flagship
        // reference vehicle, the K5 Blazer). A blanket <=2 would flag every
        // existing K5 as "polluted" and overwrite it on re-extraction.
        modelLower.trim().length <= 1 ||
        /^(benz|rover|romeo|martin|davidson|royce|healey|tomaso|general|camino)\s/.test(modelLower.trim());
      // A title descriptor the old first-word split took for the make ("Coyote-Powered", "38-Years-Owned,",
      // "Modified", "Pair"): the same shapes is_garbage_make() now rejects at the table (2026-09-27). A row that
      // carries one loses to the page's own Make link on re-read.
      const makeIsPolluted =
        /-(powered|owned|mile|miles|kilometer|kilometers|swapped|built|driven|equipped)[,:]?$/.test(makeLower.trim()) ||
        /^(modified|custom|supercharged|turbocharged|restored|backdated|lifted|euro|jdm|japanese-market|no-reserve|one-owner|original-owner|single-family-owned|fuel-injected|pair|set|lot|group)[,:]?$/.test(makeLower.trim()) ||
        /^[0-9]/.test(makeLower.trim());

      const looksLikeBatBoilerplate = (t: string): boolean => {
        const s = String(t || "").toLowerCase();
        return (
          s.includes("for sale on bat auctions") ||
          s.includes("bring a trailer") ||
          s.includes("bringatrailer.com") ||
          s.includes("sold for $") ||
          s.includes("(lot #") ||
          s.includes("lot #") ||
          s.includes("auction preview") ||
          s.includes("| bring a trailer") ||
          s.includes("|")
        );
      };

      const wordCount = (t: string): number => {
        return String(t || "").trim().split(/\s+/).filter(Boolean).length;
      };

      const looksLikeEngineSpec = (t: string): boolean => {
        const s = String(t || "");
        return (
          /\b\d+(?:\.\d+)?-?\s*Liter\b/i.test(s) ||
          /\b\d+(?:\.\d+)?\s*L\b/i.test(s) ||
          /\bV\d\b/i.test(s) ||
          /\b[0-9,]{3,5}\s*cc\b/i.test(s) ||
          /\b\d{2,3}\s*ci\b/i.test(s) ||
          /\bcubic\s+inch\b/i.test(s) ||
          /\bflat[-\s]?four\b/i.test(s) ||
          /\bflat[-\s]?six\b/i.test(s) ||
          /\binline[-\s]?(?:three|four|five|six)\b/i.test(s) ||
          /\binline[-\s]?\d\b/i.test(s) ||
          /\bv-?twin\b/i.test(s)
        );
      };

      const looksLikeTransmissionSpec = (t: string): boolean => {
        const s = String(t || "");
        return (
          /\b(transmission|transaxle|gearbox)\b/i.test(s) ||
          /\b(manual|automatic)\b/i.test(s) ||
          /\b(cvt|dct)\b/i.test(s) ||
          /\bdual[-\s]?clutch\b/i.test(s) ||
          /\b(\d{1,2}-speed|four-speed|five-speed|six-speed|seven-speed|eight-speed|nine-speed|ten-speed)\b/i.test(s) ||
          /\b(th400|th350|4l60|4l80|zf|getrag|tiptronic|pdk)\b/i.test(s)
        );
      };

      const isPollutedSpec = (field: string, val: any): boolean => {
        const t = String(val ?? "").trim().toLowerCase();
        if (!t) return false;
        if (t === "var" || t === "cycles") return true;
        if (looksLikeBatBoilerplate(t)) return true;
        if (t.length > 140) return true;
        if (field === "transmission") {
          if (
            t.startsWith(",") ||
            t.includes("driving experien") ||
            t.includes("is said to have") ||
            t.includes("were removed sometime") ||
            (!looksLikeTransmissionSpec(t) && (wordCount(t) > 18 || t.length > 90)) ||
            (/[.!?]/.test(t) && t.length > 60)
          ) {
            return true;
          }
        }
        if (field === "color") {
          if (t === "var") return true;
          if (t.length > 80) return true;
          // Reject sentence fragments leaking into color fields
          if (/\b(during|aforementioned|refurbishment|powered by|details include|automatic|headlights)\b/i.test(t)) return true;
          if (wordCount(t) > 8) return true;
        }
        if (field === "engine_size") {
          if (t === "cycles") return true;
          if (!looksLikeEngineSpec(t) && (wordCount(t) > 14 || t.length > 90)) return true;
          if (!looksLikeEngineSpec(t) && (t.includes("table") || t.includes("coffee"))) return true;
        }
        return false;
      };

      if (
        !existing?.year ||
        !existing?.make ||
        makeLower === "unknown" ||
        makeIsPolluted ||
        !existing?.model ||
        modelLower === "unknown" ||
        modelIsPolluted
      ) {
        if (identity.year) updatePayload.year = identity.year;
        if (identity.make) updatePayload.make = identity.make;
        if (identity.model) updatePayload.model = identity.model;
      }

      if (!existing?.listing_title || isPolluted(existing?.listing_title)) updatePayload.listing_title = identity.title || null;
      if (!existing?.bat_listing_title || isPolluted(existing?.bat_listing_title)) updatePayload.bat_listing_title = identity.title || null;

      if (!existing?.vin && essentials.vin) updatePayload.vin = essentials.vin;
      if (shouldReplaceDescription(existing?.description, description)) {
        updatePayload.description = description;
        updatePayload.description_truncated = false;
        updatePayload.description_length_source = "full_post_body";
      }
      if (!existing?.description_source && description) updatePayload.description_source = "source_imported";

      // BaT fields / essentials (fill if missing)
      // NOTE: `vehicles.bat_*` is a "latest auction summary" cache. Older auctions are stored in
      // `auction_events` + `vehicle_events` and should not overwrite the vehicle row.
      const extractedEndYmd = essentials.auction_end_date ? String(essentials.auction_end_date).slice(0, 10) : null;
      const existingLatestYmd = (() => {
        const sd = existing?.sale_date ? String(existing.sale_date).slice(0, 10) : "";
        const bd = existing?.bat_sale_date ? String(existing.bat_sale_date).slice(0, 10) : "";
        const ad = existing?.auction_end_date ? String(existing.auction_end_date).slice(0, 10) : "";
        return (sd || bd || ad) ? (sd || bd || ad) : null;
      })();
      const listingIsLatestOrEqual = extractedEndYmd ? (!existingLatestYmd || extractedEndYmd >= existingLatestYmd) : false;

      if ((!existing?.bat_seller || listingIsLatestOrEqual) && essentials.seller_username) updatePayload.bat_seller = essentials.seller_username;
      if ((!existing?.bat_buyer || listingIsLatestOrEqual) && essentials.buyer_username) updatePayload.bat_buyer = essentials.buyer_username;
      // v4: buyer only on a sold lot — the latest listing did not sell, so no buyer stands
      if (listingIsLatestOrEqual && !saleNow && existing?.bat_buyer && String(existing.sale_status || "").toLowerCase() !== "sold") updatePayload.bat_buyer = null;
      if ((!existing?.bat_location || listingIsLatestOrEqual) && essentials.location) updatePayload.bat_location = essentials.location;
      if ((!existing?.listing_location || listingIsLatestOrEqual) && parsedLocation.clean) {
        updatePayload.listing_location = parsedLocation.clean;
        if (parsedLocation.city) updatePayload.city = parsedLocation.city;
        if (parsedLocation.state) updatePayload.state = parsedLocation.state;
        updatePayload.listing_location_raw = parsedLocation.raw;
        updatePayload.listing_location_source = 'bat';
        updatePayload.listing_location_confidence = parsedLocation.confidence;
        updatePayload.listing_location_observed_at = new Date().toISOString();
      }
      if ((!existing?.bat_lot_number || listingIsLatestOrEqual) && essentials.lot_number) updatePayload.bat_lot_number = essentials.lot_number;
      if (!existing?.body_style && bestBodyStyle) updatePayload.body_style = bestBodyStyle;

      // Mileage: allow BaT to overwrite stale/unattributed mileage on the latest listing.
      const mileageFromBat = essentials.mileage;
      const existingMileage = (typeof (existing as any)?.mileage === "number" && Number.isFinite((existing as any).mileage))
        ? Number((existing as any).mileage)
        : null;
      const existingMileageSource = String((existing as any)?.mileage_source || "").trim().toLowerCase();
      const mileageIsUserLocked = Boolean(existingMileageSource) && !existingMileageSource.includes("bring a trailer") && !existingMileageSource.includes("bat") && !existingMileageSource.includes("source_import");
      const mileageLooksPolluted = existingMileage !== null && existingMileage > 0 && existingMileage % 1000 === 0 && existingMileage >= 250000 && !existingMileageSource;
      if (
        typeof mileageFromBat === "number" &&
        Number.isFinite(mileageFromBat) &&
        mileageFromBat > 0 &&
        mileageFromBat < 10000000 &&
        (
          existingMileage === null ||
          (!mileageIsUserLocked && (listingIsLatestOrEqual || mileageLooksPolluted))
        )
      ) {
        updatePayload.mileage = Math.round(mileageFromBat);
        updatePayload.mileage_source = "bring a trailer";
      }
      const existingColorPolluted = isPollutedSpec("color", existing?.color);
      if ((!existing?.color || existingColorPolluted) && bestExteriorColor) {
        updatePayload.color = bestExteriorColor;
        updatePayload.color_source = "bring a trailer";
      } else if (existingColorPolluted && !bestExteriorColor) {
        updatePayload.color = null;
        updatePayload.color_source = null;
      }
      if (!existing?.interior_color && bestInteriorColor) updatePayload.interior_color = bestInteriorColor;
      const existingTransmissionPolluted = isPollutedSpec("transmission", existing?.transmission);
      if ((!existing?.transmission || existingTransmissionPolluted) && essentials.transmission) {
        updatePayload.transmission = essentials.transmission;
        updatePayload.transmission_source = "bring a trailer";
      } else if (existingTransmissionPolluted && !essentials.transmission) {
        updatePayload.transmission = null;
        updatePayload.transmission_source = null;
      }
      // Drivetrain: treat BaT listing details as authoritative for BaT-origin vehicles (latest listing only).
      if (
        essentials.drivetrain &&
        (
          !existing?.drivetrain ||
          (listingIsLatestOrEqual && String(existing?.listing_source || "").toLowerCase() === "bat")
        )
      ) {
        updatePayload.drivetrain = essentials.drivetrain;
      }
      const existingEnginePolluted = isPollutedSpec("engine_size", existing?.engine_size);
      if ((!existing?.engine_size || existingEnginePolluted) && essentials.engine) {
        updatePayload.engine_size = essentials.engine;
        updatePayload.engine_source = "bring a trailer";
      } else if (existingEnginePolluted && !essentials.engine) {
        updatePayload.engine_size = null;
        updatePayload.engine_source = null;
      }

      // Auction outcomes / counters (set if missing)
      const existingReserve = String(existing?.reserve_status || "").toLowerCase();
      const existingOutcome = String((existing as any)?.auction_outcome || "").toLowerCase();
      const existingSaleStatus = String((existing as any)?.sale_status || "").toLowerCase();
      const existingSalePrice = typeof (existing as any)?.sale_price === "number" ? (existing as any).sale_price : null;
      const existingHighBid = typeof (existing as any)?.high_bid === "number" ? (existing as any).high_bid : null;

      const extractedReserve = String(essentials.reserve_status || "").toLowerCase() || null;
      const extractedSalePrice = essentials.sale_price;
      const extractedHighBid = essentials.high_bid;
      const extractedEndDate = essentials.auction_end_date || null;
      const endMsForVehicle = essentials.auction_end_at ? Date.parse(essentials.auction_end_at) : NaN;
      const lotStillRunning = !saleNow && Number.isFinite(endMsForVehicle) && endMsForVehicle > Date.now();

      const hasExtractedSale = typeof extractedSalePrice === "number" && Number.isFinite(extractedSalePrice) && extractedSalePrice > 0;
      const hasExtractedBid = typeof extractedHighBid === "number" && Number.isFinite(extractedHighBid) && extractedHighBid > 0;

      // Keep auction_end_date in sync (auction state and display), with the full end time when the page gives one.
      // A bare date lands as midnight UTC, which reads as ended for a lot still running: a 2006 Tundra left the live
      // board 00:04-00:15Z on 2026-09-30 until the next sync restored it (bat-data coverage audit, P0b). A date-only
      // value never overwrites a known time on the same day.
      const extractedEndAt = essentials.auction_end_at || null;
      const extractedEndValue = extractedEndAt || extractedEndDate;
      if (extractedEndValue && listingIsLatestOrEqual) {
        const existingEnd = existing?.auction_end_date ? String(existing.auction_end_date) : null;
        const sameInstant = existingEnd != null && Date.parse(existingEnd) === Date.parse(extractedEndValue);
        const wouldTruncate = !extractedEndAt && existingEnd != null && existingEnd.slice(0, 10) === extractedEndDate;
        if (!sameInstant && !wouldTruncate) updatePayload.auction_end_date = extractedEndValue;
      }

      // Reserve status: if we have a confident extraction, allow overwriting stale/wrong values.
      if (extractedReserve && listingIsLatestOrEqual) {
        if (!existing?.reserve_status || existingReserve !== extractedReserve) {
          updatePayload.reserve_status = extractedReserve;
        }
      }

      // SOLD: explicit "sold for $X" should override legacy RNM/high-bid pollution.
      if (hasExtractedSale) {
        if (!listingIsLatestOrEqual) {
          // Older sold auctions should not overwrite the vehicle-level sold cache.
        } else {
        // Sale price must be the sold price (not "Bid to").
        if (!existingSalePrice || existingSalePrice !== extractedSalePrice) {
          updatePayload.sale_price = extractedSalePrice;
        }

        // When sold, high_bid is the closing bid — equal to the price unless the seller accepted a
        // post-auction offer (then the record's price beats the bid; v4).
        const soldHighBid = hasExtractedBid ? extractedHighBid : extractedSalePrice;
        if (!existingHighBid || existingHighBid !== soldHighBid) {
          updatePayload.high_bid = soldHighBid;
        }

        // Make the vehicle row consistent (some UIs fall back to vehicles.* if vehicle_events is blocked by RLS).
        updatePayload.sale_status = "sold";
        updatePayload.auction_outcome = "sold";
        if (extractedEndDate) updatePayload.sale_date = extractedEndDate;

        // Buyer should be present on sold listings; overwrite if missing or clearly stale.
        if (essentials.buyer_username && String((existing as any)?.bat_buyer || "").trim() !== String(essentials.buyer_username).trim()) {
          updatePayload.bat_buyer = essentials.buyer_username;
        }
        }
      } else if (hasExtractedBid && (extractedReserve === "reserve_not_met" || extractedReserve === "no_sale")) {
        if (!listingIsLatestOrEqual) {
          // Older RNM/bid-to states should not overwrite the vehicle-level cache.
        } else {
        // UNSOLD: ensure we don't keep a polluted sale_price that actually represents "bid to".
        // This includes cases where comments mentioned another vehicle's sale price (e.g. "$437,250").
        const looksLikePollutedSale =
          typeof existingSalePrice === "number" &&
          existingSalePrice > 0 &&
          ((typeof existingHighBid === "number" && existingHighBid > 0 && existingSalePrice === existingHighBid) ||
            existingSalePrice === extractedHighBid ||
            // If we have reserve_not_met but an existing sale_price, it's likely polluted
            existingSalePrice !== extractedSalePrice);

        const alreadySold =
          existingSaleStatus === "sold" ||
          existingOutcome === "sold";

        // CRITICAL: Clear any sale_price when we have explicit RNM status and no genuine sale data
        if (!alreadySold && (looksLikePollutedSale || existingSalePrice > 0)) {
          updatePayload.sale_price = null;
        }

        // Keep high_bid aligned with extracted highest bid.
        if (!existingHighBid || existingHighBid !== extractedHighBid) {
          updatePayload.high_bid = extractedHighBid;
        }

        // Keep auction_outcome consistent — unless the vehicle already carries a sale from an earlier lot. A later
        // auction that didn't sell doesn't undo that sale: vehicle_sale_basis reads a no-sale outcome next to
        // sale_status 'sold' as contradicting testimony and drops the real sale from comps (1,910 relisted BaT cars on
        // 2026-09-28). This lot's own result is kept in its auction_events row.
        if (!alreadySold) {
          if (extractedReserve === "reserve_not_met") updatePayload.auction_outcome = "reserve_not_met";
          if (extractedReserve === "no_sale") updatePayload.auction_outcome = "no_sale";
        }
        }
      } else if (!hasExtractedBid && (extractedReserve === "reserve_not_met" || extractedReserve === "no_sale")) {
        // CRITICAL: Reserve Not Met with no bid data extracted (extraction may have failed).
        // Still need to clear any polluted sale_price and set correct reserve status.
        if (listingIsLatestOrEqual) {
          const alreadySold = existingSaleStatus === "sold" || existingOutcome === "sold";
          if (!alreadySold && existingSalePrice && existingSalePrice > 0) {
            updatePayload.sale_price = null;
            updatePayload.high_bid = null;
          }
          // an earlier lot's sale stands (see above); this lot's result lives in auction_events
          if (!alreadySold) {
            if (extractedReserve === "reserve_not_met") updatePayload.auction_outcome = "reserve_not_met";
            if (extractedReserve === "no_sale") updatePayload.auction_outcome = "no_sale";
          }
        }
      } else {
        if (listingIsLatestOrEqual) {
          // Live / no terminal result: fill missing sale_price, advance high_bid (never backwards),
          // and mark an existing linked row auction_live so the garage lot is not left 'upcoming'.
          if (!existingSalePrice && hasExtractedSale) updatePayload.sale_price = extractedSalePrice;
          if (hasExtractedBid && (!existingHighBid || extractedHighBid > existingHighBid)) {
            updatePayload.high_bid = extractedHighBid;
          }
          if (lotStillRunning && existingSaleStatus !== "sold" && existingOutcome !== "sold") {
            updatePayload.sale_status = "auction_live";
            updatePayload.auction_status = "active";
          }
        }
      }

      const fillCount = (existingVal: unknown, extracted: unknown) => {
        const n = typeof extracted === "number" && Number.isFinite(extracted) && extracted > 0 ? extracted : 0;
        const cur = typeof existingVal === "number" && Number.isFinite(existingVal) ? existingVal : 0;
        if (n <= 0) return null;
        if (!cur || (lotStillRunning && listingIsLatestOrEqual && n >= cur) || (!cur && n)) return n;
        return null;
      };
      const views = fillCount(existing?.bat_views, essentials.view_count);
      if (views != null) updatePayload.bat_views = views;
      const watchers = fillCount(existing?.bat_watchers, essentials.watcher_count);
      if (watchers != null) updatePayload.bat_watchers = watchers;
      const bids = fillCount(existing?.bat_bids, essentials.bid_count);
      if (bids != null) updatePayload.bat_bids = bids;
      const comments = fillCount(existing?.bat_comments, essentials.comment_count);
      if (comments != null) updatePayload.bat_comments = comments;

      // Normalize fields (transmission, trim, model, body_style, colors)
      if (streamOwnsAuction && !auction.sold && !auction.reserveNotMet) {
        for (const field of ["high_bid", "sale_status", "auction_outcome", "reserve_status", "auction_end_date", "sale_price", "sale_date", "bat_bids", "bat_comments"])
          delete updatePayload[field];
      }
      normalizeVehicleFields(updatePayload);

      const vinTakenBy = await withholdTakenVin(supabase, vehicleId, updatePayload, existing?.make);
      if (vinTakenBy) {
        vinWithheld = true;
        if (vinTakenBy.deleted) vinHeldBy = vinTakenBy.id;
        console.log(`[vin] ${essentials.vin} is on vehicle ${vinTakenBy.id}; ${vehicleId} keeps it as evidence`);
      }

      // ── Tetris provenance layer: write extraction_metadata receipts ──
      // Fields that carry provenance-trackable values (excludes meta/timestamp fields)
      const provenanceFields: Record<string, any> = {};
      const metadataPerField: Record<string, ProvenanceMetadata> = {};
      const defaultProvenance: ProvenanceMetadata = {
        extraction_version: EXTRACTOR_VERSION,
        extraction_method: 'html_match',
        source_url: listingUrlCanonical,
        confidence_score: 0.8,
        source_signal: 'essentials_block',
      };

      // Map updatePayload fields to provenance tracking (only data fields, not meta)
      const skipForProvenance = new Set([
        'bat_auction_url', 'discovery_url', 'listing_url', 'listing_source',
        'listing_kind', 'updated_at', 'extractor_version',
        // *_source columns are set BY provenance, not tracked themselves
        'mileage_source', 'color_source', 'transmission_source', 'engine_source',
        'description_source', 'listing_location_source', 'listing_location_raw',
        'listing_location_confidence', 'listing_location_observed_at',
      ]);

      for (const [field, value] of Object.entries(updatePayload)) {
        if (skipForProvenance.has(field)) continue;
        if (value === undefined) continue;

        provenanceFields[field] = value;

        // Assign per-field signal/method where we know specifics
        if (['year', 'make', 'model'].includes(field)) {
          metadataPerField[field] = { ...defaultProvenance, source_signal: 'url_slug', extraction_method: 'url_slug', confidence_score: 0.9 };
        } else if (['listing_title', 'bat_listing_title'].includes(field)) {
          metadataPerField[field] = { ...defaultProvenance, source_signal: 'title', extraction_method: 'html_match', confidence_score: 0.95 };
        } else if (['sale_price', 'high_bid', 'reserve_status', 'auction_outcome', 'sale_status'].includes(field)) {
          metadataPerField[field] = { ...defaultProvenance, source_signal: 'auction_result', extraction_method: 'regex', confidence_score: 0.95 };
        } else if (['bat_views', 'bat_watchers', 'bat_bids', 'bat_comments'].includes(field)) {
          metadataPerField[field] = { ...defaultProvenance, source_signal: 'stats_table', extraction_method: 'regex', confidence_score: 0.9 };
        } else if (['bat_seller', 'bat_buyer', 'bat_location', 'bat_lot_number'].includes(field)) {
          metadataPerField[field] = { ...defaultProvenance, source_signal: 'essentials_block', extraction_method: 'table_parse', confidence_score: 0.85 };
        }
      }

      // Write provenance receipts (gap-fill / confirmation / conflict tracking)
      if (vehicleId && Object.keys(provenanceFields).length > 0) {
        try {
          const tetrisResult = await batchUpsertWithProvenance(
            supabase,
            vehicleId,
            listingUrlCanonical,
            EXTRACTOR_VERSION,
            existing || {},
            provenanceFields,
            metadataPerField,
            defaultProvenance,
          );
          console.log(`[tetris] vehicle=${vehicleId}: ${tetrisResult.stats.gap_fills} gap-fills, ${tetrisResult.stats.confirmations} confirmations, ${tetrisResult.stats.conflicts} conflicts`);
        } catch (tetrisErr: any) {
          // Non-fatal: provenance tracking should never block the vehicle update
          console.warn(`[tetris] provenance write failed (non-fatal): ${tetrisErr?.message}`);
        }
      }

      stateSaleCurrency(updatePayload, pageMoney.currency);
      // v4: a sale field that already holds a DIFFERENT value is superseded through the chokepoint
      // (correct_vehicle_sale_provenance_batch keeps the original + this page as the citation and
      // refuses a stale expectation). Gap-fills stay in the direct update with their Tetris receipts.
      const SALE_FIELDS = ["sale_price", "sale_status", "auction_outcome", "reserve_status", "high_bid", "sale_date", "auction_end_date", "bat_buyer"];
      const supersede: Corrections = {};
      // the price is in updatePayload only when it differs from the car's
      const sameAmount = hasExtractedSale && listingIsLatestOrEqual && existingSalePrice === extractedSalePrice;
      for (const f of SALE_FIELDS) {
        if (!(f in updatePayload)) continue;
        const cur = (existing as any)?.[f];
        if (cur === null || cur === undefined || String(cur).trim() === "") continue; // gap-fill
        const next = updatePayload[f];
        if (String(cur) === String(next ?? "")) { delete updatePayload[f]; continue; } // no-op
        supersede[f] = { value: next === null || next === undefined ? null : String(next), expected: String(cur) };
        delete updatePayload[f];
      }
      if (!correctSaleWhole(supersede, updatePayload, pageMoney.currency, sameAmount ? existing : undefined)) {
        console.warn(`[supersede] ${listingUrlCanonical}: sale_price corrected without a currency, the page states none`);
      }
      if (Object.keys(supersede).length > 0) {
        const { data: sup, error: supErr } = await supabase.rpc("correct_vehicle_sale_provenance_batch", {
          p_rows: [{
            vehicle_id: vehicleId,
            source: {
              type: "bat",
              ref: listingUrlCanonical,
              method: auction.parsed ? "lot page auction record (comments JSON) + essentials" : "lot page essentials",
              observed_at: new Date().toISOString(),
              extractor: EXTRACTOR_VERSION,
              html_source: htmlSource,
            },
            corrections: supersede,
          }],
          p_asserted_by: EXTRACTOR_VERSION,
          p_reason: "BaT lot page re-read",
        });
        if (supErr && /but matches vehicle_events price in/.test(supErr.message)) {
          // the page and the car's own event name two currencies for this amount: the sale waits, the rest of the lot lands
          console.warn(`[supersede] ${listingUrlCanonical}: sale not written, ${supErr.message}`);
          saleSupersession = { error: supErr.message, fields: Object.keys(supersede), fallback: "none" };
        } else if (supErr) {
          // chokepoint missing (migration 20260927010100 not applied): keep v3 behaviour, loudly
          console.warn(`[supersede] correct_vehicle_sale_provenance_batch unavailable (${supErr.message}); writing sale fields directly`);
          for (const [f, s] of Object.entries(supersede)) updatePayload[f] = s.value;
          saleSupersession = { error: supErr.message, fields: Object.keys(supersede), fallback: "direct" };
        } else {
          saleSupersession = sup;
        }
      }

      const { error } = await supabase.from("vehicles").update(updatePayload).eq("id", vehicleId);
      if (error) {
        const e: any = error;
        const msg =
          e?.message ? String(e.message) :
          e?.details ? String(e.details) :
          e?.hint ? String(e.hint) :
          JSON.stringify(e);

        // Common in a long-lived vehicle-first model: another live row (a duplicate profile) already owns the
        // listing_url / discovery_url / vin this re-read would fill. Skip only the clashing fill, named by the
        // violated constraint, and let the rest of the repair (title/essentials/description/images/auction_events)
        // proceed. Up to three passes, since dropping one field can expose the next clash.
        let current: any = error;
        const dropped: string[] = [];
        for (let pass = 0; current && pass < 3; pass++) {
          const fields = uniqueConflictFields(current, updatePayload).filter(f => !dropped.includes(f));
          if (!fields.length) break;
          if (fields.includes("vin")) vinWithheld = true;
          if (fields.includes("vin")) vinHeldBy ??= await deletedVinHolder(supabase, current, essentials.vin);
          for (const f of fields) { delete updatePayload[f]; dropped.push(f); }
          console.warn(`Unique conflict for vehicle ${vehicleId}. Retrying update without: ${dropped.join(", ")}`);
          const { error: retryErr } = await supabase.from("vehicles").update(updatePayload).eq("id", vehicleId);
          current = retryErr;
        }
        if (current) {
          const re: any = current;
          const rmsg =
            re?.message ? String(re.message) :
            re?.details ? String(re.details) :
            re?.hint ? String(re.hint) :
            JSON.stringify(re);
          throw new Error(dropped.length
            ? `vehicles update failed (after removing ${dropped.join(", ")}): ${rmsg}`
            : `vehicles update failed: ${current === error ? msg : rmsg}`);
        }
      }
      updatedIds.push(vehicleId);
    }

    if (vehicleId && vinHeldBy && essentials.vin) {
      await reportHeldVin(supabase, { url: listingUrlCanonical, raised_by: "extract-bat-core", vin: essentials.vin, heldBy: vinHeldBy, vehicle_id: vehicleId });
    }
    mark("vehicle_write");
    // v4: a VIN that failed its check digit is kept as a receipt on the vehicle, never as the vehicle's VIN
    if (vehicleId && vinRejected) {
      await trySaveExtractionMetadata({
        supabase,
        vehicleId,
        fieldName: "vin",
        fieldValue: vinRejected,
        sourceUrl: listingUrlCanonical,
        extractionMethod: "essentials_block",
        scraperVersion: EXTRACTOR_VERSION,
        confidenceScore: 0.2,
        validationStatus: "invalid",
        rawExtractionData: { reason: "vin_check_digit_failed", extractor: "extract-bat-core" },
      });
    }

    // Fire-and-forget observation write
    if (vehicleId) {
      const obsFields: Record<string, any> = {};
      if (identity.year) obsFields.year = identity.year;
      if (identity.make) obsFields.make = identity.make;
      if (identity.model) obsFields.model = identity.model;
      if (essentials.vin) obsFields.vin = essentials.vin;
      if (essentials.sale_price) obsFields.sale_price = essentials.sale_price;
      stateSaleCurrency(obsFields, pageMoney.currency);
      if (essentials.high_bid) obsFields.high_bid = essentials.high_bid;
      if (essentials.mileage) obsFields.mileage = essentials.mileage;
      if (essentials.mileage_claim) obsFields.mileage_claim = essentials.mileage_claim;
      if (bestExteriorColor) obsFields.color = bestExteriorColor;
      if (bestInteriorColor) obsFields.interior_color = bestInteriorColor;
      if (essentials.transmission) obsFields.transmission = essentials.transmission;
      if (essentials.engine) obsFields.engine_size = essentials.engine;
      if (essentials.drivetrain) obsFields.drivetrain = essentials.drivetrain;
      if (bestBodyStyle) obsFields.body_style = bestBodyStyle;
      const heldObservation: { testimonyOnly?: string[]; evidenceOnly?: Record<string, unknown> } =
        heldVinObservation(vinHeldBy || vinWithheld ? essentials.vin : null);
      writeObservation(supabase, { writer: "extract-bat-core",
        vehicleId,
        source: { platform: "bat", url: listingUrlCanonical, trustScore: 0.85 },
        fields: obsFields,
        observationKind: essentials.sale_price ? "sale_result" : "listing",
        extractionMethod: "html_match",
        ...heldObservation,
        // a non-dollar price reaches the car row only with its currency, through the update above; this writer fills
        // one column at a time and would land the bare number
        ...(obsFields.sale_price_currency
          ? { testimonyOnly: [...(heldObservation.testimonyOnly ?? []), "sale_price", "sale_price_currency"] } : {}),
      }).catch((e: any) => console.warn(`[BAT] observationWriter error for ${vehicleId}: ${e?.message}`));
    }

    // Write location observation
    if (vehicleId && parsedLocation.clean) {
      try {
        await supabase.from("vehicle_location_observations").insert({
          vehicle_id: vehicleId,
          source_type: "listing",
          source_platform: "bat",
          source_url: listingUrlCanonical,
          observed_at: new Date().toISOString(),
          location_text_raw: parsedLocation.raw,
          location_text_clean: parsedLocation.clean,
          city: parsedLocation.city,
          region_code: parsedLocation.state,
          postal_code: parsedLocation.zip,
          precision: parsedLocation.city ? "city" : "region",
          confidence: parsedLocation.confidence,
          metadata: {},
        });
      } catch (locErr) {
        console.warn("⚠️ Failed to write vehicle_location_observations:", locErr);
      }
    }

    // Save images (external URLs only)
    // v4: the timeline events land BEFORE the gallery. The gallery statement is the one place the lot
    // is graded (trg_regrade_on_image, statement-level; trg_regrade_on_timeline skips system rows since
    // 20260927090100), and compute_vehicle_grade() reads timeline_events — so the auction result and the
    // mileage reading must exist when that single grade runs.
    // Persist auction timeline events so the 7-day BaT window is visible: listed (start) + sold/ended (end).
    // A running lot gets no end event (and no end-dated mileage reading): its end is a schedule, its bid not a result.
    let endEvent: { close: ReturnType<typeof auctionClose>; id: string | null; inserted: boolean; retired: number; error: string | null } = {
      close: auctionClose({
        hasSale: Number.isFinite(essentials.sale_price) && (essentials.sale_price || 0) > 0,
        recordClosed: auction.parsed && (auction.sold || auction.reserveNotMet),
        closedAt: essentials.auction_closed_at,
        endAt: essentials.auction_end_at,
        readAt: sourceFetchedAt,
      }),
      id: null, inserted: false, retired: 0, error: null,
    };
    if (vehicleId && essentials.auction_end_date) {
      const endYmd = String(essentials.auction_end_date).slice(0, 10);
      if (/^\d{4}-\d{2}-\d{2}$/.test(endYmd)) {
        // Standard BaT auctions run 7 days: list date = end - 7 days
        const endDate = new Date(endYmd + "T12:00:00Z");
        const listDate = new Date(endDate);
        listDate.setUTCDate(listDate.getUTCDate() - 7);
        const listDateYmd = listDate.toISOString().slice(0, 10);

        await tryUpsertAuctionTimelineEvent({
          supabase,
          vehicleId,
          eventType: "auction_listed",
          eventDateYmd: firstActivityAt ? firstActivityAt.slice(0, 10) : listDateYmd,
          title: `Listed on Bring a Trailer${essentials.lot_number ? ` (Lot #${essentials.lot_number})` : ""}`,
          description: essentials.seller_username
            ? `Listed by @${essentials.seller_username}. ${essentials.reserve_status === "no_reserve" ? "No Reserve." : ""}`
            : "Auction started.",
          source: "bat",
          sourceUrl: listingUrlCanonical,
          costAmount: null,
          metadata: {
            lot_number: essentials.lot_number,
            seller_username: essentials.seller_username,
            reserve_status: essentials.reserve_status,
            auction_end_date: endYmd,
            // the exact moment: the first comment or bid on the page, else the 7-day convention
            listed_at: firstActivityAt ?? `${listDateYmd}T12:00:00Z`,
            listed_at_source: firstActivityAt ? "first_comment_or_bid" : "end_minus_7_days",
          },
        });
      }
    }
    if (vehicleId && essentials.auction_end_date && endEvent.close.over) {
      const hasSale = Number.isFinite(essentials.sale_price) && (essentials.sale_price || 0) > 0;
      const hasBid = Number.isFinite(essentials.high_bid) && (essentials.high_bid || 0) > 0;
      const withdrawn = essentials.auction_withdrawn && !hasSale;
      const eventType =
        hasSale ? "auction_sold" :
        (!withdrawn && essentials.reserve_status === "reserve_not_met" ? "auction_reserve_not_met" : "auction_ended");

      const amount = hasSale ? (essentials.sale_price || null) : (hasBid ? (essentials.high_bid || null) : null);
      const amountText = typeof amount === "number" && amount > 0 ? moneyText(amount, pageMoney.currency) : "";
      const title =
        eventType === "auction_sold"
          ? `BaT sold${amountText ? ` for ${amountText}` : ""}`
          : eventType === "auction_reserve_not_met"
            ? `BaT ended (RNM)${amountText ? ` • bid to ${amountText}` : ""}`
            : withdrawn
              ? `BaT withdrawn${amountText ? ` • bid to ${amountText}` : ""}`
              : `BaT ended${amountText ? ` • bid to ${amountText}` : ""}`;

      const descParts: string[] = [];
      if (essentials.lot_number) descParts.push(`Lot #${essentials.lot_number}`);
      if (essentials.bid_count) descParts.push(`${essentials.bid_count} bids`);
      if (essentials.comment_count) descParts.push(`${essentials.comment_count} comments`);
      const desc = descParts.length ? descParts.join(" • ") : null;

      const written = await writeAuctionEndEvent({
        supabase,
        vehicleId,
        eventType,
        eventDateYmd: essentials.auction_end_date,
        title,
        description: desc,
        sourceUrl: listingUrlCanonical,
        costAmount: typeof amount === "number" ? amount : null,
        costCurrency: pageMoney.currency,
        metadata: {
          ...(pageMoney.currency ? { currency: pageMoney.currency } : {}),
          reserve_status: essentials.reserve_status,
          high_bid: essentials.high_bid,
          sale_price: essentials.sale_price,
          buyer_username: essentials.buyer_username,
          seller_username: essentials.seller_username,
          lot_number: essentials.lot_number,
          bid_count: essentials.bid_count,
          comment_count: essentials.comment_count,
          // the exact close: the lot's own countdown or result stamp, else the sale / reserve-not-met record's timestamp
          occurred_at: essentials.auction_end_at ?? auction.recordAt ?? null,
          occurred_at_source: essentials.auction_end_source ?? (auction.recordAt ? "auction_record" : null),
          close_basis: endEvent.close.basis,
          ...(withdrawn ? { withdrawn: true } : {}),
        },
        readAt: sourceFetchedAt,
        readBasis: htmlSource === "direct" ? "direct_fetch" : "cached_snapshot",
      });
      endEvent = { ...endEvent, ...written };
      if (written.error) console.warn(`[BAT] ${written.error} (${listingUrlCanonical})`);

      // Mileage reading timeline event (per auction)
      if (typeof essentials.mileage === "number" && Number.isFinite(essentials.mileage) && essentials.mileage > 0) {
        await tryUpsertMileageTimelineEvent({
          supabase,
          vehicleId,
          eventDateYmd: essentials.auction_end_date,
          mileage: essentials.mileage,
          source: "bat",
          sourceUrl: listingUrlCanonical,
          metadata: {
            lot_number: essentials.lot_number,
            auction_event: true,
          },
        });
      }
    }

    mark("timeline");

    if (vehicleId && images.length > 0) {
      const nowIso = new Date().toISOString();

      // Keep order but de-dupe + normalize BaT URLs
      const cleanedImages: string[] = [];
      const seen = new Set<string>();
      for (const raw of images) {
        const u = normalizeBatImageUrl(raw);
        if (!u || !u.startsWith("http")) continue;
        const k = u.toLowerCase();
        if (seen.has(k)) continue;
        seen.add(k);
        cleanedImages.push(u);
      }

      mark("observation_receipts");
      if (cleanedImages.length > 0) {
        try {
          // Read every held row, a page at a time: one .limit() read is capped by the API, so a vehicle with more rows than
          // the cap looked empty past it and every run inserted the rest again (9,972 rows for 719 URLs, 2026-02).
          const existing: any[] = [];
          for (let from = 0; ; from += 1000) {
            const { data: page, error: existingErr } = await supabase
              .from("vehicle_images")
              .select("id, image_url, source_url, exif_data, is_primary, is_document, is_duplicate, file_hash, source, is_external, storage_path")
              .eq("vehicle_id", vehicleId)
              // Rows marked is_duplicate are read too: a link already held as a copy of another photo is held, not
              // missing. Skipping them re-inserted every marked link on the next read (395 rows on 2026-12-03, one
              // run after the near-duplicate linker marked 395 listing copies of the owner's originals).
              .not("is_document", "is", true)
              .order("id", { ascending: true })
              .range(from, from + 999);
            if (existingErr) throw existingErr;
            if (Array.isArray(page)) existing.push(...page);
            if (!Array.isArray(page) || page.length < 1000) break;
          }
          const hasPrimaryAlready = existing.some((r: any) => Boolean(r?.is_primary));

          const keyFromRow = (r: any): string => {
            const exif = (r?.exif_data && typeof r.exif_data === "object") ? r.exif_data : {};
            const candidates = [
              r?.source_url, // canonical for imported images
              exif?.original_url,
              r?.image_url,
            ];
            for (const c of candidates) {
              const u = normalizeBatImageUrl(String(c || ""));
              if (u) return u.toLowerCase();
            }
            return "";
          };

          const { byKey, existingFileHashes } = indexBatGallery(existing, keyFromRow);

          const updates: any[] = [];
          const inserts: any[] = [];
          let canSetPrimary = !hasPrimaryAlready;

          for (let idx = 0; idx < cleanedImages.length; idx++) {
            const imgUrl = cleanedImages[idx];
            // Reject non-web URLs (file://, ftp://, blob:, etc.)
            if (!/^https?:\/\//i.test(imgUrl)) continue;
            const k = imgUrl.toLowerCase();
            const row = byKey.get(k);

            if (row?.id && row?.is_duplicate) continue; // held as a copy of another photo: neither re-inserted nor touched

            if (row?.id) {
              const exifRaw = (row?.exif_data && typeof row.exif_data === "object") ? row.exif_data : {};
              const existingSingleListing =
                (typeof exifRaw?.source_url === "string" && String(exifRaw.source_url).includes("bringatrailer.com/listing/"))
                  ? String(exifRaw.source_url)
                  : null;

              const baseListingUrls: string[] =
                Array.isArray(exifRaw?.listing_urls)
                  ? (exifRaw.listing_urls as any[]).map((u: any) => String(u)).filter(Boolean)
                  : (existingSingleListing ? [existingSingleListing] : []);

              const nextListingUrls = Array.from(new Set([...baseListingUrls, listingUrlCanonical].filter(Boolean)));

              const positionsRaw =
                (exifRaw?.listing_positions && typeof exifRaw.listing_positions === "object")
                  ? exifRaw.listing_positions
                  : {};
              const nextPositions = { ...(positionsRaw as any), [listingUrlCanonical]: idx };

              const needsAddListing = !baseListingUrls.some((u) => u === listingUrlCanonical);
              const needsPos = String((positionsRaw as any)?.[listingUrlCanonical] ?? "") !== String(idx);
              const needsBasics = !exifRaw?.discovery_url || !exifRaw?.imported_from;

              if (needsAddListing || needsPos || needsBasics) {
                const mergedExif = {
                  ...(exifRaw as any),
                  original_url: (exifRaw as any)?.original_url || imgUrl,
                  // Preserve the original single-listing source_url if present; otherwise set it.
                  source_url: (exifRaw as any)?.source_url || listingUrlCanonical,
                  discovery_url: (exifRaw as any)?.discovery_url || listingUrlCanonical,
                  imported_from: (exifRaw as any)?.imported_from || "Bring a Trailer",
                  listing_urls: nextListingUrls,
                  listing_positions: nextPositions,
                };

                updates.push({
                  id: row.id,
                  exif_data: mergedExif,
                  updated_at: nowIso,
                });
              }
              continue;
            }

            const makePrimary = canSetPrimary && idx === 0;
            if (makePrimary) canSetPrimary = false;

            // IMPORTANT: production DB requires attribution for imported images.
            // Use source='bat_import' to satisfy vehicle_images_attribution_check.
            inserts.push({
              vehicle_id: vehicleId,
              user_id: null,
              image_url: imgUrl,
              source: "bat_import",
              source_url: imgUrl,
              is_external: true,
              // v4: a BaT photo is a link, not a job. 'pending' fires trigger_photo_pipeline_on_image_insert →
              // photo-pipeline-orchestrator → a Gemini call per image (78–140 per lot; 66K lots = ~7M calls).
              // Vision on external links is a deliberate, paid pass (BYOK), never a side effect of indexing.
              ai_processing_status: "skipped",
              // Admission policy, not an analysis receipt. Only new links get this declaration.
              ai_scan_metadata: {
                image_intake: {
                  version: 1,
                  producer: "extract-bat-core",
                  mode: "source_link_only",
                  analysis_requested: false,
                  reason: "external_link_analysis_requires_explicit_request",
                },
              },
              approval_status: "auto_approved",
              is_approved: true,
              redaction_level: "none",
              position: idx,
              display_order: idx,
              is_primary: makePrimary,
              // v4: a BaT photo's capture time is unknown; stamping the import time made every link row
              // look like a dated photo and sent it through auto_group_photos_into_events (a
              // timeline_events read + write per image).
              taken_at: null,
              exif_data: {
                original_url: imgUrl,
                source_url: listingUrlCanonical,
                discovery_url: listingUrlCanonical,
                imported_from: "Bring a Trailer",
                imported_at: nowIso,
                listing_urls: [listingUrlCanonical],
                listing_positions: { [listingUrlCanonical]: idx },
              },
              created_at: nowIso,
              updated_at: nowIso,
            });
          }

          if (updates.length > 0) {
            const { error: upErr } = await supabase
              .from("vehicle_images")
              .upsert(updates, { onConflict: "id" });
            if (upErr) console.warn(`vehicle_images provenance upsert failed (non-fatal): ${upErr.message}`);
          }

          // Content-hash dedup: fetch + hash new images to catch duplicates with different URLs
          if (inserts.length > 0 && existingFileHashes.size > 0) {
            try {
              const HASH_CONCURRENCY = 5;
              const dedupedInserts: typeof inserts = [];
              for (let i = 0; i < inserts.length; i += HASH_CONCURRENCY) {
                const batch = inserts.slice(i, i + HASH_CONCURRENCY);
                const results = await Promise.allSettled(
                  batch.map(async (ins) => {
                    try {
                      // Binary image bytes for hashing; archiveFetch returns page text.
                      const resp = await fetch(ins.image_url, { // guardrail-allow: raw-fetch (binary image)
                        signal: AbortSignal.timeout(8000),
                        headers: { "Accept": "image/*" },
                      });
                      if (!resp.ok || !resp.body) return { insert: ins, hash: null };
                      const bytes = new Uint8Array(await resp.arrayBuffer());
                      if (bytes.length < 100) return { insert: ins, hash: null }; // too small
                      const hash = await sha256Hex(new TextDecoder().decode(bytes));
                      return { insert: ins, hash };
                    } catch {
                      return { insert: ins, hash: null };
                    }
                  })
                );
                for (const r of results) {
                  if (r.status !== "fulfilled") continue;
                  const { insert: ins, hash } = r.value;
                  if (hash && existingFileHashes.has(hash)) {
                    console.log(`Content-hash dedup: skipping duplicate image ${ins.image_url.substring(0, 60)}...`);
                    continue;
                  }
                  if (hash) {
                    ins.file_hash = hash;
                    existingFileHashes.add(hash); // prevent intra-batch dupes
                  }
                  dedupedInserts.push(ins);
                }
              }
              if (dedupedInserts.length > 0) {
                const { error: insErr } = await supabase
                  .from("vehicle_images")
                  .insert(dedupedInserts);
                if (insErr) console.warn(`vehicle_images insert failed (non-fatal): ${insErr.message}`);
              }
              if (dedupedInserts.length < inserts.length) {
                console.log(`Content-hash dedup: removed ${inserts.length - dedupedInserts.length} duplicate images`);
              }
            } catch (hashErr: any) {
              console.warn(`Content-hash dedup failed (falling back to direct insert): ${hashErr?.message}`);
              const { error: insErr } = await supabase
                .from("vehicle_images")
                .insert(inserts);
              if (insErr) console.warn(`vehicle_images insert failed (non-fatal): ${insErr.message}`);
            }
          } else if (inserts.length > 0) {
            const { error: insErr } = await supabase
              .from("vehicle_images")
              .insert(inserts);
            if (insErr) console.warn(`vehicle_images insert failed (non-fatal): ${insErr.message}`);
          }
        } catch (e: any) {
          console.warn(`vehicle_images save failed (non-fatal): ${e?.message || String(e)}`);
        }

        // No image-vehicle match check for a BaT lot: its photos belong to the listing, there is nothing to
        // match. The fire-and-forget check-image-vehicle-match call that stood here sent every photo to the
        // system vision pool, where every provider failed (~17,600 failed calls in 2.3 h on 2026-09-27) and each
        // failure stamped the photo 'ambiguous'. Removed 2026-09-27 (lead's measurement).
      }
    }

    mark("images");
    // vehicle_events (platform tracking)
    if (vehicleId && !streamOwnsAuction) {
      const hasSale = Number.isFinite(essentials.sale_price) && (essentials.sale_price || 0) > 0;
      const endAtIso = essentials.auction_end_at ||
        (essentials.auction_end_date ? new Date(`${essentials.auction_end_date}T00:00:00Z`).toISOString() : null);
      const endMs = endAtIso ? new Date(endAtIso).getTime() : NaN;
      const eventStatus = hasSale
        ? "sold"
        : (endAtIso && Number.isFinite(endMs) && endMs > Date.now() ? "active" : "ended");
      const listingUrlKey = normalizeListingUrlKey(listingUrlCanonical);
      const currentPriceValue = eventStatus === "sold" ? essentials.sale_price : (essentials.high_bid || null);
      const listingImageUrls = (() => {
        const out: string[] = [];
        const seen = new Set<string>();
        for (const raw of images || []) {
          const u = normalizeBatImageUrl(raw);
          if (!u || !u.startsWith("http")) continue;
          const k = u.toLowerCase();
          if (seen.has(k)) continue;
          seen.add(k);
          out.push(u);
        }
        return out;
      })();

      // IMPORTANT:
      // `vehicle_events` has a *partial* unique index:
      //   uq_vehicle_events_platform_url_key ON (source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL
      // Postgres requires `ON CONFLICT ... WHERE ...` to target a partial index, but PostgREST/supabase-js
      // can't express that predicate via the upsert API.
      //
      // So we implement a safe "manual upsert":
      // - update-by-(source_platform, source_listing_id)
      // - if 0 rows updated, insert
      // - if insert hits unique violation (race), retry update
      const eventPayload: any = {
        vehicle_id: vehicleId,
        source_platform: "bat",
        event_type: "auction",
        source_url: listingUrlCanonical,
        source_listing_id: listingUrlKey || essentials.lot_number || listingUrlCanonical,
        event_status: eventStatus,
        ended_at: endAtIso,
        sold_at: hasSale ? endAtIso : null,
        current_price: currentPriceValue,
        final_price: hasSale ? essentials.sale_price : null,
        bid_count: essentials.bid_count,
        view_count: essentials.view_count,
        watcher_count: essentials.watcher_count,
        // Both this and metadata.currency or neither: vehicle_events_currency_guard refuses a mismatch, and a page
        // that states no currency leaves a stored label alone.
        ...(pageMoney.currency ? { currency_code: pageMoney.currency, currency_source: pageMoney.source } : {}),
        // the page's Comments count (bids included, as BaT counts them); 0 is the parser's miss, never written
        ...(essentials.comment_count > 0 ? { comment_count: essentials.comment_count } : {}),
        metadata: {
          source: "extract-bat-core",
          source_read: { at: sourceFetchedAt, basis: htmlSource === "direct" ? "direct_fetch" : "snapshot" },
          ...(pageMoney.currency ? { currency: pageMoney.currency } : {}),
          lot_number: essentials.lot_number,
          seller_username: essentials.seller_username,
          buyer_username: essentials.buyer_username,
          reserve_status: essentials.reserve_status,
          comment_count: essentials.comment_count,
          images: listingImageUrls,
          image_urls: listingImageUrls,
          image_count: listingImageUrls.length,
        },
        updated_at: new Date().toISOString(),
      };

      try {
        let didUpdate = false;

        if (listingUrlKey) {
          const { data: updatedRows, error: updErr } = await supabase
            .from("vehicle_events")
            .update(eventPayload)
            .eq("source_platform", "bat")
            .eq("source_listing_id", listingUrlKey)
            .select("id")
            .limit(1);

          if (updErr) {
            console.warn(`vehicle_events update failed (non-fatal): ${updErr.message}`);
          } else if (Array.isArray(updatedRows) && updatedRows.length > 0) {
            didUpdate = true;
          }
        }

        if (!didUpdate) {
          const { error: insErr } = await supabase
            .from("vehicle_events")
            .insert(eventPayload);

          if (insErr) {
            const code = String((insErr as any)?.code || "");
            const msg = String((insErr as any)?.message || "");
            const isDup =
              code === "23505" ||
              msg.includes("uq_vehicle_events_platform_url_key") ||
              msg.includes("vehicle_events_platform_url_key");

            if (isDup && listingUrlKey) {
              const { error: retryErr } = await supabase
                .from("vehicle_events")
                .update(eventPayload)
                .eq("source_platform", "bat")
                .eq("source_listing_id", listingUrlKey);
              if (retryErr) console.warn(`vehicle_events retry update failed (non-fatal): ${retryErr.message}`);
            } else {
              console.warn(`vehicle_events insert failed (non-fatal): ${insErr.message}`);
            }
          }
        }
      } catch (e: any) {
        console.warn(`vehicle_events write failed (non-fatal): ${e?.message || String(e)}`);
      }
    }

    mark("vehicle_events");
    // Resolve seller_username → organization via bat_seller_monitors
    if (vehicleId && essentials.seller_username) {
      try {
        // ILIKE treats "_" and "%" as wildcards: fetch candidates, then require an exact handle match.
        const { data: monitorRows } = await supabase
          .from("bat_seller_monitors")
          .select("organization_id, seller_username")
          .ilike("seller_username", essentials.seller_username)
          .limit(5);
        const monitor = monitorForSeller(essentials.seller_username, monitorRows || []);

        if (monitor?.organization_id) {
          // Upsert external_identity
          const { data: ei } = await supabase
            .from("external_identities")
            .upsert(
              { platform: "bat", handle: essentials.seller_username, first_seen_at: new Date().toISOString() },
              { onConflict: "platform,handle", ignoreDuplicates: false }
            )
            .select("id")
            .maybeSingle();

          const eiId = ei?.id;

          // Classify ownership from description (v2 — expanded patterns)
          const desc = (descriptionRaw || "").toLowerCase();
          let relType = "sold_by";
          // OWNER: selling dealer acquired/purchased/possesses the vehicle
          if (/sell(er|ing dealer).s (acquisition|purchase|possession|care|ownership|collection|inventory)|acquired by the sell(er|ing dealer)|purchased by the sell(er|ing dealer)|bought by the sell(er|ing dealer)|the sell(er|ing dealer) (acquired|purchased|bought|obtained)|prior to the sell(er|ing dealer)|before the sell(er|ing dealer)|(miles|kilometers) (were |have been )?(added|driven) by the sell(er|ing dealer)|sell(er|ing dealer) in \d{4}/.test(desc)) {
            relType = "owner";
          // CONSIGNER: "current owner" distinct from selling dealer, OR explicit consignment
          } else if (/on behalf of|consign(ed|ment)|offered on consignment/.test(desc)) {
            relType = "consigner";
          } else if (/current owner/.test(desc) && !/sell(er|ing dealer).s (acquisition|purchase|possession)|acquired by the sell(er|ing dealer)|the sell(er|ing dealer) (acquired|purchased)/.test(desc)) {
            relType = "consigner";
          // BUILT: seller built or restored
          } else if (/built by the sell(er|ing dealer)|restored by the sell(er|ing dealer)|sell(er|ing dealer)('s| has) (built|restored)/.test(desc)) {
            relType = "supplier_build";
          }

          // Link org ↔ vehicle
          await supabase
            .from("organization_vehicles")
            .upsert(
              { organization_id: monitor.organization_id, vehicle_id: vehicleId, relationship_type: relType, status: "active", auto_tagged: true },
              { onConflict: "organization_id,vehicle_id,relationship_type", ignoreDuplicates: true }
            );

          // Wire vehicle_events: the lot being read only. The seller on this page is this lot's seller;
          // other BaT lots of the same vehicle (resales by someone else) keep whatever they had.
          const lotUrlKey = normalizeListingUrlKey(listingUrlCanonical);
          const { data: lotRows } = await supabase
            .from("vehicle_events")
            .select("id, source_url, source_listing_id, source_organization_id, metadata")
            .eq("vehicle_id", vehicleId)
            .eq("source_platform", "bat")
            .or(`source_listing_id.eq.${lotUrlKey},source_url.eq.${listingUrlCanonical}`);
          const decision = decideLotAttribution({
            lotSellerHandle: essentials.seller_username,
            monitors: monitorRows || [],
            lotUrl: listingUrlCanonical,
            events: (lotRows || []) as BatEventRow[],
          });
          for (const eventId of decision.attributeEventIds) {
            const { error: attrErr } = await supabase
              .from("vehicle_events")
              .update({
                source_organization_id: monitor.organization_id,
                ...(eiId ? { seller_external_identity_id: eiId } : {}),
              })
              .eq("id", eventId)
              .is("source_organization_id", null);
            if (attrErr) console.warn(`vehicle_events attribution failed (non-fatal): ${attrErr.message}`);
          }

          // Store ownership classification in event metadata for audit. Merge into this lot's metadata:
          // a plain { metadata: {...} } update replaces the whole jsonb (it dropped seller_username,
          // buyer_username, lot_number and images from ~0.6% of BaT events).
          if (relType !== "sold_by") {
            for (const row of ((lotRows || []) as BatEventRow[]).filter((r) =>
              decision.attributeEventIds.includes(r.id) || r.source_organization_id === monitor.organization_id
            )) {
              const { error: metaErr } = await supabase
                .from("vehicle_events")
                .update({ metadata: mergeEventMetadata(row.metadata, { ownership_classification: relType }) })
                .eq("id", row.id);
              if (metaErr) console.warn(`vehicle_events metadata merge failed (non-fatal): ${metaErr.message}`);
            }
          }
        }
      } catch (e: any) {
        console.warn(`seller→org resolution failed (non-fatal): ${e?.message || String(e)}`);
      }
    }

    mark("org_link");
    // auction_events (multi-auction history per vehicle)
    if (vehicleId && !streamOwnsAuction) {
      const hasSale = Number.isFinite(essentials.sale_price) && (essentials.sale_price || 0) > 0;
      const hasBid = Number.isFinite(essentials.high_bid) && (essentials.high_bid || 0) > 0;
      // A lot whose end time is still ahead has no result yet: it is 'live' (auction_events_outcome_check allows it).
      // Reading one wrote 'bid_to' on 15 running lots on 2026-09-29 (bat-data coverage audit, P0a).
      const endMsForOutcome = essentials.auction_end_at ? Date.parse(essentials.auction_end_at) : NaN;
      const stillRunning = !hasSale && Number.isFinite(endMsForOutcome) && endMsForOutcome > Date.now();
      // BaT withdrew the lot ("Withdrawn on 10/5/26"): a terminal no-sale, 'cancelled' in auction_events. 'bid_to' kept
      // six withdrawn lots live in the stream schedule (only sold / reserve_not_met / cancelled retire a monitor).
      const outcome = hasSale
        ? "sold"
        : essentials.auction_withdrawn
        ? "cancelled"
        : stillRunning
        ? "live"
        : (essentials.reserve_status === "reserve_not_met" ? "reserve_not_met" : (hasBid ? "bid_to" : "no_sale"));

      const endAt = essentials.auction_end_at ||
        (essentials.auction_end_date ? new Date(`${essentials.auction_end_date}T00:00:00Z`).toISOString() : null);
      const readClock = sourceReadClock(htmlSource, sourceFetchedAt, outcome === 'live' ? essentials.high_bid : null);

      const { data, error } = await supabase
        .from("auction_events")
        .upsert({
          vehicle_id: vehicleId,
          source: "bat",
          source_url: listingUrlCanonical,
          source_listing_id: essentials.lot_number,
          lot_number: essentials.lot_number,
          auction_end_date: endAt,
          outcome,
          high_bid: hasSale ? essentials.sale_price : (essentials.high_bid || null),
          winning_bid: hasSale ? essentials.sale_price : null,
          winning_bidder: hasSale ? (essentials.buyer_username || null) : null,
          // Only stamp when the comments JSON named a live high bidder; omit otherwise so a
          // later read without comments cannot null a name an earlier read stored.
          ...(auction.highBidder ? { high_bidder: auction.highBidder } : {}),
          seller_name: essentials.seller_username || null,
          // BaT's own line for this lot. Left out of the payload when the page has no recognized value, so a
          // later read of a page without it cannot null a type an earlier read stored.
          ...(essentials.seller_type ? { seller_type: essentials.seller_type } : {}),
          total_bids: essentials.bid_count || null,
          unique_bidders: auction.parsed ? auction.uniqueBidders : null,
          comments_count: essentials.comment_count || null,
          page_views: essentials.view_count || null,
          watchers: essentials.watcher_count || null,
          scraped_at: readClock.scraped_at,
          updated_at: new Date().toISOString(),
          raw_data: {
            extractor: "extract-bat-core",
            source_read: readClock.source_read,
            listing_url: listingUrlCanonical,
            // the "Private Party or Dealer" line exactly as the page states it (seller_type is its normalized value)
            party_type_raw: essentials.party_type_raw,
            // Sold after the reserve was not met: outcome and winning_bid above are the later sale, so the auction's
            // own result is kept here with its amount and clock. high_bid carries the price on every sold BaT row
            // (vehicle_profile_read's bat_after_reserve_v1 reads it so), which left the closing bid nowhere on the lot.
            ...(auction.soldAfterReserveNotMet && auction.reserveNotMet ? { reserve_result: {
              reported: "reserve_not_met", amount: auction.reserveNotMetAmount, at: auction.reserveNotMetAt,
              sale_recorded_at: auction.recordAt,
            } } : {}),
            listing_details: {
              vin: essentials.vin,
              mileage: essentials.mileage,
              drivetrain: essentials.drivetrain,
              transmission: essentials.transmission,
              engine: essentials.engine,
              exterior_color: bestExteriorColor,
              interior_color: bestInteriorColor,
              body_style: inferredBodyStyle,
            },
          },
        }, { onConflict: "vehicle_id,source_url" })
        .select("id")
        .maybeSingle();

      if (error) console.warn(`auction_events upsert failed (non-fatal): ${error?.message || error}`);
      else auctionEventId = (data as any)?.id ? String((data as any).id) : null;
    }

    // v4.1 (2026-09-27): the auction's interactions, exactly timed — every comment and bid from the page's
    // comments JSON, into auction_comments with the row shape and content_hash recipe extract-auction-comments
    // uses (sha256 of 'bat'|url|sequence|posted_at|author|text; rows built by the shared builder), so the two writers dedupe on
    // (vehicle_id, content_hash); bids also into bat_bids when the lot has a bat_listings row. Skylar's rule:
    // a BaT auction's comments, bids, open and close belong on the vehicle's timeline at their precise moments.
    const closingCommentMonitor = vehicleId && auction.parsed
      ? await findBatHtmlRecoveryMonitor(supabase, urlCandidates, vehicleId) : null;
    const closingCommentId = closingCommentMonitor?.id;
    const nativeClosingIntake = closingCommentId && (streamOwnsAuction ||
      (Date.parse(closingCommentMonitor!.auction_end_time) <= Date.now()+15*60000
        && Date.parse(closingCommentMonitor!.auction_end_time) > Date.now()-24*60*60000));
    const scheduledBidRecovery = closingCommentId && closingCommentMonitor?.is_live === true;
    if (nativeClosingIntake || scheduledBidRecovery) {
      // Shared front door and monitor lock with the WebSocket reader. An HTML
      // fallback cannot race its native comment/profile INSERT or create a fork.
      await admitBatHtmlRecovery({ monitorId: closingCommentId, comments: rawComments,
        receivedAt: sourceFetchedAt, bidsOnly: !nativeClosingIntake, admit: async body => {
        const response = await fetch(`${supabaseUrl}/functions/v1/ingest-observation`, {
          method:"POST",headers:{Authorization:`Bearer ${serviceRoleKey}`,"Content-Type":"application/json"},
          body:JSON.stringify(body),
          signal:AbortSignal.timeout(15000),
        });
        if (!response.ok) throw new Error("BaT HTML native intake failed; no lossy bid fallback");
        return await response.json();
      }});
    }
    if (!nativeClosingIntake && vehicleId && auction.parsed && !streamOwnsAuction) {
      try {
        const endAt = essentials.auction_end_at ? new Date(essentials.auction_end_at) : (auction.recordAt ? new Date(auction.recordAt) : null);
        // one builder for the reader and the archive loader (_shared/batAuctionRecord.ts); every comment lands,
        // a text-less one too (v4.1, 2026-09-27) — the earlier "< 3 chars" skip dropped 443 of 30,805 comments on 400 pages
        const rows = await buildAuctionCommentRows({ rawComments, listingUrlNorm, vehicleId, auctionEventId, endAt });
        // A BaT comment this vehicle already holds — by BaT's own comment id — is never written again, whatever
        // its position in today's JSON. content_hash carries the sequence number, which shifts as a thread grows:
        // a re-read of 1981-honda-civic-7 (71 rows from 2026-03-31) added 57 rows of which 45 were the same
        // comments; 65 of the 302 lots re-read on 2026-09-27 gained 1,924 such rows. Older rows stay as they are.
        const { data: have, error: haveError } = await supabase
          .from("auction_comments").select("bat_comment_id").eq("vehicle_id", vehicleId).not("bat_comment_id", "is", null).limit(5000);
        if (haveError) throw new Error(`Comment replay lookup failed: ${haveError.message}`);
        const haveIds = new Set((have ?? []).map((x: any) => Number(x.bat_comment_id)).filter(Number.isFinite));
        const fresh = haveIds.size ? rows.filter((r) => r.bat_comment_id == null || !haveIds.has(r.bat_comment_id)) : rows;
        // Author keys: exact (bat, handle); Unknown, blank and anonymous authors stay NULL (2026-10-06, same rule as the DB trigger).
        const linked = await linkAuctionCommentIdentities(fresh, {
          async find(handles) {
            const { data, error } = await supabase.from("external_identities")
              .select("id,handle").eq("platform", "bat").in("handle", handles);
            if (error) throw new Error(`Comment identity lookup failed: ${error.message}`);
            return data ?? [];
          },
          async insertMissing(identities) {
            const { error } = await supabase.from("external_identities")
              .upsert(identities, { onConflict: "platform,handle", ignoreDuplicates: true });
            if (error) throw new Error(`Comment identity insert failed: ${error.message}`);
          },
        });
        for (let i = 0; i < linked.length; i += 200) {
          const { data: inserted, error: cErr } = await supabase
            .from("auction_comments")
            .upsert(linked.slice(i, i + 200), { onConflict: "vehicle_id,content_hash", ignoreDuplicates: true })
            .select("id");
          if (cErr) throw new Error(`auction_comments upsert failed: ${cErr.message}`);
          commentsWritten += inserted?.length ?? 0;
        }

        // bids also into bat_bids (keyed by the lot's bat_listings row; absent for lots the catalog sync never saw)
        const bidRows = rows.filter((r) => typeof r.bid_amount === "number" && r.bid_amount > 0);
        if (bidRows.length > 0) {
          const { data: bl } = await supabase
            .from("bat_listings")
            .select("id")
            .in("bat_listing_url", urlCandidates)
            .limit(1)
            .maybeSingle();
          const batListingId = (bl as any)?.id ? String((bl as any).id) : null;
          if (batListingId) {
            const nowIso2 = new Date().toISOString();
            const { error: bErr } = await supabase.from("bat_bids").upsert(
              bidRows.map((r) => ({
                bat_listing_id: batListingId,
                vehicle_id: vehicleId,
                bat_user_id: null,
                bat_username: r.author_username,
                bid_amount: r.bid_amount,
                bid_timestamp: r.posted_at,
                is_winning_bid: false,
                is_final_bid: false,
                source: "comment",
                auction_event_id: auctionEventId,
                metadata: { source_url: listingUrlNorm, comment_content_hash: r.content_hash, sequence_number: r.sequence_number, extractor: EXTRACTOR_VERSION },
                updated_at: nowIso2,
              })),
              { onConflict: "bat_listing_id,bat_username,bid_amount,bid_timestamp" },
            );
            if (bErr) console.warn(`bat_bids upsert failed (non-fatal): ${bErr.message}`);
            else bidsWritten = bidRows.length;
          }
        }
      } catch (e: any) {
        commentsWriteError = e?.message || String(e);
        console.warn(`comments/bids write failed (non-fatal): ${e?.message || String(e)}`);
      }
      mark("comments_bids");
    }

    // vehicle_events BaT-specific auction record (consolidated from bat_listings)
    // NOTE: This is now handled by the vehicle_events upsert above with source_platform='bat'.
    // The bat_listings table has been consolidated into vehicle_events.

    mark("auction_events");
    // Await the existing sanctioned intake. Capture time is not the seller's event time;
    // preserve full parsed prose independently of manual text and the 480-character summary.
    const descriptionReceipt = vehicleId ? await recordListingDescription(supabase, {
      vehicleId, sourceUrl: listingUrlCanonical, text: descriptionRaw || "", extractorVersion: EXTRACTOR_VERSION,
      capturedAt: sourceFetchedAt, captureBasis: htmlSource,
      captureSha256: await sha256Hex(html), snapshotId: descriptionSnapshotId,
      snapshotCustody: descriptionSnapshotCustody,
    }) : { status: "unavailable", reason: "Vehicle unresolved" };
    await landIdentifierClaims(supabase, { vehicleId, text: descriptionRaw, sourceUrl: listingUrlCanonical, title: identity?.title ?? null, extractor: "extract-bat-core" });
    if (descriptionReceipt.status === "failed" || descriptionReceipt.status === "refused") {
      console.warn(`[BAT] description receipt ${descriptionReceipt.status}: ${descriptionReceipt.reason}`);
    }
    // Save raw listing description history (for Description Entries UI)
    if (vehicleId && descriptionRaw) {
      await trySaveExtractionMetadata({
        supabase,
        vehicleId,
        fieldName: "raw_listing_description",
        fieldValue: String(descriptionRaw),
        sourceUrl: listingUrlCanonical,
        extractionMethod: "extract-bat-core",
        scraperVersion: EXTRACTOR_VERSION,
        confidenceScore: 0.9,
        validationStatus: "unvalidated",
        rawExtractionData: {
          extractor: "extract-bat-core",
          mode: "free",
          listing_url: listingUrlCanonical,
        },
      });
    }

    // Save structured listing detail signals (multi-auction provenance)
    if (vehicleId) {
      if (typeof essentials.mileage === "number" && Number.isFinite(essentials.mileage) && essentials.mileage > 0) {
        await trySaveExtractionMetadata({
          supabase,
          vehicleId,
          fieldName: "auction_mileage",
          fieldValue: String(Math.round(essentials.mileage)),
          sourceUrl: listingUrlCanonical,
          extractionMethod: "extract-bat-core",
          scraperVersion: EXTRACTOR_VERSION,
          confidenceScore: 0.95,
          validationStatus: "valid",
          rawExtractionData: {
            extractor: "extract-bat-core",
            listing_url: listingUrlCanonical,
            field: "mileage",
          },
        });
      }
      if (essentials.drivetrain) {
        await trySaveExtractionMetadata({
          supabase,
          vehicleId,
          fieldName: "auction_drivetrain",
          fieldValue: String(essentials.drivetrain),
          sourceUrl: listingUrlCanonical,
          extractionMethod: "extract-bat-core",
          scraperVersion: EXTRACTOR_VERSION,
          confidenceScore: 0.9,
          validationStatus: "valid",
          rawExtractionData: {
            extractor: "extract-bat-core",
            listing_url: listingUrlCanonical,
            field: "drivetrain",
          },
        });
      }
    }

    mark("description_timeline");
    // Non-blocking MSRP enrichment for newly created vehicles
    if (vehicleId && createdIds.length > 0) {
      try {
        fetch(`${supabaseUrl}/functions/v1/enrich-msrp`, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${serviceRoleKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ vehicle_id: vehicleId }),
        }).catch((e) => console.warn(`[enrich-msrp] fire-and-forget failed: ${e?.message}`));
      } catch (_) { /* non-blocking */ }
    }

    console.log(`extract-bat-core timings ${listingUrlCanonical}: ${JSON.stringify({ ...timings, total_ms: Date.now() - phaseStart })}`);
    return new Response(
      JSON.stringify({
        success: true,
        description_receipt: descriptionReceipt,
        source: "Bring a Trailer",
        site_type: "bat",
        listing_url: listingUrlCanonical,
        vehicles_extracted: 1,
        vehicles_created: createdIds.length,
        vehicles_updated: updatedIds.length,
        created_vehicle_ids: createdIds,
        updated_vehicle_ids: updatedIds,
        vehicle_resolution: identityResolution.redirectedFrom ? {
          basis: 'exact_source_vin_over_native_inventory_locator',
          inventory_locator_id: identityResolution.redirectedFrom,
          inventory_locator_filed: boardRecordFiled,
          canonical_vehicle_id: vehicleId,
        } : null,
        issues: terminalCapture.status === "failed" || terminalCapture.status === "unavailable" ? ["terminal_evidence_" + terminalCapture.reason] : [],
        extraction_method: "direct_html_parsing_free_mode",
        timings: { ...timings, total_ms: Date.now() - phaseStart },
        snapshot: body.retain_terminal_evidence ? terminalCapture.status : "storage_body",
        terminal_capture: terminalCapture,
        auction: {
          record_parsed: auction.parsed,
          sold: saleNow,
          sale_price: saleNow ? essentials.sale_price : null,
          buyer: saleNow ? essentials.buyer_username : null,
          high_bid: essentials.high_bid,
          sold_after_reserve_not_met: auction.soldAfterReserveNotMet,
          bids: essentials.bid_count,
          unique_bidders: auction.parsed ? auction.uniqueBidders : null,
          comments: essentials.comment_count,
        },
        vin_rejected: vinRejected,
        sale_supersession: saleSupersession,
        end_event: endEvent,
        comments_written: commentsWritten,
        comments_write_error: commentsWriteError,
        bids_written: bidsWritten,
        timestamp: new Date().toISOString(),
      }),
      { headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (e: any) {
    const msg = e?.message ? String(e.message) : String(e);
    console.error("extract-bat-core error:", msg);
    return new Response(JSON.stringify({ success: false, error: msg }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
