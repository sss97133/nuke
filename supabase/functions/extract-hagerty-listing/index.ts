// Redeployed 2026-10-15 for the archiveFetch login-heuristic and cache fix (PR 1616).
// Redeployed 2026-10-15 so the bundle carries the archiveFetch rawHtml block fallback (PR 1428).
/**
 * HAGERTY MARKETPLACE EXTRACTOR
 *
 * Extracts ALL available data from a Hagerty Marketplace auction listing.
 * Hagerty uses Next.js with __NEXT_DATA__ containing the full auction state.
 *
 * Data sources:
 * - props.pageProps.auction - Main auction object
 * - props.pageProps.auction.auctionItems[0] - Vehicle details
 * - props.pageProps.auction.profile - Seller info
 *
 * Prices are stored in CENTS - we convert to dollars.
 */

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { corsHeaders } from '../_shared/cors.ts';
import { hagertyArchivePage } from '../_shared/hagertyDoor.ts';
import { normalizeListingUrlKey } from '../_shared/listingUrl.ts';
import { findHagertyVehicleId, hagertyListingKey } from '../_shared/listingKey.ts';
import { resolveVinRefusal, vinDuplicateRefusal } from './vinDuplicate.ts';
import { normalizeVehicleFields } from '../_shared/normalizeVehicle.ts';
import { writeVehicleEventByKey } from '../_shared/vehicleEventWrite.ts';
import { insertMissingVehicleImages } from '../_shared/vehicleImageWrite.ts';
import { writeObservation } from '../_shared/observationWriter.ts';
import { recordRevision } from '../_shared/revision.ts';
import { requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { type HagertySale, type HagertyStatus, hagertyResult, resultColumns, statedFields } from './result.ts';

// ============================================================================
// TYPES
// ============================================================================

interface HagertyExtracted {
  // Source
  url: string;
  listing_uuid: string;

  // Vehicle basics
  title: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  vin: string | null;

  // Specs
  mileage: number | null;
  mileage_unit: string | null;
  exterior_color: string | null;
  interior_color: string | null;
  transmission: string | null;
  engine: string | null;
  drivetrain: string | null;
  body_style: string | null;
  vehicle_type: string | null;

  // Auction data
  status: HagertyStatus;
  current_bid: number | null;
  next_min_bid: number | null;
  sale_price: number | null;
  sale: HagertySale | null;
  bid_count: number;
  view_count: number;
  comment_count: number;
  like_count: number;
  has_reserve: boolean;
  reserve_met: boolean | null;
  auction_start: string | null;
  auction_end: string | null;

  // Seller
  seller_id: string | null;
  seller_username: string | null;
  seller_slug: string | null;
  seller_verified: boolean;
  seller_is_specialist: boolean;

  // Buyer (if sold)
  buyer_id: string | null;
  buyer_username: string | null;

  // Content
  description: string | null;
  highlights: string[];
  image_urls: string[];

  // Hagerty-specific
  hagerty_condition_rating: number | null;
  hagerty_valuation: number | null;
  lot_number: string | null;

  // Location & Origin
  location: string | null;
  origin: string | null;  // "American", "European", etc.
  decade: string | null;  // "1950", "1960", etc.

  // Media
  video_urls: { url: string; caption: string | null }[];
  document_urls: string[];

  // Real-time
  websocket_channel: string | null;

  // Timestamps
  listing_created_at: string | null;
  listing_updated_at: string | null;

  // Internal
  vehicle_id?: string;
  raw_auction_data?: any;
}

// ============================================================================
// VIN EXTRACTION (reused patterns)
// ============================================================================

const VIN_PATTERNS = [
  /\b([1-5][A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(J[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(K[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(L[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(S[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(W[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(Y[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(Z[A-HJ-NPR-Z0-9]{16})\b/g,
  /\b(WP0[A-Z0-9]{14})\b/g,
  /\b(WDB[A-Z0-9]{14})\b/g,
  /\b(WVW[A-Z0-9]{14})\b/g,
  /\b(WBA[A-Z0-9]{14})\b/g,
  /\b(WAU[A-Z0-9]{14})\b/g,
  /\b(ZFF[A-Z0-9]{14})\b/g,
  /\b(ZAM[A-Z0-9]{14})\b/g,
  /\b(SCFZ[A-Z0-9]{13})\b/g,
  /\b(SAJ[A-Z0-9]{14})\b/g,
  /\b(SAL[A-Z0-9]{14})\b/g,
];

function extractVinFromText(text: string): string | null {
  for (const pattern of VIN_PATTERNS) {
    pattern.lastIndex = 0;
    const matches = text.match(pattern);
    if (matches && matches.length > 0) {
      const counts: Record<string, number> = {};
      for (const m of matches) {
        counts[m] = (counts[m] || 0) + 1;
      }
      return Object.entries(counts).sort((a, b) => b[1] - a[1])[0][0];
    }
  }
  return null;
}

// ============================================================================
// NEXT.JS DATA EXTRACTION
// ============================================================================

function extractNextData(html: string): any | null {
  // Try multiple patterns for __NEXT_DATA__ (attribute order can vary)
  const patterns = [
    /<script\s+id="__NEXT_DATA__"\s+type="application\/json"[^>]*>([\s\S]+?)<\/script>/i,
    /<script\s+type="application\/json"\s+id="__NEXT_DATA__"[^>]*>([\s\S]+?)<\/script>/i,
    /<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]+?)<\/script>/i,
  ];

  for (const pattern of patterns) {
    const match = html.match(pattern);
    if (match && match[1]) {
      try {
        const data = JSON.parse(match[1].trim());
        console.log(`[hagerty] Successfully parsed __NEXT_DATA__ (${match[1].length} chars)`);
        return data;
      } catch (e) {
        console.error('[hagerty] Failed to parse __NEXT_DATA__ JSON:', e);
        // Continue to next pattern
      }
    }
  }

  console.error('[hagerty] __NEXT_DATA__ not found in HTML');

  // Debug: log a snippet of the HTML to help diagnose
  const scriptTags = html.match(/<script[^>]*>/gi) || [];
  console.log(`[hagerty] Found ${scriptTags.length} script tags`);
  const nextDataTag = scriptTags.find(t => t.includes('__NEXT_DATA__'));
  if (nextDataTag) {
    console.log(`[hagerty] Found __NEXT_DATA__ tag: ${nextDataTag}`);
  }

  return null;
}

// ============================================================================
// CONTENT EXTRACTION (Contentful rich text)
// ============================================================================

function decodeHtmlEntities(input: string): string {
  const text = String(input || '');
  return text
    .replace(/&#x([0-9a-f]+);/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)))
    .replace(/&#(\d+);/g, (_, num) => String.fromCharCode(Number(num)))
    .replace(/&nbsp;/gi, ' ')
    .replace(/&quot;/gi, '"')
    .replace(/&apos;/gi, "'")
    .replace(/&#39;/g, "'")
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&amp;/gi, '&');
}

function stripHtmlTags(input: string): string {
  return String(input || '')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<\/?[^>]+>/g, ' ');
}

function normalizeInlineText(input: string): string {
  return decodeHtmlEntities(stripHtmlTags(input))
    .replace(/\u00a0/g, ' ')
    .replace(/\s*\n\s*/g, ' ')
    .replace(/[ \t]+/g, ' ')
    .replace(/\s+([,.;:!?])/g, '$1')
    .replace(/\(\s+/g, '(')
    .replace(/\s+\)/g, ')')
    .trim();
}

function normalizeDescription(input: string): string {
  return String(input || '')
    .replace(/\r\n/g, '\n')
    .replace(/[ \t]+\n/g, '\n')
    .replace(/\n[ \t]+/g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

function extractInlineText(contentfulNode: any): string {
  if (!contentfulNode) return '';
  if (typeof contentfulNode === 'string') return contentfulNode;
  if (contentfulNode.nodeType === 'text') return contentfulNode.value || '';
  if (contentfulNode.content && Array.isArray(contentfulNode.content)) {
    return contentfulNode.content.map(extractInlineText).join('');
  }
  return '';
}

function extractListItemText(contentfulNode: any): string {
  if (!contentfulNode?.content || !Array.isArray(contentfulNode.content)) return '';
  const parts: string[] = [];
  for (const child of contentfulNode.content) {
    if (child?.nodeType === 'unordered-list' || child?.nodeType === 'ordered-list') {
      const nestedBlocks = extractBlocks(child);
      if (nestedBlocks.length > 0) {
        parts.push(nestedBlocks.join(' '));
      }
      continue;
    }
    const text = normalizeInlineText(extractInlineText(child));
    if (text) parts.push(text);
  }
  return normalizeInlineText(parts.join(' '));
}

function extractBlocks(contentfulNode: any): string[] {
  if (!contentfulNode) return [];

  if (typeof contentfulNode === 'string') {
    const text = normalizeInlineText(contentfulNode);
    return text ? [text] : [];
  }

  if (contentfulNode.nodeType === 'text') {
    const text = normalizeInlineText(contentfulNode.value || '');
    return text ? [text] : [];
  }

  const nodeType = contentfulNode.nodeType || '';
  if (nodeType === 'paragraph' || nodeType.startsWith('heading-')) {
    const text = normalizeInlineText(extractInlineText(contentfulNode));
    return text ? [text] : [];
  }

  if (nodeType === 'unordered-list' || nodeType === 'ordered-list') {
    const items = Array.isArray(contentfulNode.content) ? contentfulNode.content : [];
    const lines: string[] = [];
    let idx = 1;
    for (const item of items) {
      if (item?.nodeType !== 'list-item') continue;
      const text = extractListItemText(item);
      if (!text) continue;
      lines.push(nodeType === 'ordered-list' ? `${idx}. ${text}` : `- ${text}`);
      idx += 1;
    }
    return lines.length > 0 ? [lines.join('\n')] : [];
  }

  if (nodeType === 'list-item') {
    const text = extractListItemText(contentfulNode);
    return text ? [text] : [];
  }

  if (contentfulNode.content && Array.isArray(contentfulNode.content)) {
    return contentfulNode.content.flatMap(extractBlocks);
  }

  return [];
}

function extractPlainText(contentfulNode: any): string {
  if (!contentfulNode) return '';
  const blocks = extractBlocks(contentfulNode);
  if (blocks.length === 0) return '';
  return normalizeDescription(blocks.join('\n\n'));
}

// ============================================================================
// COUNT NORMALIZATION
// ============================================================================

function normalizeCountValue(value: any): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return Math.max(0, Math.trunc(value));
  }
  if (typeof value === 'string') {
    const cleaned = value.replace(/[^\d]/g, '');
    if (!cleaned) return null;
    const parsed = Number.parseInt(cleaned, 10);
    return Number.isFinite(parsed) ? parsed : null;
  }
  if (Array.isArray(value)) {
    return value.length;
  }
  if (value && typeof value === 'object') {
    const total = (value as any).totalCount ?? (value as any).total ?? (value as any).count;
    if (typeof total === 'number' && Number.isFinite(total)) return Math.max(0, Math.trunc(total));
    if (typeof total === 'string') {
      const cleaned = total.replace(/[^\d]/g, '');
      if (cleaned) {
        const parsed = Number.parseInt(cleaned, 10);
        if (Number.isFinite(parsed)) return parsed;
      }
    }
    const nodes = (value as any).nodes;
    if (Array.isArray(nodes)) return nodes.length;
    const edges = (value as any).edges;
    if (Array.isArray(edges)) return edges.length;
    const items = (value as any).items;
    if (Array.isArray(items)) return items.length;
  }
  return null;
}

function pickCount(...values: any[]): number {
  for (const value of values) {
    const normalized = normalizeCountValue(value);
    if (typeof normalized === 'number') return normalized;
  }
  return 0;
}

// ============================================================================
// MAIN EXTRACTION LOGIC
// ============================================================================

function extractFromNextData(nextData: any, url: string): HagertyExtracted {
  // Hagerty has nested pageProps - try both paths
  let auction = nextData?.props?.pageProps?.pageProps?.auction;
  if (!auction) {
    auction = nextData?.props?.pageProps?.auction;
  }

  if (!auction) {
    // Log available paths for debugging
    const keys = Object.keys(nextData?.props?.pageProps || {});
    console.error(`[hagerty] No auction data. Available keys in pageProps: ${keys.join(', ')}`);
    throw new Error('No auction data found in __NEXT_DATA__');
  }

  const item = auction?.auctionItems?.[0];
  const profile = auction?.profile;
  const winner = auction?.winner;

  // Extract UUID from URL or auction data
  const listingUuid = auction.id || url.split('/').pop() || '';

  const { status, sale } = hagertyResult(auction);

  // Price extraction (Hagerty stores in cents)
  const currentBid = auction.currentHighestBid?.amount
    ? Math.round(auction.currentHighestBid.amount / 100)
    : null;
  const nextMinBid = auction.nextBidMinimumValue?.amount
    ? Math.round(auction.nextBidMinimumValue.amount / 100)
    : null;
  const salePrice = sale ? Math.round(sale.total) : null; // the figure the page prints; the last bid is never a sale price

  // Vehicle specs from item
  const year = item?.year ? parseInt(item.year, 10) : null;
  const make = item?.make || null;
  const model = item?.model || null;

  // Build title
  const title = [year, make, model].filter(Boolean).join(' ') || auction.title || null;

  // VIN - check multiple locations
  let vin = item?.vin || null;
  if (!vin && item?.description) {
    vin = extractVinFromText(extractPlainText(item.description));
  }

  // Mileage
  const mileage = item?.mileage?.mileage ? parseInt(item.mileage.mileage, 10) : null;
  const mileageUnit = item?.mileage?.mileageUnit || 'MILES';

  // Colors
  const exteriorColor = item?.exteriorColor || item?.color || null;
  const interiorColor = item?.interiorColor || null;

  // Drivetrain/Transmission/Engine
  const transmission = item?.transmission || null;
  const engine = item?.engine || null;
  const drivetrain = item?.drivetrain || null;

  // Body style and type
  const bodyStyle = Array.isArray(item?.bodyStyle) ? item.bodyStyle[0] : (item?.bodyStyle || null);
  const vehicleType = Array.isArray(item?.type) ? item.type[0] : (item?.type || null);

  // Reserve status
  // hasReserve can be true, false, or null (unknown)
  const hasReserve = auction.hasReserve ?? false;  // Default to no reserve if null
  const reserveMet = auction.reserveMet ?? null;

  // Counts (normalize across numeric, string, arrays, or nested objects)
  const bidCount = pickCount(
    auction?.successfulBidCount,
    auction?.bidCount,
    auction?.bid_count,
    auction?.bidsCount,
    auction?.totalBids,
    auction?.numberOfBids,
    auction?.numBids,
    auction?.bids,
    auction?.bidHistory,
    auction?.biddingHistory,
    auction?.bidActivity?.bids,
    auction?.bidActivity?.history,
    auction?.bidActivity?.totalBids,
    item?.bidCount,
    item?.bidsCount,
    item?.bidHistory,
  );
  const viewCount = pickCount(
    auction?.pageViews,
    auction?.viewCount,
    auction?.views,
    auction?.totalViews,
    auction?.pageViewCount,
    item?.viewCount,
    item?.views,
  );
  const commentCount = pickCount(
    auction?.commentCount,
    auction?.commentsCount,
    auction?.comment_count,
    auction?.totalComments,
    auction?.numberOfComments,
    auction?.numComments,
    auction?.comments,
    auction?.commentary,
    auction?.commentThread?.comments,
    auction?.commentThread?.items,
    auction?.commentSummary,
    item?.commentCount,
    item?.commentsCount,
    item?.comments,
  );
  const likeCount = pickCount(
    auction?.likes,
    auction?.likeCount,
    auction?.like_count,
    auction?.favorites,
    auction?.favoriteCount,
    auction?.favoritesCount,
    item?.likeCount,
    item?.likes,
    item?.favorites,
  );

  // Dates
  const auctionStart = auction.startDateTime || null;
  const auctionEnd = auction.endDateTime || null;

  // Seller info
  const sellerId = profile?.id || null;
  const sellerUsername = profile?.displayName || null;
  const sellerSlug = profile?.slug || null;
  const sellerVerified = profile?.verified === true;
  const sellerIsSpecialist = profile?.isSpecialist === true;

  // Buyer info (if sold)
  // A deal made after the auction can be with someone else than the last bidder.
  const buyerId = sale?.after_end ? null : winner?.id || null;
  const buyerUsername = sale?.after_end ? null : winner?.displayName || null;

  // Description
  const description = item?.description ? extractPlainText(item.description) : null;

  // Highlights (often in a separate field)
  const highlights: string[] = [];
  if (item?.highlights && Array.isArray(item.highlights)) {
    for (const h of item.highlights) {
      const text = typeof h === 'string' ? h : extractPlainText(h);
      if (text) highlights.push(text);
    }
  }

  // Images
  const imageUrls: string[] = [];
  if (item?.images && Array.isArray(item.images)) {
    for (const img of item.images) {
      const imgUrl = img?.url || img?.src || img;
      if (typeof imgUrl === 'string' && imgUrl.includes('imgix.net')) {
        // Remove any resize params to get full resolution
        const cleanUrl = imgUrl.split('?')[0];
        if (!imageUrls.includes(cleanUrl)) {
          imageUrls.push(cleanUrl);
        }
      }
    }
  }

  // Also check for gallery images
  if (auction.gallery && Array.isArray(auction.gallery)) {
    for (const img of auction.gallery) {
      const imgUrl = img?.url || img?.src || img;
      if (typeof imgUrl === 'string' && !imageUrls.includes(imgUrl.split('?')[0])) {
        imageUrls.push(imgUrl.split('?')[0]);
      }
    }
  }

  // Location. Hagerty's GraphQL returns an object
  // ({__typename:"AuctionVehicleLocation", city:"Savannah", state:"Georgia"}),
  // not the string this function's ExtractedListing type declares. Passing the
  // object straight through crashed every ingest call on 2026-07-26
  // ("parsed.location.toLowerCase is not a function") — 20/20 of a poll.
  const rawLocation = item?.location || auction.location || null;
  const location = typeof rawLocation === "string"
    ? rawLocation
    : rawLocation && typeof rawLocation === "object"
    ? [rawLocation.city, rawLocation.state, rawLocation.country]
      .filter((p) => typeof p === "string" && p.trim())
      .join(", ") || null
    : null;

  // Origin & classification
  const origin = Array.isArray(item?.origin) ? item.origin[0] : (item?.origin || null);
  const decade = Array.isArray(item?.decade) ? item.decade[0] : (item?.decade || null);

  // Hagerty-specific data
  const hagertyConditionRating = item?.conditionRating || auction.conditionRating || null;
  const hagertyValuation = auction.hagertyValue?.amount
    ? Math.round(auction.hagertyValue.amount / 100)
    : null;
  const lotNumber = auction.lotNumber || auction.lotId || null;

  // Videos - IMPORTANT for cross-platform identity linking
  const videoUrls: { url: string; caption: string | null }[] = [];
  if (item?.videoGallery && Array.isArray(item.videoGallery)) {
    for (const video of item.videoGallery) {
      if (video?.url) {
        videoUrls.push({
          url: video.url,
          caption: video.caption || null,
        });
      }
    }
  }

  // Documents
  const documentUrls: string[] = [];
  if (item?.documents && Array.isArray(item.documents)) {
    for (const doc of item.documents) {
      const docUrl = doc?.url || doc;
      if (typeof docUrl === 'string') {
        documentUrls.push(docUrl);
      }
    }
  }

  // Real-time WebSocket channel
  const websocketChannel = auction.channelName || null;

  // Timestamps
  const listingCreatedAt = item?.createdAt || null;
  const listingUpdatedAt = item?.updatedAt || null;

  return {
    url,
    listing_uuid: listingUuid,
    title,
    year,
    make,
    model,
    vin,
    mileage,
    mileage_unit: mileageUnit,
    exterior_color: exteriorColor,
    interior_color: interiorColor,
    transmission,
    engine,
    drivetrain,
    body_style: bodyStyle,
    vehicle_type: vehicleType,
    status,
    current_bid: currentBid,
    next_min_bid: nextMinBid,
    sale_price: salePrice,
    sale,
    bid_count: bidCount,
    view_count: viewCount,
    comment_count: commentCount,
    like_count: likeCount,
    has_reserve: hasReserve,
    reserve_met: reserveMet,
    auction_start: auctionStart,
    auction_end: auctionEnd,
    seller_id: sellerId,
    seller_username: sellerUsername,
    seller_slug: sellerSlug,
    seller_verified: sellerVerified,
    seller_is_specialist: sellerIsSpecialist,
    buyer_id: buyerId,
    buyer_username: buyerUsername,
    description,
    highlights,
    image_urls: imageUrls,
    hagerty_condition_rating: hagertyConditionRating,
    hagerty_valuation: hagertyValuation,
    lot_number: lotNumber,
    location,
    origin,
    decade,
    video_urls: videoUrls,
    document_urls: documentUrls,
    websocket_channel: websocketChannel,
    listing_created_at: listingCreatedAt,
    listing_updated_at: listingUpdatedAt,
  };
}

// ============================================================================
// FETCH PAGE
// ============================================================================

async function fetchHagertyPage(url: string, fresh: boolean): Promise<{ html: string; source: string }> {
  // The shared door archives the page to listing_page_snapshots and serves a repeat within the hour from there: a live
  // auction's bid moves, so a day-old copy would report a stale number as current (a feed poll once paid ~20 live reads, 2026-07-26).
  const db = createClient(Deno.env.get('SUPABASE_URL')!, projectSecretKey()!);
  const { page, stop } = await hagertyArchivePage(db, url, { callerName: 'extract-hagerty-listing', maxAgeSec: 3600, skipCache: fresh });
  // "allowance_deferred" is what the poller and extract-vehicle-data-ai read as "not now": no attempt counted, no other fetch.
  if (stop) throw new Error(`allowance_deferred: ${stop}`);
  if (!page?.html) throw new Error(`Fetch failed: ${page?.error || 'No HTML returned'}`);
  // The parser needs __NEXT_DATA__; a page without it is a soft failure worth
  // naming, because it means the shape changed rather than the fetch failing.
  if (!page.html.includes('__NEXT_DATA__')) throw new Error(`Page fetched (${page.source}) but no __NEXT_DATA__ present`);
  console.log(`[hagerty] ${page.source}${page.cached ? ' (cached)' : ''} — ${page.html.length} bytes`);
  return { html: page.html, source: page.source };
}

// ============================================================================
// MAIN EXTRACTION FUNCTION
// ============================================================================

async function extractHagertyListing(url: string, fresh = false): Promise<{ extracted: HagertyExtracted; fetchSource: string; html: string; nextData: any }> {
  // Validate URL
  if (!url.includes('hagerty.com/marketplace')) {
    throw new Error('Invalid Hagerty Marketplace URL');
  }

  // Fetch page
  const { html, source } = await fetchHagertyPage(url, fresh);

  // Extract __NEXT_DATA__
  const nextData = extractNextData(html);
  if (!nextData) {
    throw new Error('Failed to extract __NEXT_DATA__ from page');
  }

  // Parse auction data
  const extracted = extractFromNextData(nextData, url);

  return { extracted, fetchSource: source, html, nextData };
}

// ============================================================================
// COMMENT EXTRACTION FROM __NEXT_DATA__
// ============================================================================

interface HagertyComment {
  id: string;
  body: string;
  author: string;
  author_id: string | null;
  is_seller: boolean;
  posted_at: string | null;
  parent_id: string | null;
}

function extractCommentsFromNextData(nextData: any): HagertyComment[] {
  let auction = nextData?.props?.pageProps?.pageProps?.auction;
  if (!auction) auction = nextData?.props?.pageProps?.auction;
  if (!auction) return [];

  const sellerUsername = auction?.profile?.displayName?.toLowerCase() || null;
  const comments: HagertyComment[] = [];
  const seenIds = new Set<string>();

  // Try all known comment paths in Hagerty's Next.js data
  const commentArrayCandidates: any[] = [];

  // Path 1: auction.comments (array of comment objects)
  if (Array.isArray(auction.comments)) {
    commentArrayCandidates.push(...auction.comments);
  }
  // Path 2: auction.commentThread.comments
  if (Array.isArray(auction.commentThread?.comments)) {
    commentArrayCandidates.push(...auction.commentThread.comments);
  }
  // Path 3: auction.commentThread.items
  if (Array.isArray(auction.commentThread?.items)) {
    commentArrayCandidates.push(...auction.commentThread.items);
  }
  // Path 4: auction.commentary (some listings use this)
  if (Array.isArray(auction.commentary)) {
    commentArrayCandidates.push(...auction.commentary);
  }
  // Path 5: auction.commentThread.nodes (GraphQL-style)
  if (Array.isArray(auction.commentThread?.nodes)) {
    commentArrayCandidates.push(...auction.commentThread.nodes);
  }
  // Path 6: auction.commentThread.edges (GraphQL-style)
  if (Array.isArray(auction.commentThread?.edges)) {
    commentArrayCandidates.push(...auction.commentThread.edges.map((e: any) => e.node).filter(Boolean));
  }

  function processComment(raw: any, parentId: string | null = null) {
    if (!raw || typeof raw !== 'object') return;

    // Extract comment body — try multiple field names
    const body = raw.body || raw.text || raw.content || raw.message || raw.comment || '';
    const bodyText = typeof body === 'string' ? body.trim() : (typeof body === 'object' ? extractPlainText(body) : String(body)).trim();
    if (!bodyText) return;

    // Extract comment ID
    const commentId = raw.id || raw._id || raw.commentId || `anon-${comments.length}`;
    const idStr = String(commentId);
    if (seenIds.has(idStr)) return;
    seenIds.add(idStr);

    // Extract author
    const authorName = raw.author?.displayName || raw.author?.name || raw.author?.username
      || raw.user?.displayName || raw.user?.name || raw.username || raw.authorName || 'Anonymous';

    const authorId = raw.author?.id || raw.author?.userId || raw.user?.id || raw.userId || null;

    // Determine if this is the seller
    const isSeller = raw.isSeller === true
      || raw.author?.isSeller === true
      || raw.role === 'seller'
      || raw.author?.role === 'seller'
      || (sellerUsername && authorName.toLowerCase() === sellerUsername);

    // Posted time
    const postedAt = raw.createdAt || raw.created_at || raw.postedAt || raw.posted_at
      || raw.timestamp || raw.date || null;

    comments.push({
      id: idStr,
      body: bodyText,
      author: authorName,
      author_id: authorId ? String(authorId) : null,
      is_seller: !!isSeller,
      posted_at: postedAt,
      parent_id: parentId,
    });

    // Flatten nested replies
    const replies = raw.replies || raw.children || raw.responses || raw.thread || [];
    if (Array.isArray(replies)) {
      for (const reply of replies) {
        processComment(reply, idStr);
      }
    }
  }

  for (const raw of commentArrayCandidates) {
    processComment(raw);
  }

  console.log(`[hagerty] Extracted ${comments.length} comments from __NEXT_DATA__`);
  return comments;
}

// ============================================================================
// SHA-256 UTILITY
// ============================================================================

async function sha256Hex(text: string): Promise<string> {
  const data = new TextEncoder().encode(text);
  const hashBuffer = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(hashBuffer)).map(b => b.toString(16).padStart(2, '0')).join('');
}

// ============================================================================
// HTTP HANDLER
// ============================================================================

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  try {
    // result_only: the read after a lot's close. It asks for the page itself, never a stored copy, and leaves photos, people and
    // the listing's timeline entry alone: a full import inserts the car's photo rows again each time.
    const { url, save_to_db, vehicle_id, include_raw, extract_comments, result_only } = await req.json();

    if (!url) {
      return new Response(
        JSON.stringify({ error: 'URL is required' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      );
    }

    console.log(`[hagerty] Extracting: ${url}`);
    const { extracted, fetchSource, html, nextData } = await extractHagertyListing(url, result_only === true);

    // Normalize make/model/transmission/drivetrain
    const norm = normalizeVehicleFields(extracted);
    if (norm.make) extracted.make = norm.make;
    if (norm.model) extracted.model = norm.model;
    if (norm.transmission) extracted.transmission = norm.transmission;
    if (norm.drivetrain) extracted.drivetrain = norm.drivetrain;

    // Log results
    console.log(`=== HAGERTY EXTRACTION RESULTS ===`);
    console.log(`Title: ${extracted.title}`);
    console.log(`Year/Make/Model: ${extracted.year} ${extracted.make} ${extracted.model}`);
    console.log(`VIN: ${extracted.vin || 'NOT FOUND'}`);
    console.log(`Status: ${extracted.status}`);
    console.log(`Current Bid: $${extracted.current_bid?.toLocaleString() || 'N/A'}`);
    console.log(`Sale Price: $${extracted.sale_price?.toLocaleString() || 'N/A'}`);
    console.log(`Bids: ${extracted.bid_count} | Views: ${extracted.view_count}`);
    console.log(`Seller: @${extracted.seller_username || 'N/A'} (verified: ${extracted.seller_verified})`);
    console.log(`Reserve: ${extracted.has_reserve ? 'Yes' : 'No Reserve'}`);
    console.log(`Images: ${extracted.image_urls.length}`);
    console.log(`Fetch source: ${fetchSource}`);

    // Track DB operation results
    const dbErrors: string[] = [];
    let imagesSaved = 0;
    let externalListingSaved = false;
    let identitiesSaved: string[] = [];

    // Save to database if requested
    if (save_to_db || vehicle_id) {
      const supabase = createClient(
        Deno.env.get('SUPABASE_URL')!,
        projectSecretKey()!
      );

      let targetVehicleId = vehicle_id;

      // Identity of the listing is Hagerty's own id, not the URL (vehicles.discovery_url is lowercased by
      // vehicles_canonicalize_discovery_url and the slug varies). Look the vehicle up by that key before inserting, so
      // one listing is one vehicle (2026-11-02: six listings had been imported twice).
      // (The key lookup needs idx_vehicles_source_listing_key_unique, valid since 2026-11-02 16:3x PST; first deployed after the CLI 3 config fix.)
      const listingKey = hagertyListingKey(extracted.url);
      let matchedBy: 'vehicle_id' | 'listing_key' | 'legacy_url' | 'vin' | null = vehicle_id ? 'vehicle_id' : null;
      // The same car listed again (another Hagerty listing, or another source: the 1967 Chevelle Malibu is held by a Mecum
      // lot). Its VIN is already on a live vehicle, so the insert dies on the VIN unique index or the VIN guard trigger.
      // Resolve to that vehicle and write nothing to it: no merge, no second vehicle, no change to its sale data. A number
      // under 17 characters must also agree on year, make and model (resolveVinRefusal).
      let vinDuplicate = false;
      let existingId: string | undefined = vehicle_id;
      let keyToWrite: string | null = listingKey;
      if (!existingId && listingKey) {
        const found = await findHagertyVehicleId(supabase, listingKey);
        if (found) { existingId = found.id; matchedBy = found.matchedBy; }
      } else if (existingId && listingKey) {
        // Caller named the vehicle. Write the key only when no other live vehicle already holds it.
        const holder = await findHagertyVehicleId(supabase, listingKey, { keyOnly: true });
        if (holder && holder.id !== existingId) {
          console.warn(`[hagerty] key ${listingKey} is held by ${holder.id}; not writing it to ${existingId}`);
          keyToWrite = null;
        }
      }

      // A sale once read stays: a later page that no longer states the figure writes nothing over it, here or on the event below.
      const eventKey = normalizeListingUrlKey(extracted.url) || extracted.listing_uuid;
      let soldBefore = false, sameLot = matchedBy === 'listing_key' || matchedBy === 'legacy_url';
      if (existingId) {
        const { data: known, error: knownError } = await supabase.from('vehicle_events').select('event_status')
          .eq('vehicle_id', existingId).eq('source_platform', 'hagerty').eq('source_listing_id', eventKey).limit(1);
        if (knownError) throw new Error(`Failed to read the stored result: ${knownError.message}`);
        soldBefore = known?.[0]?.event_status === 'sold';
        sameLot ||= !!known?.length;
      }
      const keepSale = soldBefore && extracted.status !== 'sold';
      const saleStatus = { sold: 'sold', active: 'available', unsold: 'not_sold', ended: 'ended', unknown: 'ended' }[extracted.status];

      const resultOnly = result_only === true && !!existingId; // a lot no car holds yet is imported in full
      const soldAt = extracted.sale && !extracted.sale.after_end && extracted.auction_end ? new Date(extracted.auction_end).toISOString() : null;
      const resultFields = {
        // The price and its day together: an earlier sale's date never stands beside this price. A deal made after the auction has no day.
        ...(extracted.sale_price !== null ? { sale_price: extracted.sale_price, sale_date: soldAt?.slice(0, 10) ?? null } : {}),
        high_bid: extracted.current_bid,
        ...(keepSale ? {} : { sale_status: saleStatus }),
      };

      // The board marks a car "ended" while its auction is still flagged active, which would land on top of this result.
      const updateFields = resultOnly ? { ...resultFields, ...(extracted.status === 'active' ? {} : { auction_status: 'ended' }) } : {
        year: extracted.year,
        make: extracted.make,
        model: extracted.model,
        vin: extracted.vin || undefined,
        mileage: extracted.mileage,
        color: extracted.exterior_color,
        interior_color: extracted.interior_color,
        transmission: extracted.transmission,
        engine_type: extracted.engine,
        drivetrain: extracted.drivetrain,
        body_style: extracted.body_style,
        description: extracted.description,
        ...resultFields,
        ...(keyToWrite ? { source_listing_key: keyToWrite } : {}),
      };

      if (existingId) {
        // Update existing vehicle
        let update = supabase.from('vehicles').update(statedFields(updateFields, sameLot)).eq('id', existingId);
        if (resultOnly && extracted.auction_end) {
          // Days after the close the car may be on another auction, or sold on one: this older lot's result stays on its event.
          const end = Date.parse(extracted.auction_end);
          update = update.or(`auction_end_date.is.null,auction_end_date.lte.${new Date(end + 3_600_000).toISOString()}`)
            .or(`sale_date.is.null,sale_date.lte.${new Date(end).toISOString().slice(0, 10)}`);
        }
        const { error: updateError } = await update;

        if (updateError) throw new Error(`Failed to update vehicle: ${updateError.message}`);
        console.log(`[hagerty] Updated vehicle: ${existingId} (matched by ${matchedBy})`);
        extracted.vehicle_id = existingId;
        targetVehicleId = existingId;
      } else {
        // Insert new vehicle
        const { data, error } = await supabase
          .from('vehicles')
          .insert({
            year: extracted.year,
            make: extracted.make,
            model: extracted.model,
            vin: extracted.vin,
            mileage: extracted.mileage,
            color: extracted.exterior_color,
            interior_color: extracted.interior_color,
            transmission: extracted.transmission,
            engine_type: extracted.engine,
            drivetrain: extracted.drivetrain,
            body_style: extracted.body_style,
            description: extracted.description,
            sale_price: extracted.sale_price,
            sale_date: soldAt?.slice(0, 10) ?? null,
            high_bid: extracted.current_bid,
            listing_source: 'hagerty_extract',
            profile_origin: 'hagerty_import',
            discovery_url: extracted.url,
            discovery_source: 'hagerty',
            source_listing_key: listingKey,
            is_public: true,
            sale_status: saleStatus,
          })
          .select()
          .maybeSingle();

        const insertMsg = error?.message ?? '';
        const vinRefusal = vinDuplicateRefusal(error as { code?: string; message?: string } | null);
        if (vinRefusal.vinDuplicate) {
          const holder = await resolveVinRefusal(supabase, error!, extracted);
          if (!holder) throw new Error(`Failed to insert vehicle: ${insertMsg}`);
          console.log(`[hagerty] VIN already on vehicle ${holder}; resolved to it without writing to it`);
          // The pair is kept for relinking; poll-listing-feeds does not ask for a filed pair again.
          await recordRevision(supabase, { url: extracted.url, missing: ['vehicle_link'], reason: 'duplicate_key', next_action: 'relink', raised_by: 'extract-hagerty-listing',
            detail: { reason: 'vin_on_another_vehicle', vin: extracted.vin, vin_held_by_vehicle_id: holder } });
          vinDuplicate = true;
          matchedBy = 'vin';
          extracted.vehicle_id = holder;
          targetVehicleId = holder;
        } else if (error && (error as { code?: string }).code === '23505' && listingKey) {
          // Lost a race with a concurrent import of the same listing: the unique index on source_listing_key says the
          // vehicle exists now. Update it instead of failing.
          const raced = await findHagertyVehicleId(supabase, listingKey, { keyOnly: true });
          if (!raced) throw new Error(`Failed to insert vehicle: ${error.message}`);
          const { error: raceUpdateError } = await supabase.from('vehicles').update(statedFields(updateFields, true)).eq('id', raced.id);
          if (raceUpdateError) throw new Error(`Failed to update vehicle: ${raceUpdateError.message}`);
          console.log(`[hagerty] Updated vehicle after insert race: ${raced.id}`);
          matchedBy = 'listing_key';
          extracted.vehicle_id = raced.id;
          targetVehicleId = raced.id;
        } else {
          if (error) throw new Error(`Failed to insert vehicle: ${error?.message || error}`);
          console.log(`[hagerty] Created vehicle: ${data.id}`);
          extracted.vehicle_id = data.id;
          targetVehicleId = data.id;
        }
      }
      (extracted as { matched_by?: string | null }).matched_by = matchedBy;

      // Fire-and-forget observation write
      if (targetVehicleId && !vinDuplicate) {
        const obsFields: Record<string, any> = {};
        const fieldMap: Record<string, any> = {
          year: extracted.year, make: extracted.make, model: extracted.model,
          vin: extracted.vin, mileage: extracted.mileage, color: extracted.exterior_color,
          interior_color: extracted.interior_color, transmission: extracted.transmission,
          engine_type: extracted.engine, drivetrain: extracted.drivetrain,
          body_style: extracted.body_style, sale_price: extracted.sale_price,
          high_bid: extracted.current_bid,
        };
        for (const [k, v] of Object.entries(fieldMap)) {
          if (v != null) obsFields[k] = v;
        }
        writeObservation(supabase, { writer: "extract-hagerty-listing",
          vehicleId: targetVehicleId,
          source: { platform: "hagerty", url: extracted.url, trustScore: 0.75 },
          fields: obsFields,
          observationKind: "listing",
          extractionMethod: "next_data_json_parse",
        }).catch((e: any) => console.warn(`[hagerty] observationWriter error for ${targetVehicleId}: ${e?.message}`));
      }

      // Save images - must satisfy vehicle_images_attribution_check
      // Constraint now allows platform-specific sources
      if (extracted.image_urls.length > 0 && targetVehicleId && !vinDuplicate && !resultOnly) {
        // A new primary clears the mark on the car's other photos (trigger), so the first photo takes it only when no photo has it.
        const { data: primary, error: primaryError } = await supabase.from('vehicle_images').select('id')
          .eq('vehicle_id', targetVehicleId).eq('is_primary', true).limit(1);
        if (primaryError) dbErrors.push(`images: primary photo not read: ${primaryError.message}`);
        const noPrimary = !primaryError && !primary?.length;
        const imageRecords = extracted.image_urls.slice(0, 100).map((img_url, i) => ({
          vehicle_id: targetVehicleId,
          image_url: img_url,
          source: 'hagerty',  // Platform-specific source for traceability
          source_url: img_url,
          is_external: true,
          approval_status: 'auto_approved',
          is_approved: true,
          redaction_level: 'none',
          position: i,
          display_order: i,
          is_primary: i === 0 && noPrimary,
          exif_data: {
            source_url: extracted.url,
            discovery_url: extracted.url,
            imported_from: 'hagerty',
          },
        }));

        // Adds what the car does not hold yet and leaves the rest: a second import used to store every photo again.
        const { data: insertedImages, error: imgError, skipped } = await insertMissingVehicleImages(supabase, targetVehicleId, imageRecords, { select: 'id' });

        if (imgError) {
          console.error('[hagerty] Image save error:', JSON.stringify(imgError));
          dbErrors.push(`images: ${imgError.message || JSON.stringify(imgError)}`);
        } else {
          imagesSaved = insertedImages?.length || 0;
          console.log(`[hagerty] Saved ${imagesSaved} images for vehicle ${targetVehicleId}, ${skipped} already held`);
        }
      }

      // Create/update vehicle_events record
      if (targetVehicleId && !vinDuplicate) {
        console.log(`[hagerty] Creating vehicle_event with source_listing_id: ${eventKey}`);

        // Keyed read-then-write: vehicle_events' listing key is a partial unique index, so .upsert(onConflict) cannot infer it.
        const eventWrite = await writeVehicleEventByKey(supabase, {
          vehicle_id: targetVehicleId,
          source_platform: 'hagerty',
          event_type: 'auction',
          source_url: extracted.url,
          source_listing_id: eventKey,
          ...(keepSale ? {} : {
            event_status: extracted.status, final_price: extracted.sale?.total ?? null, sold_at: soldAt,
            ...resultColumns(extracted.status, extracted.sale, extracted.current_bid, extracted.url, new Date().toISOString()),
          }),
          ended_at: extracted.auction_end || null,  // Keep full ISO timestamp for countdown timer
          bid_count: extracted.bid_count,
          comment_count: extracted.comment_count,
          view_count: extracted.view_count,
          metadata: {
            lot_number: extracted.lot_number,
            seller_username: extracted.seller_username,
            seller_slug: extracted.seller_slug,
            seller_verified: extracted.seller_verified,
            ...(keepSale ? {} : { buyer_username: extracted.buyer_username }),
            ...(!keepSale && extracted.sale?.after_end ? { sold_after_auction: true } : {}),
            has_reserve: extracted.has_reserve,
            reserve_met: extracted.reserve_met,
            hagerty_valuation: extracted.hagerty_valuation,
            like_count: extracted.like_count,
            comment_count: extracted.comment_count,
            video_urls: extracted.video_urls,
            websocket_channel: extracted.websocket_channel,
          },
        });

        if (eventWrite.action === 'error') {
          console.error('[hagerty] Vehicle event save error:', eventWrite.error);
          dbErrors.push(`vehicle_event: ${eventWrite.error}`);
        } else {
          externalListingSaved = true;
          console.log(`[hagerty] vehicle_events ${eventWrite.action}`);
        }
      }

      // Save seller/buyer to external_identities
      if ((extracted.seller_username || extracted.buyer_username) && !resultOnly) {
        const nowIso = new Date().toISOString();
        const identitiesToUpsert = [];

        // Seller identity
        if (extracted.seller_username) {
          identitiesToUpsert.push({
            platform: 'hagerty',
            handle: extracted.seller_username,
            display_name: extracted.seller_username,
            profile_url: extracted.seller_slug
              ? `https://www.hagerty.com/marketplace/profile/${extracted.seller_slug}`
              : null,
            metadata: {
              seller_id: extracted.seller_id,
              slug: extracted.seller_slug,
              is_specialist: extracted.seller_is_specialist,
              is_verified: extracted.seller_verified,
              first_seen_listing: extracted.url,
            },
            first_seen_at: nowIso,
            last_seen_at: nowIso,
            updated_at: nowIso,
          });
        }

        // Buyer identity (if sold)
        if (extracted.buyer_username && extracted.status === 'sold') {
          identitiesToUpsert.push({
            platform: 'hagerty',
            handle: extracted.buyer_username,
            display_name: extracted.buyer_username,
            profile_url: null,
            metadata: {
              buyer_id: extracted.buyer_id,
              first_seen_as_buyer: extracted.url,
            },
            first_seen_at: nowIso,
            last_seen_at: nowIso,
            updated_at: nowIso,
          });
        }

        if (identitiesToUpsert.length > 0) {
          const { data: upsertedIdentities, error: identityError } = await supabase
            .from('external_identities')
            .upsert(identitiesToUpsert, { onConflict: 'platform,handle' })
            .select('id, handle');

          if (identityError) {
            console.error('[hagerty] External identity save error:', JSON.stringify(identityError));
            dbErrors.push(`external_identities: ${identityError.message || JSON.stringify(identityError)}`);
          } else {
            for (const id of upsertedIdentities || []) {
              identitiesSaved.push(id.handle);
            }
            console.log(`[hagerty] Saved ${identitiesSaved.length} external identities: ${identitiesSaved.join(', ')}`);
          }
        }
      }

      // Add timeline events
      if (targetVehicleId && extracted.auction_end && !vinDuplicate) {
        const events = [];

        // Listing event
        if (extracted.auction_start && !resultOnly) {
          events.push({
            vehicle_id: targetVehicleId,
            event_type: 'auction_listed',
            event_date: extracted.auction_start.split('T')[0],
            title: `Listed on Hagerty Marketplace`,
            description: `Listed by @${extracted.seller_username || 'seller'}. ${!extracted.has_reserve ? 'No Reserve.' : ''}`,
            source: 'hagerty_import',
            metadata: {
              lot_number: extracted.lot_number,
              seller: extracted.seller_username,
              listing_uuid: extracted.listing_uuid,
            },
          });
        }

        // Sold event
        if (extracted.status === 'sold' && extracted.sale_price && !extracted.sale?.after_end && !soldBefore) {
          events.push({
            vehicle_id: targetVehicleId,
            event_type: 'auction_sold',
            event_date: extracted.auction_end ? extracted.auction_end.split('T')[0] : new Date().toISOString().split('T')[0],
            title: `Sold for $${extracted.sale_price?.toLocaleString() ?? '0'}`,
            description: `Won by @${extracted.buyer_username || 'unknown'} with ${extracted.bid_count ?? 0} bids. ${extracted.view_count?.toLocaleString() ?? '0'} views.`,
            source: 'hagerty_import',
            metadata: {
              lot_number: extracted.lot_number,
              buyer: extracted.buyer_username,
              sale_price: extracted.sale_price,
              bid_count: extracted.bid_count,
              view_count: extracted.view_count,
            },
          });
        }

        if (events.length > 0) {
          const { error: tlErr } = await supabase.from('timeline_events').insert(events);
          if (tlErr) console.error(`[hagerty] Timeline insert error: ${tlErr.message}`);
          else console.log(`[hagerty] Created ${events.length} timeline events`);
        }
      }
    }

    // ================================================================
    // COMMENT EXTRACTION (when extract_comments=true AND save_to_db)
    // ================================================================
    let commentsExtracted = 0;
    let commentErrors: string[] = [];

    if (extract_comments && (save_to_db || vehicle_id)) {
      const targetVehicleId = extracted.vehicle_id;
      try {
        const hagertyComments = extractCommentsFromNextData(nextData);

        if (hagertyComments.length > 0 && targetVehicleId) {
          const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
          const serviceKey = projectSecretKey()!;

          // Ingest each comment as an observation
          for (const comment of hagertyComments) {
            try {
              const obsPayload = {
                source_slug: 'hagerty-marketplace',
                kind: 'comment',
                observed_at: comment.posted_at || new Date().toISOString(),
                source_url: url,
                source_identifier: `hagerty-comment-${comment.id}`,
                content_text: comment.body,
                structured_data: {
                  author: comment.author,
                  author_id: comment.author_id,
                  is_seller: comment.is_seller,
                  posted_at: comment.posted_at,
                  parent_id: comment.parent_id,
                  platform_comment_id: comment.id,
                },
                vehicle_id: targetVehicleId,
                extraction_method: 'hagerty_nextdata_comments_v1',
              };

              const resp = await fetch(`${supabaseUrl}/functions/v1/ingest-observation`, {
                method: 'POST',
                headers: {
                  'Authorization': `Bearer ${serviceKey}`,
                  'Content-Type': 'application/json',
                },
                body: JSON.stringify(obsPayload),
              });

              if (resp.ok) {
                commentsExtracted++;
              } else {
                const errText = await resp.text();
                console.error(`[hagerty] Comment ingest failed for ${comment.id}: ${errText}`);
                commentErrors.push(`comment-${comment.id}: ${resp.status}`);
              }
            } catch (commentErr: any) {
              console.error(`[hagerty] Comment ingest error for ${comment.id}:`, commentErr);
              commentErrors.push(`comment-${comment.id}: ${commentErr.message || String(commentErr)}`);
            }
          }

          console.log(`[hagerty] Ingested ${commentsExtracted}/${hagertyComments.length} comments as observations`);
        } else if (hagertyComments.length === 0) {
          console.log(`[hagerty] No comments found in __NEXT_DATA__ (they may be lazy-loaded via separate API)`);
        }
      } catch (err: any) {
        console.error(`[hagerty] Comment extraction failed:`, err);
        commentErrors.push(`extraction: ${err.message || String(err)}`);
      }
    }

    // ================================================================
    // ARCHIVE HTML TO listing_page_snapshots
    // ================================================================
    let snapshotSaved = false;

    if (save_to_db || vehicle_id) {
      try {
        const supabase = createClient(
          Deno.env.get('SUPABASE_URL')!,
          projectSecretKey()!
        );

        const htmlHash = await sha256Hex(html);

        const { error: snapError } = await supabase
          .from('listing_page_snapshots')
          .insert({
            platform: 'hagerty',
            listing_url: url,
            fetched_at: new Date().toISOString(),
            fetch_method: fetchSource,
            http_status: 200,
            success: true,
            html: html,
            html_sha256: htmlHash,
            content_length: html.length,
            metadata: {
              vehicle_id: extracted.vehicle_id,
              comment_count: extracted.comment_count,
              comments_extracted: commentsExtracted,
              extraction_version: 'hagerty_v2_comments',
            },
          });

        // 23505: this exact page body is already archived (partial unique on platform, listing_url, html_sha256)
        if (snapError && snapError.code !== '23505') {
          console.error('[hagerty] Snapshot save error:', snapError.message);
          dbErrors.push(`snapshot: ${snapError.message}`);
        } else {
          snapshotSaved = true;
          console.log(`[hagerty] Archived HTML snapshot (${html.length} bytes, sha256=${htmlHash.slice(0, 12)}...)`);
        }
      } catch (snapErr: any) {
        console.error('[hagerty] Snapshot archive error:', snapErr);
        dbErrors.push(`snapshot: ${snapErr.message || String(snapErr)}`);
      }
    }

    // Build response
    const response: any = {
      success: true,
      extracted,
      _fetch: { source: fetchSource },
      _db: (save_to_db || vehicle_id) ? {
        vehicle_saved: !!extracted.vehicle_id,
        matched_by: (extracted as { matched_by?: string | null }).matched_by ?? null,
        images_saved: imagesSaved,
        vehicle_event_saved: externalListingSaved,
        identities_saved: identitiesSaved || [],
        snapshot_saved: snapshotSaved,
        comments_extracted: commentsExtracted,
        comment_errors: commentErrors.length > 0 ? commentErrors : undefined,
        errors: dbErrors,
      } : null,
    };

    if (include_raw) {
      response.raw = extracted.raw_auction_data;
    }

    // A requested save that hit a database error is a failed run, not a 200 with an errors array.
    const failedSave = (save_to_db || vehicle_id) && dbErrors.length > 0;
    if (failedSave) response.success = false;
    return new Response(
      JSON.stringify(response),
      { status: failedSave ? 500 : 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );

  } catch (error: any) {
    console.error('[hagerty] Error:', error);
    return new Response(
      JSON.stringify({ success: false, error: error instanceof Error ? error.message : String(error) }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    );
  }
});
