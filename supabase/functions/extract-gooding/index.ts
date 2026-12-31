/**
 * GOODING & COMPANY AUCTION EXTRACTOR
 *
 * Premium collector car auction house - official Pebble Beach auctioneer.
 * Auctions: Pebble Beach, Scottsdale, Amelia Island, Retromobile Paris
 *
 * Data source: Gatsby static site with Contentful CMS
 * - Direct fetch of /page-data/lot/{slug}/page-data.json (NO Firecrawl needed!)
 * - All structured data in JSON format
 * - Images via Cloudinary CDN
 *
 * Supports:
 * - Single lot extraction: POST { url: "https://goodingco.com/lot/..." }
 * - Batch extraction: POST { action: "batch", limit: 100 }
 * - Sitemap discovery: POST { action: "discover" }
 */

import { parseMileageFromText } from "./goodingText.ts";
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { resolveExistingVehicleId } from '../_shared/resolveVehicleForListing.ts';
import { qualityGate } from '../_shared/extractionQualityGate.ts';
import { cleanVehicleFields, stripHtmlTags } from '../_shared/pollutionDetector.ts';
import { normalizeVehicleFields } from '../_shared/normalizeVehicle.ts';
import { extractVehicleFacets } from '../_shared/vehicleFacets.ts';
import { writeObservation } from "../_shared/observationWriter.ts";
import { buildFullDescription, DESCRIPTION_LIMIT, htmlToText, lotProse } from "./goodingText.ts";
import { goodingUrlVariants } from "./lotUrl.ts";
import { fillOnlyIdentity, identityConflict } from "../_shared/identityMatch.ts";
import { type CarSale, lotSaleForCar } from "../_shared/lotSale.ts";
import { mustWrite, softWrite } from "../_shared/writeResult.ts";
import { recordRevision } from "../_shared/revision.ts";
import { deletedVinHolder, heldVinObservation, liveTarget, reportDeletedTarget, reportHeldVin } from "../_shared/vinHolder.ts";
import { requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { writeVehicleEventByKey } from '../_shared/vehicleEventWrite.ts';
import { goodingEventDates, type GoodingEventDates } from './eventDates.ts';
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { decodeSnapshotStorageText } from "../_shared/snapshotStorageBody.ts";

const EXTRACTOR_VERSION = '2.3.0';

// ============================================================================
// TYPES
// ============================================================================

export interface GoodingExtracted {
  // Source
  url: string;
  slug: string;
  contentful_id?: string;
  salesforce_id?: string;

  // Vehicle basics
  title: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  series: string | null;
  trim: string | null;
  body_style: string | null;
  vin: string | null;
  chassis: string | null;       // Classic car chassis (used as VIN when no 17-char VIN)
  coachwork: string | null;     // e.g. "Scaglietti"

  // Auction data
  lot_number: number | null;
  auction_name: string | null;
  auction_date: string | null;
  auction_location: string | null;
  auction_calendar_position: string | null;  // e.g. "2025 Pebble Beach Auctions (Lot 38)"
  event_dates: GoodingEventDates;  // episode ended_at/sold_at from the page's auction sessions (eventDates.ts)
  currency: string;

  // Pricing
  estimate_low: number | null;
  estimate_high: number | null;
  sale_price: number | null;
  has_reserve: boolean;

  // Status
  status: 'upcoming' | 'active' | 'sold' | 'unsold' | 'unknown';

  // Content
  highlights: string[];
  specifications: string[];
  description: string | null;
  vehicle_type: string | null;
  saleroom_addendum: string | null;  // SRA note HTML or plain text
  engine_number: string | null;      // item.engine, the engine's own number
  description_sections: string[];    // which prose fields the description was built from

  // Parsed structured fields
  engine_size: string | null;
  transmission: string | null;
  mileage: number | null;

  // Images
  image_urls: string[];

  // Metadata
  online_bidding_available: boolean;
  auction_mobility_id: string | null;
}

export interface GoodingPageData {
  result: {
    data: {
      contentfulLot: {
        __typename: string;
        lotNumber: number | null;
        lowEstimate: number | null;
        highEstimate: number | null;
        uniqueEstimate: number | null;
        hasReservePrice: boolean | null;
        salePrice: number | null;
        auctionMobilityId: string | null;
        askingPrice: number | null;
        onlineBiddingAvailable: boolean | null;
        title: string | null;
        slug: string;
        description: { raw: string } | null;
        sraNote?: { childMarkdownRemark?: { html?: string } } | null;
        auction: {
          name: string;
          contentful_id: string;
          auctionMobilityId: string | null;
          currency: string;
          subEvents: Array<{
            __typename: string;
            startDate?: string;
          }>;
          activeAuction: boolean;
          location?: {
            address?: {
              addressCountry?: string;
            };
          };
          webpage__auction?: Array<{ slug: string }>;
        };
        item: {
          __typename: string;
          title: string;
          chassis?: string | null;
          coachwork?: string | null;
          highlights: string[] | null;
          specifications: string[] | null;
          salesForceId: string | null;
          type: string | null;
          make: { name: string } | null;
          modelYear: number | null;
          model: string | null;
          note: string | null;
          engine?: string | null;
          description?: unknown;
          provenance?: unknown;
          exhibitionHighlights?: unknown;
          raceHighlights?: unknown;
          documentation?: unknown;
          cloudinaryImagesCombined: Array<{
            public_id: string;
            height: number;
            width: number;
          }> | null;
          cloudinaryImages1?: Array<{ public_id: string }> | null;
          cloudinaryImages2?: Array<{ public_id: string }> | null;
          cloudinaryImages3?: Array<{ public_id: string }> | null;
          cloudinaryImages4?: Array<{ public_id: string }> | null;
          cloudinaryImages5?: Array<{ public_id: string }> | null;
          cloudinaryImages6?: Array<{ public_id: string }> | null;
        } | null;
      } | null;
    };
  };
}

// ============================================================================
// ENGINE / TRANSMISSION / MILEAGE PARSERS
// ============================================================================

/**
 * Parse engine_size from Gooding specifications array.
 * Examples: "331 CID OHV V-8 Engine", "2,418 CC DOHC V-6 Engine",
 *           "1,076 CC Inline Four Cylinder", "260 CID SOHC Inline 8-Cylinder Engine"
 */
function parseEngineFromSpecs(specs: string[]): string | null {
  const engineKeywords = [
    /\bEngine\b/i,
    /\bCylinder(s)?\b/i,
    /\bV-\d+\b/i,
    /\bInline[-\s]\d+\b/i,
    /\bInline[-\s](Four|Six|Eight|Three|Five|Twelve)\b/i,
    /\bFlat[-\s](Four|Six|Eight)\b/i,
    /\bBHP\b/i,
    /\b\d+\s*(?:CC|CID|ci)\b/i,
  ];
  const excludeKeywords = [
    /Carburetor/i, /Injection/i, /Brakes?/i, /Suspension/i,
    /Wheelbase/i, /Gearbox/i, /Transmission/i, /Axle/i,
    /Spring/i, /Shock/i, /Chassis/i,
  ];

  for (const spec of specs) {
    const trimmed = spec.trim();
    if (!trimmed) continue;
    if (excludeKeywords.some(p => p.test(trimmed))) continue;
    if (engineKeywords.some(p => p.test(trimmed))) {
      return htmlToText(trimmed).replace(/\s+/g, ' ').trim().slice(0, 100);
    }
  }
  return null;
}

/**
 * Parse transmission from Gooding specifications array.
 * Examples: "4-Speed Hydra-Matic Transmission", "3-Speed Manual Gearbox"
 */
function parseTransmissionFromSpecs(specs: string[]): string | null {
  for (const spec of specs) {
    const trimmed = spec.trim();
    if (!trimmed) continue;
    if (/\b(Transmission|Gearbox|Transaxle)\b/i.test(trimmed)) {
      return htmlToText(trimmed).replace(/\s+/g, ' ').trim().slice(0, 100);
    }
  }
  return null;
}


// ============================================================================
// VIN EXTRACTION
// ============================================================================

const VIN_PATTERNS = [
  /\b([1-5][A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(J[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(K[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(S[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(W[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(Y[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(Z[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(WP0[A-Z0-9]{14})\b/g,
  /\b(WDB[A-Z0-9]{14})\b/g,
  /\b(ZFF[A-Z0-9]{14})\b/g,
];

function extractVinFromText(text: string): string | null {
  for (const pattern of VIN_PATTERNS) {
    pattern.lastIndex = 0;
    const matches = text.match(pattern);
    if (matches && matches.length > 0) {
      return matches[0];
    }
  }
  return null;
}

// ============================================================================
// CLOUDINARY URL BUILDER
// ============================================================================

const CLOUDINARY_BASE = 'https://media.goodingco.com/image/upload';

function buildCloudinaryUrl(publicId: string, width: number = 1800): string {
  // URL encode the public_id since it may contain spaces
  const encodedId = publicId.split('/').map(encodeURIComponent).join('/');
  return `${CLOUDINARY_BASE}/c_fill,g_auto,q_90,w_${width}/v1/${encodedId}`;
}

// ============================================================================
// EXTRACT FROM PAGE DATA
// ============================================================================

export function extractFromPageData(pageData: GoodingPageData, url: string): GoodingExtracted {
  const lot = pageData.result?.data?.contentfulLot;
  if (!lot) {
    throw new Error('No lot data found in page-data.json');
  }

  const item = lot.item;
  const auction = lot.auction;

  // Extract slug from URL
  const slug = url.split('/lot/')[1]?.split('/')[0]?.split('?')[0] || lot.slug;

  // Determine status
  let status: GoodingExtracted['status'] = 'unknown';
  if (lot.salePrice && lot.salePrice > 0) {
    status = 'sold';
  } else if (auction?.activeAuction) {
    status = 'active';
  } else if (auction?.subEvents?.some(e => e.__typename === 'ContentfulSubEventAuction' && e.startDate)) {
    const auctionDate = auction.subEvents.find(e => e.__typename === 'ContentfulSubEventAuction')?.startDate;
    if (auctionDate) {
      const auctionTime = new Date(auctionDate).getTime();
      const now = Date.now();
      if (auctionTime > now) {
        status = 'upcoming';
      } else {
        // Auction passed but no sale price - likely unsold
        status = 'unsold';
      }
    }
  }

  // Collect all images from different cloudinary arrays
  const allImages: string[] = [];
  const seenIds = new Set<string>();

  const addImages = (images: Array<{ public_id: string }> | null | undefined) => {
    if (!images) return;
    for (const img of images) {
      if (img.public_id && !seenIds.has(img.public_id)) {
        seenIds.add(img.public_id);
        allImages.push(buildCloudinaryUrl(img.public_id, 1800));
      }
    }
  };

  addImages(item?.cloudinaryImagesCombined);
  addImages(item?.cloudinaryImages1);
  addImages(item?.cloudinaryImages2);
  addImages(item?.cloudinaryImages3);
  addImages(item?.cloudinaryImages4);
  addImages(item?.cloudinaryImages5);
  addImages(item?.cloudinaryImages6);

  // Get auction date
  let auctionDate: string | null = null;
  const auctionEvent = auction?.subEvents?.find(e => e.__typename === 'ContentfulSubEventAuction');
  if (auctionEvent?.startDate) {
    auctionDate = auctionEvent.startDate.split('T')[0];
  }

  // The lot's prose: narrative (item.description), provenance, exhibition and race history, documentation
  const prose = lotProse(item as Record<string, unknown> | null);

  // Strip HTML from highlights
  const cleanHighlights = (item?.highlights || []).map(h =>
    htmlToText(h)
  ).filter(Boolean);

  // Chassis (classic car ID) and coachwork from Contentful
  const chassis = (item?.chassis ?? '').trim() || null;
  const coachwork = (item?.coachwork ?? '').trim() || null;

  // Try to extract 17-char VIN from highlights or specifications; fall back to chassis for classics
  let vin: string | null = null;
  const textToSearch = [
    ...(item?.highlights || []),
    ...(item?.specifications || []),
    item?.note || '',
  ].join(' ');
  vin = extractVinFromText(textToSearch);
  if (!vin && chassis) {
    vin = chassis;
  }

  // Parse engine/transmission from structured specifications array
  const specs = item?.specifications || [];
  const engineSize = parseEngineFromSpecs(specs);
  const transmissionStr = parseTransmissionFromSpecs(specs);

  // Parse mileage from prose in highlights + note
  const proseText = [
    ...cleanHighlights,
    item?.note || '',
  ].join('\n');
  const mileage = parseMileageFromText(proseText);

  // Salesroom addendum (SRA note) – strip HTML for plain text
  let saleroom_addendum: string | null = null;
  const sraHtml = lot.sraNote?.childMarkdownRemark?.html;
  if (sraHtml && sraHtml.trim()) {
    saleroom_addendum = htmlToText(sraHtml.replace(/>/g, '> ')).replace(/\s+/g, ' ').trim();
  }

  // Gooding sends lotNumber 0 for a consigned lot not yet given a number (measured 2026-10-18 on the upcoming
  // Retromobile New York 300 SL); 0 is never a lot, so it is unknown.
  const lotNumber = typeof lot.lotNumber === 'number' && lot.lotNumber > 0 ? lot.lotNumber : null;

  // Auction calendar position: "2025 Pebble Beach Auctions (Lot 38)"
  let auction_calendar_position: string | null = null;
  const auctionSlug = auction?.webpage__auction?.[0]?.slug;
  const yearFromSlug = auctionSlug ? auctionSlug.match(/(\d{4})$/)?.[1] : null;
  if (auction?.name && lotNumber != null) {
    auction_calendar_position = yearFromSlug
      ? `${yearFromSlug} ${auction.name} (Lot ${lotNumber})`
      : `${auction.name} (Lot ${lotNumber})`;
  }

  const canonicalUrl = `https://www.goodingco.com/lot/${slug}`;
  const facets = extractVehicleFacets({
    year: item?.modelYear || null,
    make: item?.make?.name || null,
    model: item?.model || null,
    title: item?.title || null,
    url: canonicalUrl,
    description: [coachwork ? `Coachwork by ${coachwork}` : '', ...cleanHighlights.slice(0, 4)].filter(Boolean).join(' ') || null,
  });

  return {
    url: canonicalUrl,
    slug,
    contentful_id: auction?.contentful_id,
    salesforce_id: item?.salesForceId || undefined,

    title: item?.title || null,
    year: item?.modelYear || null,
    make: item?.make?.name || null,
    model: item?.model || null,
    series: facets.series_code,
    trim: facets.trim_package,
    body_style: facets.body_style_facet,
    vin,
    chassis,
    coachwork,

    lot_number: lotNumber,
    auction_name: auction?.name || null,
    auction_date: auctionDate,
    auction_location: auction?.location?.address?.addressCountry || null,
    auction_calendar_position,
    event_dates: goodingEventDates(auction?.subEvents, status === 'sold'),

    currency: auction?.currency || 'USD',

    estimate_low: lot.lowEstimate,
    estimate_high: lot.highEstimate,
    sale_price: lot.salePrice,
    has_reserve: lot.hasReservePrice ?? true,

    status,

    highlights: cleanHighlights,
    specifications: item?.specifications || [],
    description: buildFullDescription(prose, item?.note || null, cleanHighlights),
    vehicle_type: item?.type || null,
    saleroom_addendum,
    engine_number: typeof item?.engine === 'string' && item.engine.trim() ? item.engine.trim() : null,
    description_sections: (['narrative', 'provenance', 'exhibition', 'racing', 'documentation'] as const).filter((k) => prose[k]),

    engine_size: engineSize,
    transmission: transmissionStr,
    mileage,

    image_urls: allImages,

    online_bidding_available: lot.onlineBiddingAvailable ?? false,
    auction_mobility_id: lot.auctionMobilityId,
  };
}

// ============================================================================
// FETCH PAGE DATA
// ============================================================================

const BROWSER_HEADERS = {
  'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
  'Accept': 'application/json,text/html,*/*',
  'Accept-Language': 'en-US,en;q=0.9',
};

async function fetchGoodingPageData(url: string, supabase?: any): Promise<GoodingPageData> {
  // Extract slug from URL
  let slug = url;
  if (url.includes('goodingco.com')) {
    slug = url.split('/lot/')[1]?.split('/')[0]?.split('?')[0] || '';
  }

  if (!slug) {
    throw new Error('Could not extract lot slug from URL');
  }

  // Fetch the Gatsby page-data.json directly (ZERO Firecrawl cost)
  const pageDataUrl = `https://www.goodingco.com/page-data/lot/${slug}/page-data.json`;
  console.log(`[gooding] Fetching: ${pageDataUrl}`);

  const response = await fetch(pageDataUrl, {
    headers: BROWSER_HEADERS,
    redirect: 'follow',
  });

  if (!response.ok) {
    throw new Error(`HTTP ${response.status} fetching page-data.json`);
  }

  const text = await response.text();
  const data = JSON.parse(text);

  // Archive JSON to listing_page_snapshots (non-blocking)
  if (supabase) {
    try {
      const hashData = new TextEncoder().encode(text);
      const hashBuffer = await crypto.subtle.digest('SHA-256', hashData);
      const sha256 = Array.from(new Uint8Array(hashBuffer)).map(b => b.toString(16).padStart(2, '0')).join('');

      const snapRes = await supabase.from('listing_page_snapshots').insert({
        platform: 'gooding',
        listing_url: url,
        fetched_at: new Date().toISOString(),
        fetch_method: 'direct',
        http_status: response.status,
        success: true,
        html: text, // Store JSON as "html" for consistency
        html_sha256: sha256,
        content_length: text.length,
        metadata: { caller: 'extract-gooding', format: 'json', page_data_url: pageDataUrl },
      });
      if (snapRes.error && snapRes.error.code !== '23505') softWrite('listing_page_snapshots insert', snapRes); // 23505: same content already archived
      console.log(`[gooding] Archived JSON snapshot (${text.length} bytes)`);
    } catch (e: any) {
      // 23505 = duplicate content hash — fine
      if (!String(e?.code || e?.message || '').includes('23505')) {
        console.warn(`[gooding] Snapshot archive failed (non-fatal): ${e?.message}`);
      }
    }
  }

  return data as GoodingPageData;
}

// ============================================================================
// SITEMAP DISCOVERY
// ============================================================================

async function discoverLotsFromSitemap(): Promise<string[]> {
  console.log('[gooding] Fetching sitemap...');

  // NOTE: raw fetch acceptable here — sitemap.xml is used only for URL discovery (extracting lot slugs).
  // The XML content is parsed for URLs but never stored. archiveFetch is intended for listing pages
  // that we want to re-extract later, not for sitemap census data.
  // Decision recorded: 2026-02-27 — acceptable exception, URL-discovery-only pattern.
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 30000);
  const response = await fetch('https://www.goodingco.com/sitemap.xml', {
    headers: BROWSER_HEADERS,
    signal: controller.signal,
  });
  clearTimeout(timeout);

  if (!response.ok) {
    throw new Error(`HTTP ${response.status} fetching sitemap`);
  }

  const xml = await response.text();

  // Extract lot URLs
  const lotUrls: string[] = [];
  const matches = xml.matchAll(/https:\/\/www\.goodingco\.com\/lot\/([^<\s]+)/g);
  for (const match of matches) {
    lotUrls.push(`https://www.goodingco.com/lot/${match[1]}`);
  }

  console.log(`[gooding] Found ${lotUrls.length} lot URLs in sitemap`);
  return lotUrls;
}

// ============================================================================
// DATABASE OPERATIONS
// ============================================================================

export async function saveToDatabase(
  supabase: any,
  extracted: GoodingExtracted,
  opts: { skipImages?: boolean } = {},
): Promise<{ vehicle_id: string; images_saved: number; is_new: boolean }> {
  const listingUrlKey = normalizeListingUrlKey(extracted.url);

  // Never equate Gooding lot slugs solely because one is a prefix of another.
  let resolvedId: string | null;
  try {
    ({ vehicleId: resolvedId } = await resolveExistingVehicleId(supabase, {
      url: extracted.url,
      platform: 'gooding',
      requireExactListingUrl: true,
    }));
  } catch (e: any) {
    // PGRST116: the lot's episode key is on more than one row, i.e. the lot sits on two vehicles (one per host spelling,
    // 637 of 6,992 Gooding lots on 2026-10-18). Writing to either would pick one at random, so the lot is refused and
    // raised for relinking; the vehicle merge belongs to the identity owner, not this writer.
    if (e?.code === 'PGRST116') {
      await recordRevision(supabase, { url: extracted.url, missing: ['identity_match'], reason: 'duplicate_key', next_action: 'relink', raised_by: 'extract-gooding', detail: { reason: 'lot_on_multiple_vehicles', listing_key: listingUrlKey } });
      throw new Error(`identity refused: lot ${listingUrlKey} is on more than one vehicle`);
    }
    throw e instanceof Error ? e : new Error(`vehicle lookup failed: ${e?.message ?? String(e)}${e?.code ? ` (${e.code})` : ''}`);
  }
  let vehicleId: string | null = resolvedId;

  // The same lot under the other host spelling (or a trailing slash) is the same vehicle. Without this a writer that found nothing
  // under its own spelling inserted a second vehicle: 638 Gooding lots sit on two vehicles, one per host.
  if (!vehicleId) {
    const { data: byVariant } = await supabase
      .from('vehicles')
      .select('id')
      .in('discovery_url', goodingUrlVariants(extracted.url))
      .limit(1)
      .maybeSingle();
    if (byVariant?.id) vehicleId = byVariant.id;
  }

  // Only a successful unmatched listing lookup, or one that found a deleted vehicle, may continue to VIN resolution.
  const target = await liveTarget(supabase, vehicleId, extracted.vin && extracted.vin.length >= 5 ? extracted.vin : null);
  vehicleId = target.id;
  if (target.deleted) {
    await reportDeletedTarget(supabase, { url: extracted.url, raised_by: 'extract-gooding', vehicle_id: target.deleted });
    throw new Error(`identity refused: the vehicle of lot ${listingUrlKey} is deleted`);
  }
  let heldVin: { vin: string; heldBy: string } | null = null;

  let isNew = false;

  // Description is already built by buildFullDescription() in extractFromPageData
  // (note + highlights merged). Strip any residual HTML and truncate.
  let description: string | null = extracted.description;
  if (description) {
    description = stripHtmlTags(description).trim().slice(0, DESCRIPTION_LIMIT) || null;
  }
  // Final fallback: if extractFromPageData returned null (pre-2.1 callers), use highlights
  if (!description && extracted.highlights.length > 0) {
    description = extracted.highlights
      .map(h => htmlToText(h))
      .filter(h => h.length > 5)
      .join('\n')
      .slice(0, DESCRIPTION_LIMIT) || null;
  }

  // Normalize fields before quality gate
  const rawVehicleData: Record<string, any> = normalizeVehicleFields({
    year: extracted.year,
    make: extracted.make,
    model: extracted.model,
    vin: extracted.vin,
    sale_price: extracted.sale_price,
    description,
    color: null, // Gooding doesn't provide color directly
    transmission: extracted.transmission,
    body_style: extracted.body_style,
  });
  const resolvedSeries = extracted.series ?? null;
  const resolvedTrim = extracted.trim ?? null;
  const resolvedBodyStyle: string | null = rawVehicleData.body_style ?? extracted.body_style ?? null;
  const cleanedData = cleanVehicleFields(rawVehicleData, { platform: 'gooding' });
  const gate = qualityGate(cleanedData, { source: 'gooding', sourceType: 'auction' });

  if (gate.action === 'reject') {
    console.warn(`[gooding] Quality gate REJECTED ${extracted.url}: ${gate.issues.join(', ')}`);
    throw new Error(`Quality gate rejected (score=${gate.score}): ${gate.issues.slice(0, 3).join(', ')}`);
  }
  if (gate.action === 'flag_for_review') {
    console.warn(`[gooding] Quality gate FLAGGED ${extracted.url} (score=${gate.score}): ${gate.issues.join(', ')}`);
  }

  // Identity guard: the lot may update the vehicle it is (same slug) or one that does not contradict it; a different car is
  // refused before anything is written (revision item: identity_match / relink), and identity fields stay fill-only on
  // another lot's vehicle.
  let identityKeep: Record<string, unknown> | null = null;
  // The sale day a sold lot gives its vehicle (vehicles.sale_date, which the market board's dated sales read through
  // mv_family_sales). An existing vehicle takes it only with the price and status (lotSaleForCar); a new one always.
  // Null when the page names no day.
  const saleDay = extracted.status === 'sold' && extracted.event_dates.sold_at ? extracted.event_dates.sold_at.slice(0, 10) : null;
  let carSale: CarSale | null = null;
  let sameLot = false;
  if (vehicleId) {
    const { data: idRow } = await supabase.from('vehicles').select('year,make,model,vin,discovery_url,primary_image_url,sale_price,sale_date,sale_status,provenance_metadata').eq('id', vehicleId).maybeSingle();
    const slugOf = (u: unknown) => String(u ?? '').split('/lot/')[1]?.split(/[/?#]/)[0] || null;
    const same = idRow && slugOf(idRow.discovery_url) !== null && slugOf(idRow.discovery_url) === slugOf(extracted.url);
    if (idRow && !same) {
      const conflict = identityConflict(idRow, { year: extracted.year, make: extracted.make, model: extracted.model, vin: extracted.vin });
      if (conflict) {
        await recordRevision(supabase, { url: extracted.url, missing: ['identity_match'], reason: 'bad_data', next_action: 'relink', raised_by: 'extract-gooding', vehicle_id: vehicleId, detail: { reason: 'different_car', detail: conflict } });
        throw new Error(`identity refused: different_car (${conflict})`);
      }
      identityKeep = idRow as Record<string, unknown>;
    }
    if (idRow && !idRow.primary_image_url && extracted.image_urls.length > 0) {
      identityKeep = { ...(identityKeep ?? {}), _fill_primary_image_url: extracted.image_urls[0] };
    }
    carSale = idRow as CarSale | null;
    sameLot = !!same;
  }

  // vehicles.sale_price is a dollar column: a price in another currency (Geneva CHF, Paris EUR, London GBP) stays on the
  // episode (vehicle_events.final_price with its currency_code) and is not written to the vehicle, as extract-broad-arrow does.
  const vehicleSalePrice = (extracted.currency || 'USD').toUpperCase() === 'USD' ? extracted.sale_price : undefined;

  if (vehicleId) {
    // Update existing vehicle (vehicleId from listing, discovery_url, or slug match)

    const vehicleUpdate: Record<string, unknown> = {
      year: extracted.year,
      make: extracted.make,
      model: extracted.model,
      vin: extracted.vin || undefined,
      ...lotSaleForCar(carSale, {
        sold: extracted.status === 'sold',
        amount: vehicleSalePrice ?? null,
        day: saleDay,
        status: extracted.status === 'active' ? 'available' : extracted.status,
        sameLot,
      }),
      description: description || undefined,
      status: 'active',
      updated_at: new Date().toISOString(),
      extractor_version: EXTRACTOR_VERSION,
    };
    if (identityKeep?._fill_primary_image_url) {
      vehicleUpdate.primary_image_url = identityKeep._fill_primary_image_url;
      delete identityKeep._fill_primary_image_url;
    }
    if (identityKeep && Object.keys(identityKeep).length > 0) {
      const kept = fillOnlyIdentity(vehicleUpdate, identityKeep);
      for (const f of ['year', 'make', 'model', 'vin']) if (!(f in kept)) delete vehicleUpdate[f];
    }
    // Only fill engine/transmission/mileage if extracted and currently empty
    if (extracted.engine_size) vehicleUpdate.engine_size = extracted.engine_size;
    if (extracted.transmission) vehicleUpdate.transmission = extracted.transmission;
    if (extracted.mileage) vehicleUpdate.mileage = extracted.mileage;
    const needsFacets = !!(resolvedSeries || resolvedTrim || resolvedBodyStyle);
    const needsMeta = !!(extracted.coachwork || extracted.saleroom_addendum || extracted.auction_calendar_position);
    const { data: existingVehicle } = needsFacets || needsMeta
      ? await supabase
        .from('vehicles')
        .select('origin_metadata,series,trim,body_style')
        .eq('id', vehicleId)
        .maybeSingle()
      : { data: null };
    // Facets are fill-only: a vehicle keeps the series, trim and body style it already has.
    if (resolvedSeries && !existingVehicle?.series) vehicleUpdate.series = resolvedSeries;
    if (resolvedTrim && !existingVehicle?.trim) vehicleUpdate.trim = resolvedTrim;
    if (resolvedBodyStyle && !existingVehicle?.body_style) vehicleUpdate.body_style = resolvedBodyStyle;
    if (needsMeta) {
      const existingMeta = (existingVehicle?.origin_metadata as Record<string, unknown>) || {};
      vehicleUpdate.origin_metadata = {
        ...existingMeta,
        gooding_coachwork: extracted.coachwork,
        gooding_saleroom_addendum: extracted.saleroom_addendum,
        gooding_auction_calendar: extracted.auction_calendar_position,
      };
    }
    const updateRes = await supabase
      .from('vehicles')
      .update(vehicleUpdate)
      .eq('id', vehicleId);
    const updateError = updateRes.error;

    if (updateError) {
      console.error(`[gooding] Failed to update vehicle: ${updateError.message}`);
      // A VIN another vehicle already holds fails the WHOLE update, so the year, description and status of the lot were never
      // written (34 Gooding vehicles kept a sale year as their model year, 2026-10-15). Write everything but the VIN, and raise
      // the clash as a revision item: two vehicles carry one chassis (merge_proposals decides, not this writer).
      if (vehicleUpdate.vin && /VIN .* already exists|vehicles_vin_unique|duplicate key/i.test(updateError.message)) {
        const { vin: clashVin, ...withoutVin } = vehicleUpdate;
        const dead = await deletedVinHolder(supabase, updateError, clashVin as string);
        if (dead) heldVin = { vin: clashVin as string, heldBy: dead };
        else await recordRevision(supabase, { url: extracted.url, missing: ['identity_match'], reason: 'duplicate_key', next_action: 'relink', raised_by: 'extract-gooding', vehicle_id: vehicleId, detail: { reason: 'vin_held_by_another_vehicle', vin: clashVin, message: updateError.message.slice(0, 160) } });
        mustWrite('vehicles update without the clashing vin', await supabase.from('vehicles').update(withoutVin).eq('id', vehicleId));
      } else {
        // Any other failed update means the lot did not land: the run fails (a counted failure), it is not swallowed.
        mustWrite('vehicles update', updateRes);
      }
    }
  } else {
    // Insert new vehicle
    isNew = true;
    const notesParts: string[] = [];
    if (extracted.coachwork) notesParts.push(`Coachwork by ${extracted.coachwork}`);
    notesParts.push(...extracted.highlights.slice(0, 8));
    if (extracted.auction_calendar_position) notesParts.push(extracted.auction_calendar_position);
    const insertPayload: Record<string, unknown> = {
      year: extracted.year,
      make: extracted.make,
      model: extracted.model,
      vin: extracted.vin,
      sale_price: vehicleSalePrice,
      sale_status: extracted.status === 'sold' ? 'sold' : (extracted.status === 'active' ? 'available' : extracted.status),
      ...(saleDay ? { sale_date: saleDay } : {}),
      status: 'active', // so feed shows vehicle (feed filters out status = 'pending')
      listing_source: 'gooding_extract',
      profile_origin: 'gooding_import',
      discovery_url: extracted.url,
      discovery_source: 'gooding',
      primary_image_url: extracted.image_urls[0] || undefined,
      is_public: true,
      auction_source: 'gooding',
      description: description || undefined,
      source: 'gooding',
      extractor_version: EXTRACTOR_VERSION,
      notes: notesParts.join('\n'),
      engine_size: extracted.engine_size || undefined,
      transmission: extracted.transmission || undefined,
      mileage: extracted.mileage || undefined,
      series: resolvedSeries || undefined,
      trim: resolvedTrim || undefined,
      body_style: resolvedBodyStyle || undefined,
    };
    if (extracted.coachwork || extracted.saleroom_addendum || extracted.auction_calendar_position) {
      insertPayload.origin_metadata = {
        gooding_coachwork: extracted.coachwork,
        gooding_saleroom_addendum: extracted.saleroom_addendum,
        gooding_auction_calendar: extracted.auction_calendar_position,
      };
    }
    let insertRes = await supabase
      .from('vehicles')
      .insert(insertPayload)
      .select('id')
      .maybeSingle();
    const dead = insertRes.error && extracted.vin ? await deletedVinHolder(supabase, insertRes.error, extracted.vin) : null;
    if (dead) {
      heldVin = { vin: extracted.vin!, heldBy: dead };
      insertPayload.vin = null;
      insertRes = await supabase.from('vehicles').insert(insertPayload).select('id').maybeSingle();
    }
    const newVehicle = insertRes.data;
    const insertError = insertRes.error;

    if (insertError) {
      // Handle unique constraint violation (e.g. www vs non-www URL)
      if (insertError.code === '23505' && insertError.message?.includes('discovery_url')) {
        const normalizedUrl = extracted.url.replace('://www.', '://');
        const { data: byUrl } = await supabase
          .from('vehicles')
          .select('id')
          .or(`discovery_url.eq.${normalizedUrl},discovery_url.eq.${extracted.url}`)
          .limit(1)
          .maybeSingle();
        if (byUrl?.id) {
          vehicleId = byUrl.id;
          isNew = false;
          // Update instead
          mustWrite('vehicles update (duplicate-url fallback)', await supabase.from('vehicles').update(insertPayload).eq('id', vehicleId));
        } else {
          throw new Error(`Failed to insert vehicle: ${insertError.message}`);
        }
      } else {
        mustWrite('vehicles insert', insertRes);
      }
    } else {
      vehicleId = newVehicle?.id ?? null;
    }
  }
  // An insert that returns no row (a trigger or policy dropped it) must not go on to write an episode with no vehicle.
  if (!vehicleId) throw new Error(`No vehicle row for ${extracted.url}`);

  if (heldVin) await reportHeldVin(supabase, { url: extracted.url, raised_by: 'extract-gooding', ...heldVin, vehicle_id: vehicleId });

  // Observation write (awaited: a refold run ends right after its response)
  if (vehicleId) {
    const obsFields: Record<string, any> = {};
    if (extracted.year) obsFields.year = extracted.year;
    if (extracted.make) obsFields.make = extracted.make;
    if (extracted.model) obsFields.model = extracted.model;
    if (extracted.vin) obsFields.vin = extracted.vin;
    if (extracted.sale_price) obsFields.sale_price = extracted.sale_price;
    if (extracted.mileage) obsFields.mileage = extracted.mileage;
    if (extracted.engine_size) obsFields.engine_size = extracted.engine_size;
    if (extracted.transmission) obsFields.transmission = extracted.transmission;
    if (resolvedSeries) obsFields.series = resolvedSeries;
    if (resolvedTrim) obsFields.trim = resolvedTrim;
    if (resolvedBodyStyle) obsFields.body_style = resolvedBodyStyle;
    await writeObservation(supabase, { writer: "extract-gooding",
      vehicleId,
      source: { platform: "gooding", url: extracted.url, trustScore: 0.9 },
      fields: obsFields,
      ...heldVinObservation(heldVin?.vin),
      observationKind: extracted.sale_price ? "sale_result" : "listing",
      extractionMethod: "gatsby_json_parse",
      // The full text rides as content_text; structured_data feeds an index that refuses entries over 2.7 KB.
      contentText: description || undefined,
    }).catch((e: any) => console.warn(`[GOODING] observationWriter error for ${vehicleId}: ${e?.message}`));
  }

  // Update/insert vehicle_events by its listing key (see _shared/vehicleEventWrite.ts for why not upsert)
  const episode = await writeVehicleEventByKey(supabase, {
      vehicle_id: vehicleId,
      source_platform: 'gooding',
      event_type: 'auction',
      source_url: extracted.url,
      source_listing_id: listingUrlKey || extracted.slug,
      event_status: extracted.status === 'upcoming' ? 'pending' :
                      extracted.status === 'active' ? 'active' :
                      extracted.status === 'sold' ? 'sold' :
                      extracted.status === 'unsold' ? 'unsold' : 'ended',
      // Dated only from a single real auction session; the 2004–2019 CMS placeholder session is never a sale day.
      ended_at: extracted.event_dates.ended_at,
      final_price: extracted.sale_price,
      sold_at: extracted.event_dates.sold_at,
      metadata: {
        source: 'extract-gooding',
        sold_at_basis: extracted.event_dates.basis,
        auction_session_days: extracted.event_dates.session_days,
        lot_number: extracted.lot_number,
        auction_name: extracted.auction_name,
        auction_calendar_position: extracted.auction_calendar_position,
        currency: extracted.currency,
        estimate_low: extracted.estimate_low,
        estimate_high: extracted.estimate_high,
        has_reserve: extracted.has_reserve,
        highlights: extracted.highlights,
        specifications: extracted.specifications,
        coachwork: extracted.coachwork,
        chassis: extracted.chassis,
        ...(resolvedSeries ? { series: resolvedSeries } : {}),
        ...(resolvedTrim ? { trim: resolvedTrim } : {}),
        ...(resolvedBodyStyle ? { body_style: resolvedBodyStyle } : {}),
        engine_number: extracted.engine_number,
        description_sections: extracted.description_sections,
        saleroom_addendum: extracted.saleroom_addendum,
        online_bidding: extracted.online_bidding_available,
        auction_mobility_id: extracted.auction_mobility_id,
        salesforce_id: extracted.salesforce_id,
        contentful_id: extracted.contentful_id,
      },
    });

  if (episode.action === 'error' || episode.action === 'skipped') {
    console.error(`[gooding] vehicle_event not written (${episode.action}): ${'error' in episode ? episode.error : episode.reason}`);
  }

  // Save images
  let imagesSaved = 0;
  if (extracted.image_urls.length > 0 && !opts.skipImages) {
    // Add only the photos this vehicle does not already hold. The old delete-then-insert doubled the gallery whenever
    // the delete did not take (its failure was swallowed): the 300 SL gold lot went from 55 to 110 rows on one re-read
    // (2026-10-18). Existing rows are kept, with whatever analysis already points at them.
    const { data: have, error: haveErr } = await supabase
      .from('vehicle_images')
      .select('image_url')
      .eq('vehicle_id', vehicleId)
      .limit(1000);
    if (haveErr) throw new Error(`vehicle_images read failed: ${haveErr.message}`);
    const haveUrls = new Set((have ?? []).map((r: { image_url: string }) => r.image_url));

    const imageRecords = extracted.image_urls.slice(0, 100).map((imgUrl, i) => ({
      vehicle_id: vehicleId,
      image_url: imgUrl,
      source: 'gooding',
      source_url: imgUrl,
      is_external: true,
      approval_status: 'auto_approved',
      is_approved: true,
      redaction_level: 'none',
      position: i,
      display_order: i,
      is_primary: i === 0 && haveUrls.size === 0,
      exif_data: {
        source_url: extracted.url,
        discovery_url: extracted.url,
        imported_from: 'gooding',
        auction_name: extracted.auction_name,
        lot_number: extracted.lot_number,
      },
    })).filter((row) => !haveUrls.has(row.image_url));

    if (imageRecords.length > 0) {
      const imgRes = await supabase
        .from('vehicle_images')
        .insert(imageRecords)
        .select('id');
      softWrite('vehicle_images insert', imgRes);
      if (!imgRes.error) imagesSaved = imgRes.data?.length || 0;
    }
  }

  return { vehicle_id: vehicleId, images_saved: imagesSaved, is_new: isNew };
}

// ============================================================================
// BATCH PROCESSING
// ============================================================================

async function processBatch(
  supabase: any,
  urls: string[],
  limit: number
): Promise<{
  processed: number;
  succeeded: number;
  failed: number;
  new_vehicles: number;
  errors: Array<{ url: string; error: string }>;
}> {
  const results = {
    processed: 0,
    succeeded: 0,
    failed: 0,
    new_vehicles: 0,
    errors: [] as Array<{ url: string; error: string }>,
  };

  const toProcess = urls.slice(0, limit);
  console.log(`[gooding] Processing ${toProcess.length} lots...`);

  for (const url of toProcess) {
    results.processed++;

    try {
      // Small delay to be respectful
      if (results.processed > 1) {
        await new Promise(r => setTimeout(r, 200));
      }

      const pageData = await fetchGoodingPageData(url, supabase);
      const extracted = extractFromPageData(pageData, url);

      // Skip non-vehicle items (memorabilia, signs, etc.)
      if (!extracted.year && !extracted.make) {
        console.log(`[gooding] Skipping non-vehicle: ${url}`);
        continue;
      }

      const dbResult = await saveToDatabase(supabase, extracted);
      results.succeeded++;
      if (dbResult.is_new) {
        results.new_vehicles++;
      }

      console.log(`[gooding] [${results.processed}/${toProcess.length}] ${extracted.year} ${extracted.make} ${extracted.model} - ${extracted.status}`);
    } catch (err: any) {
      results.failed++;
      results.errors.push({ url, error: err.message });
      console.error(`[gooding] Failed: ${url} - ${err.message}`);
    }
  }

  return results;
}

// ============================================================================
// HTTP HANDLER
// ============================================================================

if (import.meta.main) Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    projectSecretKey()!,
    { global: { headers: { 'X-Nuke-Writer': 'extract-gooding' } } },
  );

  try {
    const body = await req.json().catch(() => ({}));
    const { url, action, limit = 50, save_to_db = true, offset = 0 } = body;

    // Single URL extraction
    if (url) {
      console.log(`[gooding] Extracting: ${url}`);

      const pageData = await fetchGoodingPageData(url, supabase);
      const extracted = extractFromPageData(pageData, url);

      let dbResult = null;
      if (save_to_db) {
        dbResult = await saveToDatabase(supabase, extracted);
      }

      console.log(`=== GOODING EXTRACTION RESULTS ===`);
      console.log(`Title: ${extracted.title}`);
      console.log(`Year/Make/Model: ${extracted.year} ${extracted.make} ${extracted.model}`);
      console.log(`VIN/Chassis: ${extracted.vin || 'N/A'} | Coachwork: ${extracted.coachwork || 'N/A'}`);
      console.log(`Lot: ${extracted.lot_number} | Auction: ${extracted.auction_name}`);
      console.log(`Calendar: ${extracted.auction_calendar_position || 'N/A'}`);
      console.log(`Estimate: ${extracted.currency} ${extracted.estimate_low?.toLocaleString()} - ${extracted.estimate_high?.toLocaleString()}`);
      console.log(`Sale Price: ${extracted.sale_price ? `${extracted.currency} ${extracted.sale_price.toLocaleString()}` : 'N/A'}`);
      console.log(`Status: ${extracted.status}`);
      console.log(`Highlights: ${extracted.highlights.length} | Specs: ${extracted.specifications.length}`);
      console.log(`Images: ${extracted.image_urls.length}`);

      return new Response(
        JSON.stringify({
          success: true,
          extracted,
          _db: dbResult ? {
            vehicle_id: dbResult.vehicle_id,
            images_saved: dbResult.images_saved,
            is_new: dbResult.is_new,
          } : null,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Settle ended lots: a lot lands before its sale (event pending) and nothing read it again, because discover_and_enqueue
    // only inserts new URLs and the queue consumer is paused (2026-12-09: 33 Geneva lots of 2026-11-08 and 170 Retromobile New
    // York lots of 2026-11-20/21, whose two sessions leave ended_at NULL, all still pending). Re-reads the lot's page-data
    // (free JSON) for events still pending or active whose ended_at is 2+ days past or NULL, not re-read in 3 days (the lot's
    // import_queue row's processed_at is the mark). A lot whose last auction session is not 2 days past is only marked, so
    // "no price, sale passed" is never read as unsold before the house posts results. dry: read and report, write nothing.
    //   POST { "action": "settle_ended", "limit": 25, "dry": false }
    if (action === 'settle_ended') {
      const n = Math.min(Math.max(Math.floor(Number(body.limit)) || 25, 1), 40);
      const dry = body.dry === true;
      const now = Date.now();
      const settleAfter = new Date(now - 2 * 864e5).toISOString();
      const { data: due, error: dueErr } = await supabase.from('vehicle_events').select('source_url, ended_at, event_status')
        .eq('source_platform', 'gooding').in('event_status', ['pending', 'active'])
        .or(`ended_at.lt.${settleAfter},ended_at.is.null`)
        .order('ended_at', { ascending: true, nullsFirst: false }).limit(400);
      if (dueErr) throw new Error(`vehicle_events due read: ${dueErr.message}`);
      const urls = [...new Set((due ?? []).map((r: { source_url: string | null }) => r.source_url)
        .filter((u: string | null): u is string => typeof u === 'string' && /^https:\/\/www\.goodingco\.com\/lot\//.test(u)))];
      const recent = new Set<string>();
      const queued = new Set<string>();
      const readAgainAfter = new Date(now - 3 * 864e5).toISOString();
      for (let i = 0; i < urls.length; i += 40) {
        const { data: q, error: qErr } = await supabase.from('import_queue').select('listing_url, processed_at').in('listing_url', urls.slice(i, i + 40));
        if (qErr) throw new Error(`import_queue read: ${qErr.message}`);
        for (const r of q ?? []) {
          queued.add(r.listing_url);
          if (r.processed_at && r.processed_at > readAgainAfter) recent.add(r.listing_url);
        }
      }
      const picked = urls.filter((u) => !recent.has(u)).slice(0, n);
      const out = { due_urls: urls.length, read_recently: recent.size, picked: picked.length, saved: 0, waiting: 0, failed: 0,
        read_as: {} as Record<string, number>, settled: 0, still_open: 0, errors: [] as string[], dry };
      const mark = async (u: string, status: string, error: string | null) => {
        if (dry) return;
        const patch = { status, error_message: error, processed_at: new Date().toISOString() };
        const w = queued.has(u)
          ? await supabase.from('import_queue').update(patch).eq('listing_url', u)
          : await supabase.from('import_queue').insert({ listing_url: u, extractor_version: 'gooding-settle:1', ...patch });
        softWrite('import_queue settle mark', w, out.errors);
      };
      for (const u of picked) {
        if (Date.now() - now > 120_000) break;
        try {
          if (out.saved + out.waiting + out.failed > 0) await new Promise((r) => setTimeout(r, 500));
          const extracted = extractFromPageData(await fetchGoodingPageData(u, dry ? undefined : supabase), u);
          out.read_as[extracted.status] = (out.read_as[extracted.status] ?? 0) + 1;
          const lastDay = extracted.event_dates.session_days[extracted.event_dates.session_days.length - 1];
          if (!lastDay || Date.parse(`${lastDay}T00:00:00Z`) > now - 2 * 864e5) { out.waiting++; await mark(u, 'complete', 'settle: sale not 2 days past'); continue; }
          if (!dry) await saveToDatabase(supabase, extracted);
          out.saved++;
          await mark(u, 'complete', null);
        } catch (err: any) {
          out.failed++;
          if (out.errors.length < 5) out.errors.push(`${u}: ${String(err?.message ?? err).slice(0, 160)}`);
          await mark(u, 'failed', `settle: ${String(err?.message ?? err).slice(0, 400)}`);
        }
      }
      // What the episodes read now: a lot is settled when its event left pending/active.
      if (!dry && picked.length) {
        const { data: after } = await supabase.from('vehicle_events').select('event_status').eq('source_platform', 'gooding').in('source_url', picked);
        for (const r of after ?? []) (['pending', 'active'].includes(r.event_status) ? out.still_open++ : out.settled++);
      }
      return new Response(JSON.stringify({ success: true, action: 'settle_ended', ...out }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }

    // Backfill: re-extract specific URLs and save (fixes missing chassis, coachwork, estimate, etc.)
    if (action === 'backfill' && Array.isArray(body.urls) && body.urls.length > 0) {
      const urls = body.urls as string[];
      const limit = Math.min(urls.length, typeof body.limit === 'number' ? body.limit : 100);
      const results = await processBatch(supabase, urls, limit);
      return new Response(
        JSON.stringify({
          success: true,
          action: 'backfill',
          requested: urls.length,
          limit,
          results,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Sitemap discovery
    if (action === 'discover') {
      const urls = await discoverLotsFromSitemap();
      return new Response(
        JSON.stringify({
          success: true,
          total_lots: urls.length,
          sample: urls.slice(0, 20),
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Discover and enqueue — stores sitemap URLs in import_queue once, avoids re-fetching sitemap
    if (action === 'discover_and_enqueue') {
      const urls = await discoverLotsFromSitemap();
      console.log(`[gooding] Enqueuing ${urls.length} lot URLs...`);

      let enqueued = 0;
      let skipped = 0;

      // Insert in batches of 100
      for (let i = 0; i < urls.length; i += 100) {
        const batch = urls.slice(i, i + 100).map(url => ({
          listing_url: url,
          status: 'pending' as const,
          attempts: 0,
          priority: 0,
        }));

        const enq = await supabase
          .from('import_queue')
          .upsert(batch, { onConflict: 'listing_url', ignoreDuplicates: true })
          .select('id');
        const data = enq.data;
        softWrite('import_queue enqueue', enq);
        enqueued += data?.length || 0;
      }

      skipped = urls.length - enqueued;

      return new Response(
        JSON.stringify({
          success: true,
          action: 'discover_and_enqueue',
          total_in_sitemap: urls.length,
          enqueued,
          skipped_duplicates: skipped,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Batch from queue — processes Gooding URLs from import_queue instead of re-fetching sitemap
    if (action === 'batch_from_queue') {
      const { data: queueItems, error: claimErr } = await supabase.rpc('claim_import_queue_batch', {
        p_batch_size: limit,
        p_max_attempts: 3,
        p_worker_id: 'gooding-batch',
        p_lock_ttl_seconds: 600,
      });

      if (claimErr || !queueItems?.length) {
        return new Response(
          JSON.stringify({ success: true, message: 'No items in queue', processed: 0 }),
          { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
        );
      }

      // Filter to gooding URLs only
      const goodingItems = queueItems.filter((item: any) =>
        item.listing_url?.includes('goodingco.com')
      );

      // Release non-gooding items
      const otherItems = queueItems.filter((item: any) =>
        !item.listing_url?.includes('goodingco.com')
      );
      if (otherItems.length > 0) {
        softWrite('import_queue release', await supabase.from('import_queue').update({
          status: 'pending',
          locked_at: null,
          locked_by: null,
        }).in('id', otherItems.map((i: any) => i.id)));
      }

      const urls = goodingItems.map((item: any) => item.listing_url);
      const results = await processBatch(supabase, urls, urls.length);

      // Mark queue items
      for (const item of goodingItems) {
        const succeeded = !results.errors.find(e => e.url === item.listing_url);
        softWrite('import_queue mark', await supabase.from('import_queue').update({
          status: succeeded ? 'complete' : 'failed',
          processed_at: new Date().toISOString(),
          locked_at: null,
          locked_by: null,
          error_message: results.errors.find(e => e.url === item.listing_url)?.error || null,
        }).eq('id', item.id));
      }

      return new Response(
        JSON.stringify({
          success: true,
          action: 'batch_from_queue',
          claimed: goodingItems.length,
          results,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Batch processing (legacy — re-fetches sitemap each time)
    if (action === 'batch') {
      const urls = await discoverLotsFromSitemap();

      // Apply offset and limit
      const offsetUrls = urls.slice(offset);
      const results = await processBatch(supabase, offsetUrls, limit);

      return new Response(
        JSON.stringify({
          success: true,
          total_in_sitemap: urls.length,
          offset,
          limit,
          results,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    // Re-fold retained captures: read the stored page-data JSON of Gooding lots (no request to goodingco.com) and run it
    // through the current extractor, so the full description reaches the vehicle, the episode and the observation.
    // Keyset by snapshot id; a capture with a newer capture of the same URL is skipped (the newer one is the lot's state).
    if (action === 'refold_snapshots') {
      const n = Math.min(Number(body.limit) || 20, 25);
      const { data: snaps, error: snapErr } = await supabase
        .from('listing_page_snapshots')
        .select('id, listing_url, fetched_at, html, html_storage_path')
        .eq('platform', 'gooding')
        .eq('success', true)
        .gt('id', body.after_id || '00000000-0000-0000-0000-000000000000')
        .order('id', { ascending: true })
        .limit(n);
      if (snapErr) throw new Error(`snapshot read failed: ${snapErr.message}`);
      const out = { read: snaps?.length ?? 0, refolded: 0, skipped_newer: 0, skipped_unparsed: 0, skipped_not_vehicle: 0, failed: 0, with_narrative: 0, errors: [] as string[], last_id: null as string | null };
      for (const snap of snaps ?? []) {
        out.last_id = snap.id;
        try {
          const { data: newer } = await supabase
            .from('listing_page_snapshots').select('id').eq('listing_url', snap.listing_url).gt('fetched_at', snap.fetched_at).limit(1);
          if (newer && newer.length > 0) { out.skipped_newer++; continue; }
          let pageData: GoodingPageData;
          // Captures moved out of Postgres keep their body in the listing-snapshots bucket.
          let body: string | null = snap.html ?? null;
          if (!body && snap.html_storage_path) {
            const { data: blob } = await supabase.storage.from('listing-snapshots').download(snap.html_storage_path);
            body = blob ? await decodeSnapshotStorageText(blob, snap.html_storage_path) : null;
          }
          if (!body) { out.skipped_unparsed++; continue; }
          try { pageData = JSON.parse(body); } catch { out.skipped_unparsed++; continue; }
          if (!pageData?.result?.data?.contentfulLot) { out.skipped_unparsed++; continue; }
          const extracted = extractFromPageData(pageData, snap.listing_url);
          if (!extracted.year && !extracted.make) { out.skipped_not_vehicle++; continue; }
          await saveToDatabase(supabase, extracted, { skipImages: true });
          out.refolded++;
          if (extracted.description_sections.includes('narrative')) out.with_narrative++;
        } catch (e: any) {
          out.failed++;
          if (out.errors.length < 5) out.errors.push(`${snap.listing_url}: ${String(e?.message ?? e).slice(0, 160)}`);
          // A lot whose identity cannot be resolved (two vehicle records for it, or a different car) is a revision item.
          const msg = String(e?.message ?? e);
          if (/multiple \(or no\) rows|Ambiguous listing URL|identity unresolved/i.test(msg)) {
            await recordRevision(supabase, { url: snap.listing_url, missing: ['vehicle_link'], reason: 'duplicate_key', next_action: 'relink', raised_by: 'extract-gooding', snapshot_id: snap.id, detail: { message: msg.slice(0, 200) } });
          }
        }
      }
      return new Response(JSON.stringify({ success: true, action, ...out }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }

    // Revision worker: claim reparse_retained items for Gooding, run the current parser on the retained capture, land it and
    // resolve the item landed_whole; a capture that will not parse is released for refetch, an ambiguous identity for relink.
    if (action === 'revise_retained') {
      const n = Math.min(Number(body.limit) || 10, 25);
      // The queue matches a source by its scrape_sources name; Gooding is registered as 'Gooding Auctions' and 'Gooding & Company'.
      const items: any[] = [];
      for (const name of ['Gooding Auctions', 'Gooding & Company']) {
        if (items.length >= n) break;
        const { data: got, error: cErr } = await supabase.rpc('claim_revision_items', { p_source_slug: name, p_worker: 'extract-gooding', p_limit: n - items.length, p_actions: ['reparse_retained'] });
        if (cErr) throw new Error(`claim failed: ${cErr.message}`);
        items.push(...(got ?? []));
      }
      const out = { claimed: items?.length ?? 0, resolved: 0, released_refetch: 0, released_relink: 0, errors: [] as string[] };
      for (const it of items ?? []) {
        try {
          let q = supabase.from('listing_page_snapshots').select('id, html, html_storage_path').eq('platform', 'gooding').eq('success', true);
          q = it.snapshot_id ? q.eq('id', it.snapshot_id) : q.eq('listing_url', it.listing_url);
          const { data: snaps } = await q.order('fetched_at', { ascending: false }).limit(1);
          const snap = snaps?.[0];
          let text: string | null = snap?.html ?? null;
          if (!text && snap?.html_storage_path) {
            const { data: blob } = await supabase.storage.from('listing-snapshots').download(snap.html_storage_path);
            text = blob ? await decodeSnapshotStorageText(blob, snap.html_storage_path) : null;
          }
          let pageData: GoodingPageData | null = null;
          try { pageData = text ? JSON.parse(text) : null; } catch { pageData = null; }
          if (!pageData?.result?.data?.contentfulLot) {
            await supabase.rpc('release_revision_item', { p_id: it.id, p_next_action: 'refetch', p_detail: { why: 'no parsable retained capture' } });
            out.released_refetch++;
            continue;
          }
          const extracted = extractFromPageData(pageData, it.listing_url);
          await saveToDatabase(supabase, extracted, { skipImages: true });
          await supabase.rpc('resolve_revision_item', { p_id: it.id, p_outcome: 'landed_whole', p_detail: { by: 'extract-gooding revise_retained', snapshot_id: snap?.id } });
          out.resolved++;
        } catch (e: any) {
          const msg = String(e?.message ?? e);
          const relink = /identity refused|multiple \(or no\) rows|Ambiguous/i.test(msg);
          await supabase.rpc('release_revision_item', { p_id: it.id, p_next_action: relink ? 'relink' : 'refetch', p_detail: { message: msg.slice(0, 200) } });
          if (relink) out.released_relink++; else out.released_refetch++;
          if (out.errors.length < 5) out.errors.push(`${it.listing_url}: ${msg.slice(0, 120)}`);
        }
      }
      return new Response(JSON.stringify({ success: true, action, ...out }), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }

    // Stats
    if (action === 'stats') {
      const [vehicles, events] = await Promise.all([
        supabase
          .from('vehicles')
          .select('id', { count: 'exact', head: true })
          .eq('discovery_source', 'gooding')
          .is('deleted_at', null),
        supabase
          .from('vehicle_events')
          .select('*', { count: 'exact', head: true })
          .eq('source_platform', 'gooding'),
      ]);
      const readError = vehicles.error || events.error;
      if (readError) throw new Error(`stats count failed: ${readError.message}`);

      return new Response(
        JSON.stringify({
          success: true,
          vehicles_in_db: vehicles.count ?? 0,
          vehicle_events: events.count ?? 0,
        }),
        { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    return new Response(
      JSON.stringify({
        error: 'Invalid request. Use { url: "..." } for single extraction; { action: "backfill", urls: ["..."] } to re-extract and save; { action: "discover" } for sitemap; or { action: "batch", limit: N } for batch.',
      }),
      { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  } catch (error: any) {
    console.error('[gooding] Error:', error);
    return new Response(
      JSON.stringify({ success: false, error: error instanceof Error ? error.message : (error?.message ?? String(error)) }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
