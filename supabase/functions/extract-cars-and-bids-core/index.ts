/**
 * extract-cars-and-bids-core
 *
 * Precision extractor for Cars & Bids listings.
 *
 * Strategy:
 * 1. Check listing_page_snapshots cache first — zero API cost for previously fetched pages
 * 2. On cache miss, fetch via Firecrawl (C&B is a React SPA, requires JS rendering)
 * 3. Parse rendered HTML directly against known DOM structure — no LLM, no markdown parsing
 *
 * DOM map (live inspection 2026-02):
 * - ld+json Product schema: year, make, model, VIN, price, hero image (server-rendered for SEO)
 * - og:title / page <title>: mileage, transmission, VIN fallback
 * - dl > dt/dd pairs: Make, Model, Mileage, VIN, Engine, Transmission, Body Style,
 *                     Exterior Color, Interior Color, Location, Seller, Seller Type
 * - #auction-stats-meta / .bid-stats: bid count, end date, views
 * - .detail-* sections: Doug's Take (.dougs-take), Highlights, Equipment, etc.
 * - media.carsandbids.com CDN URLs: gallery images (width=2080 = full size)
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { normalizeListingUrlKey } from "../_shared/listingUrl.ts";
import { firecrawlScrape } from "../_shared/firecrawl.ts";
import { normalizeVehicleFields } from "../_shared/normalizeVehicle.ts";
import { qualityGate } from "../_shared/extractionQualityGate.ts";
import { parseLocation } from "../_shared/parseLocation.ts";
import { adPins } from "./classifiedAnchor.ts";
import { CabMatchConflict, inspectRepeatThread, proveCabRepeat, proveCabSeed, retainCabSeed, resolveCabMatch, verifyRepeatSeller } from "./repeatSale.ts";
import { pinnedCabClose } from "./pinnedClose.ts";
import { loadCabObservation, recordCabMileageClaim } from "./cabObservation.ts";
import { isServiceCaller, requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { recoverThread, type ThreadWriter } from "./retainedDiscussion.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { deletedTargetMessage, reportDeletedTarget, reportHeldVin, writeWithoutHeldVin } from "../_shared/vinHolder.ts";
import { batchFromTargets, discoverTargets, reviseCab, recaptureCab, sameLotEvent, auctionId } from "./targets.ts";
import { cabCapturePredatesResult, cabNoReserveBadge, cabLotPhotos, parseCabDepth } from "./cabPage.ts";
import { cabPrototype } from "./cabPrototype.ts";
import { cabMultiWordMake, cleanCabText, extractCabFacets } from "./cabFacets.ts";
import { mileageFromCabTitle, milesFromCabText } from "./titleMileage.ts";
import { cabHighlightsTitle } from "./highlightsTitle.ts";
import { recordSellerTypes, sellerTypeRow } from "../_shared/sellerType.ts";
import { type PinnedGallery, saveCabGallery } from "./cabGallery.ts";
import { cabThreadReceipt } from "./cabThread.ts";
import { fillOnlyIdentity, identityConflict, REVISION_DIFFERENT_CAR } from "../_shared/identityMatch.ts";
import { buildCabAuctionCommentRows, legacyCabCommentId, linkAuctionCommentIdentities } from "../_shared/batAuctionRecord.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

async function sha256Hex(text: string): Promise<string> {
  const data = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", data);
  const bytes = Array.from(new Uint8Array(digest));
  return bytes.map((b) => b.toString(16).padStart(2, "0")).join("");
}

function normalizeUrl(raw: string): string {
  try {
    const u = new URL(raw);
    u.hash = "";
    u.search = "";
    // Don't lowercase - C&B auction IDs are case-sensitive!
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
    // Don't lowercase - C&B auction IDs are case-sensitive!
    if (u.pathname.endsWith("/")) u.pathname = u.pathname.slice(0, -1);
    return u.toString();
  } catch {
    const base = String(raw || "").split("#")[0].split("?")[0];
    return base.endsWith("/") ? base.slice(0, -1) : base;
  }
}

interface CabExtractedData {
  vin: string | null;
  mileage: number | null;
  mileageText?: string; // the site's own words for it
  title: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  images: string[];
  engine: string | null;
  transmission: string | null;
  drivetrain: string | null;
  exteriorColor: string | null;
  interiorColor: string | null;
  location: string | null;
  currentBid: number | null;
  endDate: string | null;
  auctionStatus: string | null;
  sellerId: string | null;
  sellerName: string | null;
  sellerProfileUrl: string | null;
  description: string | null;
  lotNumber: string | null;
  bodyStyle: string | null;
  titleStatus: string | null;
  noReserve: boolean;
  viewCount: number | null;
  watchingCount: number | null;
  carfaxUrl: string | null;
  videoUrl: string | null;
  // Content sections
  dougsTake: string | null;
  highlights: string | null;
  equipment: string | null;
  modifications: string | null;
  knownFlaws: string | null;
  recentServiceHistory: string | null;
  otherItemsIncluded: string | null;
  ownershipHistory: string | null;
  sellerNotes: string | null;
  // Stats
  commentCount: number | null;
  bidCount: number | null;
  bidHistory: Array<{ id: string; bidder: string; amount: number; timeAgo: string | null }>;
}

/**
 * Parse C&B listing HTML directly against known DOM structure.
 * No LLM — reads rendered HTML using known selectors from live DOM inspection (2026-02).
 *
 * Data sources (in priority order):
 *   1. og:title → year, make, model, mileage
 *   2. dt/dd pairs → all vehicle facts (2 separate <dl> blocks on page)
 *   3. Auction stat elements (.bid-value, .views-icon, .watching-icon, etc.)
 *   4. Detail sections (.dougs-take, .detail-highlights, .detail-equipment,
 *      .detail-modifications, .detail-known_flaws, .detail-recent_service_history,
 *      .detail-other_items, .detail-ownership_history, .detail-seller_notes)
 *   5. CDN image URLs (media.carsandbids.com)
 *   6. Carfax link, video, No Reserve flag, bid history
 *
 * NOTE: ld+json is NOT present in Firecrawl-rendered HTML (C&B is a React SPA;
 * ld+json is only in pre-hydration server response). All data comes from rendered DOM.
 */
/** A live or ended C&B auction page carries .bid-stats or the .cnb-details blocks; the not-found shell carries neither. */
export function isGonePage(html: string): boolean {
  return html.length > 0 && !html.includes("bid-stats") && !html.includes("cnb-details");
}

function isCabThumbUrl(u: string): boolean {
  return /\/cdn-cgi\/image\/[^/]*(?:width=(?:80|148|160|320)[,/]|height=126[,/])/i.test(u);
}

