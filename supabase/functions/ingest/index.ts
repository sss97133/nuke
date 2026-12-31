/**
 * nuke.ingest() — Universal Vehicle Discovery Ingestion
 *
 * POST /functions/v1/ingest
 *
 * Accepts:
 *   { url: "https://facebook.com/marketplace/item/..." }
 *   { text: "1980 Chevy C10 $27,500 Greeneville TN" }
 *   { year: 1980, make: "Chevrolet", model: "C10", price: 27500 }
 *   { batch: [{ url: "..." }, { url: "..." }] }  (up to 50)
 *
 * Auth: Bearer token (user JWT or service role key)
 *
 * Flow:
 *   Input → source detection → parse/extract → match or create vehicle → link to user → return
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { flagPlaceholderMileage } from "../_shared/odometer.ts";
import { normalizeVehicleFields } from "../_shared/normalizeVehicle.ts";
import { qualityGate } from "../_shared/extractionQualityGate.ts";
import { validateVINChecksum } from "../_shared/intelligence-layer.ts";
import { decodeVin } from "../_shared/vin-decoder.ts";
import { archiveFetch } from "../_shared/archiveFetch.ts";
import { normalizeListingUrl } from "../_shared/urlNormalization.ts";
import { requireWriteAuth, authenticateWriter } from "../_shared/writeGuard.ts";
import { accountId } from "../_shared/submitter.ts";
import { writeObservation } from "../_shared/observationWriter.ts";
import { insertMissingVehicleImages } from "../_shared/vehicleImageWrite.ts";
import { applyCraigslistImagePlan, planCraigslistImages } from "../_shared/craigslistImages.ts";
import { landCraigslistBlip, modelFromText, type ModelCitation } from "./craigslistBlip.ts";
import { listingReview } from "../_shared/listingReview.ts";
import { type CraigslistCapture, pickCapture } from "../_shared/craigslistAttributes.ts";
import { type CaptureLanding, landCraigslistCapture, ledgerFields } from "./craigslistCapture.ts";
import { vinMakeConflict } from "./vinGate.ts";
import { classifiedListingId, classifiedPlatform, landClassifiedListing } from "./classifiedEvent.ts";
import { type CardLanding, landCardTwin, landCraigslistCard, validCard } from "./craigslistCard.ts";
import { findCraigslistRepost } from "./repostMatch.ts";
import { DeletedMatch, keepHeldVin, liveMatcher, vehicleOrNone } from "./liveMatch.ts";
import { writeWithoutHeldVin } from "../_shared/vinHolder.ts";
import { slugStubRejection } from "./slugStub.ts";
import { parseVehicleTitle, type ParsedVehicle } from "./vehicleTitle.ts";
import { extractFromHtml } from "../extract-craigslist/extract.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { vicariListingId } from "../_shared/vicariParser.ts";
import { prepareGatewayCapture, landGatewayCapture, type GatewayCapture } from "./gateway.ts";
import { gatewayListing } from "../_shared/gatewayParser.ts";
import { dealerListing, dealerHost, isDealerPlatform } from "../_shared/dealerParser.ts";
import { prepareDealerCapture, landDealerCapture, dealerIdentityConflict, type DealerCapture } from "./dealer.ts";
import { mccormickTarget } from "../_shared/mccormickParser.ts";
import { ingestMcCormick } from "./mccormick.ts";
import { ingestVicari } from "./vicari.ts";
import { collectingCarsCapture, collectingCarsOwner, landCollectingCarsCapture, type CollectingCarsCapture } from "./collectingCars.ts";
import { ccSnapshotPin, type CcSnapshotPin } from "../extract-collecting-cars/historicalReplay.ts";

const supabaseAdmin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  projectSecretKey()!,
  { global: { headers: { "X-Nuke-Writer": "ingest" } } },
);

// ── Source Detection ────────────────────────────────────────────

interface SourceMatch {
  platform: string;
  externalId: string | null;
}

const SOURCE_PATTERNS: Array<{
  platform: string;
  pattern: RegExp;
  extractId: (match: RegExpMatchArray) => string | null;
}> = [
  {
    platform: "facebook_marketplace",
    pattern: /facebook\.com\/marketplace\/item\/(\d+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "facebook_marketplace",
    pattern: /fb\.com\/marketplace\/item\/(\d+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "bring_a_trailer",
    pattern: /bringatrailer\.com\/listing\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "cars_and_bids",
    pattern: /carsandbids\.com\/auctions\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "craigslist",
    pattern: /(\w+)\.craigslist\.org\/\w+\/d\/([\w-]+)\/(\d+)\.html/,
    extractId: (m) => m[3],
  },
  {
    // Craigslist share links: https://www.craigslist.org/view/d/{slug}/{token}
    // The token is opaque. Only the fetched page can establish a native post id.
    platform: "craigslist",
    pattern: /(?:www\.)?craigslist\.org\/view\/d\/[\w-]+\/(\w+)/,
    extractId: () => null,
  },
  {
    platform: "ebay_motors",
    pattern: /ebay\.com\/itm\/(\d+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "hagerty",
    // https://www.hagerty.com/marketplace/auction/1965-Ford-Mustang/ce62f601-14d5-4090-9489-2287744182ee
    // The old pattern stopped at the first path segment, so extractId returned
    // the literal "auction" (or "classified") for EVERY hagerty listing — one
    // external_id shared by the whole venue. Identity lives in the second-to-
    // last segment; the id is the tail (uuid, or a 22-char shortid).
    // `auction` read off the live search page 2026-07-26; `classified` is the
    // feed's own listing_url_regex (listing_feeds 2cc4741f) — same shape.
    pattern: /hagerty\.com\/marketplace\/(?:auction|classified)\/[\w-]+\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "facebook_group",
    pattern: /facebook\.com\/groups\/(\d+)\/posts\/(\d+)/,
    extractId: (m) => m[2],
  },
  {
    platform: "instagram",
    pattern: /instagram\.com\/p\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  // ── Venues polled by listing_feeds whose URL carries {year}-{make}-{model}
  // in the last path segment. Registering them is what lets the
  // minimum-viability gate below trust their slug WITHOUT a live fetch —
  // exactly the trust Craigslist already gets. Every pattern here was
  // written against a real URL observed in import_queue (2026-07-26), not
  // guessed; venues whose slug does NOT carry identity are deliberately
  // absent (see notes at the bottom of this list).
  {
    platform: "mecum",
    // https://www.mecum.com/lots/1177355/2005-hummer-h2
    pattern: /mecum\.com\/lots\/(\d+)\//,
    extractId: (m) => m[1],
  },
  {
    platform: "classiccars",
    // https://classiccars.com/listings/view/2089229/1993-chevrolet-corvette-for-sale-in-cleveland-ohio-44128
    pattern: /classiccars\.com\/listings\/view\/(\d+)\//,
    extractId: (m) => m[1],
  },
  {
    platform: "barrett_jackson",
    // https://www.barrett-jackson.com/2026-columbus/docket/vehicle/1951-plymouth-cranbrook-300183
    pattern: /barrett-jackson\.com\/[\w-]+\/docket\/vehicle\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "pcarmarket",
    // https://www.pcarmarket.com/auction/2003-bmw-z4-25i-roadster
    pattern: /pcarmarket\.com\/auction\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "autohunter",
    // https://autohunter.com/Listing/Details/90844982/1966-PLYMOUTH-SATELLITE-CUSTOM-HARDTOP
    pattern: /autohunter\.com\/Listing\/Details\/(\d+)\//i,
    extractId: (m) => m[1],
  },
  {
    platform: "allcollectorcars",
    // https://www.allcollectorcars.com/classic-car-auctions/vehicles/1949-chevrolet-styleline-sport-coupe
    pattern: /allcollectorcars\.com\/[\w-]+\/vehicles\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  {
    platform: "vanguard_motors",
    // https://www.vanguardmotorsales.com/inventory/5686/1970-plymouth-gtx
    pattern: /vanguardmotorsales\.com\/inventory\/(\d+)\//,
    extractId: (m) => m[1],
  },
  {
    platform: "carandclassic",
    // https://www.carandclassic.com/auctions/1972-mercedes-benz-350slc-c107-n7kb3n
    pattern: /carandclassic\.com\/auctions\/([\w-]+)/,
    extractId: (m) => m[1],
  },
  // NOT registered on purpose — their URLs do not carry identity, so trusting
  // them would mint stubs from guesswork (the failure this gate exists to stop):
  //   cars.ksl.com/listing/10662354        — numeric only, no slug (needs a fetch)
  //   barnfinds.com/testarvette-ferrari-…  — editorial slug, no year
  //   themarket.co.uk/listings/jaguar/…    — make/model but no year
  //   rmsothebys.com/…/lots/s0005-1914-…   — lot-code prefix + mangled make ("rollsroyce")
];

/**
 * Strip marketplace boilerplate and opaque ids off the tail of a listing slug,
 * so only the vehicle description survives into year/make/model.
 *
 * Without this the model field silently absorbs junk — exactly the make/model
 * corruption class that took a gate to fix on 2026-07-08 (see ISSUES.md):
 *   1993-chevrolet-corvette-for-sale-in-cleveland-ohio-44128
 *     -> model "corvette for sale in cleveland ohio 44128"
 *   1951-plymouth-cranbrook-300183   -> model "cranbrook 300183"
 *   1972-mercedes-benz-350slc-c107-n7kb3n -> model "…c107 n7kb3n"
 * Only the TAIL is trimmed; nothing before the boilerplate marker is touched,
 * so real model names keep their digits (z4-25i, 350slc, k5-blazer, f-100).
 */
function cleanSlugTail(seg: string): string {
  let out = seg;
  // "…-for-sale-in-cleveland-ohio-44128" / "…-for-sale-by-owner" and friends
  out = out.replace(/-for-sale(-(in|by|near)-.*)?$/i, "");
  // trailing opaque listing/lot id: 5+ digits, or a mixed alphanumeric hash
  out = out.replace(/-\d{5,}$/, "");
  out = out.replace(/-(?=[a-z0-9]{6,}$)(?=[a-z]*\d)(?=[0-9]*[a-z])[a-z0-9]{6,}$/i, "");
  return out || seg;
}

/**
 * Extract a human-readable title from a URL slug.
 * Works for Craigslist, Facebook Marketplace, and similar classifieds
 * where the URL path contains the listing title as a slug.
 * e.g. /d/joshua-tree-1976-chevy-k5-blazer-4x4/123.html → "joshua tree 1976 chevy k5 blazer 4x4"
 */
function extractTitleFromUrlSlug(url: string): string | null {
  try {
    const urlObj = new URL(url);
    const path = urlObj.pathname;

    // Craigslist: /{region}.craigslist.org/{category}/d/{slug}/{id}.html
    const clMatch = path.match(/\/d\/([\w-]+)\/\d+\.html$/);
    if (clMatch) {
      return clMatch[1].replace(/-/g, " ");
    }

    // Facebook Marketplace: /marketplace/item/{id}/ — no slug, skip
    // Generic: try last path segment if it has dashes (looks like a slug)
    const segments = path.split("/").filter(Boolean);
    for (let i = segments.length - 1; i >= 0; i--) {
      const seg = segments[i];
      // Skip numeric-only segments (IDs) and file extensions
      if (/^\d+$/.test(seg) || /\.\w{2,4}$/.test(seg)) continue;
      // Skip UUID tails. A uuid has dashes, and 0.871% of them contain a
      // hex group that reads as a year (…-1993-4e13-…) — measured over
      // 200k random uuids — so without this guard the id itself wins the
      // loop below and becomes the title: year 1993, make "4e13".
      // Hagerty puts identity in the second-to-last segment behind exactly
      // such an id (/marketplace/auction/1965-Ford-Mustang/{uuid}).
      if (/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(seg)) continue;
      // Must have dashes (slugified) and contain a 4-digit year
      if (seg.includes("-") && /\b(19|20)\d{2}\b/.test(seg)) {
        return cleanSlugTail(seg).replace(/-/g, " ");
      }
    }
    return null;
  } catch {
    return null;
  }
}

function detectSource(url: string): SourceMatch {
  const cc = url.match(/^https:\/\/collectingcars\.com\/for-sale\/([a-zA-Z0-9+-]+)\/?$/);
  if (cc) return { platform: "collecting_cars", externalId: cc[1] };
  const purplewave = url.match(/^https:\/\/(?:www\.)?purplewave\.com\/auction\/(\d{6}[A-Z]?)\/item\/([A-Z]{2}\d{4})\/?$/);
  if (purplewave) return { platform: "purplewave", externalId: `${purplewave[1]}:${purplewave[2]}` };
  const dealer = dealerListing(url);
  if (dealer) return { platform: dealer.platform, externalId: dealer.stock_id };
  const gateway = gatewayListing(url);
  if (gateway) return { platform: "gateway_classics", externalId: gateway.id };
  const mccormick = mccormickTarget(url);
  if (mccormick) return { platform: "mccormicks", externalId: mccormick.id };
  const vicariId = vicariListingId(url);
  if (vicariId) return { platform: "vicari", externalId: vicariId };
  for (const { platform, pattern, extractId } of SOURCE_PATTERNS) {
    const match = url.match(pattern);
    if (match) {
      return { platform, externalId: extractId(match) };
    }
  }
  return { platform: "unknown", externalId: null };
}

// ── Craigslist Share-URL Resolution ─────────────────────────────

const CRAIGSLIST_SHARE_RE = /(?:www\.)?craigslist\.org\/view\/d\//;

/**
 * A share URL can itself be the canonical full detail page. Validate that
 * declaration and read its native post id with the existing detail parser.
 * Legacy redirect pages still resolve their observed regional listing URL.
 * Never manufacture a regional URL or treat the share token as a post id.
 */