function parseCabHtml(html: string, sourceUrl?: string): CabExtractedData {
  const result: CabExtractedData = {
    vin: null, mileage: null, title: null, year: null, make: null, model: null,
    images: [], engine: null, transmission: null, exteriorColor: null, interiorColor: null,
    location: null, currentBid: null, endDate: null, auctionStatus: null, sellerId: null,
    sellerName: null, description: null, lotNumber: null, bodyStyle: null,
    dougsTake: null, highlights: null, equipment: null, commentCount: null, bidCount: null,
    drivetrain: null, titleStatus: null, noReserve: false, viewCount: null, watchingCount: null,
    carfaxUrl: null, videoUrl: null, modifications: null, knownFlaws: null,
    recentServiceHistory: null, otherItemsIncluded: null, ownershipHistory: null, sellerNotes: null,
    sellerProfileUrl: null, bidHistory: [],
  };

  try {
    // Helper: strip <button> elements first, then all HTML tags
    const cleanDdText = (raw: string): string =>
      raw.replace(/<button[^>]*>[\s\S]*?<\/button>/gi, '')
         .replace(/<[^>]+>/g, ' ')
         .replace(/\s+/g, ' ')
         .trim();

    // 1. og:title — primary source for year/make/model + mileage
    // Format: "2016 Porsche Boxster Spyder - ~12,800 Miles, 6-Speed Manual, 3.8L Flat-6, Garnet Red Interior"
    const ogTitleMatch = html.match(/<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']+)["']/i) ||
                         html.match(/<meta[^>]*content=["']([^"']+)["'][^>]*property=["']og:title["']/i);
    if (ogTitleMatch) {
      const ogTitle = ogTitleMatch[1];
      const ymm = ogTitle.match(/^(\d{4})\s+(\S+)\s+([^-]+)/);
      if (ymm) {
        result.year = parseInt(ymm[1], 10);
        result.make = ymm[2].trim();
        result.model = ymm[3].trim();
      }
      result.mileage = mileageFromCabTitle(ogTitle); // speeds/mpg skipped (titleMileage.ts)
    }

    // h1 as title fallback
    const h1Match = html.match(/<h1[^>]*>([^<]+)<\/h1>/i);
    if (h1Match) {
      const h1Text = h1Match[1].trim();
      if (!result.year) {
        const ymm = h1Text.match(/^(\d{4})\s+(\S+)\s+(.+)$/);
        if (ymm) {
          result.year = parseInt(ymm[1], 10);
          result.make = ymm[2].trim();
          result.model = ymm[3].trim();
        }
      }
    }

    if (result.year && result.make && result.model) {
      result.title = `${result.year} ${result.make} ${result.model}`;
    }

    // 2. No Reserve flag
    result.noReserve = cabNoReserveBadge(html);

    // 3. dt/dd pairs — ALL vehicle facts
    // C&B has 2 <dl> blocks: quick-facts (Make/Model/Mileage/VIN/Title Status/Location/Seller)
    // and spec dl (Engine/Drivetrain/Transmission/Body Style/Exterior Color/Interior Color/Seller Type)
    // IMPORTANT: Model dd contains a <button>Save</button> — must strip buttons before reading
    for (const match of html.matchAll(/<dt[^>]*>([\s\S]*?)<\/dt>\s*<dd[^>]*>([\s\S]*?)<\/dd>/gi)) {
      const label = cleanDdText(match[1]).toLowerCase();
      const value = cleanDdText(match[2]);
      if (!value || !label) continue;
      switch (label) {
        case 'make': if (!result.make) result.make = value; break;
        case 'model': if (!result.model) result.model = value; break;
        case 'mileage': {
          result.mileageText = value;
          result.mileage ??= milesFromCabText(value);
          break;
        }
        case 'vin': if (!result.vin && value.length >= 11) result.vin = value.toUpperCase(); break;
        case 'title status': if (!result.titleStatus) result.titleStatus = value; break;
        case 'engine': if (!result.engine) result.engine = value; break;
        case 'drivetrain': if (!result.drivetrain) result.drivetrain = value; break;
        case 'transmission': if (!result.transmission) result.transmission = value; break;
        case 'body style': if (!result.bodyStyle) result.bodyStyle = value; break;
        case 'exterior color': if (!result.exteriorColor) result.exteriorColor = value; break;
        case 'interior color': if (!result.interiorColor) result.interiorColor = value; break;
        case 'location': if (!result.location) result.location = value; break;
        case 'seller': if (!result.sellerName) result.sellerName = value; break;
        case 'seller type': {
          if (!result.sellerId) {
            const lv = value.toLowerCase();
            if (lv.includes('dealer')) result.sellerId = 'dealer';
            else if (lv.includes('private')) result.sellerId = 'private';
          }
          break;
        }
      }
    }
    console.log(`✅ C&B [dt/dd]: mileage=${result.mileage}, vin=${result.vin}, engine=${result.engine}, trans=${result.transmission}, drivetrain=${result.drivetrain}, titleStatus=${result.titleStatus}`);

    // Keep the full label in the make before normalization and observation.
    const identity = cabMultiWordMake(html, result);
    if (identity) {
      result.make = identity.make;
      result.model = identity.model;
    }

    // Update title with corrected make/model from dt/dd
    if (result.year && result.make && result.model && !result.title) {
      result.title = `${result.year} ${result.make} ${result.model}`;
    }

    // 4. VIN from <title> tag ("VIN: XXXXXXXXXXXXXXXXX") and plain text fallbacks
    if (!result.vin) {
      const titleEl = html.match(/<title[^>]*>([^<]+)<\/title>/i);
      if (titleEl) {
        const v = titleEl[1].match(/VIN[:\s]+([A-HJ-NPR-Z0-9]{17})/i);
        if (v) result.vin = v[1].toUpperCase();
      }
    }
    if (!result.vin) {
      const vinPatterns = [
        /VIN[:\s]*([A-HJ-NPR-Z0-9]{17})/i,
        /"vehicleIdentificationNumber"\s*:\s*"([A-HJ-NPR-Z0-9]{17})"/i,
        /data-vin=["']([A-HJ-NPR-Z0-9]{17})["']/i,
      ];
      for (const p of vinPatterns) {
        const v = html.match(p);
        if (v) { result.vin = v[1].toUpperCase(); break; }
      }
    }

    // 5. Auction stats
    // The full page also contains prices and bid counts for other cars.
    // Read the subject's price, bid count and outcome together in parseCabDepth.

    // Comment count
    const commentCountMatch = html.match(/num-comments[\s\S]{0,300}?class=["'][^"']*value[^"']*["'][^>]*>\s*(\d+)/i);
    if (commentCountMatch) result.commentCount = parseInt(commentCountMatch[1], 10) || null;

    // Views count (.views-icon)
    const viewsMatch = html.match(/views-icon[\s\S]{0,300}?>([\d,]+)</i);
    if (viewsMatch) result.viewCount = parseInt(viewsMatch[1].replace(/,/g, ''), 10) || null;

    // Watching count (.watching-icon)
    const watchingMatch = html.match(/watching-icon[\s\S]{0,300}?>([\d,]+)</i);
    if (watchingMatch) result.watchingCount = parseInt(watchingMatch[1].replace(/,/g, ''), 10) || null;

    // End date
    const endDateMatch = html.match(/data-(?:countdown-date|end-date)=["']([^"']+)["']/i) ||
                         html.match(/"endDate"\s*:\s*"([^"]+)"/i);
    if (endDateMatch) {
      try {
        const d = new Date(endDateMatch[1]);
        if (!isNaN(d.getTime())) result.endDate = d.toISOString();
      } catch { /* ignore */ }
    }

    // 6. Detail sections — all known C&B section types
    const sectionDefs: Array<[keyof CabExtractedData, string]> = [
      ['dougsTake', 'dougs-take'],
      ['highlights', 'detail-highlights'],
      ['equipment', 'detail-equipment'],
      ['modifications', 'detail-modifications'],
      ['knownFlaws', 'detail-known_flaws'],
      ['recentServiceHistory', 'detail-recent_service_history'],
      ['otherItemsIncluded', 'detail-other_items'],
      ['ownershipHistory', 'detail-ownership_history'],
      ['sellerNotes', 'detail-seller_notes'],
    ];
    for (const [field, cls] of sectionDefs) {
      // Match outer class div, then find inner .detail-body, capture until </div>
      const clsRe = new RegExp(
        `class=["'][^"']*${cls}[^"']*["'][\\s\\S]{0,3000}?class=["'][^"']*detail-body[^"']*["'][^>]*>([\\s\\S]*?)<\\/div>`,
        'i'
      );
      const m = html.match(clsRe);
      if (m) {
        const text = m[1].replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();
        if (text) (result as any)[field] = text.slice(0, 10000);
      }
    }

    // 7. Carfax URL
    const carfaxMatch = html.match(/href=["'](https:\/\/www\.carfax\.com[^"']+)["'][^>]*class=["'][^"']*carfax/i) ||
                        html.match(/class=["'][^"']*carfax[^"']*["'][^>]*href=["'](https:\/\/www\.carfax\.com[^"']+)["']/i) ||
                        html.match(/href=["'](https:\/\/www\.carfax\.com\/[^"']+)["']/i);
    if (carfaxMatch) result.carfaxUrl = carfaxMatch[1];

    // 8. Video URL (Cloudflare Stream)
    const videoMatch = html.match(/customer-[a-z0-9]+\.cloudflarestream\.com\/([a-f0-9]{32})\/thumbnails/i);
    if (videoMatch) {
      result.videoUrl = `https://customer-${html.match(/customer-([a-z0-9]+)\.cloudflarestream/)![1]}.cloudflarestream.com/${videoMatch[1]}/`;
    }

    // 9. Seller profile URL
    const sellerProfileMatch = html.match(/class=["'][^"']*seller[^"']*["'][^>]*>[\s\S]{0,500}?href=["'](\/user\/[^"']+)["']/i);
    if (sellerProfileMatch) result.sellerProfileUrl = `https://carsandbids.com${sellerProfileMatch[1]}`;

    // 10. Bid history — rendered in DOM (up to N bids per page)
    const bidItems = html.matchAll(/<li[^>]*data-id=["']([^"']+)["'][^>]*class=["'][^"']*\bbid\b[^"']*["'][^>]*>([\s\S]*?)<\/li>/gi);
    for (const m of bidItems) {
      const bidHtml = m[2];
      const bidderMatch = bidHtml.match(/usericon[^>]*title=["']([^"']+)["']/i);
      const amountMatch = bidHtml.match(/bid-value[^>]*>\s*\$?([\d,]+)/i);
      const timeMatch = bidHtml.match(/data-full=["']([^"']+)["']/i);
      if (bidderMatch && amountMatch) {
        result.bidHistory.push({
          id: m[1],
          bidder: bidderMatch[1],
          amount: parseInt(amountMatch[1].replace(/,/g, ''), 10),
          timeAgo: timeMatch?.[1] || null,
        });
      }
    }
    if (result.bidHistory.length > 0) console.log(`✅ C&B [bids]: ${result.bidHistory.length} bids extracted`);

    // 11. Gallery images — the lot's own only: its gallery and photos sharing the gallery's photo-set id. The 768 and
    // 356x260 renders elsewhere on the page are cards linking to other auctions; small thumbnails are skipped too.
    const pageLotId = (sourceUrl || '').match(/\/auctions\/([A-Za-z0-9]+)/i)?.[1] ?? null;
    result.images = cabLotPhotos(html, pageLotId).filter((u) => !isCabThumbUrl(u));
    // og:image as primary if gallery is empty
    if (result.images.length === 0) {
      const ogImg = html.match(/<meta[^>]*property=["']og:image["'][^>]*content=["']([^"']+)["']/i) ||
                    html.match(/<meta[^>]*content=["']([^"']+)["'][^>]*property=["']og:image["']/i);
      if (ogImg && ogImg[1].includes('carsandbids')) result.images.push(ogImg[1]);
    }
    console.log(`✅ C&B [images]: ${result.images.length} found`);

    // 12. Lot number from URL
    const lotSource = sourceUrl || '';
    const lotMatch = lotSource.match(/\/auctions\/([A-Za-z0-9]+)/i) ||
                     html.match(/carsandbids\.com\/auctions\/([A-Za-z0-9]+)/i);
    if (lotMatch) result.lotNumber = lotMatch[1];

    // 13. og:description as description
    const ogDescMatch = html.match(/<meta[^>]*(?:property|name)=["'](?:og:)?description["'][^>]*content=["']([^"']+)["']/i);
    if (ogDescMatch) result.description = ogDescMatch[1];

  } catch (e) {
    console.error('⚠️ C&B: Error parsing HTML:', e);
  }

  return result;
}

/**
 * Log extraction attempt to scraping_health for self-healing feedback loop
 */
async function logScrapingHealth(args: {
  supabase: any;
  url: string;
  success: boolean;
  statusCode?: number | null;
  errorMessage?: string | null;
  errorType?: string | null;
  responseTimeMs?: number;
  dataExtracted?: Record<string, any>;
  imagesFound?: number;
  hasPrice?: boolean;
}): Promise<void> {
  try {
    const { supabase, url, success, statusCode, errorMessage, errorType, responseTimeMs, dataExtracted, imagesFound, hasPrice } = args;

    await supabase.from('scraping_health').insert({
      source: 'carsandbids',
      url,
      success,
      status_code: statusCode || null,
      error_message: errorMessage || null,
      error_type: errorType || null,
      response_time_ms: responseTimeMs || null,
      data_extracted: dataExtracted || null,
      images_found: imagesFound || 0,
      has_price: hasPrice || false,
      function_name: 'extract-cars-and-bids-core',
    });
    console.log(`✅ C&B: Logged health status (success=${success})`);
  } catch (e: any) {
    console.warn(`⚠️ C&B: Failed to log scraping health: ${e?.message}`);
  }
}

async function trySaveHtmlSnapshot(args: {
  supabase: any;
  listingUrl: string;
  httpStatus: number | null;
  success: boolean;
  errorMessage: string | null;
  html: string | null;
  metadata?: Record<string, unknown>;
}): Promise<string | null> {
  const { supabase, listingUrl, httpStatus, success, errorMessage, html, metadata } = args;
  try {
    const htmlText = html ?? null;
    const htmlSha = htmlText ? await sha256Hex(htmlText) : null;
    const contentLength = htmlText ? htmlText.length : 0;
    // Extract markdown from metadata if provided (stored as dedicated column, not in jsonb)
    const { markdown: mdText, ...restMeta } = (metadata || {}) as Record<string, unknown>;

    const payload: any = {
      platform: "carsandbids",
      listing_url: listingUrl,
      fetched_at: new Date().toISOString(),
      fetch_method: "firecrawl",
      http_status: httpStatus,
      success,
      error_message: errorMessage,
      html: htmlText,
      html_sha256: htmlSha,
      content_length: contentLength,
      markdown: mdText || null,
      ...(restMeta),
    };

    // Use insert (not upsert) - constraint name differs from expected
    const { data, error } = await supabase
      .from("listing_page_snapshots")
      .insert(payload).select("id,listing_url,html_sha256").single();
    if (!error && success && data?.listing_url === listingUrl && data.html_sha256 === htmlSha) return data.id;

    if (error) {
      // Ignore duplicate key errors (just means we already have a snapshot)
      if (!error.message?.includes('duplicate key')) {
        console.warn(`⚠️ C&B: Failed to save snapshot: ${error.message}`);
      }
    }
  } catch (e: any) {
    console.warn(`⚠️ C&B: Snapshot save failed: ${e?.message}`);
  }
  return null;
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  try {
    const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
    const serviceRoleKey = (projectSecretKey() ?? "").trim();
    const firecrawlApiKey = (Deno.env.get("FIRECRAWL_API_KEY") ?? "").trim();

    if (!supabaseUrl) throw new Error("Missing SUPABASE_URL");
    if (!serviceRoleKey) throw new Error("Missing SUPABASE_SERVICE_ROLE_KEY");
    if (!firecrawlApiKey) throw new Error("Missing FIRECRAWL_API_KEY");

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      global: { headers: { "X-Nuke-Writer": "extract-cars-and-bids-core" } },
    });

    // The full extractor and retained discussion recovery share one native-ID writer.
    const writeThread: ThreadWriter = async (vehicleId, eventId, listingUrlCanonical, endAt, comments, retained) => {
      let commentsWritten = 0;
      const rows = await buildCabAuctionCommentRows({
        comments, listingUrlNorm: listingUrlCanonical, vehicleId, auctionEventId: eventId,
        endAt: endAt && !Number.isNaN(endAt.getTime()) ? endAt : null,
      });
      const { data: have, error: haveError } = await supabase.from("auction_comments")
        .select("source_comment_id,content_hash").eq("vehicle_id", vehicleId).eq("platform", "cars_and_bids").limit(5000);
      if (haveError) throw new Error(`Comment replay lookup failed: ${haveError.message}`);
      const haveIds = new Set((have ?? []).map((x: any) => x.source_comment_id ?? legacyCabCommentId(x.content_hash)).filter(Boolean));
      const fresh = rows.filter((r) => !haveIds.has(r.source_comment_id) && !retained?.has(r.source_comment_id ?? ""));
      const linked = await linkAuctionCommentIdentities(fresh, {
        async find(handles) {
          const { data, error } = await supabase.from("external_identities")
            .select("id,handle").eq("platform", "cars_and_bids").in("handle", handles);
          if (error) throw new Error(`Comment identity lookup failed: ${error.message}`);
          return data ?? [];
        },
        async insertMissing(identities) {
          const { error } = await supabase.from("external_identities")
            .upsert(identities, { onConflict: "platform,handle", ignoreDuplicates: true });
          if (error) throw new Error(`Comment identity insert failed: ${error.message}`);
        },
      }, "cars_and_bids");
      // A filtered or newly expanded view cannot establish an absolute position
      // in the original discussion. Keep the native timestamps and IDs.
      const inserts = linked.map(r => ({ ...r, sequence_number: retained ? null : r.sequence_number }));
      for (let k = 0; k < inserts.length; k += 200) {
        const { data: inserted, error: cErr } = await supabase.from("auction_comments")
          .upsert(inserts.slice(k, k + 200), { onConflict: "vehicle_id,content_hash", ignoreDuplicates: true }).select("id");
        if (cErr) throw new Error(`auction_comments upsert failed: ${cErr.message}`);
        commentsWritten += inserted?.length ?? 0;
      }
      const thread = await cabThreadReceipt(supabase, eventId, vehicleId, comments);
      return { commentsWritten, thread };
    };

    const body = await req.json().catch(() => ({}));
    const seeded = body?.action === "close_retained_seed";
    if (seeded || body?.seed_pin !== undefined) {
      if (!await isServiceCaller(req)) return new Response("Forbidden", { status: 403, headers: corsHeaders });
      const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/;
      if (!seeded || !body.seed_pin || body.repeat_pin !== undefined || body.retained_only !== true ||
          body.require_ended !== true || body.recapture || !uuid.test(body.vehicle_id) ||
          !uuid.test(body.seed_pin.event_id) || !uuid.test(body.retained_snapshot_id) ||
          !/^[a-f0-9]{64}$/.test(body.seed_pin.html_sha256)) throw new CabMatchConflict("Invalid C&B backfill pin");
    }
    if (body?.action === "recover_retained_thread") {
      if (!await isServiceCaller(req)) return new Response("Forbidden", { status: 403, headers: corsHeaders });
      try {
        const run = await recoverThread(supabase, body, writeThread);
        return new Response(JSON.stringify(run), {
          status: run.success ? 200 : 409, headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      } catch (error) {
        const message = error instanceof Error && error.message.startsWith("C&B thread refused:")
          ? error.message : "C&B thread recovery failed";
        return new Response(JSON.stringify({ success: false, error: message }), {
          status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }
    }
    if (body?.action === "batch_from_targets" || body?.action === "batch_all_ended") {
      const run = await batchFromTargets(supabase, supabaseUrl, serviceRoleKey, firecrawlApiKey, body);
      return new Response(JSON.stringify(run), {
        status: run.success ? 200 : 503, headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    if (body?.action === "mark_gone") {
      // One-off repair for 2026-10-15: the extractor wrote auction_events outcome 'live' from C&B's not-found shell. A lot with a
      // live row, no end moment and no bids is not a live auction; set it to 'pending' (no result known) and say why in raw_data.
      const urls: string[] = (Array.isArray(body.urls) ? body.urls : []).filter((u: unknown) => typeof u === "string").slice(0, 100);
      const { data: fixed, error: fixErr } = await supabase.from("auction_events")
        .update({ outcome: "pending", raw_data: { page: "gone", note: "C&B not-found shell read as a live auction on 2026-10-15; no result is known", corrected_at: new Date().toISOString() } })
        .eq("source", "cars_and_bids").in("source_url", urls).eq("outcome", "live").is("auction_end_date", null).is("total_bids", null).select("id");
      return new Response(JSON.stringify({ success: !fixErr, error: fixErr?.message ?? null, corrected: fixed?.length ?? 0 }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    if (body?.action === "revise") {
      return new Response(JSON.stringify(await reviseCab(supabase, supabaseUrl, serviceRoleKey, body)), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    if (body?.action === "recapture") {
      return new Response(JSON.stringify(await recaptureCab(supabase, supabaseUrl, serviceRoleKey, firecrawlApiKey, body)), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    if (body?.action === "discover_targets") {
      return new Response(JSON.stringify(await discoverTargets(supabase, firecrawlApiKey)), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    const inputUrl = String(body?.url || body?.listing_url || body?.auction_url || "").trim();
    const providedVehicleId = body?.vehicle_id ? String(body.vehicle_id) : null;

    if (!inputUrl || !inputUrl.includes("carsandbids.com")) {
      return new Response(JSON.stringify({ error: "Invalid Cars & Bids URL" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const listingUrlNorm = normalizeUrl(inputUrl);
    const listingUrlCanonical = canonicalUrl(inputUrl);

    console.log(`extract-cars-and-bids-core: Processing ${listingUrlCanonical}`);

    const pin = body?.repeat_pin;
    const pinnedPrior = pin?.prior_snapshot_id !== undefined || pin?.prior_html_sha256 !== undefined;
    const counterpart = pin?.counterpart_snapshot_id !== undefined || pin?.counterpart_html_sha256 !== undefined;
    const classified = pin?.classifieds !== undefined;
    if ((pinnedPrior || counterpart || classified) && !await isServiceCaller(req)) return new Response("Forbidden", { status: 403, headers: corsHeaders });
    if (pin !== undefined && (!pin || body.retained_only !== true || body.require_ended !== true || body.recapture ||
        !pin.snapshot_id || pin.snapshot_id !== body.retained_snapshot_id || !pin.vehicle_id ||
        (classified && (pinnedPrior || counterpart || !adPins(pin.classifieds))) ||
        (counterpart && (pinnedPrior || !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(pin.counterpart_snapshot_id) ||
          !/^[a-f0-9]{64}$/.test(pin.counterpart_html_sha256))) ||
        (pinnedPrior && (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(pin.prior_snapshot_id) ||
          !/^[a-f0-9]{64}$/.test(pin.prior_html_sha256))) ||
        !/^[a-f0-9]{64}$/.test(pin.html_sha256))) throw new CabMatchConflict("Invalid C&B repeat pin");

    // Cache-first: check listing_page_snapshots before calling Firecrawl
    // Historical auction pages are immutable once ended — no TTL needed.
    // Use any existing snapshot (no age filter) to avoid re-fetching stripped ended-auction pages.
    let cacheRead = supabase.from("listing_page_snapshots")
      .select("id, html, markdown, fetched_at, html_sha256, listing_url, platform, fetch_method, http_status").eq("success", true);
    cacheRead = body?.retained_snapshot_id
      ? cacheRead.eq("id", body.retained_snapshot_id).in("listing_url", [listingUrlCanonical, listingUrlNorm])
      : cacheRead.eq("listing_url", listingUrlNorm);
    const { data: cachedSnapshot, error: cacheError } = await cacheRead.order("fetched_at", { ascending: false }).limit(1).maybeSingle();
    if (seeded && (cacheError || !cachedSnapshot?.html || cachedSnapshot.id !== body.retained_snapshot_id ||
        body.seed_pin.html_sha256 !== cachedSnapshot.html_sha256 ||
        cachedSnapshot.html_sha256 !== await sha256Hex(cachedSnapshot.html))) {
      throw new CabMatchConflict("Missing or altered C&B backfill capture");
    }
    if (pin && cacheError) throw Error("Cannot verify C&B repeat capture");
    if (pin && (!cachedSnapshot?.html || pin.snapshot_id !== cachedSnapshot.id ||
        pin.html_sha256 !== cachedSnapshot.html_sha256 || pin.html_sha256 !== await sha256Hex(cachedSnapshot.html))) {
      throw new CabMatchConflict("Missing or altered C&B repeat capture");
    }

    // The page's mileage figure and its qualifier only, from the named retained page: the car, its events and its photos are not touched.
    if (body?.claim_only === true) {
      if (!await isServiceCaller(req)) return new Response("Forbidden", { status: 403, headers: corsHeaders });
      if (!providedVehicleId || !body.retained_snapshot_id || cacheError || !cachedSnapshot?.html ||
          cachedSnapshot.html_sha256 !== await sha256Hex(cachedSnapshot.html)) throw new CabMatchConflict("Missing or altered C&B claim capture");
      const page = parseCabHtml(cachedSnapshot.html, listingUrlCanonical);
      const match = await resolveCabMatch(supabase, listingUrlCanonical, page.vin, providedVehicleId);
      if (match.deleted || match.vinOnly || match.vehicleId !== providedVehicleId) throw new CabMatchConflict("C&B claim page belongs to another car");
      const recorded = await recordCabMileageClaim(supabase, {
        vehicleId: providedVehicleId, listingUrl: listingUrlCanonical, listingId: page.lotNumber,
        capturedAt: cachedSnapshot.fetched_at, snapshotId: cachedSnapshot.id, mileageText: page.mileageText,
      });
      return new Response(JSON.stringify({ success: true, claim_only: true, vehicle_id: providedVehicleId, ...recorded }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    let html: string;
    let markdown: string = '';
    let httpStatus: number | null;
    let responseTimeMs: number;
    let fromCache = false;

    let newSnapshotId: string | null = null;
    let insertedSnapshotId: string | null = null;
    if (cachedSnapshot?.html && body?.recapture !== true) {
      html = cachedSnapshot.html;
      markdown = cachedSnapshot.markdown || '';
      httpStatus = 200;
      responseTimeMs = 0;
      fromCache = true;
      newSnapshotId = cachedSnapshot.id;
      console.log(`✅ C&B: Cache hit — using snapshot from ${cachedSnapshot.fetched_at} (${html.length} chars, markdown: ${markdown.length} chars)`);
    } else if (body?.retained_only === true) {
      // reparse_retained: never fetch (a fetch here costs a Firecrawl credit).
      return new Response(JSON.stringify({ success: false, error: "no_retained_capture" }), { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    } else if (typeof body?.html === "string" && body.html.length > 1000) {
      // Page already fetched by this function's batch_from_targets (one Firecrawl credit, no actions): archive and parse it.
      html = body.html;
      markdown = typeof body.markdown === "string" ? body.markdown : "";
      httpStatus = 200;
      responseTimeMs = 0;
      const goneOnArrival = isGonePage(html);
      insertedSnapshotId = await trySaveHtmlSnapshot({ supabase, listingUrl: listingUrlNorm, httpStatus, success: !goneOnArrival, errorMessage: goneOnArrival ? "page gone: no auction DOM (C&B serves its not-found shell with HTTP 200)" : null, html, metadata: { markdown } });
      if (insertedSnapshotId) newSnapshotId = insertedSnapshotId;
      else if (!goneOnArrival) {
        const { data: snapRow } = await supabase.from("listing_page_snapshots").select("id")
          .eq("listing_url", listingUrlNorm).eq("success", true).eq("html_sha256", await sha256Hex(html))
          .order("fetched_at", { ascending: false }).limit(1).maybeSingle();
        newSnapshotId = snapRow?.id ?? null;
        if (body.require_ended && !newSnapshotId) throw new Error("Missing matching Cars & Bids snapshot");
      }
    } else {
      // Cache miss — fetch via Firecrawl (C&B is a React SPA, blocks direct fetch)
      const scrapeStart = Date.now();
      const firecrawlResult = await firecrawlScrape(
        {
          url: listingUrlNorm,
          formats: ['html', 'markdown'],  // Both — same credit cost, markdown stored in cache for detail sections
          onlyMainContent: false,
          waitFor: 3000,
          actions: [
            { type: 'scroll', direction: 'down', pixels: 2000 },
            { type: 'wait', milliseconds: 1500 },
          ],
          headers: {
            'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
            'Accept-Language': 'en-US,en;q=0.9',
          },
        },
        {
          apiKey: firecrawlApiKey,
          freshV2: true,
          timeoutMs: 30000,
          maxAttempts: 2,  // Retry once on transient failure (was 1, too fragile)
        }
      );

      html = firecrawlResult.data?.html || '';
      markdown = firecrawlResult.data?.markdown || '';
      httpStatus = firecrawlResult.httpStatus;
      responseTimeMs = Date.now() - scrapeStart;

      if (!html || html.length < 1000) {
        await trySaveHtmlSnapshot({
          supabase,
          listingUrl: listingUrlNorm,
          httpStatus,
          success: false,
          errorMessage: firecrawlResult.error || "Firecrawl returned insufficient HTML",
          html: html || null,
        });
        await logScrapingHealth({
          supabase,
          url: listingUrlCanonical,
          success: false,
          statusCode: httpStatus,
          errorMessage: firecrawlResult.error || `Insufficient HTML (${html?.length || 0} chars)`,
          errorType: 'parse_error',
          responseTimeMs,
        });
        throw new Error(firecrawlResult.error || `Firecrawl returned insufficient HTML (${html?.length || 0} chars)`);
      }

      console.log(`✅ C&B: Firecrawl returned ${html.length} chars HTML + ${markdown.length} chars markdown — saving to cache`);

      // Save both HTML and markdown to cache — zero-cost future extractions
      await trySaveHtmlSnapshot({
        supabase,
        listingUrl: listingUrlNorm,
        httpStatus,
        success: true,
        errorMessage: null,
        html,
        metadata: { markdown },
      });
    }

    // C&B answers a removed auction with its not-found shell and HTTP 200: no bid stats, no detail blocks. That is not a result
    // (reading it as an active auction stamped 'active'/'live' on 70 ended lots, 2026-10-15). Record it and write nothing.
    if (isGonePage(html)) {
      await supabase.rpc("record_revision_item", {
        p_url: listingUrlCanonical, p_missing: ["result"], p_reason: "not_found", p_next_action: "none", p_raised_by: "extract-cars-and-bids-core",
        p_snapshot_id: newSnapshotId, p_detail: { page: "gone", html_length: html.length }, p_vehicle_id: providedVehicleId,
      });
      return new Response(JSON.stringify({ success: false, error: "page_gone", snapshot_id: newSnapshotId }), { status: 410, headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }
    // Parse HTML directly — no LLM, no markdown, no API cost
    const extracted = parseCabHtml(html, listingUrlCanonical);
    // Depth pass over the same retained capture: full description, comment/bid stream, seller/buyer, end moment, outcome, gallery.
    const depth = parseCabDepth(html, cachedSnapshot?.fetched_at ? new Date(cachedSnapshot.fetched_at) : new Date(), extracted.lotNumber);
    if (depth.seller) { extracted.sellerName = depth.seller.name; extracted.sellerProfileUrl = depth.seller.profileUrl; }
    if (depth.endedAt || depth.outcome !== "active") extracted.endDate = depth.endedAt;
    if (depth.outcome === "unknown" || (body.require_ended && depth.outcome === "active")) {
      return new Response(JSON.stringify({ success: false, error: "no_ended_outcome", snapshot_id: newSnapshotId }), {
        status: 422, headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    extracted.auctionStatus = depth.outcome;
    // The full page also advertises other no-reserve cars. The result on
    // this lot overrides any incidental no-reserve text elsewhere.
    if (depth.outcome === "reserve_not_met") extracted.noReserve = false;
    extracted.currentBid = depth.amount;
    const laterSale = depth.postAuctionSale ? { post_auction_sale: depth.postAuctionSale } : {};
    extracted.bidCount = depth.bidCount;
    if (depth.commentCount != null) extracted.commentCount = depth.commentCount;
    if (depth.viewCount != null) extracted.viewCount = depth.viewCount;
    if (depth.watchingCount != null) extracted.watchingCount = depth.watchingCount;
    const sec = (k: string) => depth.sections.find((x) => x.key === k)?.text ?? null;
    extracted.dougsTake = sec("dougs-take") ?? extracted.dougsTake;
    extracted.highlights = sec("highlights") ?? extracted.highlights;
    extracted.equipment = sec("equipment") ?? extracted.equipment;
    extracted.modifications = sec("modifications") ?? extracted.modifications;
    extracted.knownFlaws = sec("known_flaws") ?? extracted.knownFlaws;
    extracted.recentServiceHistory = sec("recent_service_history") ?? extracted.recentServiceHistory;
    extracted.otherItemsIncluded = sec("other_items") ?? extracted.otherItemsIncluded;
    extracted.ownershipHistory = sec("ownership_history") ?? extracted.ownershipHistory;
    extracted.sellerNotes = sec("seller_notes") ?? extracted.sellerNotes;
    extracted.bidHistory = depth.comments.filter((c) => c.bidAmount).map((c) => ({ id: c.id, bidder: c.author, amount: c.bidAmount!, timeAgo: c.postedAt }));
    if (depth.photos.length) extracted.images = depth.photos;
    else extracted.images = extracted.images.filter((u) => /og-image|\/photos\//.test(u)).slice(0, 1);
    console.log(`✅ C&B: Parsed from ${fromCache ? 'cache' : 'live fetch'}`);

    // Check if we got minimum required data (year/make/model)
    if (!extracted.year || !extracted.make || !extracted.model) {
      console.warn('⚠️ C&B: Could not extract year/make/model');
      // Try to parse from URL as fallback
      const urlMatch = listingUrlCanonical.match(/\/(\d{4})-([^/]+)$/i);
      if (urlMatch) {
        extracted.year = parseInt(urlMatch[1], 10);
        const slugParts = urlMatch[2].split('-');
        if (slugParts.length >= 2) {
          extracted.make = slugParts[0].charAt(0).toUpperCase() + slugParts[0].slice(1);
          extracted.model = slugParts.slice(1).join(' ');
        }
      }
    }

    // Named builds with a yearless heading. Only the pinned close path
    // verifies the retained digest and the subject's exact VIN before intake.
    if (!extracted.year && providedVehicleId && body.retained_only === true && body.require_ended === true &&
        fromCache && cachedSnapshot?.id && cachedSnapshot.id === body.retained_snapshot_id && depth.outcome === "reserve_not_met") {
      const named = cabHighlightsTitle(html, extracted, listingUrlCanonical, cachedSnapshot.fetched_at, depth.endedAt);
      if (named) Object.assign(extracted, named);
    }

    // Only the service-pinned close of a matching blank seed may keep
    // a manufacturer prototype's year unknown. Never use its donor year.
    const prototype = seeded && extracted.year === null ? cabPrototype(html, depth) : null;
    if (prototype) extracted.title = prototype.title;
    if ((!extracted.year && !prototype) || !extracted.make) {
      // Log failure to scraping_health
      await logScrapingHealth({
        supabase,
        url: listingUrlCanonical,
        success: false,
        statusCode: httpStatus,
        errorMessage: 'Could not extract vehicle identity (year/make/model)',
        errorType: 'parse_error',
        responseTimeMs,
      });
      return new Response(JSON.stringify({
        success: false,
        error: "Could not extract vehicle identity (year/make/model)",
        listing_url: listingUrlCanonical,
        html_length: html.length,
      }), {
        status: 422,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    console.log(`✅ C&B: Extracted - Year: ${extracted.year}, Make: ${extracted.make}, Model: ${extracted.model}, VIN: ${extracted.vin || 'N/A'}, Mileage: ${extracted.mileage || 'N/A'}`);

    // Canonical organization ID for Cars & Bids (from organizations table)
    const CARS_AND_BIDS_ORG_ID = "4dac1878-b3fc-424c-9e92-3cf552f1e053";

    // Normalize make/model/transmission before insert
    const norm = normalizeVehicleFields(extracted);
    if (norm.make) extracted.make = norm.make;
    if (norm.model) extracted.model = norm.model;
    if (norm.transmission) extracted.transmission = norm.transmission;

    const cleanTitle = cleanCabText(extracted.title);
    if (cleanTitle) extracted.title = cleanTitle;

    const facets = extractCabFacets({
      year: extracted.year,
      make: extracted.make,
      model: extracted.model,
      title: extracted.title,
      highlights: [extracted.highlights, extracted.equipment, extracted.dougsTake].filter(Boolean).join(" "),
      existingBodyStyle: extracted.bodyStyle,
    });
    if (facets.normalizedModel) extracted.model = facets.normalizedModel;

    const parsedLoc = parseLocation(extracted.location);
    const isSold = extracted.auctionStatus === 'sold';
    const isEndedUnsold = extracted.auctionStatus === 'reserve_not_met';
    const cancelled = depth.outcome === 'cancelled';
    const saleDateIso = isSold && extracted.endDate ? extracted.endDate.slice(0, 10) : null;

    // Prepare vehicle data (use actual column names from vehicles table)
    const vehicleData: Record<string, any> = {
      year: extracted.year,
      make: extracted.make,
      model: extracted.model,
      title: extracted.title,
      listing_title: extracted.title,
      series: facets.series,
      trim: facets.trim,
      vin: extracted.vin,
      mileage: extracted.mileage,
      color: extracted.exteriorColor,
      interior_color: extracted.interiorColor,
      engine_type: extracted.engine,
      transmission: extracted.transmission,
      drivetrain: extracted.drivetrain,
      body_style: facets.body_style ?? extracted.bodyStyle,
      title_status: extracted.titleStatus,
      // Set primary image from extracted gallery
      primary_image_url:
        extracted.images.find((u) => /width=2080[,/]/i.test(u)) ||
        extracted.images.find((u) => !isCabThumbUrl(u)) ||
        null,
      // Rich description: all content sections combined
      description: [extracted.description, depth.fullDescription].filter(Boolean).join('\n\n') || null,
      // The profile reader serves these root columns; metadata alone is not visible there.
      highlights: extracted.highlights,
      equipment: extracted.equipment,
      modifications: extracted.modifications,
      known_flaws: extracted.knownFlaws,
      recent_service_history: extracted.recentServiceHistory,
      listing_location: parsedLoc.clean,
      listing_location_raw: parsedLoc.raw,
      listing_location_source: 'carsandbids',
      listing_location_confidence: parsedLoc.confidence,
      listing_location_observed_at: new Date().toISOString(),
      // sale_price = final sale amount; high_bid = bid that didn't result in sale
      // C&B: 'sold' = auction ended + reserve met, 'reserve_not_met' = ended without sale
      sale_price: isSold ? extracted.currentBid : null,
      sold_price: isSold ? extracted.currentBid : null,
      winning_bid: isSold ? extracted.currentBid : null,
      high_bid: !isSold ? extracted.currentBid : null,
      sale_date: saleDateIso,
      auction_end_date: extracted.endDate,
      // Sale rule (lock 1, 2026-09-27): the status travels with the price (nulls are stripped below).
      sale_status: isSold ? 'sold' : isEndedUnsold ? 'not_sold' : cancelled ? 'ended' :
        depth.outcome === 'active' ? 'auction_live' : null,
      auction_outcome: isSold ? 'sold' : (isEndedUnsold ? 'reserve_not_met' : null),
      auction_status: isSold ? 'sold' : (depth.outcome === 'active' ? 'active' : 'ended'),
      reserve_status: extracted.noReserve ? 'no_reserve' : (isSold ? 'reserve_met' : (isEndedUnsold ? 'reserve_not_met' : null)),
      bid_count: extracted.bidCount,
      listing_url: listingUrlCanonical,
      discovery_url: listingUrlCanonical,
      discovery_source: "carsandbids",
      listing_source: "extract-cars-and-bids-core",
      auction_source: "cars_and_bids",
      canonical_platform: "cars-and-bids",
      platform_source: "cars-and-bids",
      source: "cars-and-bids",
      is_public: true,
      status: "active",
      // Full C&B metadata — everything we extracted, structured
      import_metadata: {
        platform: "carsandbids",
        auction_status: extracted.auctionStatus,
        ...laterSale,
        no_reserve: extracted.noReserve,
        lot_number: extracted.lotNumber,
        mileage_text: extracted.mileageText,
        // Content sections
        dougs_take: extracted.dougsTake,
        highlights: extracted.highlights,
        equipment: extracted.equipment,
        modifications: extracted.modifications,
        known_flaws: extracted.knownFlaws,
        recent_service_history: extracted.recentServiceHistory,
        other_items_included: extracted.otherItemsIncluded,
        ownership_history: extracted.ownershipHistory,
        seller_notes: extracted.sellerNotes,
        // Stats
        comment_count: extracted.commentCount,
        bid_count: extracted.bidCount,
        view_count: extracted.viewCount,
        watching_count: extracted.watchingCount,
        // Links
        carfax_url: extracted.carfaxUrl,
        video_url: extracted.videoUrl,
        seller_profile_url: extracted.sellerProfileUrl,
        // Bid history
        bid_history: extracted.bidHistory.length > 0 ? extracted.bidHistory : null,
        extracted_at: new Date().toISOString(),
        from_cache: fromCache,
      },
    };

    // Clean null values
    Object.keys(vehicleData).forEach(key => {
      if (vehicleData[key] === null || vehicleData[key] === undefined) {
        delete vehicleData[key];
      }
    });

    // Quality gate: validate extraction before writing to vehicles
    const gateResult = qualityGate(vehicleData, { source: 'carsandbids', sourceType: 'auction' });
    if (gateResult.action === 'reject') {
      console.warn(`[quality-gate] REJECTED C&B vehicle (score=${gateResult.score}): ${gateResult.issues.join(', ')}`);
      return new Response(JSON.stringify({
        success: false,
        error: 'Quality gate rejected extraction',
        quality_score: gateResult.score,
        quality_issues: gateResult.issues,
        url: listingUrlCanonical,
      }), {
        status: 422,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    // Apply cleaned data from quality gate (HTML stripped, fields normalized)
    Object.assign(vehicleData, gateResult.cleaned);
    if (gateResult.action === 'flag_for_review') {
      vehicleData.needs_review = true;
      vehicleData.quality_issues = gateResult.issues;
    }

    const { vehicleId: matchedId, vinOnly, deleted } = await resolveCabMatch(supabase, listingUrlCanonical, extracted.vin, providedVehicleId);
    if (deleted) {
      await reportDeletedTarget(supabase, { url: listingUrlCanonical, raised_by: "extract-cars-and-bids-core", vehicle_id: deleted });
      throw new CabMatchConflict(deletedTargetMessage(listingUrlCanonical));
    }
    let vinHeldBy: string | null = null; // the deleted vehicle that has this lot's VIN: the lot lands without the column
    let vehicleId = matchedId;
    let seed: Awaited<ReturnType<typeof proveCabSeed>> | null = null;
    if (seeded) {
      if (!fromCache || !cachedSnapshot || !vinOnly || !vehicleId || vehicleId !== providedVehicleId ||
          !extracted.lotNumber || !extracted.make || !extracted.model || vehicleData.auction_end_date !== depth.endedAt ||
          (isSold ? vehicleData.sale_price : vehicleData.high_bid) !== depth.amount) {
        throw new CabMatchConflict("Changed C&B backfill owner or close");
      }
      seed = await proveCabSeed(supabase, {
        vehicleId, eventId: body.seed_pin.event_id, url: listingUrlCanonical, lot: extracted.lotNumber,
        year: extracted.year, make: extracted.make, model: extracted.model, vin: vehicleData.vin,
        depth, snapshot: cachedSnapshot, expectedSnapshot: body.retained_snapshot_id, digest: body.seed_pin.html_sha256,
      });
      if (seed.prototype) {
        if (vehicleData.year != null || vehicleData.make !== seed.prototype.make ||
            vehicleData.model !== seed.prototype.model || vehicleData.listing_title !== seed.prototype.title) {
          throw new CabMatchConflict("Changed C&B prototype identity");
        }
        vehicleData.import_metadata.manufacturer_prototype = seed.prototype;
      }
      if (!seed.vin) {
        delete vehicleData.vin;
        extracted.vin = null;
      }
    }
    // A previous sale or bid on an existing vehicle needs a cited correction.
    // The standard patch strips nulls and cannot retract the earlier amount.
    if (cancelled && vehicleId) {
      throw new CabMatchConflict("C&B cancellation requires review of prior auction evidence");
    }
    if (pin && (!vinOnly || pin.vehicle_id !== vehicleId)) {
      throw new CabMatchConflict("Changed C&B repeat owner or capture");
    }

    // Identity guard: a URL/VIN match is not proof it is the same car. A different car is refused and raised as a revision
    // item (identity_match / different_car / relink); for the same car, year/make/model/vin are fill-only.
    type ExistingIdentity = { year: number | null; make: string | null; model: string | null; vin: string | null; auction_status: string | null; auction_end_date: string | null };
    let existingIdentity: ExistingIdentity | null = null;
    if (vehicleId) {
      const { data: idRow } = await supabase.from("vehicles").select("year,make,model,vin,auction_status,auction_end_date,sale_date").eq("id", vehicleId).maybeSingle();
      if (!idRow) throw Error("Cannot verify C&B vehicle identity");
      if (!vinOnly && idRow.sale_date && idRow.sale_date !== saleDateIso) {
        throw new CabMatchConflict("C&B close conflicts with a dated sale");
      }
      existingIdentity = (idRow as ExistingIdentity | null) ?? null;
      const conflict = existingIdentity ? identityConflict(existingIdentity, { year: extracted.year, make: extracted.make, model: extracted.model, vin: extracted.vin }) : null;
      if (conflict) {
        const revision = await supabase.rpc("record_revision_item", {
          p_url: pin && inputUrl === listingUrlNorm ? listingUrlNorm : listingUrlCanonical,
          p_missing: [REVISION_DIFFERENT_CAR.missing], p_reason: REVISION_DIFFERENT_CAR.reason,
          p_next_action: REVISION_DIFFERENT_CAR.next_action, p_raised_by: "extract-cars-and-bids-core", p_snapshot_id: pin?.snapshot_id ?? null,
          p_detail: { vehicle_id: vehicleId, detail: conflict, ...(pin && { html_sha256: pin.html_sha256 }) },
          p_vehicle_id: pin ? null : vehicleId,
        });
        // Only a confirmed relink receipt can suppress the batch's held signal.
        if (pin && (revision.error || !revision.data)) throw new CabMatchConflict("C&B repeat identity revision failed");
        return new Response(JSON.stringify({ success: false, refused: "different_car", vehicle_id: vehicleId, detail: conflict }), {
          status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }
      if (fromCache && existingIdentity && cabCapturePredatesResult(cachedSnapshot?.fetched_at, depth.outcome, existingIdentity)) {
        return new Response(JSON.stringify({
          success: false, refused: "cached_live_precedes_result", vehicle_id: vehicleId,
          fetched_at: cachedSnapshot?.fetched_at, known_end_at: existingIdentity.auction_end_date,
        }), { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }
    }
    const fillOnly = <T extends Record<string, unknown>>(row: T, id: string | null, known: ExistingIdentity | null) => (id && known ? fillOnlyIdentity(row, known) : row);

    let observationReceipt: Awaited<ReturnType<typeof loadCabObservation>> | null = null;
    let pairedPhotos: PinnedGallery | undefined;
    let repeat: Awaited<ReturnType<typeof proveCabRepeat>> | null = null;
    if (seed) {
      // Prove the existing observation writer read back the exact page
      // before projecting any fields. The digest also suppresses gap-fill.
      vehicleData.listing_location_observed_at = cachedSnapshot!.fetched_at;
      vehicleData.import_metadata.extracted_at = cachedSnapshot!.fetched_at;
      observationReceipt = await loadCabObservation(supabase, {
        vehicleId: vehicleId!, listingUrl: listingUrlCanonical, listingId: extracted.lotNumber, vehicleData,
        capturedAt: cachedSnapshot!.fetched_at, repeatCaptureDigest: body.seed_pin.html_sha256,
        existingReceipt: seed.existingReceipt,
      });
      seed = await retainCabSeed(supabase, seed, observationReceipt.observationId);
    } else if (vinOnly) {
      // Fresh archive handoff. Never offer an older URL lookup or a
      // duplicate-insert fallback as the ID of this newly saved page.
      if (body.recapture === true && body.require_ended === true && !providedVehicleId && vehicleId &&
          insertedSnapshotId && !fromCache) {
        return Response.json({ success: false, refused: "repeat_retained_required", listing_url: listingUrlCanonical,
          snapshot_id: insertedSnapshotId, vehicle_id: vehicleId, html_sha256: await sha256Hex(html) },
          { status: 409, headers: corsHeaders });
      }
      const pinnedUnsold = !!pin && isEndedUnsold && !depth.postAuctionSale &&
        vehicleData.high_bid === depth.amount && vehicleData.sale_price == null &&
        vehicleData.winning_bid == null && vehicleData.sold_price == null && vehicleData.sale_date == null;
      // A fresh fetch may have been archived but cannot serve as its own
      // receipt. Only the exact retained post-close page may add a new lot.
      if (!vehicleId || !fromCache || !cachedSnapshot || body.retained_only !== true ||
          body.require_ended !== true || !body.retained_snapshot_id || !extracted.vin || !extracted.year ||
          !extracted.lotNumber || !extracted.make || !extracted.model || vehicleData.vin !== extracted.vin ||
          (!pinnedUnsold && vehicleData.sale_price !== depth.amount) || vehicleData.auction_end_date !== depth.endedAt) {
        throw new CabMatchConflict("C&B VIN-only match needs a verified retained close");
      }
      const digest = await sha256Hex(html);
      repeat = await proveCabRepeat(supabase, {
        vehicleId, url: listingUrlCanonical, lot: extracted.lotNumber, vin: extracted.vin,
        year: extracted.year, make: extracted.make, model: extracted.model, sellerType: extracted.sellerId,
        classifieds: pin?.classifieds,
        counterpartPin: counterpart ? { id: pin.counterpart_snapshot_id, digest: pin.counterpart_html_sha256 } : undefined,
        priorPin: pinnedPrior ? { id: pin.prior_snapshot_id, digest: pin.prior_html_sha256 } : undefined,
        depth, pinnedUnsold, snapshot: cachedSnapshot, expectedSnapshot: body.retained_snapshot_id, digest,
      });
      if (repeat.classifiedAnchors) {
        vehicleData.import_metadata.classified_anchors = repeat.classifiedAnchors;
      }
      // Prove both photo sets before the first receipt. Keep each shared
      // appearance on this observation without attributing another image row.
      if (counterpart || classified) {
        if (repeat.counterpartGallery === undefined || (counterpart && !repeat.anchor) ||
            (classified && (!repeat.classifiedAnchors || repeat.counterpartGallery !== null)) ||
            JSON.stringify(extracted.images) !== JSON.stringify(depth.photos)) {
          throw new CabMatchConflict("Unproven C&B counterpart gallery");
        }
        const check = await saveCabGallery(supabase, vehicleId, listingUrlCanonical, depth.photos,
          depth.photoCountClaimed, undefined, true, { counterpart: repeat.counterpartGallery });
        if (check.error || !check.shared || (check.shared.length && (!repeat.anchor || !repeat.counterpartGallery)) ||
            (repeat.eventId && check.landed !== depth.photoCountClaimed)) {
          throw new CabMatchConflict("Unverified C&B counterpart gallery inventory");
        }
        pairedPhotos = { counterpart: repeat.counterpartGallery, expected: check.shared };
        if (repeat.counterpartGallery?.citedSerial) {
          vehicleData.import_metadata.printed_chassis = extracted.vin;
          delete vehicleData.vin;
          extracted.vin = null;
        }
        if (check.shared.length) vehicleData.import_metadata.shared_gallery = {
          method: "cab_gallery_appearances_v1", snapshot_id: cachedSnapshot.id,
          counterpart: { ...repeat.anchor, url: repeat.counterpartGallery!.url },
          images: check.shared,
        };
      }
      // Keep the content hash stable across replays and preserve all
      // testimony on the observation, including the later price and URL.
      vehicleData.listing_location_observed_at = cachedSnapshot.fetched_at;
      vehicleData.import_metadata.extracted_at = cachedSnapshot.fetched_at;
      observationReceipt = await loadCabObservation(supabase, {
        vehicleId, listingUrl: listingUrlCanonical, listingId: extracted.lotNumber, vehicleData,
        capturedAt: cachedSnapshot.fetched_at, repeatCaptureDigest: digest, existingReceipt: repeat.existingReceipt,
      });
    }
    const pinClose = !seed && !repeat && !!(providedVehicleId && body.retained_only === true && body.retained_snapshot_id && body.require_ended === true);
    if (pinClose) {
      if (!fromCache || !cachedSnapshot || cachedSnapshot.id !== body.retained_snapshot_id ||
          cachedSnapshot.html_sha256 !== await sha256Hex(html) || providedVehicleId !== vehicleId ||
          !extracted.vin || !html.includes(extracted.vin) || !html.includes(listingUrlCanonical)) {
        throw Error("Unverified retained Cars & Bids close");
      }
      const clocks = await pinnedCabClose(supabase, {
        vehicleId: providedVehicleId!, url: listingUrlCanonical, lot: extracted.lotNumber ?? "", vin: extracted.vin,
        observedAt: cachedSnapshot.fetched_at, closedAt: depth.endedAt ?? "", outcome: depth.outcome,
        amount: depth.amount ?? 0, bids: depth.bidCount ?? 0,
      });
      if ("listing_location_observed_at" in vehicleData) vehicleData.listing_location_observed_at = clocks.locationClock;
      vehicleData.import_metadata.extracted_at = clocks.extractedClock;
      // Verify testimony before any guarded close changes the vehicle. If the
      // writer or its readback fails, the same saved page is still eligible.
      observationReceipt = await loadCabObservation(supabase, {
        vehicleId: providedVehicleId!, listingUrl: listingUrlCanonical, listingId: extracted.lotNumber,
        capturedAt: cachedSnapshot.fetched_at, vehicleData, keepVehicleUrls: true, existingReceipt: clocks.existingReceipt, mileageText: extracted.mileageText,
      });
    }

    // A seed must remain eligible for a retry until the observation,
    // preserved event, gallery, auction and discussion have receipts.
    const projectVehicle = async (vehicleId: string) => {
      const patch: Record<string, unknown> = fillOnly({ ...vehicleData, updated_at: new Date().toISOString() }, vehicleId, existingIdentity);
      if (pinClose) {
        delete patch.listing_url;
        delete patch.discovery_url;
      }
      // high_bid on an open seed was a running bid. On sale it survives
      // in the native bid ledger and the event's backfill receipt only.
      if (seed && isSold) patch.high_bid = null;
      const write = (row: Record<string, unknown>) => supabase.from("vehicles").update(row).eq("id", vehicleId);
      const update = write(patch); // sent only when awaited
      const seedUpdate = seed && (seed.prototype
        ? update.is("year", null).is("make", null).is("model", null).eq("listing_title", seed.prototype.title)
        : update.eq("year", extracted.year).eq("make", extracted.make).eq("model", extracted.model));
      const applySeed = seed && seedUpdate ? seedUpdate.eq("listing_url", listingUrlCanonical).is("discovery_url", null).is("vin", null)
          .eq("status", "active").eq("listing_kind", "vehicle").eq("is_public", true)
          .eq("auction_end_date", seed.timer).eq("auction_status", "ended").eq("sale_status", seed.saleStatus)
          .eq("high_bid", seed.high).is("owner_id", null).is("user_id", null).is("uploaded_by", null)
          .is("owner_shop_id", null).is("created_by_user_id", null).eq("ownership_verified", false)
          .is("deleted_at", null).is("merged_into_vehicle_id", null).is("sale_date", null).is("sale_price", null)
          .is("sold_price", null).is("winning_bid", null).is("auction_outcome", null).is("reserve_status", null)
          .is("import_metadata", null).select("id").single() : null;
      const { data: updated, error: updateError } = applySeed ? await applySeed : pinClose
        ? await update.eq("vin", extracted.vin).is("sale_price", null).is("sale_date", null)
          .is("sold_price", null).is("winning_bid", null).is("auction_outcome", null)
          .is("deleted_at", null).is("merged_into_vehicle_id", null).eq("is_public", true).select("id").single()
        : await writeWithoutHeldVin(supabase, patch, write).then((w) => { vinHeldBy = w.heldBy; return w.result; });
      if (updateError && (pinClose || seed)) throw new Error("Pinned vehicle update failed: " + updateError.message);
      if (seed && (!updated || updated.id !== vehicleId)) throw new CabMatchConflict("C&B backfill vehicle changed");

      if (updateError) {
        console.error(`⚠️ C&B: Vehicle update failed: ${updateError.message}`);
      }
    };
    let created = false;
    if (vehicleId && !repeat && !seed) {
      await projectVehicle(vehicleId);
    } else if (!vehicleId) {
      // Insert new
      const { result: { data: insertedVehicle, error: insertError }, heldBy } = await writeWithoutHeldVin(supabase, vehicleData,
        (row) => supabase.from("vehicles").insert(row).select("id").maybeSingle());
      vinHeldBy = heldBy;

      if (insertError) {
        // A competing insert must restart resolution. A bare URL retry
        // would bypass the owner, prior sale and retained capture guards.
        if (insertError.code === "23505") throw new CabMatchConflict("C&B owner changed during insert");
        throw new Error("Vehicle insert failed: " + insertError.message);
      } else {
        vehicleId = insertedVehicle!.id;
        created = true;
        console.log(`✅ C&B: Created new vehicle: ${vehicleId}`);
      }
    }

    if (vehicleId && vinHeldBy) {
      await reportHeldVin(supabase, { url: listingUrlCanonical, raised_by: "extract-cars-and-bids-core", vin: String(vehicleData.vin), heldBy: vinHeldBy, vehicle_id: vehicleId });
    }

    // A load succeeds only after the existing writer and its persisted receipt succeed.
    if (vehicleId && !observationReceipt) {
      observationReceipt = await loadCabObservation(supabase, {
        vehicleId,
        listingUrl: listingUrlCanonical,
        listingId: extracted.lotNumber,
        keepVehicleUrls: pinClose,
        capturedAt: fromCache ? (cachedSnapshot?.fetched_at ?? "") : new Date().toISOString(),
        vehicleData,
        heldVin: vinHeldBy ? String(vehicleData.vin) : null,
        mileageText: extracted.mileageText,
      });
    }

    // Write location observation
    if (vehicleId && !repeat && !seed && parsedLoc.clean) {
      try {
        await supabase.from("vehicle_location_observations").insert({
          vehicle_id: vehicleId,
          source_type: "listing",
          source_platform: "carsandbids",
          source_url: listingUrlCanonical,
          observed_at: new Date().toISOString(),
          location_text_raw: parsedLoc.raw,
          location_text_clean: parsedLoc.clean,
          city: parsedLoc.city,
          region_code: parsedLoc.state,
          postal_code: parsedLoc.zip,
          precision: parsedLoc.city ? "city" : "region",
          confidence: parsedLoc.confidence,
          metadata: {},
        });
      } catch (locErr) {
        console.warn("⚠️ Failed to write vehicle_location_observations:", locErr);
      }
    }

    let imagesInserted = 0;
    let photosLanded = 0;
    let imageInsertError: string | null = null;
    if (vehicleId && extracted.images.length > 0) {
      const gallery = await saveCabGallery(supabase, vehicleId, listingUrlCanonical, extracted.images, depth.photoCountClaimed, undefined, !!repeat?.eventId, pairedPhotos);
      imagesInserted = gallery.inserted;
      // An Open Graph fallback is a cover only. It cannot verify the gallery.
      photosLanded = depth.photos.length ? gallery.landed : 0;
      imageInsertError = gallery.error;
      if (seed && (gallery.error || photosLanded !== depth.photos.length)) throw Error("Incomplete C&B backfill gallery");
      if (repeat && (gallery.error || photosLanded !== depth.photoCountClaimed)) throw Error("Incomplete C&B repeat gallery");
      if (gallery.error) console.warn("C&B: incomplete image import", gallery.error);
      if (!repeat && !seed && imagesInserted > 0 && body?.skip_image_match !== true) {
        // Fire-and-forget: async image-vehicle match validation
        fetch(`${Deno.env.get('SUPABASE_URL')}/functions/v1/check-image-vehicle-match`, {
          method: 'POST',
          headers: { 'Authorization': `Bearer ${projectSecretKey()}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({ vehicle_id: vehicleId, batch_size: 10 }),
        }).catch(() => {});
      }
    }

    // External identities: seller, buyer and every commenter, linked by platform + handle.
    const identityIds = new Map<string, string>();
    {
      const handles = new Map<string, string | null>();
      if (depth.seller) handles.set(depth.seller.name, depth.seller.profileUrl);
      if (depth.buyer) handles.set(depth.buyer.name, depth.buyer.profileUrl);
      for (const c of depth.comments) if (c.author !== "Unknown" && !handles.has(c.author)) handles.set(c.author, c.profileUrl);
      if (handles.size > 0) {
        const nowIso = new Date().toISOString();
        const rows = [...handles].map(([handle, profile]) => ({
          platform: "cars_and_bids", handle, profile_url: profile || `https://carsandbids.com/user/${encodeURIComponent(handle)}`,
          last_seen_at: nowIso, updated_at: nowIso,
        }));
        const { data: idRows, error: idErr } = repeat?.eventId ? { data: [], error: null } : await supabase.from("external_identities")
          .upsert(rows, { onConflict: "platform,handle", ignoreDuplicates: !!repeat || !!seed }).select("id, handle");
        if (repeat || seed) {
          if (idErr) throw Error("Cannot retain C&B repeat identities");
          // Existing handles were left untouched. Resolve the auction participants
          // from the same platform, including any who appeared on the first lot.
          const participants = [depth.seller?.name, depth.buyer?.name].filter(Boolean);
          const { data, error } = await supabase.from("external_identities").select("id,handle")
            .eq("platform", "cars_and_bids").in("handle", participants);
          if (error || !data?.length) throw Error("Missing C&B repeat participants");
          for (const r of data) identityIds.set(r.handle, r.id);
        }
        if (idErr) console.warn(`⚠️ C&B: external identities failed: ${idErr.message}`);
        for (const r of idRows ?? []) identityIds.set(r.handle, r.id);
      }
    }
    if ((repeat || seed) && (!depth.seller || !identityIds.get(depth.seller.name))) throw Error("Missing C&B repeat seller identity");
    if (repeat?.eventId && repeat.sellerId !== identityIds.get(depth.seller!.name)) throw new CabMatchConflict("Changed C&B repeat seller");
    const reserveStatus = extracted.noReserve ? "no_reserve" : depth.outcome === "sold" ? "reserve_met" : depth.outcome === "reserve_not_met" ? "reserve_not_met" : "unknown";

    // Upsert vehicle_event
    const vehicleEventData: Record<string, any> = {
      source_platform: "cars_and_bids", // the 18,7k events already held use this spelling
      source_listing_id: extracted.lotNumber,
      event_type: "auction",
      source_url: listingUrlCanonical,
      vehicle_id: vehicleId,
      current_price: extracted.currentBid,
      event_status: extracted.auctionStatus || "active",
      ended_at: extracted.endDate,
      final_price: extracted.auctionStatus === 'sold' ? extracted.currentBid : null,
      bid_count: extracted.bidCount,
      comment_count: extracted.commentCount,
      view_count: extracted.viewCount,
      watcher_count: extracted.watchingCount,
      seller_identifier: depth.seller?.name ?? null,
      seller_external_identity_id: depth.seller ? identityIds.get(depth.seller.name) ?? null : null,
      buyer_identifier: depth.buyer?.name ?? null,
      buyer_external_identity_id: depth.buyer ? identityIds.get(depth.buyer.name) ?? null : null,
      extraction_method: "dom_parse",
      extraction_source: "carsandbids_snapshot",
      extractor_version: "extract-cars-and-bids-core:3",
      extracted_at: new Date().toISOString(),
      // Only a sale at auction can inherit the auction clock.
      sold_at: extracted.auctionStatus === 'sold' ? extracted.endDate : null,
      metadata: {
        ...(seed && { ...seed.retainedMetadata, auction_observation_id: observationReceipt!.observationId,
          seed_snapshot_id: cachedSnapshot!.id, html_sha256: cachedSnapshot!.html_sha256,
          backfill: { metadata: seed.previousMetadata, high_bid: seed.high, sale_status: seed.saleStatus, auction_end_date: seed.timer } }),
        ...(repeat && { auction_observation_id: observationReceipt!.observationId,
          repeat_snapshot_id: cachedSnapshot!.id, html_sha256: cachedSnapshot!.html_sha256,
          ...(repeat.classifiedAnchors && { classified_anchors: repeat.classifiedAnchors }),
          ...(repeat.anchor && { repeat_anchor: repeat.anchor }) }),
        title: extracted.title,
        ...laterSale,
        seller_id: extracted.sellerId,
        seller_name: extracted.sellerName,
        location: extracted.location,
        reserve_status: reserveStatus,
        no_reserve: extracted.noReserve,
        photos_on_page: extracted.images.length,
        photos_claimed: depth.photoCountClaimed,
        comments_on_page: depth.comments.length,
      },
    };

    Object.keys(vehicleEventData).forEach(key => {
      if (vehicleEventData[key] === null || vehicleEventData[key] === undefined) {
        delete vehicleEventData[key];
      }
    });

    // A repeat sale gets its own lot. Never update the vehicle's oldest
    // Cars & Bids event just because the VIN or vehicle id is the same.
    const lotId = auctionId(listingUrlCanonical);
    if (!lotId || lotId !== extracted.lotNumber) throw new Error("Missing or conflicting Cars & Bids lot ID");
    const { data: priorLots, error: priorError } = await supabase.from("vehicle_events")
      .select("id,source_listing_id,source_url").eq("vehicle_id", vehicleId)
      .in("source_platform", ["cars_and_bids", "carsandbids", "cars-and-bids"]);
    if (priorError || !priorLots) throw new Error("Cannot verify prior Cars & Bids events");
    const priorId = sameLotEvent(priorLots, lotId);
    if (seed && priorId !== seed.eventId) throw new CabMatchConflict("C&B backfill event changed");
    if (repeat && priorId !== (repeat.eventId ?? null)) throw new CabMatchConflict("C&B repeat event changed");
    // The supersession owns ended_at. Project only the remaining
    // parsed fields on the replacement and retain its clock lock.
    if (seed) delete vehicleEventData.ended_at;
    const guardSeed = (edit: any) => !seed ? edit : edit.eq("vehicle_id", vehicleId)
      .eq("source_platform", "cars_and_bids").eq("source_listing_id", lotId).eq("source_url", listingUrlCanonical)
      .eq("extractor_version", "cab-core-backfill:1.0").eq("event_status", "active").eq("current_price", seed.high)
      .eq("ended_at", depth.endedAt).is("final_price", null).is("sold_at", null).is("duplicate_of_event_id", null)
      .is("merged_from_vehicle_id", null);
    const retainedEvent = repeat?.eventId ?? (seed?.closed ? seed.eventId : null);
    const { data: writtenEvent, error: listingError } = retainedEvent
      ? { data: { id: retainedEvent, duplicate_of_event_id: null }, error: null }
      : await (priorId
        ? guardSeed(supabase.from("vehicle_events").update({ ...vehicleEventData, updated_at: new Date().toISOString() }).eq("id", priorId))
        : supabase.from("vehicle_events").insert(vehicleEventData))
        .select("id,duplicate_of_event_id").single();
    if ((repeat || seed) && (listingError || !writtenEvent?.id || writtenEvent.duplicate_of_event_id)) throw Error("Missing C&B pinned event receipt");
    if (listingError) console.warn(`C&B: Vehicle event write failed: ${listingError.message}`);

    // Seller type must be recorded against this auction only.
    try {
      const evId = writtenEvent?.id;
      if (evId) {
        const value = extracted.sellerId === "dealer" || extracted.sellerId === "private" ? extracted.sellerId : "unknown";
        const signal = sellerTypeRow({ eventId: evId, value, basis: "declared", field: "Seller Type",
          text: value === "unknown" ? null : `Seller Type: ${repeat?.declared ?? value}`, method: "cab_seller_type_label" });
        // The seller writer upserts. Never call it again over a retained signal.
        const held = retainedEvent && await verifyRepeatSeller(supabase, signal, (repeat?.auctionId || seed?.auctionId) ? "required" : "if-present");
        if (!held) {
          const accepted = await recordSellerTypes(supabase, [signal], "extract-cars-and-bids-core");
          if (repeat || seed) await verifyRepeatSeller(supabase, signal, accepted);
        }
      }
    } catch (e) {
      if (repeat || seed) throw e;
      console.warn(`⚠️ C&B: seller type not written: ${e instanceof Error ? e.message : String(e)}`);
    }

    // The existing organization link may still cite the earlier sale.
    if (vehicleId && !repeat) {
      const relationshipType = extracted.auctionStatus === 'sold' ? 'sold_by' : 'consigner';
      const { error: orgLinkError } = await supabase
        .from('organization_vehicles')
        .upsert({
          organization_id: CARS_AND_BIDS_ORG_ID,
          vehicle_id: vehicleId,
          relationship_type: relationshipType,
          status: 'active',
          auto_tagged: true,
          notes: `Imported from Cars & Bids: ${listingUrlCanonical}`
        }, {
          onConflict: 'organization_id,vehicle_id,relationship_type'
        });

      if (orgLinkError) {
        console.warn(`⚠️ C&B: Org link failed: ${orgLinkError.message}`);
      } else {
        console.log(`✅ C&B: Linked vehicle to Cars & Bids org`);
      }
    }

    // Upsert auction_event (columns as in the live table) and land the comment/bid stream under it
    let commentsWritten = 0;
    let commentsWriteError: string | null = null;
    let thread = { comments_landed: 0, bids_landed: 0 };
    if (vehicleId) {
      const auctionEventData: Record<string, any> = {
        vehicle_id: vehicleId,
        source: "cars_and_bids",
        source_url: listingUrlCanonical,
        source_listing_id: extracted.lotNumber,
        lot_number: extracted.lotNumber,
        auction_end_date: extracted.endDate,
        outcome: depth.outcome === "active" ? "live" : depth.outcome === "ended" ? "pending" : depth.outcome,
        reserve_disclosed: extracted.noReserve ? true : null,
        high_bid: extracted.currentBid,
        winning_bid: depth.outcome === "sold" ? extracted.currentBid : null,
        total_bids: extracted.bidCount,
        bid_history: extracted.bidHistory.length ? extracted.bidHistory : null,
        high_bidder: depth.currentBidder,
        winning_bidder: depth.buyer?.name ?? null,
        seller_name: depth.seller?.name ?? null,
        seller_type: extracted.sellerId,
        seller_location: extracted.location,
        page_views: extracted.viewCount,
        watchers: extracted.watchingCount,
        comments_count: extracted.commentCount,
        scraped_at: new Date().toISOString(),
        raw_data: { ...(seed && { seed_event_id: seed.eventId, seed_snapshot_id: cachedSnapshot!.id }), ...(repeat && { repeat_event_id: writtenEvent!.id }), ...laterSale, comments_claimed: depth.commentCount, bids_claimed: depth.bidCount, photos_claimed: depth.photoCountClaimed, photos_on_page: depth.photos.length, reserve_status: reserveStatus, snapshot_fetched_at: cachedSnapshot?.fetched_at ?? null, comments_on_page: depth.comments.length },
      };
      Object.keys(auctionEventData).forEach((key) => {
        if (auctionEventData[key] === null || auctionEventData[key] === undefined) delete auctionEventData[key];
      });
      const retainedAuction = repeat?.auctionId ?? seed?.auctionId;
      const { data: auctionRow, error: auctionError } = retainedAuction
        ? { data: { id: retainedAuction, duplicate_of: null }, error: null } : await supabase
        .from("auction_events")
        .upsert(auctionEventData, { onConflict: "vehicle_id,source_url", ignoreDuplicates: !!repeat || !!seed })
        .select("id,duplicate_of")
        .maybeSingle();
      if ((repeat || seed) && (auctionError || !auctionRow?.id || auctionRow.duplicate_of)) throw Error("Missing C&B pinned auction receipt");
      if (auctionError) console.warn(`⚠️ C&B: Auction event upsert failed: ${auctionError.message}`);

      const completeThread = retainedAuction
        ? await inspectRepeatThread(supabase, vehicleId, retainedAuction, depth) : null;
      // The BaT recipe (_shared/batAuctionRecord.ts): one builder, dedupe on the platform's own comment id, exact
      // (cars_and_bids, handle) identity link, and a failed write stops the stream and is reported, never skipped.
      // Bids reach external_auction_bids through trg_external_auction_bids_from_comments, as BaT's do.
      if (auctionError || !auctionRow?.id) commentsWriteError = `auction event not written: ${auctionError?.message ?? "missing receipt"}`;
      else if (completeThread) thread = completeThread;
      else if (auctionRow?.id && depth.comments.length) {
        try {
          const endAt = extracted.endDate ? new Date(extracted.endDate) : null;
          const written = await writeThread(vehicleId, auctionRow.id, listingUrlCanonical, endAt, depth.comments);
          commentsWritten = written.commentsWritten;
          thread = written.thread;
        } catch (e) {
          commentsWriteError = e instanceof Error ? e.message : String(e);
          console.error(`C&B: comments/bids write failed: ${commentsWriteError}`);
        }
      }
    }

    if (repeat && (commentsWriteError ||
        thread.bids_landed !== depth.bidCount || thread.comments_landed !== depth.commentCount)) {
      throw Error("Incomplete C&B repeat thread receipts");
    }

    if (seed) {
      if (!vehicleId || commentsWriteError || thread.bids_landed !== depth.bidCount ||
          thread.comments_landed + thread.bids_landed !== depth.comments.length ||
          photosLanded !== depth.photos.length) throw Error("Incomplete C&B backfill receipts");
      // Re-read the new episode, custody and auction under the original
      // pins. A failure at any earlier stage can resume on the same IDs.
      const saved = await proveCabSeed(supabase, seed.input);
      if (!saved.closed || !saved.auctionId || saved.eventId !== seed.eventId ||
          saved.existingReceipt !== observationReceipt?.observationId) throw Error("C&B backfill verification failed");
      await projectVehicle(vehicleId);
    }

    // A verified, complete retry has no writes.
    if (!repeat?.auctionId || commentsWritten) await logScrapingHealth({
      supabase,
      url: listingUrlCanonical,
      success: true,
      statusCode: httpStatus,
      responseTimeMs,
      dataExtracted: {
        year: extracted.year,
        make: extracted.make,
        model: extracted.model,
        has_vin: !!extracted.vin,
        has_mileage: !!extracted.mileage,
        images_count: extracted.images.length,
      },
      imagesFound: extracted.images.length,
      hasPrice: !!extracted.currentBid,
    });

    return new Response(JSON.stringify({
      success: true,
      source: "Cars & Bids",
      site_type: "carsandbids",
      listing_url: listingUrlCanonical,
      vehicle_id: vehicleId,
      created,
      ...(repeat ? { repeat_event_id: writtenEvent?.id } : {}),
      observation_id: observationReceipt?.observationId ?? null,
      observation_duplicate: observationReceipt?.duplicate ?? false,
      extracted: {
        year: extracted.year,
        make: extracted.make,
        model: extracted.model,
        vin: extracted.vin,
        mileage: extracted.mileage,
        exterior_color: extracted.exteriorColor,
        interior_color: extracted.interiorColor,
        transmission: extracted.transmission,
        engine: extracted.engine,
        location: extracted.location,
        current_bid: extracted.currentBid,
        images_count: extracted.images.length,
      },
      images_inserted: imagesInserted,
      image_insert_error: imageInsertError,
      snapshot_id: newSnapshotId,
      result: { outcome: depth.outcome, amount: depth.amount, ...laterSale, ended_at: depth.endedAt, buyer: depth.buyer?.name ?? null },
      comments_written: commentsWritten,
      comments_write_error: commentsWriteError,
      listing_write_error: listingError?.message ?? null,
      completeness: {
        ...thread, comments_claimed: depth.commentCount, bids_claimed: depth.bidCount,
        comments_parsed: depth.comments.filter((c) => !c.bidAmount).length, bids_parsed: depth.comments.filter((c) => c.bidAmount).length,
        photos_landed: photosLanded, photos_claimed: depth.photoCountClaimed,
      },
      timestamp: new Date().toISOString(),
    }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  } catch (error: any) {
    if (error instanceof CabMatchConflict) {
      return new Response(JSON.stringify({ success: false, refused: "listing_conflict", error: error.message }), {
        status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    console.error("extract-cars-and-bids-core error:", error);
    // Try to log error to scraping_health
    try {
      const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").trim();
      const serviceRoleKey = (projectSecretKey() ?? "").trim();
      if (supabaseUrl && serviceRoleKey) {
        const supabase = createClient(supabaseUrl, serviceRoleKey, {
          global: { headers: { "X-Nuke-Writer": "extract-cars-and-bids-core" } },
        });
        const body = await req.clone().json().catch(() => ({}));
        const inputUrl = String(body?.url || body?.listing_url || body?.auction_url || "").trim();
        if (inputUrl) {
          await logScrapingHealth({
            supabase,
            url: inputUrl,
            success: false,
            errorMessage: error.message || String(error),
            errorType: error.message?.includes('timeout') ? 'timeout' : 'network',
          });
        }
      }
    } catch (healthError) {
      console.warn('Failed to log error to scraping_health:', healthError);
    }
    return new Response(JSON.stringify({
      success: false,
      error: error.message || String(error),
    }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