async function resolveCraigslistShareUrl(shareUrl: string): Promise<{ url: string | null; postId: string | null; error: string | null }> {
  try {
    const requested = new URL(shareUrl);
    if (requested.protocol !== "https:" || !["www.craigslist.org", "craigslist.org"].includes(requested.hostname) || requested.username || requested.password || requested.port || !/^\/view\/d\/[^/]+\/[\w-]+\/?$/.test(requested.pathname)) {
      return { url: null, postId: null, error: "Invalid Craigslist share URL" };
    }
    const result = await archiveFetch(shareUrl, {
      platform: "craigslist",
      callerName: "ingest",
      useFirecrawl: false,
      directFetchOptions: { publicOnly: true },
      maxAgeSec: 86400,
    });
    const html = result.html ?? "";
    const canonicalTag = html.match(/<link\b[^>]*\brel\s*=\s*["'][^"']*\bcanonical\b[^"']*["'][^>]*>/i)?.[0];
    const canonical = canonicalTag?.match(/\bhref\s*=\s*(["'])([^"']+)\1/i)?.[2];
    if (canonical === requested.href) {
      // A post with no asking price has no JSON-LD name; extractFromHtml reads its title line (2026-10-15).
      const detail = extractFromHtml(html, shareUrl);
      if (detail.post_id && detail.title && detail.description) return { url: shareUrl, postId: detail.post_id, error: null };
      // A self-canonical shell/expired page cannot borrow a recommendation's identity.
      return { url: null, postId: null, error: "Craigslist canonical share page lacks full listing evidence" };
    }
    // A recommendation/body substring is not an authoritative redirect target.
    if (canonical) {
      const target = new URL(canonical);
      const postId = target.pathname.match(/^\/[a-z]{2,4}\/d\/[^/]+\/(\d{6,})\.html$/i)?.[1];
      if (target.protocol === "https:" && /^[a-z0-9-]+\.craigslist\.org$/i.test(target.hostname) && target.hostname !== "www.craigslist.org" && !target.username && !target.password && !target.port && target.href === canonical && postId) {
        return { url: canonical, postId, error: null };
      }
    }
    return { url: null, postId: null, error: result.error || "Craigslist share page has no canonical listing URL" };
  } catch (e) {
    const error = e instanceof Error ? e.message : String(e);
    console.error(`Craigslist share resolution failed for ${shareUrl}:`, error);
    return { url: null, postId: null, error };
  }
}

// ── Price Parser ────────────────────────────────────────────────

function parsePrice(text: string): number | null {
  if (!text) return null;
  const match = text.match(/\$\s*([\d,]+)/);
  if (match) return parseInt(match[1].replace(/,/g, ""));
  const numMatch = text.match(/(\d{1,3}(?:,\d{3})*(?:\.\d{2})?)/);
  if (numMatch) {
    const val = parseInt(numMatch[1].replace(/,/g, ""));
    if (val >= 100 && val <= 10000000) return val;
  }
  return null;
}

// ── Location Parser ─────────────────────────────────────────────

function parseLocation(text: string): { city: string | null; state: string | null } {
  if (!text) return { city: null, state: null };
  // "Greeneville, TN" or "Los Angeles CA"
  const match = text.match(/([A-Za-z\s.]+),?\s+([A-Z]{2})\b/);
  if (match) return { city: match[1].trim(), state: match[2] };
  return { city: null, state: null };
}

// ── Match or Create Vehicle ─────────────────────────────────────

interface MatchResult {
  vehicleId: string;
  isNew: boolean;
  matchTier?: number;       // 1=VIN, 2=URL, 3=YMM+context
  matchConfidence?: number; // 0-1
  matchBasis?: string;      // "repost_shared_photos": a Craigslist re-post matched by its photo files (Tier 2d)
}

interface VehicleEnrichment {
  ccListingId?: string;
  vin?: string | null;
  url?: string | null;
  price?: number | null;
  location?: string | null;
  imageUrl?: string | null;
  imageUrls?: string[];
  description?: string | null;
  /** 'user_input' when a person wrote the description, as the car's own page marks an edit; nothing for a page's words. */
  descriptionSource?: string;
  mileage?: number | null;
  engine?: string | null;
  transmission?: string | null;
  color?: string | null;
  condition?: string | null;
  bodyStyle?: string | null;
  titleStatus?: string | null;
  sellerName?: string | null;
}

/**
 * C7: vehicles.platform_source is the platform key: source_registry.slug where a row exists, else the value the
 * column already uses for that platform. Never NULL for a detected platform; "unknown" stays NULL.
 */
const PLATFORM_SOURCE_SLUG: Record<string, string> = {
  bring_a_trailer: "bringatrailer",
  cars_and_bids: "cars-and-bids",
  barrett_jackson: "barrett-jackson",
  ebay_motors: "ebay-motors",
  hagerty: "hagerty-marketplace",
  vanguard_motors: "vanguard-motors",
};
function platformSourceFor(platform?: string | null): string | null {
  if (!platform || platform === "unknown" || platform === "manual") return null;
  return PLATFORM_SOURCE_SLUG[platform] ?? platform;
}

/** vehicle_images.source value for a given detected platform. */
function imageSourceFor(platform?: string | null): string {
  return platform && platform !== "unknown" && platform !== "manual" ? platform : "ingest";
}

/** Best-effort platform -> observation_sources.slug mapping for condition-claim provenance. */
const PLATFORM_OBSERVATION_SOURCE_SLUG: Record<string, string> = {
  bring_a_trailer: "bat",
  cars_and_bids: "cars-and-bids",
  craigslist: "craigslist",
  facebook_marketplace: "facebook_marketplace",
  "facebook-saved": "facebook-saved",
  hagerty: "hagerty-marketplace",
};

/**
 * Condition is free text with no home on the `vehicles` table (no
 * condition_notes column exists — confirmed against the live schema; see
 * the comment on vehicleData below). Per Entity Resolution Rules, a claim
 * with nowhere to overwrite belongs in vehicle_observations, not dropped.
 * Falls back to the always-present 'user-input' source so this never
 * silently no-ops. Mirrors the existing facebook-saved observation write
 * below (same upsert/content-hash pattern), generalized across platforms.
 * A feed quotes a known platform's public page, so its row carries nobody's
 * account. Under 'user-input' the words are the sender's: the row lands with
 * their account, and the same words from two people are two rows. A signed-in
 * person's call names no platform here (ingestOne), whatever link it brought.
 */
async function recordConditionObservation(
  vehicleId: string,
  platform: string | null | undefined,
  condition: string,
  sourceUrl: string | null,
  userId: string | null,
) {
  try {
    const slug = (platform && PLATFORM_OBSERVATION_SOURCE_SLUG[platform]) || "user-input";
    const submitter = slug === "user-input" ? accountId(userId) : null;
    const { data: srcRow } = await supabaseAdmin
      .from("observation_sources")
      .select("id")
      .eq("slug", slug)
      .single();
    if (!srcRow) {
      console.error(`recordConditionObservation: no observation_sources row for slug "${slug}"`);
      return;
    }
    const contentText = `Condition: ${condition}`;
    const contentHash = await crypto.subtle
      .digest("SHA-256", new TextEncoder().encode(`${slug}:condition:${vehicleId}:${condition}${submitter ? `:${submitter}` : ""}`))
      .then((buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join(""));
    await supabaseAdmin.from("vehicle_observations").upsert({
      vehicle_id: vehicleId,
      vehicle_match_confidence: 1.0,
      observed_at: new Date().toISOString(),
      source_id: srcRow.id,
      source_url: sourceUrl,
      source_identifier: `ingest-condition-${vehicleId}`,
      ...(submitter ? { submitted_by_user_id: submitter } : {}),
      kind: "condition",
      content_text: contentText,
      content_hash: contentHash,
      structured_data: { condition },
    }, { onConflict: "source_id,source_identifier,kind,content_hash", ignoreDuplicates: true });
  } catch (err: any) {
    console.error("recordConditionObservation error (non-fatal):", err.message);
  }
}

async function matchOrCreateVehicle(
  parsed: ParsedVehicle & VehicleEnrichment,
  platform?: string | null,
  opts?: { identityUncertain?: boolean; extractorVehicleId?: string; ccReplay?: boolean; withoutListingUrl?: boolean; soldListing?: boolean },
): Promise<MatchResult> {
  // Only tryAutoEnrich's successful database read-back supplies this id. The
  // source writer has already resolved and written the entity; do not create
  // another one or relabel its sold/high-bid amount as an asking price.
  // Every id below is checked first (./liveMatch.ts): a merged vehicle answers with its keeper, a deleted one is never written to.
  const matcher = liveMatcher(supabaseAdmin);
  if (opts?.extractorVehicleId) {
    const written = await matcher.live([opts.extractorVehicleId]);
    if (written) return { vehicleId: written, isNew: false, matchTier: 2, matchConfidence: 0.99 };
    await matcher.refuse(parsed.url);
    throw new Error(`the extractor's vehicle ${opts.extractorVehicleId} does not exist`);
  }
  // Canonicalize the listing URL once for matching + storage. Per Entity
  // Resolution Rules ("Add URL normalization to entity resolution... extract
  // platform-specific listing IDs"): URL variants (trailing slash, www,
  // query params) of the same listing must resolve to the same vehicle,
  // not fork into a second row because Tier 2c does an exact string match.
  const canonicalUrl = parsed.url ? (normalizeListingUrl(parsed.url)?.normalized ?? parsed.url) : null;

  if (platform === "collecting_cars" && canonicalUrl) {
    const owners = await supabaseAdmin.from("vehicles").select("id,listing_url,vin,year,make,status,deleted_at,merged_into_vehicle_id,origin_metadata")
      .eq("listing_url", canonicalUrl).is("deleted_at", null).limit(2);
    if (owners.error) throw Error("cc_listing_owner_unavailable");
    const owner = collectingCarsOwner(owners.data ?? [], { ...parsed, listing_id: parsed.ccListingId, url: canonicalUrl } as any);
    if (owner) {
      await enrichVehicle(owner, parsed, platform);
      return { vehicleId: owner, isNew: false, matchTier: 2, matchConfidence: 0.99 };
    }
    if (opts?.ccReplay) throw Error('cc_replay_existing_url_owner_required');
    if (!parsed.model) throw Error("cc_listing_owner_missing_for_unknown_model");
  }

  // ── Tier 1: VIN match (confidence 0.99) ───────────────────────
  // VIN is definitive identity for post-1981 vehicles.
  // CC native capture admission requires the exact current URL owner. Generic
  // aliases (including a deleted VIN match) must not enrich a foreign record
  // before that admission guard runs. With no owner, use normal creation below.
  if (parsed.vin && platform !== "collecting_cars") {
    const vinMatch = await matcher.byVin(parsed.vin);
    if (vinMatch) {
      await enrichVehicle(vinMatch, parsed, platform);
      return { vehicleId: vinMatch, isNew: false, matchTier: 1, matchConfidence: 0.99 };
    }
  }

  // ── Tier 2a: URL match in marketplace_listings ────────────────
  if (parsed.url && platform !== "collecting_cars") {
    const { data: urlRows } = await supabaseAdmin
      .from("marketplace_listings")
      .select("vehicle_id")
      .eq("url", parsed.url)
      .not("vehicle_id", "is", null)
      .limit(10);

    const urlMatch = await matcher.live((urlRows ?? []).map((r: { vehicle_id: string }) => r.vehicle_id));
    if (urlMatch) {
      await enrichVehicle(urlMatch, parsed, platform);
      return { vehicleId: urlMatch, isNew: false, matchTier: 2, matchConfidence: 0.99 };
    }
  }

  // ── Tier 2a': the held Facebook listing, by its id ────────────
  // marketplace_listings is keyed on facebook_id; its url is stored with www and a trailing slash, so the raw url
  // match above misses a listing this function is handed in the short form.
  const facebookItemId = platform === "facebook_marketplace" ? parsed.url?.match(/\/marketplace\/item\/(\d+)/)?.[1] ?? null : null;
  if (facebookItemId) {
    const { data: heldRow } = await supabaseAdmin
      .from("marketplace_listings")
      .select("vehicle_id")
      .eq("facebook_id", facebookItemId)
      .not("vehicle_id", "is", null)
      .maybeSingle();
    const heldMatch = await matcher.live([heldRow?.vehicle_id]);
    if (heldMatch) {
      await enrichVehicle(heldMatch, parsed, platform);
      return { vehicleId: heldMatch, isNew: false, matchTier: 2, matchConfidence: 0.99, matchBasis: "facebook_id" };
    }
  }

  // ── Tier 2b: URL match in vehicle_events.source_url ───────────
  if (parsed.url && platform !== "collecting_cars") {
    const { data: eventRows } = await supabaseAdmin
      .from("vehicle_events")
      .select("vehicle_id")
      .eq("source_url", parsed.url)
      .not("vehicle_id", "is", null)
      .limit(10);

    const eventUrlMatch = await matcher.live((eventRows ?? []).map((r: { vehicle_id: string }) => r.vehicle_id));
    if (eventUrlMatch) {
      await enrichVehicle(eventUrlMatch, parsed, platform);
      return { vehicleId: eventUrlMatch, isNew: false, matchTier: 2, matchConfidence: 0.99 };
    }
  }

  // ── Tier 2c: the listing key in vehicles.listing_url ──────────
  // One listing, one key (normalize_listing_url_key): another writer's spelling of the same url (www, trailing
  // slash, query) is the same listing. vehicle_for_listing_key follows a merged holder to the survivor. The raw
  // string match below stays as the fallback when the key read fails.
  if (canonicalUrl && platform !== "collecting_cars") {
    const keyRead = await supabaseAdmin.rpc("vehicle_for_listing_key", { p_url: canonicalUrl });
    if (keyRead.error) console.error("vehicle_for_listing_key error (falling back to the raw url):", keyRead.error.message);
    const keyMatch = await matcher.live([typeof keyRead.data === "string" ? keyRead.data : null]);
    if (keyMatch) {
      await enrichVehicle(keyMatch, parsed, platform);
      return { vehicleId: keyMatch, isNew: false, matchTier: 2, matchConfidence: 0.95, matchBasis: "listing_key" };
    }
    // The key read skips deleted vehicles. This one sees them, so a listing whose vehicle was deleted is refused below, not minted again.
    const { data: listingRows } = await supabaseAdmin
      .from("vehicles")
      .select("id")
      .eq("listing_url", canonicalUrl)
      .limit(10);

    const listingUrlMatch = await matcher.live((listingRows ?? []).map((r: { id: string }) => r.id));
    if (listingUrlMatch) {
      await enrichVehicle(listingUrlMatch, parsed, platform);
      return { vehicleId: listingUrlMatch, isNew: false, matchTier: 2, matchConfidence: 0.95 };
    }
  }

  // ── Tier 2d: a Craigslist re-post (shared photo files) ────────
  // A re-post has a new post id and share token and usually no VIN, so no tier above can link it. Photo ids are the same on
  // every post that carries the file. See ./repostMatch.ts for the guards; the post still lands its own listing episode.
  if (platform === "craigslist") {
    const repost = await findCraigslistRepost(supabaseAdmin, parsed);
    if (repost) {
      console.log(`[ingest] craigslist re-post of ${repost.vehicleId}: ${repost.shared} shared photos (${Math.round(repost.ratio * 100)}% of the smaller set)`);
      await enrichVehicle(repost.vehicleId, parsed, platform);
      return { vehicleId: repost.vehicleId, isNew: false, matchTier: 2, matchConfidence: 0.97, matchBasis: "repost_shared_photos" };
    }
  }

  await matcher.refuse(parsed.url);

  // ── Tier 3: Year+Make+Model fuzzy match ───────────────────────
  // Only attempt if we have all three identity fields.
  // Does NOT auto-link — collects candidates for merge_proposals after vehicle creation.
  // Per Entity Resolution Rules: "False splits are acceptable. False merges are catastrophic."
  interface MergeCandidate {
    existingVehicleId: string;
    confidence: number;
    reasons: string[];
    evidence: Record<string, unknown>;
  }
  const mergeCandidates: MergeCandidate[] = [];

  if (parsed.year && parsed.make && parsed.model) {
    const { data: ymmCandidates } = await supabaseAdmin
      .from("vehicles")
      .select("id, vin, location, mileage, sale_price, asking_price, listing_url")
      .eq("year", parsed.year)
      .eq("make", parsed.make)
      .eq("model", parsed.model)
      .is("deleted_at", null)
      .limit(5);

    // When identity resolution itself is uncertain (e.g. an unresolved
    // Craigslist share URL, where Tier 2 URL-matching cannot run at all),
    // fall back to the Tier-3 circumstantial-evidence floor (0.50, per
    // Entity Resolution Rules) instead of the default 0.60 threshold, so a
    // same-platform YMM match still produces a reviewable merge_proposal
    // candidate instead of a fully silent duplicate. Rule #10: "When in
    // doubt, create a candidate link and wait for more evidence."
    const linkThreshold = opts?.identityUncertain ? 0.50 : 0.60;

    if (ymmCandidates && ymmCandidates.length > 0) {
      for (const candidate of ymmCandidates) {
        let confidence = 0.50; // Base: year+make+model match
        const reasons: string[] = ["year+make+model match"];

        // Location overlap boosts confidence
        if (parsed.location && candidate.location) {
          const parsedLoc = parsed.location.toLowerCase().trim();
          const candLoc = candidate.location.toLowerCase().trim();
          if (parsedLoc === candLoc) {
            confidence += 0.15;
            reasons.push("exact location match");
          } else if (parsedLoc.split(",")[0]?.trim() === candLoc.split(",")[0]?.trim()) {
            confidence += 0.08;
            reasons.push("city match");
          }
        }

        // Mileage within 5% boosts confidence (mileage decays over time)
        if (parsed.mileage && candidate.mileage) {
          const diff = Math.abs(parsed.mileage - candidate.mileage);
          const pct = diff / Math.max(parsed.mileage, candidate.mileage);
          if (pct <= 0.01) {
            confidence += 0.12;
            reasons.push("mileage within 1%");
          } else if (pct <= 0.05) {
            confidence += 0.06;
            reasons.push("mileage within 5%");
          }
        }

        // Price within 10% is a signal (same car re-listed at similar price)
        const candPrice = candidate.sale_price || candidate.asking_price;
        if (parsed.price && candPrice) {
          const priceDiff = Math.abs(parsed.price - candPrice);
          const pricePct = priceDiff / Math.max(parsed.price, candPrice);
          if (pricePct <= 0.05) {
            confidence += 0.08;
            reasons.push("price within 5%");
          } else if (pricePct <= 0.10) {
            confidence += 0.04;
            reasons.push("price within 10%");
          }
        }

        // Only propose if confidence reaches threshold
        if (confidence >= linkThreshold) {
          mergeCandidates.push({
            existingVehicleId: candidate.id,
            confidence: Math.min(confidence, 0.99),
            reasons,
            evidence: {
              ingest_url: parsed.url,
              ingest_year: parsed.year,
              ingest_make: parsed.make,
              ingest_model: parsed.model,
              ingest_location: parsed.location,
              ingest_price: parsed.price,
              ingest_mileage: parsed.mileage,
              candidate_id: candidate.id,
              candidate_location: candidate.location,
              candidate_mileage: candidate.mileage,
              candidate_price: candPrice,
            },
          });
        }
      }
    }
  }

  // ── No definitive match: Create new vehicle ───────────────────
  const vehicleData: Record<string, any> = {
    year: parsed.year,
    make: parsed.make,
    model: parsed.model,
    vin: parsed.vin || null,
    status: "discovered",
    primary_image_url: parsed.imageUrl || (parsed.imageUrls?.[0]) || null,
    source: platform && platform !== "unknown" ? platform : null,
    platform_source: platformSourceFor(platform), // C7: the platform key
  };
  // A block-house appearance does not establish current availability. Do not inherit the DB's "available" default.
  // Nor does a dealer page that says the car is already sold.
  if (["vicari", "mccormicks"].includes(platform ?? "") || opts?.soldListing) vehicleData.sale_status = null;
  // A Craigslist post is a live classified when we read it. The column defaulted to false for every one of them
  // (1,053 of 1,053 created in two days, 2026-10-15) while sale_status said "available".
  if (platform === "craigslist") vehicleData.is_for_sale = true;
  // A model read from the post's own text (craigslistBlip.modelFromText) says so; the span is on the observation.
  if (parsed.modelSource) vehicleData.model_source = parsed.modelSource;

  // Populate everything we have (real vehicles columns only — the table has
  // engine_type, not engine, and no condition_notes column)
  if (parsed.description) {
    vehicleData.description = parsed.description;
    if (parsed.descriptionSource) vehicleData.description_source = parsed.descriptionSource;
  }
  if (parsed.mileage) vehicleData.mileage = parsed.mileage;
  if (parsed.engine) vehicleData.engine_type = parsed.engine;
  if (parsed.transmission) vehicleData.transmission = parsed.transmission;
  if (parsed.color) vehicleData.color = parsed.color;
  if (parsed.bodyStyle) vehicleData.body_style = parsed.bodyStyle;
  if (parsed.titleStatus) vehicleData.title_status = parsed.titleStatus;
  if (parsed.sellerName) vehicleData.seller_name = parsed.sellerName;
  if (parsed.price != null) {
    vehicleData.asking_price = parsed.price;
    vehicleData.price = Math.round(parsed.price);
  }
  if (parsed.location) {
    vehicleData.location = parsed.location;
    const { city, state } = parseLocation(parsed.location);
    if (city && state) {
      vehicleData.city = city;
      vehicleData.state = state;
    }
  }
  // A Craigslist card leaves listing_url empty: the poller reads a URL on vehicles.listing_url as already read, and the
  // detail ingest must still reach the post (it matches this vehicle by the card episode's URL, Tier 2b).
  if (canonicalUrl && !opts?.withoutListingUrl) vehicleData.listing_url = canonicalUrl;
  if (canonicalUrl) {
    if (platform && platform !== "unknown" && platform !== "manual") {
      vehicleData.listing_source = platform;
    }
  }

  const { result: { data: newVehicle, error }, heldBy } = await writeWithoutHeldVin(supabaseAdmin, vehicleData,
    (row) => supabaseAdmin.from("vehicles").insert(row).select("id").single());

  if (error) {
    throw new Error(`Failed to create vehicle: ${error.message}`);
  }
  if (heldBy) await keepHeldVin(supabaseAdmin, writeObservation, { vehicleId: newVehicle.id, vin: vehicleData.vin, heldBy, url: parsed.url, platform });
  // Placeholder odometers (99999, 123456, ...) stay on the row but are flagged suspect so readers skip them.
  await flagPlaceholderMileage(supabaseAdmin, newVehicle.id, vehicleData.mileage as number | null | undefined, `ingest_${platform || "unknown"}`, parsed.url || null);

  // If we have multiple images, insert them to vehicle_images
  const allImages = parsed.imageUrls || (parsed.imageUrl ? [parsed.imageUrl] : []);
  if (allImages.length > 0) {
    const imageRows = allImages.map((url: string, i: number) => ({
      vehicle_id: newVehicle.id,
      image_url: url,
      position: i,
      display_order: i,
      is_primary: i === 0,
      source: imageSourceFor(platform),
      is_external: true,
      ai_processing_status: "skipped", // not requested: see the matched path below
      source_url: parsed.url || null,
    }));
    // (Deployed 2026-10-15 with #1531: #1528's deploy died on its migration before the functions step.)
    const imgWrite = await insertMissingVehicleImages(supabaseAdmin, newVehicle.id, imageRows);
    if (imgWrite.error) console.error(`[ingest] vehicle_images insert ${newVehicle.id}: ${imgWrite.error.message}`);
  }

  // ── Create merge proposals for Tier 3 candidates ──────────────
  // Now that the new vehicle exists, we can properly reference it.
  // Per Entity Resolution Rules: Tier 3 does NOT auto-link.
  // Human/AI reviews the proposal and decides whether to merge.
  for (const candidate of mergeCandidates) {
    try {
      await supabaseAdmin
        .from("merge_proposals")
        .upsert({
          vehicle_a_id: candidate.existingVehicleId,
          vehicle_b_id: newVehicle.id,
          detection_source: "ingest-entity-resolution",
          ai_decision: "REVIEW",
          ai_confidence: candidate.confidence,
          ai_reasoning: candidate.reasons.join("; "),
          match_tier: 3,
          match_reason: candidate.reasons.join("; "),
          confidence: candidate.confidence,
          proposed_by: "ingest",
          proposed_at: new Date().toISOString(),
          status: "pending",
          evidence: candidate.evidence,
        }, { onConflict: "vehicle_a_id,vehicle_b_id", ignoreDuplicates: true });
    } catch (propErr: any) {
      // Non-fatal: merge proposal creation failure shouldn't block ingestion
      console.error("Merge proposal creation error:", propErr.message);
    }
  }

  return { vehicleId: newVehicle.id, isNew: true };
}

// Enrich an existing vehicle with new data (only fill NULLs, don't overwrite)
async function enrichVehicle(vehicleId: string, data: VehicleEnrichment, platform?: string | null) {
  const { data: existing } = await supabaseAdmin
    .from("vehicles")
    .select("description, mileage, engine_type, transmission, color, body_style, title_status, seller_name, asking_price, primary_image_url, location, city, state, listing_url, listing_source, vin, platform_source")
    .eq("id", vehicleId)
    .single();

  if (!existing) return;

  const updates: Record<string, any> = {};
  if (!existing.platform_source && platformSourceFor(platform)) updates.platform_source = platformSourceFor(platform); // C7

  if (!existing.description && data.description) {
    updates.description = data.description;
    if (data.descriptionSource) updates.description_source = data.descriptionSource;
  }
  if (!existing.mileage && data.mileage) updates.mileage = data.mileage;
  if (!existing.engine_type && data.engine) updates.engine_type = data.engine;
  if (!existing.transmission && data.transmission) updates.transmission = data.transmission;
  if (!existing.color && data.color) updates.color = data.color;
  if (!existing.body_style && data.bodyStyle) updates.body_style = data.bodyStyle;
  if (!existing.title_status && data.titleStatus) updates.title_status = data.titleStatus;
  if (!existing.seller_name && data.sellerName) updates.seller_name = data.sellerName;
  if (!existing.asking_price && data.price != null) updates.asking_price = data.price;
  if (!existing.primary_image_url && (data.imageUrl || data.imageUrls?.[0])) {
    updates.primary_image_url = data.imageUrl || data.imageUrls![0];
  }
  if (!existing.location && data.location) {
    updates.location = data.location;
    if (!existing.city && !existing.state) {
      const { city, state } = parseLocation(data.location);
      if (city && state) {
        updates.city = city;
        updates.state = state;
      }
    }
  }
  if (!existing.listing_url && data.url) {
    updates.listing_url = normalizeListingUrl(data.url)?.normalized ?? data.url;
    if (!existing.listing_source && platform && platform !== "unknown" && platform !== "manual") {
      updates.listing_source = platform;
    }
  }
  if (!existing.vin && data.vin) updates.vin = data.vin;

  if (Object.keys(updates).length > 0) {
    // A VIN a deleted vehicle holds would refuse the whole update: the other fields still land.
    const { result, heldBy } = await writeWithoutHeldVin(supabaseAdmin, updates,
      (row) => supabaseAdmin.from("vehicles").update(row).eq("id", vehicleId));
    if (result.error) console.error(`[ingest] vehicle fill ${vehicleId}: ${result.error.message}`);
    if (heldBy) await keepHeldVin(supabaseAdmin, writeObservation, { vehicleId, vin: updates.vin, heldBy, url: data.url, platform });
    if (updates.mileage) await flagPlaceholderMileage(supabaseAdmin, vehicleId, updates.mileage as number, `ingest_${platform || "unknown"}`, data.url || null);
  }

  // Add any new images
  const allImages = data.imageUrls || (data.imageUrl ? [data.imageUrl] : []);
  if (allImages.length > 0) {
    // Check which images already exist
    const { data: existingImages } = await supabaseAdmin
      .from("vehicle_images")
      .select("id, image_url, is_primary, is_duplicate, vision_gate_status")
      .eq("vehicle_id", vehicleId);

    if (platform === "craigslist") {
      // The gallery at full size: add what is missing, supersede the 600x450 rows (never delete). See craigslistImages.ts.
      const plan = planCraigslistImages(existingImages || [], allImages);
      if (plan.insert.length > 0) {
        const applied = await applyCraigslistImagePlan(supabaseAdmin, { vehicleId, sourceUrl: data.url || null, source: imageSourceFor(platform), plan });
        if (applied.errors.length) console.error(`[ingest] craigslist images ${vehicleId}: ${applied.errors.slice(0, 3).join("; ")}`);
      }
      return;
    }

    const existingUrls = new Set((existingImages || []).map((i: any) => i.image_url));
    const newImages = allImages.filter((url: string) => !existingUrls.has(url));

    if (newImages.length > 0) {
      const hasPrimary = !!existing.primary_image_url;
      const imageRows = newImages.map((url: string, i: number) => ({
        vehicle_id: vehicleId,
        image_url: url,
        is_primary: !hasPrimary && i === 0,
        source: imageSourceFor(platform),
        is_external: true,
        ai_processing_status: "skipped", // listing photos are not analyzed unless someone asks; "pending" fires the photo pipeline per row
        source_url: data.url || null,
      }));
      // A revisit never re-adds a photo the vehicle already holds (_shared/vehicleImageWrite.ts).
      const imgWrite = await insertMissingVehicleImages(supabaseAdmin, vehicleId, imageRows);
      if (imgWrite.error) console.error(`[ingest] vehicle_images insert ${vehicleId}: ${imgWrite.error.message}`);

      // Update primary_image_url if vehicle didn't have one
      if (!hasPrimary) {
        await supabaseAdmin.from("vehicles")
          .update({ primary_image_url: newImages[0] })
          .eq("id", vehicleId);
      }
    }
  }
}

// ── Auto-Enrichment via Existing Extractors ──────────────────────

interface EnrichedData {
  cc_capture?: CollectingCarsCapture;
  dealer_capture?: DealerCapture;
  gateway_capture?: GatewayCapture;
  mccormick_receipt?: Record<string, unknown>;
  vicari_receipt?: Record<string, unknown>;
  vehicle_id?: string;
  year?: number | null;
  make?: string | null;
  model?: string | null;
  price?: number | null;
  description?: string | null;
  image_url?: string | null;
  image_urls?: string[] | null;
  vin?: string | null;
  mileage?: number | null;
  engine?: string | null;
  transmission?: string | null;
  color?: string | null;
  body_style?: string | null;
  title_status?: string | null;
  condition?: string | null;
  location?: string | null;
  seller_name?: string | null;
  /** Canonicalized listing URL the extractor actually wrote to `vehicles.listing_url`, if it differs from the input URL. */
  listing_url?: string | null;
  /** When the listing went up, if the extractor read it (ClassicCars and KSL events; ISO). */
  posted_at?: string | null;
  /** The seller class the source states (KSL sellerType, ClassicCars Listed By), as written. */
  seller_type_raw?: string | null;
  /** Craigslist only: the post's attribute block, id and clocks, as extract-craigslist read them (see ./craigslistCapture.ts). */
  capture?: CraigslistCapture | null;
}

type EnrichResult =
  | { ok: true; data: EnrichedData }
  | { ok: false; skipped?: boolean; error: string; cc_noncar?: Record<string, unknown> };

async function tryAutoEnrich(url: string, platform: string, ccPin?: CcSnapshotPin): Promise<EnrichResult> {
  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = projectSecretKey()!;

  if (isDealerPlatform(platform)) {
    try {
      const capture = await prepareDealerCapture(supabaseAdmin, url);
      return { ok: true, data: { ...capture.fields, listing_url: capture.fields.url, dealer_capture: capture } };
    } catch (e) { return { ok: false, error: e instanceof Error ? e.message : String(e) }; }
  }

  if (platform === "gateway_classics") {
    try {
      const capture = await prepareGatewayCapture(supabaseAdmin, url);
      return { ok: true, data: { ...capture.fields, listing_url: capture.fields.url, gateway_capture: capture } };
    } catch (e) { return { ok: false, error: e instanceof Error ? e.message : String(e) }; }
  }

  if (platform === "mccormicks") {
    try {
      const data = await ingestMcCormick(url, { supabase: supabaseAdmin, archiveFetch, writeObservation,
        matchVehicle: (fields) => vehicleOrNone(matchOrCreateVehicle(fields, "mccormicks")) });
      return { ok: true, data: { ...data, vehicle_id: data.vehicle_id ?? undefined } };
    } catch (e) { return { ok: false, error: e instanceof Error ? e.message : String(e) }; }
  }

  if (platform === "vicari") {
    try {
      const data = await ingestVicari(url, { supabase: supabaseAdmin, archiveFetch,
        matchVehicle: (fields) => vehicleOrNone(matchOrCreateVehicle(fields, "vicari")) });
      return { ok: true, data: { ...data, vehicle_id: data.vehicle_id ?? undefined } };
    } catch (e) { return { ok: false, error: e instanceof Error ? e.message : String(e) }; }
  }

  // BaT delegates to extract-bat-core, a self-contained writer (it creates or
  // conservatively updates the vehicle row itself, resolving by
  // discovery_url/bat_auction_url/listing_url/VIN). complete-bat-import — the
  // old mapping — was deleted in the March triage; its 404 left BaT rows
  // slug-shallow (found 2026-07-02). We call the writer, read the row back,
  // and return its fields; the downstream Tier-2 listing_url match links the
  // discovery to the same row instead of double-creating.
  if (platform === "bring_a_trailer") {
    try {
      const resp = await fetch(`${supabaseUrl}/functions/v1/extract-bat-core`, {
        method: "POST",
        headers: {
          "Authorization": `Bearer ${serviceKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ url }),
        signal: AbortSignal.timeout(75_000),
      });
      if (!resp.ok) {
        const bodyText = await resp.text().catch(() => "");
        return { ok: false, error: `extract-bat-core HTTP ${resp.status}: ${bodyText.slice(0, 200)}` };
      }
      const core = await resp.json();
      if (core.success === false || core.error) {
        return { ok: false, error: core.error || "extract-bat-core returned success=false" };
      }
      const batVehicleId =
        core.created_vehicle_ids?.[0] || core.updated_vehicle_ids?.[0] || null;
      if (!batVehicleId) {
        return { ok: false, error: "extract-bat-core wrote no vehicle (no created/updated ids)" };
      }
      // extract-bat-core only writes core identity/spec fields — it does NOT
      // extract comments (its own header comment says so: "Comments/bids are
      // handled separately by extract-auction-comments"). The documented
      // orchestrator that used to chain the two (complete-bat-import) is not
      // deployed (404 — confirmed 2026-07-07, same finding as the BaT-slug-
      // shallow incident this delegation branch already works around).
      // continuous-queue-processor independently chains extract-auction-
      // comments, but only for items routed through import_queue — this
      // ingest path bypasses that queue entirely, so without this trigger a
      // BaT vehicle created here would never get its auction_comments rows.
      // Fire-and-forget, gated on "no comments yet" so re-enrichment of an
      // already-matched vehicle doesn't redundantly re-extract every time.
      const { count: existingCommentCount } = await supabaseAdmin
        .from("auction_comments")
        .select("id", { count: "exact", head: true })
        .eq("vehicle_id", batVehicleId);
      if (!existingCommentCount) {
        fetch(`${supabaseUrl}/functions/v1/extract-auction-comments`, {
          method: "POST",
          headers: {
            "Authorization": `Bearer ${serviceKey}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ auction_url: url, vehicle_id: batVehicleId }),
          signal: AbortSignal.timeout(120_000),
        }).catch((e: any) => console.warn(`Comment extraction trigger failed for ${batVehicleId}:`, e instanceof Error ? e.message : String(e)));
      }
      const { data: row, error: rowError } = await supabaseAdmin
        .from("vehicles")
        .select(
          "year, make, model, vin, mileage, color, transmission, body_style, title_status, description, sale_price, high_bid, price, asking_price, listing_location, primary_image_url, bat_seller"
        )
        .eq("id", batVehicleId)
        .maybeSingle();
      if (rowError || !row) {
        return { ok: false, error: `extract-bat-core wrote ${batVehicleId} but read-back failed: ${rowError?.message || "no row"}` };
      }
      return {
        ok: true,
        data: {
          year: row.year || null,
          make: row.make || null,
          model: row.model || null,
          price: row.sale_price || row.high_bid || row.price || row.asking_price || null,
          description: row.description || null,
          image_url: row.primary_image_url || null,
          image_urls: null, // extract-bat-core manages vehicle_images itself
          vin: row.vin || null,
          mileage: row.mileage || null,
          engine: null,
          transmission: row.transmission || null,
          color: row.color || null,
          body_style: row.body_style || null,
          title_status: row.title_status || null,
          condition: null,
          location: row.listing_location || null,
          seller_name: row.bat_seller || null,
          // extract-bat-core writes vehicles.listing_url through its own
          // canonicalUrl() (strips trailing slash). Adopting the exact
          // string it returns — rather than re-deriving it — guarantees
          // the downstream Tier-2c match in matchOrCreateVehicle finds
          // this same row instead of missing on a trailing-slash/www
          // mismatch and creating a duplicate vehicle for the same auction.
          listing_url: core.listing_url || null,
        },
      };
    } catch (err: any) {
      return { ok: false, error: `extract-bat-core delegate: ${err?.message || String(err)}` };
    }
  }

  // Map platform to extractor edge function
  const extractors: Record<string, string> = {
    craigslist: "extract-craigslist", // deterministic; no generic AI retry after an access denial
    cars_and_bids: "extract-cars-and-bids-core",
    hagerty: "extract-hagerty-listing",
    pcarmarket: "import-pcarmarket-listing",
    mecum: "extract-mecum",
    barrett_jackson: "extract-barrett-jackson",
  };

  // Use dedicated extractor if available, otherwise fall back to generic AI extraction
  const hostExtractors: Record<string, string> = {
    "goodingco.com": "extract-gooding",
    "rmsothebys.com": "extract-rmsothebys",
    "bonhams.com": "extract-bonhams",
    "cars.bonhams.com": "extract-bonhams",
    "broadarrowauctions.com": "extract-broad-arrow",
    "cars.ksl.com": "extract-ksl", // deterministic (page payload); no LLM
    "collectingcars.com": "extract-collecting-cars", // deterministic (page payload via Firecrawl); no LLM
    "classiccars.com": "extract-classiccars", // deterministic (page JSON-LD + attribute panel); no LLM
  };
  const host = new URL(url).hostname.replace(/^www\./, "").toLowerCase();
  const extractorName = extractors[platform] || hostExtractors[host] || "extract-vehicle-data-ai";

  try {
    const resp = await fetch(`${supabaseUrl}/functions/v1/${extractorName}`, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${serviceKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ url, save_to_db: platform !== "craigslist", ...(ccPin ? { cc_snapshot: ccPin } : {}), ...(extractorName === "extract-rmsothebys" ? { action: "extract" } : {}) }),
      signal: AbortSignal.timeout(75_000),
    });

    if (!resp.ok) {
      const bodyText = await resp.text().catch(() => "");
      return { ok: false, error: `${extractorName} HTTP ${resp.status}: ${bodyText.slice(0, 200)}` };
    }

    const result = await resp.json();

    // Editorial gate: extractor looked at the page and said "not a vehicle listing"
    if (result.skipped === true) {
      if (platform === "collecting_cars") {
        const c = result.source_capture, f = result.extracted, canonical = url.replace(/\/$/, "");
        if (ccPin || result.success !== false || result.error || c?.source_url !== canonical || f?.url !== canonical
          || !["plate", "part", "bike", "boat"].includes(f?.lot_type) || !/^\d+$/.test(f?.listing_id ?? "")
          || !/^[0-9a-f-]{36}$/.test(c?.snapshot_id ?? "") || !/^[0-9a-f]{64}$/.test(c?.sha256 ?? "")
          || !Number.isFinite(Date.parse(c?.observed_at)) || Date.parse(c.observed_at) > Date.now())
          return { ok: false, error: "cc_noncar_capture_invalid" };
        return { ok: false, skipped: true, error: `quality_gate_reject: Collecting Cars car intake excludes native lot type ${f.lot_type}`,
          cc_noncar: { ...c, listing_id: f.listing_id, lot_type: f.lot_type } };
      }
      return { ok: false, skipped: true, error: result.skip_reason || result.reason || `${extractorName} skipped this page` };
    }
    if (result.success === false || result.error) {
      return { ok: false, error: result.error || `${extractorName} returned success=false` };
    }

    // Normalize across extractors (they have slightly different schemas):
    //   extract-vehicle-data-ai → { success, data: {...} }
    //   extract-craigslist      → { success, extracted: {...} }
    //   complete-bat-import     → { success, listing: {...} }
    //   others                  → { vehicle: {...} } or flat
    let vehicle = result.data || result.extracted || result.vehicle || result.listing || result;
    // Dedicated writers return summaries (Mecum's images is a count and its
    // description is "N chars"). Read their persisted row, never ingest that
    // summary as source testimony. Adopt the writer's URL to avoid a second
    // entity when it canonicalized www/trailing slashes.
    const writtenId = result.vehicle_id || result._db?.vehicle_id;
    if (writtenId) {
      const { data: row, error } = await supabaseAdmin.from("vehicles")
        .select("year,make,model,vin,mileage,color,transmission,body_style,title_status,description,sale_price,high_bid,price,asking_price,listing_location,primary_image_url,listing_url")
        .eq("id", writtenId).maybeSingle();
      if (error || !row) return { ok: false, error: `${extractorName} vehicle read-back failed: ${error?.message || "no row"}` };
      vehicle = row;
    }

    // Extraction that produced no identity is a failure, not an enrichment
    if (!vehicle || (!vehicle.year && !vehicle.make && !vehicle.vin)) {
      return { ok: false, error: `${extractorName} returned no identity fields (year/make/vin)` };
    }

    const ccCapture = platform === 'collecting_cars' ? collectingCarsCapture(result, url.replace(/\/$/, '')) : undefined;
    if (ccPin && (!ccCapture || ccCapture.snapshot_id !== ccPin.snapshot_id || ccCapture.sha256 !== ccPin.expected_sha256
      || !['sold', 'unsold'].includes(ccCapture.fields.stage ?? '') || result.replay?.kind !== 'pinned_closed_listing'))
      throw Error('cc_replay_receipt_mismatch');
    return {
      ok: true,
      data: {
        cc_capture: ccCapture,
        year: vehicle.year || null,
        make: vehicle.make || null,
        model: vehicle.model || null,
        price: vehicle.sale_price || vehicle.sold_price || vehicle.asking_price || vehicle.price || null,
        description: vehicle.description || vehicle.listing_description || null,
        image_url: vehicle.primary_image_url || vehicle.image_url || vehicle.images?.[0] || vehicle.image_urls?.[0] || null,
        image_urls: Array.isArray(vehicle.image_urls) ? vehicle.image_urls : Array.isArray(vehicle.images) ? vehicle.images : null,
        vin: vehicle.vin || null,
        mileage: vehicle.mileage || null,
        engine: vehicle.engine || vehicle.engine_type || null,
        transmission: vehicle.transmission || null,
        color: vehicle.exterior_color || vehicle.color || null,
        body_style: vehicle.body_style || vehicle.body_type || null,
        title_status: vehicle.title_status || null,
        condition: vehicle.condition || null,
        location: vehicle.location || vehicle.listing_location || null,
        seller_name: vehicle.seller || vehicle.seller_username || vehicle.seller_name || null,
        listing_url: vehicle.listing_url || (typeof vehicle.url === "string" ? vehicle.url : null),
        vehicle_id: writtenId || undefined,
        posted_at: typeof vehicle.posted_at === "string" ? vehicle.posted_at : null,
        seller_type_raw: typeof vehicle.seller_type === "string" ? vehicle.seller_type : null,
        capture: platform === "craigslist" ? pickCapture(vehicle) : null,
      },
    };
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    console.error(`Auto-enrich failed for ${platform}:`, msg);
    return { ok: false, error: `${extractorName}: ${msg}` };
  }
}

// ── Single Ingestion ────────────────────────────────────────────

interface IngestInput {
  cc_snapshot?: CcSnapshotPin;
  /** A Craigslist search card (poll-listing-feeds/cards.ts): land from the card alone, no share resolution, no detail fetch. */
  craigslist_card?: unknown;
  url?: string;
  text?: string;
  year?: number;
  make?: string;
  model?: string;
  vin?: string;
  price?: number;
  location?: string;
  seller_name?: string;
  notes?: string;
  tags?: string[];
  image_url?: string;
  image_urls?: string[];
  description?: string;
  mileage?: number;
  engine?: string;
  transmission?: string;
  color?: string;
  condition?: string;
  body_style?: string;
  title_status?: string;
  /** When the listing went up, if the caller read it at the source (ISO). Used for the classified
   * event's listing_posted_at when auto-enrichment did not supply one (e.g. extract-facebook-marketplace
   * integration, which sends enrich: false with the capture's own clock). */
  posted_at?: string | null;
  enrich?: boolean; // attempt to auto-enrich from source URL
  _source?: string; // source hint from caller (e.g. "facebook_saved")
  sold?: boolean; // sold status from caller
  // Parse-only mode: detect platform + parse identity, WRITE NOTHING, return
  // status "preview". For form prefill — creation stays at the caller's explicit
  // submit (Sign tier — .claude/rules/liveness-and-intent.md).
  preview?: boolean;
}

interface IngestResult {
  /** Craigslist search card only: how its listing episode and place landed. */
  card_landing?: { event: string; place: string };
  dealer_receipt?: Record<string, unknown>;
  gateway_receipt?: Record<string, unknown>;
  mccormick_receipt?: Record<string, unknown>;
  vicari_receipt?: Record<string, unknown>;
  status: "created" | "matched" | "duplicate" | "rejected" | "error" | "preview" | "unresolved";
  vehicle_id?: string | null;
  discovery_id?: string | null;
  is_new_vehicle?: boolean;
  source?: string | null;
  external_id?: string | null;
  error?: string;
  // Why a submission was rejected (minimum-viability gate)
  reason?: string;
  // Enrichment failed but platform was recognized — vehicle created with honest fields only
  enrichment_error?: string;
  // Validation gate fields (present when status=rejected or flagged)
  quality_score?: number;
  issues?: string[];
  suggestions?: Record<string, string>;
  needs_review?: boolean;
  /** Only when a person sent notes: whether their keyed note holds them now. */
  note_kept?: boolean;
  // preview mode only: what was parsed without writing
  parsed?: { year: number | null; make: string | null; model: string | null };
  price?: number | null;
  location?: string | null;
  // Craigslist only: the post's id, clocks and attribute block (and, once a vehicle exists, how the landing went).
  // The poller copies it onto the import_queue ledger row, so the ledger carries what the page said.
  listing_capture?: Record<string, unknown>;
  collecting_cars_noncar?: Record<string, unknown>;
  // Craigslist only: the unresolved-listing observation written when the post names no model (status "unresolved").
  blip?: { observation: string; observation_id?: string; errors: string[] };
}

/**
 * Coerce a location of unknown shape to the string the rest of ingest assumes.
 *
 * `location` is typed `string` everywhere downstream and used unguarded
 * (`.toLowerCase()` in the Tier-3 confidence scorer, `parseLocation()` on the
 * write path). A TypeScript annotation is not a runtime check: on 2026-07-26
 * extract-hagerty-listing returned Hagerty's GraphQL location OBJECT and every
 * ingest call in the poll died with "parsed.location.toLowerCase is not a
 * function" — 20/20. This is the single door extractor output comes through,
 * so one coercion here protects every consumer from every extractor.
 */
function normalizeLocation(loc: unknown): string | null {
  if (typeof loc === "string") return loc.trim() || null;
  if (loc && typeof loc === "object") {
    const o = loc as Record<string, unknown>;
    const parts = [o.city, o.state, o.country]
      .filter((p): p is string => typeof p === "string" && p.trim().length > 0);
    if (parts.length) return parts.join(", ");
    // Unknown object shape — drop it rather than stringify "[object Object]"
    // into a field that gets displayed and geocoded.
    return null;
  }
  return null;
}

/**
 * What a person writes about a car is theirs from the first row: a vehicle_notes row with their key, which row security shows to them alone.
 * It is the note the car's edit page opens. False when no row holds it: the call led to no car, or the insert failed.
 */
async function keepPersonsNote(vehicleId: string | null | undefined, userId: string, note: string): Promise<boolean> {
  if (!vehicleId) return false;
  const box = "vehicles.notes";
  const last = await supabaseAdmin.from("vehicle_notes").select("note").eq("vehicle_id", vehicleId).eq("user_id", userId).eq("source", box)
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (last.data?.note === note) return true;
  const kept = await supabaseAdmin.from("vehicle_notes").insert({ vehicle_id: vehicleId, user_id: userId, source: box, note, created_by: "ingest" });
  if (kept.error) console.error("vehicle_notes insert failed:", kept.error.message);
  return !kept.error;
}

/** `signedIn`: the person themself is calling. Otherwise `userId`, if any, is whom a feed or our own server names. */
async function ingestOne(input: IngestInput, userId: string | null, signedIn: boolean): Promise<IngestResult> {
  // The listing's own words. A person's notes are never among them: the car's description is public.
  const listingText = () => input.description || (userId ? undefined : input.notes);
  // Whose words those are, settled before a page's own text can fill the field: a person's when they sent them, or when our own
  // server passes on words for somebody and no page.
  const descriptionSource = input.description && (signedIn || (userId && !input.url)) ? "user_input" : undefined;
  // Keep the accepted extractor response available if a subsequent write fails.
  // Never synthesize a landing receipt for an interrupted operation.
  let capture: CraigslistCapture | null = null;
  let captureDescription: string | null = null;
  let review: ReturnType<typeof listingReview> | undefined;
  const captureAnswer = (landing?: CaptureLanding | null) =>
    capture ? { listing_capture: { ...ledgerFields(capture, landing), review } } : {};
  try {
    const ccPin = input.cc_snapshot === undefined ? undefined : ccSnapshotPin(input.cc_snapshot);
    if (ccPin && (Object.keys(input).some(k => !['url', 'cc_snapshot'].includes(k))
      || !input.url || detectSource(input.url).platform !== 'collecting_cars'))
      return { status: 'rejected', reason: 'cc_replay_requires_exact_url_and_pin' };
    // Strict boolean: a JSON string "false" must not silently turn a real ingest
    // into a preview (refuter finding, 2026-07-12).
    const isPreview = input.preview === true;
    const craigslistCard = input.craigslist_card != null ? validCard(input.url, input.craigslist_card) : null;
    if (input.craigslist_card != null) {
      if (!craigslistCard || isPreview) return { status: "rejected", reason: "craigslist_card_invalid", source: "craigslist" };
      input.enrich = false;
    }

    // Callers post arbitrary JSON — normalize before anything reads it.
    input.location = normalizeLocation(input.location) ?? undefined;

    // Determine source
    let platform = "manual";
    let externalId: string | null = null;
    let parsed: ParsedVehicle = { year: null, make: null, model: null };
    let listingUrl: string | null = input.url || null;

    // Unresolved Craigslist share URLs now stop before identity resolution.
    const identityUncertain = false;

    if (input.url) {
      const source = detectSource(input.url);
      platform = source.platform;
      externalId = source.externalId;
      const nativeDealerHost = dealerHost(input.url);
      if (nativeDealerHost && !dealerListing(input.url)) {
        return { status: "rejected", reason: "dealer_listing_url_invalid", source: nativeDealerHost };
      }

      // Resolve a Craigslist share link once. Failure returns to the intake
      // ledger/backoff before detail enrichment; it must not retry the same
      // denied page through another extractor. Preview stays zero-fetch/write.
      if (platform === "craigslist" && CRAIGSLIST_SHARE_RE.test(input.url) && !isPreview && !craigslistCard) {
        const resolution = await resolveCraigslistShareUrl(input.url);
        if (!resolution.url) {
          return { status: "rejected", reason: `enrichment_failed: ${resolution.error}`,
            enrichment_error: resolution.error || undefined, source: platform, external_id: externalId };
        }
        listingUrl = resolution.url;
        externalId = resolution.postId;
      }
    }

    // Source hint override (e.g. from facebook_saved connector)
    if (input._source === "facebook_saved") {
      platform = "facebook-saved";
    }

    // Parse vehicle info from available data
    let identityIsSlugGuess = false;
    if (input.year && input.make) {
      parsed = { year: input.year, make: input.make, model: input.model || null };
    } else if (input.text) {
      parsed = parseVehicleTitle(input.text);
      if (!input.price) input.price = parsePrice(input.text) ?? undefined;
      if (!input.location) {
        const loc = parseLocation(input.text);
        if (loc.city && loc.state) input.location = `${loc.city}, ${loc.state}`;
      }
    } else if (listingUrl) {
      // Try parsing vehicle info from URL slug (works for Craigslist, classifieds).
      // Identity only — NEVER derive a price from a URL slug (a slug year like
      // "1968" is not an asking price).
      const slugTitle = extractTitleFromUrlSlug(listingUrl);
      if (slugTitle) {
        parsed = parseVehicleTitle(slugTitle);
        // A "pure" slug guess: the caller supplied NO explicit identity
        // fields at all, so year/make/model came entirely from parsing the
        // URL path. This is the specific low-trust case the minimum-
        // viability gate below exists to catch — it is NOT the same thing
        // as "the URL's platform isn't recognized."
        identityIsSlugGuess = !input.year && !input.make && !input.model;
      }
      // Fall back to explicit fields if slug parsing didn't find anything
      if (!parsed.year) parsed.year = input.year || null;
      if (!parsed.make) parsed.make = input.make || null;
      if (!parsed.model) parsed.model = input.model || null;
    }

    if (craigslistCard) {
      // A card states its model only in its title: the vehicle says so (poll-listing-feeds/cardModel.ts clips it).
      if (parsed.model) (parsed as any).modelSource = "title_only_card";
      if (craigslistCard.twins?.length) {
        const twin = await landCardTwin({ supabase: supabaseAdmin, writeObservation }, {
          listingUrl: input.url ?? "", card: craigslistCard, year: parsed.year ?? null, make: parsed.make ?? null,
          model: parsed.model ?? null, price: input.price ?? null, imageUrls: input.image_urls ?? null,
        });
        if (twin.observation === "error") return { status: "error", error: `craigslist_card_twin: ${twin.errors.join("; ")}`, source: "craigslist" };
        return { status: "unresolved", reason: "craigslist_card_twin", blip: twin, source: "craigslist" } as any;
      }
    }

    // Duplicate check: same user + same source URL = return existing discovery
    if (listingUrl && userId) {
      const { data: existingDiscovery } = await supabaseAdmin
        .from("user_vehicle_discoveries")
        .select("id, vehicle_id")
        .eq("user_id", userId)
        .eq("source_url", listingUrl)
        .limit(1)
        .single();

      if (existingDiscovery) {
        return {
          status: "duplicate",
          vehicle_id: existingDiscovery.vehicle_id,
          discovery_id: existingDiscovery.id,
          is_new_vehicle: false,
          source: platform,
          external_id: externalId,
        };
      }
    }

    // PREVIEW MODE — parse-only, never write. Returns what could be read from the
    // URL/text so a form can prefill; creation happens at the caller's explicit
    // submit (Sign tier — .claude/rules/liveness-and-intent.md). Deliberately
    // placed BEFORE tryAutoEnrich: platform extractors (extract-bat-core et al)
    // write vehicles as a side effect, which preview must never trigger. The
    // user-dedupe check above still runs first (read-only), so a URL the user
    // already ingested returns "duplicate" + vehicle_id and the caller can
    // navigate instead of prefilling.
    if (isPreview) {
      return {
        status: "preview",
        source: platform,
        external_id: externalId,
        parsed,
        price: input.price ?? null,
        location: input.location ?? null,
      };
    }

    // Auto-enrich: call the platform's extractor to get full listing data
    let enrichmentSucceeded = false;
    let enrichmentSkipped = false;
    let ccNonCar: Record<string, unknown> | undefined;
    let enrichmentError: string | null = null;
    let extractorVehicleId: string | undefined;
    let enrichedPostedAt: string | null = null;
    let enrichedSellerType: string | null = null;
    let mccormickReceipt: Record<string, unknown> | undefined;
    let vicariReceipt: Record<string, unknown> | undefined;
    let ccCapture: CollectingCarsCapture | undefined;
    let ccReceipt: Record<string, unknown> | undefined;
    let dealerCapture: DealerCapture | undefined;
    let dealerReceipt: Record<string, unknown> | undefined;
    let gatewayCapture: GatewayCapture | undefined;
    let gatewayReceipt: Record<string, unknown> | undefined;

    if (listingUrl && (["vicari", "mccormicks", "collecting_cars"].includes(platform) || isDealerPlatform(platform) || platform === "gateway_classics" || (input.enrich !== false && !input.description))) {
      const enrichResult = await tryAutoEnrich(listingUrl, platform, ccPin);
      if ((isDealerPlatform(platform) || platform === "gateway_classics") && !enrichResult.ok) return { status: "rejected", reason: `enrichment_failed: ${enrichResult.error}`, source: platform };
      if (enrichResult.ok) {
        enrichmentSucceeded = true;
        const enriched = enrichResult.data;
        ccCapture = enriched.cc_capture;
        mccormickReceipt = enriched.mccormick_receipt;
        vicariReceipt = enriched.vicari_receipt;
        gatewayCapture = enriched.gateway_capture;
        dealerCapture = enriched.dealer_capture;
        if (dealerCapture) {
          if (dealerIdentityConflict({ year: input.year, make: input.make, model: input.model }, dealerCapture.fields)) {
            return { status: "unresolved", vehicle_id: null, source: platform, reason: "dealer_identity_claim_conflict",
              dealer_receipt: { unresolved: true, snapshot_id: dealerCapture.snapshot_id } };
          }
          // Native principal identity supersedes a URL slug guess; caller
          // disagreements stay unresolved rather than attaching the wrong asset.
          parsed = { year: dealerCapture.fields.year, make: dealerCapture.fields.make, model: dealerCapture.fields.model };
          identityIsSlugGuess = false;
        }
        if (platform === "mccormicks" && mccormickReceipt?.unresolved === true) {
          return { status: "unresolved", vehicle_id: null, source: platform, external_id: externalId, mccormick_receipt: mccormickReceipt };
        }
        if (platform === "vicari" && vicariReceipt?.unresolved === true) {
          return { status: "unresolved", vehicle_id: null, source: platform, external_id: externalId, vicari_receipt: vicariReceipt };
        }
        if (platform === "craigslist" && CRAIGSLIST_SHARE_RE.test(listingUrl) && enriched.capture?.post_id !== externalId) {
          return { status: "rejected", reason: "enrichment_failed: Craigslist share detail post identity mismatch",
            enrichment_error: "Craigslist share detail post identity mismatch", source: platform, external_id: externalId };
        }
        extractorVehicleId = enriched.vehicle_id;
        enrichedPostedAt = enriched.posted_at ?? null;
        enrichedSellerType = enriched.seller_type_raw ?? null;
        // The extractor (e.g. extract-bat-core) may have written the vehicle
        // under its own canonicalized URL, which can differ from the URL we
        // were given (trailing slash, www, query params). Adopt it so the
        // Tier-2c listing_url match and the final discovery upsert (both
        // below) agree with what was actually written, instead of missing
        // and creating a second vehicle.
        if (enriched.listing_url) listingUrl = enriched.listing_url;
        if (!input.year && enriched.year) input.year = enriched.year;
        if (!input.make && enriched.make) input.make = enriched.make;
        if (!input.model && enriched.model) input.model = enriched.model;
        if (!input.price && enriched.price) input.price = enriched.price;
        if (!input.description && enriched.description) input.description = enriched.description;
        if (!input.image_url && enriched.image_url) input.image_url = enriched.image_url;
        if (!input.image_urls && enriched.image_urls) input.image_urls = enriched.image_urls;
        // A Craigslist VIN is seller-typed. It lands through the observation writer once the vehicle exists
        // (./craigslistCapture.ts), never as the creation identity: the make cross-check below would have rejected
        // 9 of 46 real Craigslist VINs on 2026-10-06 and none of the 9 was a wrong VIN (6 decoder errors, 3 make
        // fragments from the title), and the poller ledgers a reject for good.
        if (platform !== "craigslist" && !input.vin && enriched.vin) input.vin = enriched.vin;
        if (!input.mileage && enriched.mileage) input.mileage = enriched.mileage;
        if (!input.engine && enriched.engine) input.engine = enriched.engine;
        if (!input.transmission && enriched.transmission) input.transmission = enriched.transmission;
        if (!input.color && enriched.color) input.color = enriched.color;
        if (!input.body_style && enriched.body_style) input.body_style = enriched.body_style;
        if (!input.title_status && enriched.title_status) input.title_status = enriched.title_status;
        if (!input.condition && enriched.condition) input.condition = enriched.condition;
        if (!input.location && enriched.location) {
          input.location = normalizeLocation(enriched.location) ?? undefined;
        }
        if (!input.seller_name && enriched.seller_name) input.seller_name = enriched.seller_name;
        if (enriched.capture) {
          capture = enriched.capture;
          review = listingReview(enriched.description, enriched.image_urls);
          captureDescription = typeof enriched.description === "string" && enriched.description.trim()
            ? enriched.description : null;
        }
        // Extracted identity beats slug-derived guesses (caller-explicit fields
        // were already merged into input above, so they still win)
        if (enriched.year && enriched.make) {
          parsed = {
            year: input.year || enriched.year,
            make: input.make || enriched.make,
            model: ccCapture?.fields.model === null ? null : input.model || enriched.model || parsed.model,
          };
        }
      } else {
        enrichmentSkipped = enrichResult.skipped === true;
        ccNonCar = enrichResult.cc_noncar;
        enrichmentError = enrichResult.error;
        console.error(`Enrichment failed for ${listingUrl} (${platform}): ${enrichmentError}`);
      }
    }

    if (platform === "collecting_cars" && ccNonCar) {
      return { status: "rejected", reason: `quality_gate_reject: Collecting Cars car intake excludes native lot type ${ccNonCar.lot_type}`, source: platform,
        external_id: externalId, collecting_cars_noncar: ccNonCar };
    }

    if (["vicari", "mccormicks", "collecting_cars"].includes(platform) && enrichmentError) {
      return { status: "error", error: enrichmentError, source: platform, external_id: externalId };
    }

    // Automated Craigslist intake must ledger a failed public detail request,
    // not mint a vehicle from its URL slug or fall through to generic inference.
    if (platform === "craigslist" && enrichmentError &&
      (identityIsSlugGuess || (!input.year && !input.make && !input.model))) {
      return { status: "rejected", reason: `enrichment_failed: ${enrichmentError}`,
        enrichment_error: enrichmentError, source: platform, external_id: externalId };
    }

    // ── MINIMUM-VIABILITY GATE ──────────────────────────────────────
    // Never mint a stub from a URL slug guess. Creating a vehicle requires
    // full identity (year+make+model) AND a trusted origin (recognized
    // platform or a successful extraction). No silent green.
    if (enrichmentSkipped && !(userId && input.year && input.make && input.model)) {
      // The extractor's editorial gate said this page is not a vehicle listing. A person who names the car vouches for it.
      return {
        status: "rejected",
        reason: `extractor skipped page: ${enrichmentError}`,
        source: platform,
        external_id: externalId,
      };
    }
    // Craigslist: a blank model may be stated in the post's own text. Read it with its citation, or keep the post.
    let modelCitation: ModelCitation | null = null;
    if (platform === "craigslist" && capture && parsed.year && parsed.make && !parsed.model) {
      modelCitation = modelFromText(listingText(), parsed.year, parsed.make);
      if (modelCitation) { parsed.model = modelCitation.value; (parsed as any).modelSource = "listing_text"; }
    }
    if ((!parsed.year || !parsed.make || !parsed.model) && platform === "craigslist" && capture) {
      // A blip: the post, its text, photos, place and clocks, retained with no vehicle (AGENTS.md).
      const blip = await landCraigslistBlip(
        { supabase: supabaseAdmin, writeObservation },
        { listingUrl: listingUrl ?? input.url ?? "", capture, year: parsed.year ?? null, make: parsed.make ?? null,
          description: listingText(), imageUrls: input.image_urls ?? (input.image_url ? [input.image_url] : null) },
      );
      return {
        status: "unresolved",
        reason: `insufficient identity: year=${parsed.year ?? "?"} make=${parsed.make ?? "?"} model=${parsed.model ?? "?"} — kept as an unresolved listing`,
        blip,
        source: platform,
        external_id: externalId,
        ...captureAnswer(),
      };
    }
    // Missing native model is unknown testimony, not permission to infer from
    // the URL. A verified existing presentation can still receive its full
    // capture; a new identity must satisfy the ordinary required-field gate.
    let ccUnknownModelOwner = false;
    if (ccCapture?.fields.model === null && parsed.year && parsed.make) {
      const owners = await supabaseAdmin.from("vehicles").select("id,listing_url,vin,year,make,status,deleted_at,merged_into_vehicle_id,origin_metadata")
        .eq("listing_url", ccCapture.fields.url).is("deleted_at", null).limit(2);
      if (owners.error) throw Error("cc_listing_owner_unavailable");
      ccUnknownModelOwner = collectingCarsOwner(owners.data ?? [], ccCapture.fields) !== null;
    }
    if (!parsed.year || !parsed.make || (!parsed.model && !ccUnknownModelOwner)) {
      return {
        status: "rejected",
        reason: `insufficient identity: year=${parsed.year ?? "?"} make=${parsed.make ?? "?"} model=${parsed.model ?? "?"} — need all three`,
        enrichment_error: enrichmentError || undefined,
        source: platform,
        external_id: externalId,
        ...captureAnswer(),
      };
    }
    // A pure URL-slug guess is exactly the "stub" this gate exists to block
    // — UNLESS it's trusted by either of two independent paths: a
    // recognized platform (its URL pattern is validated, so we trust the
    // slug even without a live fetch succeeding) or a successful
    // enrichment. Caller-supplied year/make/model (explicit fields, free
    // text) never reaches this branch at all — identityIsSlugGuess is only
    // ever true when the caller supplied NONE of year/make/model, so
    // explicit/text-sourced identity is unconditionally exempt regardless
    // of platform. (Previously this checked `platform === "unknown"` alone,
    // which rejected explicit/text-sourced identity submitted alongside a
    // URL to any unrecognized-but-real site, e.g. Hemmings, or a manually-
    // typed AddVehicle form with a cars.com reference link — fixed by
    // scoping the platform check to the slug-guess case specifically,
    // instead of dropping it.)
    if (identityIsSlugGuess && platform === "unknown" && !enrichmentSucceeded) {
      return {
        status: "rejected",
        reason: enrichmentError
          ? `unrecognized platform, unresolved URL-slug guess, and enrichment failed: ${enrichmentError}`
          : "unrecognized platform, identity derived only from a URL slug guess, with no successful enrichment — refusing to create from URL guesswork",
        enrichment_error: enrichmentError || undefined,
        source: platform,
        external_id: externalId,
      };
    }

    // A venue's URL slug vouches for the identity, not for the page. When the page extractor ran and failed, the row
    // would hold year, make and model and nothing else: a public husk nothing will fill in. Write nothing and say why;
    // poll-listing-feeds records the rejection once and retries it on a schedule (slugStub.ts, poll-listing-feeds/ledger.ts).
    const slugStub = slugStubRejection({ platform, identityIsSlugGuess, enrichmentSucceeded, enrichmentError });
    if (slugStub) {
      return {
        status: "rejected",
        reason: slugStub.reason,
        enrichment_error: slugStub.enrichment_error,
        source: platform,
        external_id: externalId,
      };
    }

    // ── VALIDATION GATE ─────────────────────────────────────────────
    // Normalize + validate before writing to DB. Catches: wrong make from
    // VIN, RPO codes in body_style, impossible fuel/year combos, garbage.
    const candidateData: Record<string, any> = {
      year: parsed.year ?? input.year,
      make: parsed.make ?? input.make,
      model: ccCapture?.fields.model === null ? null : parsed.model ?? input.model,
      vin: input.vin ?? null,
      price: input.price ?? null,
      asking_price: input.price ?? null,
      description: listingText() || null,
      mileage: input.mileage ?? null,
      engine: input.engine ?? null,
      transmission: input.transmission ?? null,
      color: input.color ?? null,
      body_style: input.body_style ?? null,
      fuel_type: (input as any).fuel_type ?? null,
      condition: input.condition ?? null,
    };

    // 1) Normalize fields (make aliases, VIN cleanup, RPO→trim, etc.)
    normalizeVehicleFields(candidateData);

    // 2) VIN cross-check: if VIN present, verify make against VIN prefix
    // Handles both modern 17-char and pre-1981 shorter VINs
    const vinIssues: string[] = [];
    const suggestions: Record<string, string> = {};
    if (candidateData.vin && typeof candidateData.vin === "string" && candidateData.vin.length >= 6) {
      const decoded = decodeVin(candidateData.vin);
      // Only a 17-character VIN with a valid check digit is decoded for make (./vinGate.ts); a chassis number is a claim.
      const makeConflict = vinMakeConflict(candidateData.vin, candidateData.make, decoded);
      if (makeConflict) {
        vinIssues.push(`vin_make_mismatch: ${makeConflict.basis} indicates ${makeConflict.expected}, claimed ${makeConflict.claimed}`);
        suggestions.make = `${makeConflict.basis} is incompatible with ${makeConflict.claimed}`;
      }
      // Pre-1981: if VIN decoded a model, cross-check against claimed model
      if (decoded.is_pre_1981 && decoded.model && candidateData.model) {
        const vinModel = decoded.model.toLowerCase();
        const claimedModel = String(candidateData.model).toLowerCase();
        // Only flag if models are clearly different vehicle lines
        // e.g. VIN says Corvette but claim says Camaro (or vice versa)
        const conflictingModels = [
          ['corvette', 'camaro'], ['corvette', 'chevelle'], ['corvette', 'nova'],
          ['camaro', 'chevelle'], ['camaro', 'nova'], ['camaro', 'corvette'],
        ];
        for (const [a, b] of conflictingModels) {
          if (vinModel.includes(a) && claimedModel.includes(b)) {
            vinIssues.push(`vin_model_mismatch: VIN indicates ${decoded.model}, claimed ${candidateData.model}`);
            suggestions.model = `VIN indicates ${decoded.model}, not ${candidateData.model}`;
            break;
          }
        }
      }
    }

    // 3) Cross-field sanity checks
    const crossFieldIssues: string[] = [];
    const yr = Number(candidateData.year) || 0;
    if (yr > 0 && yr < 1990 && candidateData.fuel_type &&
        /^electric$/i.test(String(candidateData.fuel_type))) {
      crossFieldIssues.push(`anachronistic_fuel: Electric fuel_type on ${yr} vehicle`);
      suggestions.fuel_type = `Electric vehicles did not exist in ${yr}`;
    }

    // 4) Quality gate (uses normalizeVehicleFields internally, scores identity/specs/cleanliness)
    const sourceType = platform === "facebook_marketplace" ? "marketplace" as const
      : ["bring_a_trailer", "cars_and_bids", "hagerty"].includes(platform) ? "auction" as const
      : "other" as const;

    const gateResult = qualityGate(candidateData, {
      source: platform,
      sourceType,
    });

    // Merge VIN + cross-field issues into gate result
    gateResult.issues.push(...vinIssues, ...crossFieldIssues);

    // Determine if we should reject
    if (gateResult.action === "reject" || vinIssues.some(i => i.startsWith("vin_make_mismatch"))) {
      // VIN-make mismatch is a hard reject — the data is verifiably wrong
      const isVinMismatch = vinIssues.some(i => i.startsWith("vin_make_mismatch"));
      if (isVinMismatch) {
        gateResult.action = "reject";
      }
      // A `reason` is required here (not just `issues`) so callers like
      // poll-listing-feeds can tell a deterministic quality-gate reject
      // (this exact URL will fail the same way on every retry) apart from
      // a transient one, and ledger it as permanently skipped instead of
      // re-attempting it on every future poll.
      return {
        status: "rejected",
        reason: isVinMismatch
          ? `quality_gate_reject: vin_make_mismatch — ${gateResult.issues.join("; ")}`
          : `quality_gate_reject: ${gateResult.issues.join("; ") || "score below acceptance threshold"}`,
        quality_score: gateResult.score,
        issues: gateResult.issues,
        suggestions: Object.keys(suggestions).length > 0 ? suggestions : undefined,
        source: platform,
        external_id: externalId,
        ...captureAnswer(),
      };
    }

    // Apply cleaned/normalized data back to parsed + input
    parsed = {
      year: gateResult.cleaned.year ?? parsed.year,
      make: gateResult.cleaned.make ?? parsed.make,
      model: gateResult.cleaned.model ?? parsed.model,
      ...((parsed as any).modelSource ? { modelSource: (parsed as any).modelSource } : {}),
    } as typeof parsed;
    if (gateResult.cleaned.vin) input.vin = gateResult.cleaned.vin;
    if (gateResult.cleaned.transmission) input.transmission = gateResult.cleaned.transmission;
    if (gateResult.cleaned.color) input.color = gateResult.cleaned.color;
    if (gateResult.cleaned.engine) input.engine = gateResult.cleaned.engine;

    const needsReview = gateResult.action === "flag_for_review";

    // A held Facebook listing whose title the title reader calls a parts advert, and that no vehicle holds, mints no
    // vehicle (the same rule as resolve_marketplace_listing_vehicle's mint guard). A failed read lets the listing through.
    const heldFacebookId = platform === "facebook_marketplace" ? listingUrl?.match(/\/marketplace\/item\/(\d+)/)?.[1] ?? null : null;
    if (heldFacebookId) {
      const { data: held } = await supabaseAdmin.from("marketplace_listings")
        .select("title, vehicle_id").eq("facebook_id", heldFacebookId).maybeSingle();
      if (held?.title && !held.vehicle_id) {
        const identity = await supabaseAdmin.rpc("marketplace_title_identity", { p_title: held.title });
        if (identity.error) console.error("marketplace_title_identity error (listing let through):", identity.error.message);
        else if (Array.isArray(identity.data) && identity.data[0]?.part_ad === true) {
          return { status: "rejected", reason: "quality_gate_reject: parts advert by listing title", source: platform, external_id: externalId };
        }
      }
    }

    // Match or create vehicle with ALL available enrichment data
    const match = await matchOrCreateVehicle({
      ...parsed,
      vin: input.vin,
      ccListingId: ccCapture?.fields.listing_id,
      url: listingUrl,
      price: ccCapture ? undefined : input.price,
      location: input.location,
      imageUrl: input.image_url,
      imageUrls: input.image_urls,
      description: listingText(),
      descriptionSource,
      mileage: input.mileage,
      engine: input.engine,
      transmission: input.transmission,
      color: input.color,
      condition: input.condition,
      bodyStyle: input.body_style,
      titleStatus: input.title_status,
      sellerName: input.seller_name,
    }, platform, { identityUncertain, extractorVehicleId, ccReplay: !!ccPin, withoutListingUrl: !!craigslistCard,
      soldListing: dealerCapture?.fields.availability === "sold" });

    if (ccCapture) ccReceipt = await landCollectingCarsCapture(supabaseAdmin, ccCapture, match.vehicleId);
    if (dealerCapture) dealerReceipt = await landDealerCapture(supabaseAdmin, dealerCapture, match.vehicleId);
    if (gatewayCapture) gatewayReceipt = await landGatewayCapture(supabaseAdmin, gatewayCapture, match.vehicleId);

    // Condition is free text with no home on the vehicles table — record it
    // as an observation so it's not silently discarded (see
    // recordConditionObservation for why).
    // Not for Craigslist: its one-word condition travels inside the listing observation (./craigslistCapture.ts),
    // because a condition-kind observation marks a vehicle "description already read" for discover-description-data.
    if (input.condition && match.vehicleId && platform !== "craigslist") {
      // No reader here takes a condition from a page: a signed-in person sent these words themselves.
      await recordConditionObservation(match.vehicleId, signedIn ? null : platform, input.condition, listingUrl, userId);
    }

    // Craigslist: land the attribute block now that the vehicle exists. Bounded, never throws, outcome reported.
    let landing: CaptureLanding | null = null;
    if (capture && platform === "craigslist" && match.vehicleId) {
      landing = await landCraigslistCapture(
        { supabase: supabaseAdmin, writeObservation },
        {
          vehicleId: match.vehicleId,
          listingUrl: listingUrl ?? input.url ?? "",
          capture,
          sourceDescription: captureDescription,
          isNewVehicle: match.isNew,
          modelCitation,
          description: listingText(),
          written: {
            mileage: input.mileage,
            title_status: input.title_status,
            transmission: input.transmission,
            color: input.color,
            body_style: input.body_style,
          },
        },
      );
    }

    // A Craigslist search card: its own listing episode (keyed by the share token) and its place.
    let cardLanding: CardLanding | null = null;
    if (craigslistCard && platform === "craigslist" && match.vehicleId) {
      cardLanding = await landCraigslistCard(supabaseAdmin, {
        vehicleId: match.vehicleId, listingUrl: listingUrl ?? input.url ?? "", card: craigslistCard,
        price: typeof input.price === "number" ? input.price : null,
      });
      if (cardLanding.listing_event.action === "error") console.error(`[ingest] craigslist card event ${match.vehicleId}: ${(cardLanding.listing_event as any).error}`);
    }

    // ClassicCars and KSL: the same listing projection Craigslist lands, so the classified board can read them.
    const classified = classifiedPlatform(listingUrl);
    if (classified && match.vehicleId && !isPreview) {
      const listingId = classifiedListingId(listingUrl);
      if (listingId) {
        try {
          const landed = await landClassifiedListing(supabaseAdmin, {
            vehicleId: match.vehicleId, platform: classified, listingUrl: listingUrl ?? "", listingId,
            price: typeof input.price === "number" ? input.price : null,
            postedAt: enrichedPostedAt ?? (typeof input.posted_at === "string" ? input.posted_at : null),
            observedAt: new Date().toISOString(), sellerTypeRaw: enrichedSellerType,
          });
          if (landed.event.action === "error") console.error(`[ingest] ${classified} listing event ${match.vehicleId}: ${landed.event.error}`);
        } catch (e) {
          console.error(`[ingest] ${classified} listing event ${match.vehicleId}: ${e instanceof Error ? e.message : String(e)}`);
        }
      }
    }

    // Facebook Saved: set status based on sold flag
    if (platform === "facebook-saved" && match.vehicleId) {
      const isSold = !!(input as any).sold;
      const fbUpdates: Record<string, any> = {
        source: "facebook-saved",
        discovery_source: "facebook-saved",
        status: isSold ? "sold" : "discovered",
        ...(isSold ? { auction_status: "ended" } : {}),   // a save says nothing about an auction: null would empty the stored state
        is_for_sale: !isSold,
      };
      if (input.seller_name) {
        fbUpdates.seller_name = input.seller_name;
      }
      // On a car we already hold, a save adds its observation and link; where the car came from and its status stay as they are.
      if (!match.isNew) {
        const { data: held, error: heldError } = await supabaseAdmin.from("vehicles").select("status,source,discovery_source").eq("id", match.vehicleId).maybeSingle();
        if (heldError) console.error(`[ingest] facebook save, read of ${match.vehicleId}: ${heldError.message}`);
        for (const k of ["status", "source", "discovery_source"] as const) if (!held || held[k]) delete fbUpdates[k];
      }
      await supabaseAdmin.from("vehicles")
        .update(fbUpdates)
        .eq("id", match.vehicleId);

      // Create observation in the ontology layer
      try {
        const title = [parsed.year, parsed.make, parsed.model].filter(Boolean).join(" ");
        const structuredData: Record<string, unknown> = {
          year: parsed.year, make: parsed.make, model: parsed.model,
          sold: isSold, is_for_sale: !isSold,
        };
        if (input.price) structuredData.price = input.price;
        if (input.mileage) structuredData.mileage = input.mileage;
        if (input.transmission) structuredData.transmission = input.transmission;
        if (input.color) structuredData.color = input.color;
        if (input.seller_name) structuredData.seller_name = input.seller_name;
        if (input.location) structuredData.location = input.location;

        const contentText = [title, input.price ? `$${input.price}` : null, input.location].filter(Boolean).join(" ");

        // Look up source_id for facebook-saved
        const { data: srcRow } = await supabaseAdmin
          .from("observation_sources")
          .select("id")
          .eq("slug", "facebook-saved")
          .single();

        if (srcRow) {
          await supabaseAdmin.from("vehicle_observations").upsert({
            vehicle_id: match.vehicleId,
            vehicle_match_confidence: 1.0,
            observed_at: new Date().toISOString(),
            source_id: srcRow.id,
            source_url: listingUrl,
            source_identifier: `fb-saved-${match.vehicleId}`,
            kind: "listing",
            content_text: contentText,
            content_hash: await crypto.subtle.digest("SHA-256",
              new TextEncoder().encode(`facebook-saved:listing:${match.vehicleId}:${contentText}`)
            ).then(buf => [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, "0")).join("")),
            structured_data: structuredData,
          }, { onConflict: "source_id,source_identifier,kind,content_hash", ignoreDuplicates: true });

          // Create field_evidence for each non-null spec
          const evidenceRows: Array<Record<string, unknown>> = [];
          const specs: Array<[string, unknown, string]> = [
            ["asking_price", input.price, "FB Marketplace listing price"],
            ["mileage", input.mileage, "Seller-reported mileage on FB listing"],
            ["transmission", input.transmission, "Seller-reported transmission on FB listing"],
            ["color", input.color, "Seller-reported color on FB listing"],
            ["year", parsed.year, "Year from FB listing title"],
            ["make", parsed.make, "Make from FB listing title"],
            ["model", parsed.model, "Model from FB listing title"],
            ["seller_name", input.seller_name, "FB Marketplace seller profile name"],
          ];
          for (const [field, val, ctx] of specs) {
            if (val) {
              evidenceRows.push({
                vehicle_id: match.vehicleId,
                field_name: field,
                proposed_value: String(val),
                source_type: "fb_marketplace_listing",
                source_confidence: 55,
                extraction_context: ctx,
                status: "accepted",
              });
            }
          }
          if (evidenceRows.length > 0) {
            await supabaseAdmin.from("field_evidence")
              .upsert(evidenceRows, {
                onConflict: "vehicle_id,field_name,source_type,proposed_value",
                ignoreDuplicates: true,
              });
          }
        }
      } catch (obsErr: any) {
        console.error("Observation creation error (non-fatal):", obsErr.message);
      }
    }

    // If flagged for review, mark the vehicle
    if (needsReview && match.vehicleId) {
      await supabaseAdmin.from("vehicles")
        .update({ needs_review: true })
        .eq("id", match.vehicleId);
    }

    // A held marketplace listing is capture testimony (extract-facebook-marketplace): link it, never rewrite it.
    // An upsert here once replaced its title, clocks and description with this call's fields and nulls.
    let marketplaceListingId: string | null = null;
    const heldListing = listingUrl && platform === "facebook_marketplace" && externalId
      ? (await supabaseAdmin.from("marketplace_listings").select("id, vehicle_id").eq("facebook_id", externalId).maybeSingle()).data
      : null;
    if (heldListing) {
      marketplaceListingId = heldListing.id;
      if (!heldListing.vehicle_id && match.vehicleId) {
        // write-error-ok: a failed link is returned to the caller in this response's issues
        const linked = await supabaseAdmin.from("marketplace_listings").update({ vehicle_id: match.vehicleId })
          .eq("id", heldListing.id).is("vehicle_id", null);
        if (linked.error) gateResult.issues.push(`marketplace_listing_link_failed: ${linked.error.message}`);
      }
    } else if (listingUrl && platform === "facebook_marketplace" && externalId) {
      const { data: listingData } = await supabaseAdmin
        .from("marketplace_listings")
        .upsert(
          {
            facebook_id: externalId,
            platform: "facebook_marketplace",
            url: listingUrl,
            title: parsed.year && parsed.make
              ? `${parsed.year} ${parsed.make} ${parsed.model || ""}`.trim()
              : null,
            price: input.price ? Math.round(input.price) : null,
            current_price: input.price || null,
            location: input.location || null,
            parsed_year: parsed.year,
            parsed_make: parsed.make?.toLowerCase() || null,
            parsed_model: parsed.model?.toLowerCase() || null,
            seller_name: input.seller_name || null,
            description: userId ? null : input.notes || null,
            image_url: input.image_url || null,
            vehicle_id: match.vehicleId,
            status: "active",
            first_seen_at: new Date().toISOString(),
            last_seen_at: new Date().toISOString(),
            scraped_at: new Date().toISOString(),
            search_query: "nuke-ingest",
          },
          { onConflict: "facebook_id" }
        )
        .select("id")
        .single();

      marketplaceListingId = listingData?.id || null;
    }

    // Link discovery to user profile
    let discoveryId: string | null = null;
    if (userId) {
      const discoveryTitle = parsed.year && parsed.make
        ? `${parsed.year} ${parsed.make} ${parsed.model || ""}`.trim()
        : input.text || listingUrl || "Unknown vehicle";

      const { data: discovery, error: discError } = await supabaseAdmin
        .from("user_vehicle_discoveries")
        .upsert(
          {
            user_id: userId,
            vehicle_id: match.vehicleId,
            source_platform: platform,
            source_url: listingUrl,
            source_external_id: externalId,
            discovered_price: input.price || null,
            discovered_location: input.location || null,
            discovered_seller_name: input.seller_name || null,
            discovered_title: discoveryTitle,
            interaction_status: "discovered",
            notes: input.notes || null,
            tags: input.tags || [],
            marketplace_listing_id: marketplaceListingId,
            discovered_at: new Date().toISOString(),
          },
          {
            onConflict: "user_id,vehicle_id,source_url",
            ignoreDuplicates: false,
          }
        )
        .select("id")
        .single();

      if (discError) {
        console.error("Discovery link error:", discError.message);
      } else {
        discoveryId = discovery?.id || null;
      }
    }

    // Enrichment failed but platform was recognized: created with honest
    // fields only — say so, and lower the quality score. No silent green.
    const qualityScore = enrichmentError
      ? Math.max(0, Math.round(gateResult.score * 0.7 * 100) / 100)
      : gateResult.score;

    return {
      status: match.isNew ? "created" : "matched",
      vehicle_id: match.vehicleId,
      discovery_id: discoveryId,
      is_new_vehicle: match.isNew,
      source: platform,
      external_id: externalId,
      enrichment_error: enrichmentError || undefined,
      quality_score: qualityScore,
      issues: gateResult.issues.length > 0 ? gateResult.issues : undefined,
      needs_review: needsReview || undefined,
      ...(mccormickReceipt ? { mccormick_receipt: mccormickReceipt } : {}),
      ...(vicariReceipt ? { vicari_receipt: vicariReceipt } : {}),
      ...(gatewayReceipt ? { gateway_receipt: gatewayReceipt } : {}),
      ...(dealerReceipt ? { dealer_receipt: dealerReceipt } : {}),
      ...(ccReceipt ? { collecting_cars_receipt: ccReceipt } : {}),
      ...captureAnswer(landing),
      ...(cardLanding ? { card_landing: { event: cardLanding.listing_event.action, place: cardLanding.place } } : {}),
    };
  } catch (err: any) {
    // The listing's own vehicle is deleted: a decision, already filed for relinking, not a failure of this call.
    if (err instanceof DeletedMatch) return { status: "rejected", reason: err.message, ...captureAnswer() };
    return {
      status: "error",
      error: err?.message ?? String(err),
      ...captureAnswer(),
    };
  }
}

// ── Serve ───────────────────────────────────────────────────────

Deno.serve(async (req: Request) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  // GET → return schema documentation for agent self-discovery
  if (req.method === "GET") {
    return new Response(JSON.stringify({
      name: "nuke.ingest",
      capabilities: { mccormicks_native_fresh_capture: true, mccormicks_native_listing: true, collecting_cars_pinned_closed_replay: true, collecting_cars_native_listing: true, gateway_browser_native: true, dealer_microdata_native: true, dealer_motors_native: true },
      description: "Universal vehicle ingestion endpoint. Accepts structured data, URLs, or free text.",
      methods: { POST: "Ingest vehicle(s)", GET: "This schema documentation" },
      fields: {
        cc_snapshot: { type: 'object', required: false, description: 'Service writers only: {snapshot_id, expected_sha256} with url and no other item fields. Replays verified retained sold/unsold Collecting Cars full HTML for one existing unique URL owner, preserving source clocks; refusal never fetches a replacement page.' },
        url:          { type: "string",   required: false, example: "https://facebook.com/marketplace/item/123456", description: "Source listing URL — auto-detects platform" },
        text:         { type: "string",   required: false, example: "1980 Chevy C10 $27,500 Greeneville TN", description: "Free-text vehicle description — parsed for year/make/model/price/location" },
        year:         { type: "number",   required: false, example: 1978, description: "Model year (1885–current+2)" },
        make:         { type: "string",   required: false, example: "Chevrolet", description: "Manufacturer. Aliases normalized: Chevy→Chevrolet, VW→Volkswagen, etc." },
        model:        { type: "string",   required: false, example: "Caprice Classic", description: "Model name" },
        vin:          { type: "string",   required: false, example: "1GCEK14L9EJ147915", description: "VIN — checksum validated, cross-checked against make" },
        price:        { type: "number",   required: false, example: 10500, description: "Asking or sale price in USD" },
        location:     { type: "string",   required: false, example: "Sun City, AZ", description: "Seller location (City, ST)" },
        mileage:      { type: "number",   required: false, example: 83000, description: "Odometer reading in miles" },
        engine:       { type: "string",   required: false, example: "5.7L V8", description: "Engine description" },
        transmission: { type: "string",   required: false, example: "TH350 Automatic", description: "Normalized: auto→Automatic, 4x4→4WD, etc." },
        color:        { type: "string",   required: false, example: "White", description: "Exterior color" },
        condition:    { type: "string",   required: false, example: "Good", description: "Condition notes" },
        body_style:   { type: "string",   required: false, example: "Pickup", description: "Body style: Coupe, Sedan, Convertible, Pickup, SUV, etc." },
        title_status: { type: "string",   required: false, example: "clean", description: "Title status: clean, salvage, rebuilt, none" },
        description:  { type: "string",   required: false, example: "Original paint, matching numbers 350", description: "Full listing description" },
        image_url:    { type: "string",   required: false, description: "Primary image URL" },
        image_urls:   { type: "string[]", required: false, description: "Array of image URLs" },
        seller_name:  { type: "string",   required: false, description: "Seller display name" },
        notes:        { type: "string",   required: false, description: "The person's own notes about the vehicle. With a user they stay on that account and are never shown on the car; note_kept in the response says whether they were stored" },
        tags:         { type: "string[]", required: false, example: ["project", "barn find"], description: "User-defined tags" },
        enrich:       { type: "boolean",  required: false, default: true, description: "Auto-enrich from source URL extractors" },
        preview:      { type: "boolean",  required: false, default: false, description: "Parse-only: detect platform + parse identity, write NOTHING, return status 'preview' with {parsed, price, location}. For form prefill — creation stays at the caller's explicit submit." },
        batch:        { type: "array",    required: false, description: "Array of up to 50 items (each an object with fields above)" },
        user_id:      { type: "string",   required: false, description: "The person the call is for, on the call or on a batch item (service role only; a signed-in caller is always themselves)" },
      },
      validation: {
        description: "All submissions pass through a quality gate before DB write",
        checks: [
          "Make normalization (107 aliases: Chevy→Chevrolet, merc→Mercedes-Benz, etc.)",
          "VIN checksum validation (MOD11 for 17-char VINs)",
          "VIN-make cross-check (rejects Corvette VIN filed as Camaro)",
          "Year bounds (< 1885 or > currentYear+2 rejected)",
          "RPO codes in body_style moved to trim (L79 Pickup → body_style=Pickup, trim=L79)",
          "Transmission normalization (auto→Automatic, 4x4→4WD)",
          "HTML/pollution detection in text fields",
          "Cross-field sanity (year < 1990 + Electric fuel → flagged)",
          "Quality score 0-1 (reject < 0.2, review < 0.5, accept ≥ 0.5)",
        ],
      },
      responses: {
        created:  { description: "New vehicle created. If the source extractor failed, enrichment_error is set and quality_score is lowered — the row holds honest fields only. Not for classiccars, mecum, barrett-jackson, hagerty, cars-and-bids, pcarmarket, vanguard-motors, allcollectorcars, autohunter or carandclassic URLs with no caller-supplied identity: there a failed extractor is a rejection (enrichment_failed).", fields: ["vehicle_id", "quality_score", "issues", "enrichment_error"] },
        matched:  { description: "Matched existing vehicle (enriched)", fields: ["vehicle_id", "quality_score"] },
        duplicate:{ description: "Same user+URL already ingested", fields: ["vehicle_id", "discovery_id"] },
        rejected: { description: "Failed validation or minimum-viability gate (need year+make+model AND a recognized platform or successful extraction). reason starts enrichment_failed: when a slug-trusted venue's page extractor failed; nothing was written and enrichment_error carries the extractor's error.", fields: ["reason", "quality_score", "issues", "suggestions", "enrichment_error"] },
        preview:  { description: "preview:true — parsed identity only, nothing written", fields: ["parsed", "price", "location", "source", "external_id"] },
        error:    { description: "Server error", fields: ["error"] },
      },
      example_curl: 'curl -X POST .../functions/v1/ingest -H "Authorization: Bearer <key>" -H "Content-Type: application/json" -d \'{"year":1978,"make":"Chevrolet","model":"Caprice Classic","price":10500,"location":"Sun City, AZ"}\'',
    }, null, 2), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "GET or POST only" }), {
      status: 405,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  // Who is calling is settled once, the way the guard settles it. A call whose login cannot be read is turned away: taken for a feed's, it
  // would put a person's notes in the car's public description.
  const auth = await authenticateWriter(req);
  if (!auth.ok) {
    return new Response(JSON.stringify({ status: "error", error: "Your sign-in could not be checked. Nothing was saved, try again." }), {
      status: 503,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
  const { caller } = auth;

  let body: any;
  try {
    body = await req.json();
  } catch {
    return new Response(JSON.stringify({ error: "Invalid JSON" }), {
      status: 400,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  if (body.cc_snapshot !== undefined || (Array.isArray(body.batch) && body.batch.some((item: any) => item?.cc_snapshot !== undefined))) {
    if (caller.kind !== 'service_role') return new Response(JSON.stringify({ error: 'Historical replay requires a service writer' }),
      { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }

  /** One item under the key of the person behind it: whoever is signed in, or whom the service key names. Their notes go on their own row. */
  const land = async (item: IngestInput & { user_id?: string }): Promise<IngestResult> => {
    const userId = caller.kind === "user" ? caller.userId : item.user_id || body.user_id || null;
    const note = userId && item.preview !== true && typeof item.notes === "string" ? item.notes.trim() : "";
    const result = await ingestOne(item, userId, caller.kind === "user");
    return note ? { ...result, note_kept: await keepPersonsNote(result.vehicle_id, userId, note) } : result;
  };

  // Batch mode
  if (body.batch && Array.isArray(body.batch)) {
    if (body.batch.length > 50) {
      return new Response(JSON.stringify({ error: "Max 50 per batch" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const results = await Promise.all(
      // Top-level preview:true propagates to every batch item (an explicit
      // item-level preview wins) — without this, {"preview":true,"batch":[...]}
      // silently ran the FULL write path (refuter finding, 2026-07-12).
      body.batch.map((item: IngestInput) =>
        land({ preview: body.preview === true, ...item })
      )
    );

    const summary = {
      total: results.length,
      created: results.filter(r => r.status === "created").length,
      matched: results.filter(r => r.status === "matched").length,
      duplicates: results.filter(r => r.status === "duplicate").length,
      rejected: results.filter(r => r.status === "rejected").length,
      errors: results.filter(r => r.status === "error").length,
    };

    return new Response(
      JSON.stringify({ results, summary }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // Single mode
  const result = await land(body);

  const httpStatus = result.status === "error" ? 500 : 200;

  return new Response(JSON.stringify(result), {
    status: httpStatus,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
});
