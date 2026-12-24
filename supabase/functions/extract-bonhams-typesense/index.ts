import "jsr:@supabase/functions-js/edge-runtime.d.ts";
/**
 * BONHAMS TYPESENSE EXTRACTOR
 *
 * Pulls vehicle data directly from Bonhams' public Typesense search API.
 * No web scraping or Firecrawl needed — structured JSON straight from the source.
 *
 * API details:
 *   Host: api01.bonhams.com
 *   Collection: lots (filter department.code:MOT-CAR for cars)
 *   ~33,500 cars available, ~24,500 with sold (hammer) prices
 *
 * Modes:
 *   POST { "mode": "search", "query": "ferrari", "batch_size": 50, "page": 1 }
 *     → Search and return results
 *
 *   POST { "mode": "ingest", "query": "*", "batch_size": 250 }
 *     → Paginate through ALL results and upsert into import_queue
 *
 *   POST { "mode": "ingest", "filter": "price.hammerPrice:>0", "batch_size": 250 }
 *     → Ingest only sold cars
 *
 *   POST { "mode": "archive", "batch_size": 50, "max_pages": 2 }
 *     → Typesense discovers URLs → archiveFetch (Firecrawl) archives raw HTML/markdown
 *     → Stored in listing_page_snapshots. "Fetch once, extract forever."
 *
 *   POST { "mode": "land", "batch_size": 100 }
 *     → One Typesense request (sorted oldest auction first), mapped and landed through extract-bonhams
 *       (vehicles + vehicle_events + vehicle_observations with the source document retained). The page cursor is
 *       the last landed page, read back from vehicle_events.metadata.ts_page; it wraps to page 1 after the last page
 *       (a revisit). Run by pg_cron job bonhams-typesense-land. At most 1 request to Bonhams per run.
 *
 *   POST { "mode": "stats" }
 *     → Return count of available cars and import_queue overlap
 *
 *   POST { "mode": "car_census" }
 *     → Two counts of the car department (department.code MOT-CAR): every lot, and lots with a published hammer.
 *       Writes one source_census row (census_method search_index), the population the Sources board divides by.
 *       Run once a day by pg_cron job bonhams-car-census. The whole-house facet (art_census) is not a car count.
 *
 *   POST { "mode": "sale_roster", "since_days": 60, "until_days": 120 }
 *     → The house's roster per car sale (every car lot and its stated result) through record_sale_event_roster, for the
 *       market coverage gate. Run once a day by pg_cron job bonhams-sale-roster (saleRoster.ts).
 *
 * Deploy: supabase functions deploy extract-bonhams-typesense --no-verify-jwt
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { parseTitle } from "./titleParse.ts";
import { toMiles } from "../_shared/odometer.ts";
import { parseBonhamsSpecs } from "../extract-bonhams/specBlock.ts";
import { statedLot } from "../extract-bonhams/statedLot.ts";
import { extractBonhamsHighlights, isBonhamsNonVehicleLot, parseSellerAssessment } from "../extract-bonhams/lotPage.ts";
import { archiveFetch } from "../_shared/archiveFetch.ts";
import { replyFirst, wantsBackground } from "../_shared/replyFirst.ts";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { ART_DEPARTMENTS, ART_LOT_METHOD, artDepartmentFilter, artLotFromDoc, assetTypeForDepartment } from "./artLot.ts";
import { advance, landedAnything, startFrom, type WalkCursor } from "./landCursor.ts";
import { bonhamsLotOutcome } from "./lotOutcome.ts";
import { openRunReceipt } from "./runReceipt.ts";
import { readSale, salesInWindow } from "./saleRoster.ts";

// ─── Typesense API config ─────────────────────────────────────────────────────

const TYPESENSE_HOST = "https://api01.bonhams.com";
const TYPESENSE_COLLECTION = "lots";
const TYPESENSE_API_KEY = "7YZqOyG0twgst4ACc2VuCyZxpGAYzM0weFTLCC20FQY";
const DEPARTMENT_FILTER = "department.code:MOT-CAR";
/** The car walk's row in source_walk_cursors (source_slug bonhams). */
const LAND_WALK = "typesense_land";

const EXTRACTOR_VERSION = "bonhams-typesense-v1";
const MAX_PER_PAGE = 250; // Typesense max

// ─── Helpers ──────────────────────────────────────────────────────────────────

function okJson(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

/** One read of the Bonhams search index (a JSON search API with the site's public search key, not a page: archiveFetch does not apply). */
function typesenseSearch(params: Record<string, string>): Promise<Response> {
  const url = `${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search?${new URLSearchParams(params)}`;
  return fetch(url, { headers: { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" } }); // guardrail-allow: raw-fetch
}

function stripHtml(html: string): string {
  return html
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<[^>]+>/g, "")
    .replace(/&#\d+;/g, "")
    .replace(/&[a-z]+;/gi, "")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

// ─── Map Bonhams Typesense doc → our standard vehicle format ──────────────────

interface BonhamsDoc {
  id: string;
  title: string;
  slug: string;
  auctionId: string;
  lotId: string;
  lotNo: { full: string; number: number; letter: string };
  lotUniqueId: string;
  lotItemId: string;
  catalogDesc: string;
  styledDescription: string;
  footnotes: string;
  heading: string;
  brand: string;
  status: string;
  image: {
    url: string;
    caption: string;
    width: number;
    height: number;
  };
  price: {
    estimateLow: number;
    estimateHigh: number;
    hammerPrice: number;
    hammerPremium: number;
    currencySymbol: string;
    GBPLowEstimate: number;
    GBPHighEstimate: number;
  };
  currency: { iso_code: string; bonhams_code: string };
  country: { code: string; name: string };
  region: { code: string; name: string };
  department: { code: string; name: string };
  auctionType: string;
  auctionStatus: string;
  auctionEndDate: { datetime: string; timestamp: number };
  hammerTime: { datetime: string; timestamp: number };
  flags: {
    isAuctionEnded: boolean;
    isResultPublished: boolean;
    isToBeSold: boolean;
    isStarLot: boolean;
    isWithoutReserve: boolean;
  };
  updatedAt: { datetime: string; timestamp: number };
}

interface MappedVehicle {
  listing_url: string;
  listing_title: string | null;
  listing_year: number | null;
  listing_make: string | null;
  listing_model: string | null;
  listing_price: number | null;
  thumbnail_url: string | null;
  raw_data: Record<string, unknown>;
  status: string;
  extractor_version: string;
}

function buildLotUrl(doc: BonhamsDoc): string {
  // URL pattern: https://www.bonhams.com/auction/{auctionId}/lot/{lotId}/{slug}
  const slug = doc.slug || "";
  return `https://www.bonhams.com/auction/${doc.auctionId}/lot/${doc.lotId}/${slug}`;
}

function mapDocument(doc: BonhamsDoc): MappedVehicle {
  const parsed = parseTitle(doc.title || "");

  // Sale price: use hammerPremium (includes buyer's premium) if available,
  // otherwise hammerPrice, otherwise null
  let salePrice: number | null = null;
  if (doc.price) {
    if (doc.price.hammerPremium > 0) {
      salePrice = Math.round(doc.price.hammerPremium);
    } else if (doc.price.hammerPrice > 0) {
      salePrice = Math.round(doc.price.hammerPrice);
    }
  }

  // Prefer estimate as listing_price if no hammer price
  if (!salePrice && doc.price?.estimateLow > 0) {
    // Use low estimate as the price indicator for unsold/upcoming lots
    salePrice = Math.round(doc.price.estimateLow);
  }

  // Build description from catalogDesc + footnotes
  const descParts: string[] = [];
  if (doc.catalogDesc) descParts.push(stripHtml(doc.catalogDesc));
  if (doc.footnotes) descParts.push(stripHtml(doc.footnotes));
  const description = descParts.filter(Boolean).join("\n\n").slice(0, 8000) || null;

  // Image URL
  const imageUrl = doc.image?.url || null;

  // Currency for raw_data
  const currency = doc.currency?.iso_code || "USD";

  return {
    listing_url: buildLotUrl(doc),
    listing_title: doc.title || null,
    listing_year: parsed.year,
    listing_make: parsed.make,
    listing_model: parsed.model,
    listing_price: salePrice,
    thumbnail_url: imageUrl,
    raw_data: {
      bonhams_lot_id: doc.id,
      bonhams_auction_id: doc.auctionId,
      bonhams_lot_unique_id: doc.lotUniqueId,
      bonhams_lot_item_id: doc.lotItemId,
      lot_number: doc.lotNo?.full || doc.lotId,
      chassis: parsed.chassis,
      title_year_range: parsed.year_range ?? null,
      title_blurb: parsed.blurb ?? null,
      description,
      image_url: imageUrl,
      currency,
      estimate_low: doc.price?.estimateLow || null,
      estimate_high: doc.price?.estimateHigh || null,
      hammer_price: doc.price?.hammerPrice || null,
      hammer_premium: doc.price?.hammerPremium || null,
      gbp_low_estimate: doc.price?.GBPLowEstimate || null,
      gbp_high_estimate: doc.price?.GBPHighEstimate || null,
      country: doc.country?.name || null,
      country_code: doc.country?.code || null,
      region: doc.region?.name || null,
      auction_type: doc.auctionType || null,
      auction_status: doc.auctionStatus || null,
      auction_ended: doc.flags?.isAuctionEnded || false,
      is_sold: (doc.price?.hammerPrice || 0) > 0,
      is_star_lot: doc.flags?.isStarLot || false,
      without_reserve: doc.flags?.isWithoutReserve || false,
      sale_date: doc.hammerTime?.datetime || doc.auctionEndDate?.datetime || null,
      source: "bonhams-typesense",
      auction_source: "bonhams",
    },
    status: "pending",
    extractor_version: EXTRACTOR_VERSION,
  };
}

// ─── Typesense search ─────────────────────────────────────────────────────────

interface TypesenseResponse {
  found: number;
  hits: Array<{ document: BonhamsDoc }>;
  page: number;
  out_of: number;
  search_time_ms: number;
  request_params: Record<string, unknown>;
}

async function searchTypesense(
  query: string,
  page: number,
  perPage: number,
  extraFilter?: string,
): Promise<TypesenseResponse> {
  const params = new URLSearchParams({
    q: query,
    query_by: "title",
    per_page: String(Math.min(perPage, MAX_PER_PAGE)),
    page: String(page),
  });

  // Build filter: always include MOT-CAR department
  const filters = [DEPARTMENT_FILTER];
  if (extraFilter) filters.push(extraFilter);
  params.set("filter_by", filters.join(" && "));

  const url = `${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search?${params}`;

  const res = await fetch(url, {
    headers: {
      "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY,
      "Accept": "application/json",
    },
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Typesense API returned HTTP ${res.status}: ${text.slice(0, 300)}`);
  }

  return await res.json() as TypesenseResponse;
}


// ─── One search-index lot document as an ExtractionResult for extract-bonhams (land_lots) ──────────────────────────────

interface LandContext {
  observedAt: string;
  pageNo?: number;
  pass?: number;
  SORT?: string;
  sortTag?: string;
  /** The sale (auctions collection) when the lot is read for the calendar: its title, days and place. */
  sale?: { title: string; starts_on: string | null; ends_on: string | null; days: string[]; location: string | null };
}

function lotToExtraction(doc: BonhamsDoc, ctx: LandContext): Record<string, unknown> {
  const { observedAt, pageNo, pass, SORT, sortTag, sale } = ctx;
  const m = mapDocument(doc);
  const raw = m.raw_data as Record<string, unknown>;
  const hammer = doc.price?.hammerPrice > 0 ? Math.round(doc.price.hammerPrice) : null;
  // The lot's own status decides the outcome (SOLD, BI bought in, WD withdrawn, NEW); see lotOutcome.ts.
  const outcome = bonhamsLotOutcome(doc);
  const runDay = String(doc.hammerTime?.datetime || doc.auctionEndDate?.datetime || "").slice(0, 10);
  // Lot-level evidence decides whether a lot is a vehicle (department is the sale's, so MOT-CAR also holds mascots, handbooks and helmets).
  // 2026-10-16: 1,249 of the 2,422 Bonhams episodes with no year had no identity line, and every one sampled was memorabilia.
  const nonVehicle = isBonhamsNonVehicleLot({ title: doc.title ?? null, catalogText: doc.catalogDesc, footnotes: doc.footnotes, year: m.listing_year ?? null });
  const sellerAssessment = doc.footnotes ? parseSellerAssessment(doc.footnotes) : null;
  const highlights = doc.catalogDesc ? extractBonhamsHighlights(doc.catalogDesc) : [];
  // The specification lines of a car's own catalogue text (specBlock.ts); a mascot or a handbook has none.
  const specs = parseBonhamsSpecs(nonVehicle ? null : (raw.description as string | null));
  const stated = statedLot({ id: doc.id, url: (m.listing_url as string | null) ?? null, title: doc.title ?? null, text: (raw.description as string | null) ?? null,
    year: (m.listing_year as number | null) ?? null, sale_date: null, catalog_text: doc.catalogDesc, footnotes: doc.footnotes });
  const registration = (doc.catalogDesc || "").match(/Registration\s+no\.?\s*:?\s*([^<\n]{2,20})/i)?.[1]?.trim() ?? null;
  return {
    non_vehicle_item: nonVehicle,
    url: m.listing_url,
    title: m.listing_title,
    year: m.listing_year,
    make: m.listing_make,
    model: m.listing_model,
    vin: null,
    // The title's number, else the one on the entry's own "Chassis no." line (statedLot.ts).
    chassis_number: (raw.chassis as string | null) ?? stated.fields.vin ?? null,
    mileage: specs.odometer ? toMiles(specs.odometer) : null, odometer: specs.odometer,
    engine: specs.engine, transmission: specs.transmission,
    exterior_color: null, interior_color: null, body_style: null, // not in the search index: null here means unread
    description: (raw.description as string | null) ?? null,
    sale_price: outcome.sale_price,
    price_currency: doc.currency?.iso_code ?? null,
    auction_status: outcome.auction_status,
    lot_number: doc.lotNo?.full || doc.lotId || null,
    sale_id: doc.auctionId || null,
    sale_name: sale?.title ?? null,
    sale_date: doc.hammerTime?.datetime || doc.auctionEndDate?.datetime || null,
    sale_location: sale?.location ?? (doc.region?.name || doc.country?.name || null),
    estimate_low: doc.price?.estimateLow > 0 ? doc.price.estimateLow : null,
    estimate_high: doc.price?.estimateHigh > 0 ? doc.price.estimateHigh : null,
    estimate_currency: doc.currency?.iso_code ?? null,
    image_urls: doc.image?.url ? [doc.image.url] : [],
    fetch_source: "bonhams-typesense",
    cost_cents: 0,
    event_key: doc.id,
    ...(pageNo ? { ts_page: pageNo } : {}),
    ...(highlights.length ? { highlights } : {}),
    ...(sellerAssessment ? { seller_assessment: sellerAssessment } : {}),
    extra_metadata: {
      ...(pageNo ? { ts_landed_at: observedAt, ts_sort: sortTag ?? "desc", ts_pass: pass ?? 0 } : {}),
      sale_key: `bonhams-${doc.auctionId}`,
      auction_name: sale?.title ?? null,
      auction_session_days: sale?.days?.length ? sale.days : (runDay ? [runDay] : []),
      sale_starts_on: sale?.starts_on ?? (doc as unknown as { biddableFrom?: { datetime?: string } }).biddableFrom?.datetime?.slice(0, 10) ?? null,
      sale_ends_on: sale?.ends_on ?? doc.auctionEndDate?.datetime?.slice(0, 10) ?? null,
      sale_location: sale?.location ?? (doc.region?.name || doc.country?.name || null),
      country_code: doc.country?.code ?? null,
      lot_unique_id: doc.lotUniqueId ?? null,
      has_reserve: !doc.flags?.isWithoutReserve,
      ...(raw.title_year_range ? { title_year_range: raw.title_year_range } : {}),
      ...(raw.title_blurb ? { title_blurb: raw.title_blurb } : {}),
      currency: doc.currency?.iso_code ?? null,
      roster_first_seen_at: observedAt, // kept from the first read by extract-bonhams
      engine_number: (doc.catalogDesc || "").match(/Engine\s+no\.?\s*:?\s*([A-Z0-9*][A-Z0-9*./-]*)/i)?.[1]?.toUpperCase() ?? null,
      registration: registration && !/^(?:not\s+(?:uk\s+)?registered|unregistered|none|n\/a|tba|tbc)$/i.test(registration) ? registration : null,
      ...(sellerAssessment ? { seller_assessment: sellerAssessment } : {}),
      without_reserve: !!doc.flags?.isWithoutReserve,
      bonhams_status: doc.status ?? null,
    },
    hammer_price: hammer,
    hammer_premium: doc.price?.hammerPremium > 0 ? Math.round(doc.price.hammerPremium) : null,
    // The source document is retained on the observation (raw_data); a walk page is stamped for the cursor.
    raw_document: { ...doc, styledDescription: undefined, _capture: { source: "bonhams-typesense", observed_at: observedAt, ts_page: pageNo ?? null, sort: SORT ?? null } },
  };
}

// ─── HTTP handler ─────────────────────────────────────────────────────────────

const MODES = ["departments", "art_census", "art_land", "car_census", "stats", "land", "reland", "sale_roster", "upcoming", "settle", "search", "ingest", "archive"];

function unknownMode(mode: unknown): Response {
  return okJson({ success: false, error: `Unknown mode: ${mode}. Use "search", "ingest", "archive", "land" or "stats".` }, 400);
}

const relandIds = (body: any): string[] =>
  (Array.isArray(body.ids) ? body.ids : []).map(String).filter((x: string) => /^[0-9]+(-[0-9]+)?$/.test(x)).slice(0, 50);
const idsRequired = () => okJson({ success: false, error: "ids required" }, 400);
const outsideSlice = (department: string) => okJson({ success: false, error: `department ${department} is outside the art/automobilia slice` }, 400);

/** The 400 a body gets from its own mode, so a background call gets it too instead of a 202. */
function refusedBody(mode: unknown, body: any): Response | null {
  if (!MODES.includes(mode as string)) return unknownMode(mode);
  if (mode === "reland" && !relandIds(body).length) return idsRequired();
  const department = String(body.department ?? "").toUpperCase();
  if (mode === "art_land" && department && !assetTypeForDepartment(department)) return outsideSlice(department);
  return null;
}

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

  // Read before any answer goes out: the request may not be readable afterwards.
  const body = await req.json().catch(() => ({}));
  const authorization = req.headers.get("authorization") ?? "";
  // {"background": true}: open a run receipt, answer 202 with its id, run the mode, close the receipt with how it ended.
  if (wantsBackground(body)) {
    const { mode = "search" } = body;
    const refused = refusedBody(mode, body);
    if (refused) return refused;
    let receipt: Awaited<ReturnType<typeof openRunReceipt>>;
    try {
      receipt = await openRunReceipt(createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? ""), mode);
    } catch (error) {
      // No row, no work: a run nobody could see fail does not start.
      return okJson({ success: false, error: error instanceof Error ? error.message : String(error) }, 500);
    }
    return await replyFirst("extract-bonhams-typesense", async () => {
      const answer = await runMode(body, authorization);
      await receipt.close(answer);
      return answer;
    }, { mode, receipt_id: receipt.id }, corsHeaders);
  }
  return await runMode(body, authorization);
});

async function runMode(body: any, authorization: string): Promise<Response> {
  try {
    const {
      mode = "search",
      query = "*",
      batch_size = 50,
      page = 1,
      filter = "",
      dry_run = false,
      max_pages = 0, // 0 = no limit (ingest all)
    } = body;

    const perPage = Math.min(Number(batch_size) || 50, MAX_PER_PAGE);
    const startPage = Math.max(Number(page) || 1, 1);

    // ─── MODE: departments ──────────────────────────────────────────────
    // Which departments the search index holds, with lot counts (one request, read only), and, for named lots, each lot's own department.
    //   POST { "mode": "departments" }                       -> facet counts of department.code (+ name) over the whole lots collection
    //   POST { "mode": "departments", "ids": ["31858-214"] } -> [{ id, department: {code, name} | null }] for up to 250 lot ids
    if (mode === "departments") {
      const headers = { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" };
      const ids: string[] = (Array.isArray(body.ids) ? body.ids : []).map(String).filter((x: string) => /^[0-9]+-[0-9]+[A-Za-z]{0,2}$/.test(x)).slice(0, 250); // lot numbers can carry a letter ("908A")
      const params: Record<string, string> = ids.length
        ? { q: "*", query_by: "title", per_page: "250", filter_by: `id:=[${ids.map((x) => (/^[0-9]+-[0-9]+$/.test(x) ? x : "`" + x + "`")).join(",")}]`, include_fields: "id,department" }
        : { q: "*", query_by: "title", per_page: "0", facet_by: "department.code,department.name", max_facet_values: "60" };
      const res = await fetch(`${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search?${new URLSearchParams(params)}`, { headers });
      if (res.status === 403 || res.status === 429) return okJson({ success: false, backoff: true, upstream_status: res.status });
      if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}` }, 502);
      const j = await res.json() as { found: number; hits?: Array<{ document: { id: string; department?: { code: string; name: string } } }>; facet_counts?: Array<{ field_name: string; counts: Array<{ value: string; count: number }> }> };
      if (ids.length) {
        const byId = new Map((j.hits ?? []).map((h) => [h.document.id, h.document.department ?? null]));
        return okJson({ success: true, mode: "departments", asked: ids.length, found: j.hits?.length ?? 0, lots: ids.map((id) => ({ id, department: byId.get(id) ?? null })) });
      }
      return okJson({ success: true, mode: "departments", total: j.found, facets: Object.fromEntries((j.facet_counts ?? []).map((f) => [f.field_name, f.counts])) });
    }

    // ─── MODE: art_census ───────────────────────────────────────────────
    // The house's own department facet, written as the denominator for asset lots (asset_lot_coverage reads the latest row):
    // two facet reads (all lots; lots with a published hammer), one source_census row with census_method house_department_facet.
    //   POST { "mode": "art_census" }
    if (mode === "art_census") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      const facet = async (filter?: string) => {
        const params: Record<string, string> = { q: "*", query_by: "title", per_page: "0", facet_by: "department.code,department.name", max_facet_values: "250" };
        if (filter) params.filter_by = filter;
        const res = await typesenseSearch(params);
        if (!res.ok) throw new Error(`Typesense HTTP ${res.status}`);
        return await res.json() as { found: number; facet_counts?: Array<{ field_name: string; counts: Array<{ value: string; count: number }> }> };
      };
      const all = await facet();
      await new Promise((r) => setTimeout(r, 1000));
      const priced = await facet("flags.isResultPublished:true && price.hammerPrice:>0");
      const counts = (j: typeof all, field: string) => Object.fromEntries((j.facet_counts ?? []).find((f) => f.field_name === field)?.counts.map((c) => [c.value, c.count]) ?? []);
      const byCode = counts(all, "department.code") as Record<string, number>;
      const pricedByCode = counts(priced, "department.code") as Record<string, number>;
      // Department names come from a second facet (names are per department, not per code, so a code with two names keeps the first).
      const names: Record<string, string> = {};
      const nameCounts = (all.facet_counts ?? []).find((f) => f.field_name === "department.name")?.counts ?? [];
      for (const [code, n] of Object.entries(byCode)) {
        const match = nameCounts.find((c) => c.count === n);
        if (match) names[code] = match.value;
      }
      const observedAt = new Date().toISOString();
      const { data: src } = await supabase.from("observation_sources").select("id").eq("slug", "bonhams").maybeSingle();
      if (!src?.id) return okJson({ success: false, error: "observation_sources.bonhams missing" }, 500);
      const cen = await supabase.from("source_census").insert({
        source_id: src.id, universe_total: all.found, universe_active: null, universe_historical: priced.found,
        census_method: "house_department_facet", census_confidence: 0.9, census_at: observedAt,
        census_url: `${TYPESENSE_HOST}/search-proxy/collections/lots/documents/search`,
        census_notes: "Bonhams search index: every lot by department.code (by_category); raw_response.priced = lots with a published hammer price per code; raw_response.names = department names. Read for asset lots (artwork, automobilia).",
        by_category: byCode, raw_response: { priced: pricedByCode, names, slice: ART_DEPARTMENTS },
      });
      if (cen.error) return okJson({ success: false, error: `census not written: ${cen.error.message}` }, 500);
      const slice = Object.fromEntries(ART_DEPARTMENTS.filter((c) => byCode[c]).map((c) => [c, { lots: byCode[c], priced: pricedByCode[c] ?? 0, type: assetTypeForDepartment(c) }]));
      return okJson({ success: true, mode: "art_census", total: all.found, priced_total: priced.found, departments: Object.keys(byCode).length, slice, census_at: observedAt });
    }

    // ─── MODE: art_land ─────────────────────────────────────────────────
    // Walk one art or automobilia department of the index (published results, newest hammer first) and land each lot as an asset
    // through record_asset_lots. Bounded: at most `pages` pages of 250 a run (default 1, max 4), 2 s between reads, 403/429 backs off.
    // The cursor is the furthest page already landed for the department (asset_lot_walk_cursor); past the last page the walk wraps
    // to page 1 as a new pass (a revisit, so published hammers supersede upcoming rows).
    //   POST { "mode": "art_land", "department": "PIC-GEN", "pages": 2 }        -> resume the department's walk
    //   POST { "mode": "art_land", "department": "PIC-GEN", "page": 7 }         -> one named page (a repair)
    //   POST { "mode": "art_land", "pages": 2 }                                 -> the cron: the slice department furthest behind
    if (mode === "art_land") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      let department = String(body.department ?? "").toUpperCase();
      if (!department) {
        // No department named (the cron): the slice department furthest behind the house's own count.
        const { data: nxt, error: nxtErr } = await supabase.rpc("asset_lot_next_department", { p_source_slug: "bonhams", p_departments: [...ART_DEPARTMENTS] });
        if (nxtErr) return okJson({ success: false, error: `next department read failed: ${nxtErr.message}` }, 503);
        department = typeof nxt === "string" && nxt ? nxt : ART_DEPARTMENTS[0];
      }
      if (!assetTypeForDepartment(department)) return outsideSlice(department);
      const pages = Math.min(Math.max(Number(body.pages) || 1, 1), 4);
      const size = 250;
      const SORT = "hammerTime.timestamp:desc";
      let pass = 0;
      let pageNo = Number(body.page) > 0 ? Number(body.page) : 0;
      if (!pageNo) {
        const { data: cur, error: curErr } = await supabase.rpc("asset_lot_walk_cursor", { p_source_slug: "bonhams", p_department_code: department, p_method: ART_LOT_METHOD });
        if (curErr) return okJson({ success: false, error: `cursor read failed: ${curErr.message}` }, 503);
        const c = (cur ?? {}) as { last_page?: number; pass?: number };
        pass = Number(c.pass) || 0;
        pageNo = (Number(c.last_page) || 0) + 1;
      }
      const fetchPage = (n: number) => typesenseSearch({
        q: "*", query_by: "title", per_page: String(size), page: String(n), filter_by: artDepartmentFilter(department), sort_by: SORT,
      });

      const receipts: Record<string, unknown>[] = [];
      let pagesRead = 0; let found = 0; let totalPages = 0; let mapped = 0; let outside = 0;
      for (let i = 0; i < pages; i++) {
        if (i > 0) await new Promise((r) => setTimeout(r, 2000));
        let res = await fetchPage(pageNo);
        if (res.status === 403 || res.status === 429) return okJson({ success: false, backoff: true, upstream_status: res.status, department, page: pageNo, pages_read: pagesRead, receipts });
        if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}`, department, page: pageNo, receipts }, 502);
        let data = await res.json() as TypesenseResponse;
        found = data.found; totalPages = Math.max(1, Math.ceil(found / size));
        if (!data.hits?.length && pageNo > 1) {
          // Past the last page: wrap to page 1 as a new pass.
          await new Promise((r) => setTimeout(r, 2000));
          pageNo = 1; pass += 1;
          res = await fetchPage(pageNo);
          if (res.status === 403 || res.status === 429) return okJson({ success: false, backoff: true, upstream_status: res.status, department, page: pageNo, pages_read: pagesRead, receipts });
          if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}`, department, page: pageNo, receipts }, 502);
          data = await res.json() as TypesenseResponse;
        }
        pagesRead += 1;
        if (!data.hits?.length) break;
        const readAt = new Date().toISOString();
        const lots = [];
        for (const h of data.hits) {
          const rec = artLotFromDoc(h.document as unknown as Parameters<typeof artLotFromDoc>[0], { readAt, page: pageNo, pass });
          if (rec) lots.push(rec); else outside += 1;
        }
        mapped += lots.length;
        if (lots.length) {
          const { data: receipt, error: wErr } = await supabase.rpc("record_asset_lots", { p_source_slug: "bonhams", p_lots: lots });
          if (wErr) return okJson({ success: false, error: `record_asset_lots failed: ${wErr.message}`, department, page: pageNo, pages_read: pagesRead, receipts }, 500);
          receipts.push({ page: pageNo, pass, ...(receipt as Record<string, unknown>) });
        }
        if (pageNo >= totalPages) break;
        pageNo += 1;
      }
      const sum = (k: string) => receipts.reduce((a, r) => a + (Number(r[k]) || 0), 0);
      // The creation fold follows the landing: the house's first two catalogue lines become the party and its claim
      // (fold_asset_creation_claims, bounded to this run's lots plus a small backlog). Its failure is reported, never swallowed.
      let creation: Record<string, unknown> | null = null;
      if (assetTypeForDepartment(department) === "artwork" && sum("observations_new") > 0) {
        const { data: fold, error: foldErr } = await supabase.rpc("fold_asset_creation_claims", { p_source_slug: "bonhams", p_limit: Math.min(sum("observations_new") + 100, 1000) });
        creation = foldErr ? { error: foldErr.message } : (fold as Record<string, unknown>);
        if (foldErr) console.error(`[bonhams-typesense] creation fold failed: ${foldErr.message}`);
      }
      return okJson({
        success: true, mode: "art_land", department, asset_type: assetTypeForDepartment(department), found, total_pages: totalPages,
        pages_read: pagesRead, last_page: pageNo, pass, mapped, outside_slice: outside,
        assets_new: sum("assets_new"), assets_existing: sum("assets_existing"), observations_new: sum("observations_new"),
        observations_same: sum("observations_same"), observations_superseded: sum("observations_superseded"), refused: sum("refused"), creation, receipts,
      });
    }

    // ─── MODE: stats ────────────────────────────────────────────────────
    // ─── MODE: car_census ───────────────────────────────────────────────
    // The house's own count of its car department, written for the Sources board's denominator (record_market_source_day
    // reads the latest search_index row). Two reads, no lot pages. The department is the sale's, so it also holds some
    // mascots, handbooks and helmets: the count is car-department lots, said so in the notes.
    if (mode === "car_census") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      const all = await searchTypesense("*", 1, 1);
      await new Promise((r) => setTimeout(r, 1000));
      const priced = await searchTypesense("*", 1, 1, "flags.isResultPublished:true && price.hammerPrice:>0");
      if (!(all.found > 0)) return okJson({ success: false, error: "car department count is empty; nothing written" }, 502);
      const { data: src } = await supabase.from("observation_sources").select("id").eq("slug", "bonhams").maybeSingle();
      if (!src?.id) return okJson({ success: false, error: "observation_sources.bonhams missing" }, 500);
      const observedAt = new Date().toISOString();
      const cen = await supabase.from("source_census").insert({
        source_id: src.id, universe_total: all.found, universe_active: null, universe_historical: null,
        census_method: "search_index", census_confidence: 0.9, census_at: observedAt,
        census_url: `${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search (filter ${DEPARTMENT_FILTER})`,
        census_notes: "Bonhams search index: lots of the car department (department.code MOT-CAR), sales from 2003 on. The department is the sale's, so it also holds some mascots, handbooks and helmets. raw_response.priced = lots with a published hammer price.",
        raw_response: { filter: DEPARTMENT_FILTER, priced: priced.found },
      });
      if (cen.error) return okJson({ success: false, error: `census not written: ${cen.error.message}` }, 500);
      return okJson({ success: true, mode: "car_census", total: all.found, priced: priced.found, census_at: observedAt });
    }

    if (mode === "stats") {
      const supabase = createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        projectSecretKey() ?? "",
      );

      // Get Typesense totals
      const allCars = await searchTypesense("*", 1, 1);
      const soldCars = await searchTypesense("*", 1, 1, "price.hammerPrice:>0");

      // Count existing Bonhams imports in our queue
      const { count: queueCount } = await supabase
        .from("import_queue")
        .select("id", { count: "exact", head: true })
        .ilike("listing_url", "%bonhams.com/auction/%");

      // Count existing Bonhams vehicles
      const { count: vehicleCount } = await supabase
        .from("vehicles")
        .select("id", { count: "exact", head: true })
        .or("auction_source.ilike.%bonhams%,discovery_source.ilike.%bonhams%");

      return okJson({
        success: true,
        typesense: {
          total_cars: allCars.found,
          sold_cars: soldCars.found,
          unsold_or_upcoming: allCars.found - soldCars.found,
        },
        our_data: {
          import_queue_bonhams: queueCount ?? 0,
          vehicles_bonhams: vehicleCount ?? 0,
        },
        gap: {
          not_in_queue: (allCars.found) - (queueCount ?? 0),
          coverage_pct: queueCount ? ((queueCount / allCars.found) * 100).toFixed(1) + "%" : "0%",
        },
      });
    }

    // ─── MODE: land ─────────────────────────────────────────────────────
    if (mode === "land") {
      const supabase = createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        projectSecretKey() ?? "",
      );
      // The cursor counts pages of 50 lots. A run asked for 100 reads two consecutive pages of 50 (2 s apart), never one page of 100, so the
      // cursor keeps its meaning and the walk neither skips nor repeats lots.
      const size = 50;
      const pagesPerRun = Math.min(Number(batch_size) || 50, 100) > 50 ? 2 : 1;
      // Newest sale first (2026-10-15): the first walk went oldest-first and landed 2003-2014; the calendar and the deep pass want the newest.
      const SORT = "auctionEndDate.timestamp:desc";

      let pageNo = Number(page) > 1 ? Number(page) : 0;
      let pass = 0;
      // The walk's place is its row in source_walk_cursors (primary-key read). Only a run that starts from the cursor moves it.
      const fromCursor = !pageNo;
      let stored: WalkCursor | null = null;
      let haveRow = false;
      if (fromCursor) {
        const { data: row, error: rowErr } = await supabase.from("source_walk_cursors").select("pass, last_page")
          .eq("source_slug", "bonhams").eq("walk", LAND_WALK).maybeSingle();
        if (!rowErr && row) { stored = row as WalkCursor; haveRow = true; ({ pass, page: pageNo } = startFrom(stored)); }
      }
      if (!pageNo) {
        // No cursor row yet (or it could not be read): derive it once from the landed lots' stamps, as before 2026-11-09.
        // That read scans every Bonhams typesense episode (13.5 s, ~32k blocks a run on 2026-11-09), so it is only a fallback.
        // The cursor is the furthest page of the newest pass (metadata.ts_pass, absent = pass 0), not the latest row written:
        // a stray page-1 landing, or a failed read read as "nothing landed", used to send the walk back to page 1 (10:42Z
        // 2026-10-15: 150 lots per 20 minutes became re-landing pages 1-4). A failed read now stops the run.
        const { data: last, error: curErr } = await supabase
          .from("vehicle_events")
          .select("metadata")
          .eq("source_platform", "bonhams")
          .eq("extraction_source", "bonhams-typesense")
          .eq("metadata->>ts_sort", "desc")
          .not("metadata->>ts_page", "is", null)
          .order("metadata->ts_pass", { ascending: false, nullsFirst: false })
          .order("metadata->ts_page", { ascending: false })
          .limit(1);
        if (curErr) return okJson({ success: false, error: `cursor read failed: ${curErr.message}` }, 503);
        const m = (last?.[0]?.metadata ?? {}) as Record<string, unknown>;
        const lastPage = Number(m.ts_page);
        pass = Number.isFinite(Number(m.ts_pass)) ? Number(m.ts_pass) : 0;
        pageNo = Number.isFinite(lastPage) && lastPage > 0 ? lastPage + 1 : 1;
        if (Number.isFinite(lastPage) && lastPage > 0) stored = { pass, last_page: lastPage };
      }

      const fetchPage = (n: number) => {
        const params = new URLSearchParams({
          q: "*", query_by: "title", per_page: String(size), page: String(n),
          filter_by: DEPARTMENT_FILTER, sort_by: SORT,
        });
        return fetch(`${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search?${params}`, {
          headers: { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" },
        });
      };
      let res = await fetchPage(pageNo);
      if (res.status === 403 || res.status === 429) {
        // Back off: nothing more is asked of Bonhams this run; the next scheduled run tries again.
        return okJson({ success: false, backoff: true, upstream_status: res.status, page: pageNo });
      }
      if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}`, page: pageNo }, 502);
      let data = await res.json() as TypesenseResponse;
      if (!data.hits?.length && pageNo > 1) {
        // Past the last page: wrap to page 1 (a revisit), 2 s after the previous request.
        await new Promise((r) => setTimeout(r, 2000));
        pageNo = 1;
        pass += 1; // a new pass over the index: its cursor outranks every page of the last pass
        res = await fetchPage(pageNo);
        if (res.status === 403 || res.status === 429) return okJson({ success: false, backoff: true, upstream_status: res.status, page: pageNo });
        if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}`, page: pageNo }, 502);
        data = await res.json() as TypesenseResponse;
      }

      const totalPages = Math.max(1, Math.ceil(data.found / size));
      if (!data.hits?.length) {
        return okJson({ success: true, mode: "land", page: pageNo, landed: 0, found: data.found });
      }

      const observedAt = new Date().toISOString();
      const lots = data.hits.filter((h) => h.document?.title && h.document.title.length >= 3).map((h) =>
        lotToExtraction(h.document, { observedAt, pageNo, pass, SORT, sortTag: "desc" }));
      let pagesRead = 1;
      if (pagesPerRun > 1 && data.hits.length === size && pageNo < totalPages) {
        await new Promise((r) => setTimeout(r, 2000));
        const res2 = await fetchPage(pageNo + 1);
        if (res2.status === 403 || res2.status === 429) {
          // Keep the first page; the next run starts at the page after it.
          console.log(`[bonhams-typesense] second page ${pageNo + 1} backed off (${res2.status})`);
        } else if (res2.ok) {
          const data2 = await res2.json() as TypesenseResponse;
          for (const h of data2.hits ?? []) {
            if (h.document?.title && h.document.title.length >= 3) {
              lots.push(lotToExtraction(h.document, { observedAt, pageNo: pageNo + 1, pass, SORT, sortTag: "desc" }));
            }
          }
          pagesRead = 2;
        }
      }

      // Two calls of 50: one 100-lot call hit WORKER_RESOURCE_LIMIT (2026-10-15 01:41Z).
      const landed: Record<string, unknown>[] = [];
      let landOk = true;
      for (let i = 0; i < lots.length; i += 50) {
        const landRes = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/extract-bonhams`, {
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: authorization },
          body: JSON.stringify({ action: "land_lots", lots: lots.slice(i, i + 50), observed_at: observedAt }),
        });
        landOk = landOk && landRes.ok;
        landed.push(await landRes.json().catch(() => ({ error: `HTTP ${landRes.status}` })));
      }

      // Each landed lot keeps its page stamp (metadata.ts_page/ts_pass, set by the lander); the walk's row moves forward
      // once a page has landed something. A failed cursor write is reported and the next run derives or retries.
      let cursorWrite: string | null = null;
      if (fromCursor) {
        const moved = advance(stored, pass, pageNo, pagesRead, landedAnything(landed));
        if (moved) {
          const { error: wErr } = await supabase.from("source_walk_cursors").upsert({
            source_slug: "bonhams", walk: LAND_WALK, pass: moved.pass, last_page: moved.last_page, total_pages: totalPages,
            updated_at: new Date().toISOString(),
          }, { onConflict: "source_slug,walk" });
          cursorWrite = wErr ? `failed: ${wErr.message}` : (haveRow ? "advanced" : "seeded");
        } else cursorWrite = "unchanged";
      }
      return okJson({
        success: landOk, mode: "land", page: pageNo, pass, pages_read: pagesRead, total_pages: totalPages, found: data.found,
        next_page: pageNo + pagesRead > totalPages ? 1 : pageNo + pagesRead, cursor: cursorWrite, lander: landed,
      });
    }

    // ─── MODE: reland ───────────────────────────────────────────────────
    // Land named lots again (up to 50, one search-index request): a repair after a landing resolved or parsed a lot wrongly.
    // The lots are fetched by id and go through the same mapping and land_lots as the walk; the identity guard applies.
    if (mode === "reland") {
      const ids = relandIds(body);
      if (!ids.length) return idsRequired();
      const res = await fetch(`${TYPESENSE_HOST}/search-proxy/collections/${TYPESENSE_COLLECTION}/documents/search?${new URLSearchParams({
        q: "*", query_by: "title", per_page: "50", filter_by: `id:=[${ids.join(",")}]`,
      })}`, { headers: { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" } });
      if (res.status === 403 || res.status === 429) return okJson({ success: false, backoff: true, upstream_status: res.status });
      if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}` }, 502);
      const found = (await res.json() as TypesenseResponse).hits ?? [];
      const observedAt = new Date().toISOString();
      const lots = found.filter((h) => h.document?.title).map((h) => lotToExtraction(h.document, { observedAt }));
      const landRes = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/extract-bonhams`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Authorization: authorization },
        body: JSON.stringify({ action: "land_lots", lots, observed_at: observedAt }),
      });
      return okJson({ success: landRes.ok, mode: "reland", asked: ids.length, found: found.length, lander: await landRes.json().catch(() => ({ error: `HTTP ${landRes.status}` })) });
    }

    // ─── MODE: sale_roster ──────────────────────────────────────────────
    // The house's own roster per car sale, for the coverage gate (mv_sale_event_coverage): the car sales (auctions collection,
    // departments.code MOT-CAR) whose last day falls in [today - since_days, today + until_days], each with every car lot the
    // index holds and its stated result, written by record_sale_event_roster (one sale_events row per sale, the lots on
    // source_targets by sale_event_key bonhams-<auctionId>). One request for the sales, then one per page of 250 lots, 2 s
    // apart. A sale read short of the index's own count writes nothing. Daily: job bonhams-sale-roster.
    //   POST { "mode": "sale_roster", "since_days": 60, "until_days": 120 }
    if (mode === "sale_roster") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      const readAt = new Date().toISOString();
      const since = Math.min(Math.max(Number(body.since_days ?? 60), 0), 800);
      const until = Math.min(Math.max(Number(body.until_days ?? 120), 0), 400);
      const maxSales = Math.min(Math.max(Number(body.max_sales ?? 12), 1), 40);
      const dayOffset = (d: number) => new Date(Date.now() + d * 86400000).toISOString().slice(0, 10);
      const headers = { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" };
      const search = async (collection: string, params: Record<string, string>) => {
        // The house's JSON search API (structured documents, no page): archiveFetch archives pages, not index reads.
        const res = await fetch(`${TYPESENSE_HOST}/search-proxy/collections/${collection}/documents/search?${new URLSearchParams(params)}`, { headers }); // guardrail-allow: raw-fetch
        if (res.status === 403 || res.status === 429) throw Object.assign(new Error(`backoff ${res.status}`), { backoff: res.status });
        if (!res.ok) throw new Error(`Typesense ${collection} HTTP ${res.status}`);
        return await res.json();
      };
      const pause = () => new Promise<void>((r) => setTimeout(r, 2000));
      const report: Record<string, unknown>[] = [];
      try {
        const all: any[] = [];
        for (let pg = 1; pg <= 3; pg++) {
          const a = await search("auctions", { q: "*", query_by: "brand", per_page: "250", page: String(pg), filter_by: "departments.code:=MOT-CAR", sort_by: "dates.end.timestamp:desc" });
          const hits = (a.hits ?? []).map((h: any) => h.document);
          all.push(...hits);
          const oldest = String(hits.at(-1)?.dates?.end?.datetime ?? "").slice(0, 10);
          if (hits.length < 250 || (oldest && oldest < dayOffset(-since))) break;
        }
        const sales = salesInWindow(all, dayOffset(-since), dayOffset(until)).slice(0, maxSales);
        for (const sale of sales) {
          await pause();
          const r = await readSale(search, sale, readAt, pause);
          if (r.refused || !r.event) { report.push({ sale: sale.id, stated: r.stated, read: r.read, refused: r.refused }); continue; }
          // A sale of the motor department with no car lot (automobilia, motorcycles) is not a car sale: no event is written.
          if (r.stated === 0) { report.push({ sale: sale.id, stated: 0, skipped: "no car lots" }); continue; }
          const { data, error } = await supabase.rpc("record_sale_event_roster", {
            p_source_slug: "bonhams", p_method: "bonhams_typesense_live", p_events: [r.event], p_lots: r.lots,
          });
          if (error) throw new Error(`record_sale_event_roster ${r.event.sale_event_key}: ${error.message}`);
          report.push({ sale: r.event.sale_event_key, ends_on: r.event.ends_on, stated: r.stated, read: r.read,
            sold: r.lots.filter((l) => l.roster_result === "sold").length, updated: data?.lots_updated ?? 0, inserted: data?.lots_inserted ?? 0 });
        }
      } catch (e: any) {
        if (e.backoff) return okJson({ success: false, backoff: true, upstream_status: e.backoff, read_at: readAt, sales: report });
        throw e;
      }
      return okJson({ success: true, read_at: readAt, window: [dayOffset(-since), dayOffset(until)], sales: report });
    }

    // ─── MODE: upcoming ─────────────────────────────────────────────────
    // The calendar grain: the lots of Bonhams' car sales that have not ended, read from the search index (0 credits, no lot page).
    // One request to the auctions collection, then one request per page of 250 lots per sale, 2 s apart. New or not-yet-upcoming
    // lots are landed (up to 100 a run, two land_lots calls of 50) with event_status upcoming, ended_at the run day and the keys the
    // calendar contract names; a source_census row (house_roster_facet) states the lots the house lists per sale.
    if (mode === "upcoming") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
      const todayUtc = new Date().toISOString().slice(0, 10);
      const headers = { "X-TYPESENSE-API-KEY": TYPESENSE_API_KEY, "Accept": "application/json" };
      const get = async (collection: string, params: Record<string, string>) => {
        const res = await fetch(`${TYPESENSE_HOST}/search-proxy/collections/${collection}/documents/search?${new URLSearchParams(params)}`, { headers });
        if (res.status === 403 || res.status === 429) throw Object.assign(new Error(`backoff ${res.status}`), { backoff: res.status });
        if (!res.ok) throw new Error(`Typesense ${collection} HTTP ${res.status}`);
        return await res.json();
      };
      let sales: Array<Record<string, any>> = [];
      try {
        const a = await get("auctions", { q: "*", query_by: "brand", per_page: "60", filter_by: "departments.code:=MOT-CAR", sort_by: "dates.end.timestamp:desc" });
        sales = (a.hits ?? []).map((h: any) => h.document).filter((d: any) => !d.flags?.isAuctionEnded && String(d.dates?.end?.datetime ?? "").slice(0, 10) >= todayUtc);
      } catch (e: any) {
        if (e.backoff) return okJson({ success: false, backoff: true, upstream_status: e.backoff });
        throw e;
      }
      const observedAt = new Date().toISOString();
      const rosterBySale: Record<string, number> = {};
      const salesMeta: Record<string, { name: string; starts_on: string | null; ends_on: string | null }> = {};
      const docs: Array<{ doc: BonhamsDoc; sale: LandContext["sale"] }> = [];
      for (const sale of sales) {
        await sleep(2000);
        const saleKey = `bonhams-${sale.id}`;
        const endsOn = String(sale.dates?.end?.datetime ?? "").slice(0, 10) || null;
        const startsOn = (sale.dates?.start?.[0]?.date?.datetime ?? sale.dates?.start?.datetime ?? sale.hammerTime?.datetime ?? "")?.slice(0, 10) || endsOn;
        const days: string[] = [];
        for (let t = Date.parse(`${startsOn}T00:00:00Z`); startsOn && endsOn && t <= Date.parse(`${endsOn}T00:00:00Z`) && days.length < 14; t += 86400000) days.push(new Date(t).toISOString().slice(0, 10));
        const ctx = { title: String(sale.auctionTitle ?? sale.auctionHeading ?? saleKey), starts_on: startsOn, ends_on: endsOn, days, location: sale.country?.name ?? sale.region?.name ?? null };
        salesMeta[saleKey] = { name: ctx.title, starts_on: startsOn, ends_on: endsOn };
        let n = 0;
        for (let pg = 1; pg <= 6; pg++) {
          if (pg > 1) await sleep(2000);
          let r: any;
          try {
            r = await get("lots", { q: "*", query_by: "title", per_page: "250", page: String(pg), filter_by: `auctionId:=${sale.id} && department.code:=MOT-CAR` });
          } catch (e: any) {
            if (e.backoff) return okJson({ success: false, backoff: true, upstream_status: e.backoff });
            throw e;
          }
          for (const h of r.hits ?? []) { docs.push({ doc: h.document, sale: ctx }); n++; }
          if ((r.hits ?? []).length < 250) break;
        }
        rosterBySale[saleKey] = n;
      }

      // Lots not yet landed as upcoming (new, or landed earlier by the walk as something else).
      const landed = new Set<string>();
      for (let i = 0; i < docs.length; i += 100) {
        const ids = docs.slice(i, i + 100).map((d) => d.doc.id);
        const { data: have } = await supabase.from("vehicle_events").select("source_listing_id").eq("source_platform", "bonhams").eq("event_status", "upcoming").in("source_listing_id", ids);
        for (const r of have ?? []) landed.add(String(r.source_listing_id));
      }
      // force_ids: lots to land again although they read as landed (a repair after a mis-resolved landing).
      const force = new Set<string>(Array.isArray(body.force_ids) ? body.force_ids.map(String) : []);
      const todo = docs.filter((d) => (!landed.has(d.doc.id) || force.has(d.doc.id)) && d.doc.title && d.doc.title.length >= 3).slice(0, 100);
      const lots = todo.map((d) => lotToExtraction(d.doc, { observedAt, sale: d.sale }));
      const reports: Record<string, unknown>[] = [];
      for (let i = 0; i < lots.length; i += 50) {
        const landRes = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/extract-bonhams`, {
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: authorization },
          body: JSON.stringify({ action: "land_lots", lots: lots.slice(i, i + 50), observed_at: observedAt }),
        });
        reports.push(await landRes.json().catch(() => ({ error: `HTTP ${landRes.status}` })));
      }

      // The roster the house lists per sale: lots found in the index for the car department, per sale_key.
      let censusWritten = false;
      if (Object.keys(rosterBySale).length) {
        const { data: src } = await supabase.from("observation_sources").select("id").eq("slug", "bonhams").maybeSingle();
        if (src?.id) {
          const total = Object.values(rosterBySale).reduce((a, b) => a + b, 0);
          const cen = await supabase.from("source_census").insert({
            source_id: src.id, universe_total: total, universe_active: total, census_method: "house_roster_facet", census_confidence: 0.9,
            census_at: observedAt, census_url: `${TYPESENSE_HOST}/search-proxy/collections/lots/documents/search`,
            census_notes: "Bonhams search index: car-department lots (department.code MOT-CAR) of sales not yet ended, per sale; by_category keys are the events' metadata.sale_key (bonhams-<auctionId>).",
            by_category: rosterBySale, raw_response: { sales: salesMeta },
          });
          censusWritten = !cen.error;
          if (cen.error) console.warn(`[bonhams-typesense] census not written: ${cen.error.message}`);
        }
      }
      return okJson({ success: true, mode: "upcoming", sales: Object.keys(rosterBySale).length, roster: rosterBySale, read: docs.length, already_upcoming: landed.size, landing: lots.length, lander: reports, census_written: censusWritten });
    }

    // ─── MODE: settle ───────────────────────────────────────────────────
    // Settle lots still read `upcoming` 36 h after their sale: bonhams_settle_due_sales() names the next sales after the
    // cursor (source_walk_cursors walk settle_ended, last_page = the last sale id read) with their lot ids; each sale's lots
    // are read by id from the search index (one request per 100 ids, 2 s apart) and landed through land_lots like the walk.
    // The cursor moves past every sale read, also when the index no longer holds its lots (sale 33078's lots left the index
    // after the sale), so an absent lot never blocks the ones behind it; past the last sale it wraps to 0.
    //   POST { "mode": "settle", "sales": 4 }
    if (mode === "settle") {
      const supabase = createClient(Deno.env.get("SUPABASE_URL") ?? "", projectSecretKey() ?? "");
      const SETTLE_WALK = "settle_ended";
      const nSales = Math.min(Math.max(Math.floor(Number(body.sales)) || 4, 1), 10);
      const { data: cur, error: curErr } = await supabase.from("source_walk_cursors").select("pass, last_page")
        .eq("source_slug", "bonhams").eq("walk", SETTLE_WALK).maybeSingle();
      if (curErr) return okJson({ success: false, error: `cursor read failed: ${curErr.message}` }, 503);
      let after = Number(cur?.last_page) || 0;
      let pass = Number(cur?.pass) || 0;
      let { data: due, error: dueErr } = await supabase.rpc("bonhams_settle_due_sales", { p_after: after, p_limit: nSales });
      if (dueErr) return okJson({ success: false, error: `due read failed: ${dueErr.message}` }, 503);
      if (!due?.length && after > 1) {
        after = 0; pass += 1;
        ({ data: due, error: dueErr } = await supabase.rpc("bonhams_settle_due_sales", { p_after: 0, p_limit: nSales }));
        if (dueErr) return okJson({ success: false, error: `due read failed: ${dueErr.message}` }, 503);
      }
      const sales = (due ?? []) as Array<{ sale_id: number; lot_ids: string[] }>;
      const observedAt = new Date().toISOString();
      const out = { sales: sales.length, asked: 0, found: 0, absent: 0, outcomes: {} as Record<string, number>, absent_sample: [] as string[] };
      const lots: Record<string, unknown>[] = [];
      let lastSale = after;
      let requests = 0;
      for (const sale of sales) {
        const ids = (sale.lot_ids ?? []).map(String).filter((x) => /^[0-9]+-[0-9A-Za-z]+$/.test(x));
        out.asked += ids.length;
        const seen = new Set<string>();
        for (let i = 0; i < ids.length; i += 100) {
          if (requests++ > 0) await new Promise((r) => setTimeout(r, 2000));
          const res = await typesenseSearch({ q: "*", query_by: "title", per_page: "250", filter_by: `id:=[${ids.slice(i, i + 100).join(",")}]` });
          if (res.status === 403 || res.status === 429) {
            return okJson({ success: false, backoff: true, upstream_status: res.status, cursor_unchanged: lastSale === after, ...out });
          }
          if (!res.ok) return okJson({ success: false, error: `Typesense HTTP ${res.status}`, sale: sale.sale_id, ...out }, 502);
          for (const h of ((await res.json()) as TypesenseResponse).hits ?? []) {
            if (!h.document?.id || !h.document.title || h.document.title.length < 3) continue;
            seen.add(String(h.document.id));
            const lot = lotToExtraction(h.document, { observedAt });
            const k = String(lot.auction_status ?? "ended_no_result");
            out.outcomes[k] = (out.outcomes[k] ?? 0) + 1;
            lots.push(lot);
          }
        }
        out.found += seen.size;
        for (const id of ids) if (!seen.has(id)) { out.absent++; if (out.absent_sample.length < 10) out.absent_sample.push(id); }
        lastSale = Number(sale.sale_id);
      }
      const lander: Record<string, unknown>[] = [];
      for (let i = 0; i < lots.length; i += 50) {
        const landRes = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/extract-bonhams`, { // guardrail-allow: raw-fetch (own lander, not a page)
          method: "POST",
          headers: { "Content-Type": "application/json", Authorization: authorization },
          body: JSON.stringify({ action: "land_lots", lots: lots.slice(i, i + 50), observed_at: observedAt }),
        });
        lander.push(await landRes.json().catch(() => ({ error: `HTTP ${landRes.status}` })));
      }
      let cursorWrite = "unchanged";
      if (sales.length || (cur && after !== Number(cur.last_page))) {
        const { error: wErr } = await supabase.from("source_walk_cursors").upsert({
          // last_page >= 1 by the table's check: 1 stands for the start (sale ids are 5-digit).
          source_slug: "bonhams", walk: SETTLE_WALK, pass, last_page: Math.max(lastSale, 1), total_pages: null, updated_at: new Date().toISOString(),
        }, { onConflict: "source_slug,walk" });
        cursorWrite = wErr ? `failed: ${wErr.message}` : "moved";
      }
      return okJson({ success: true, mode: "settle", after, cursor: lastSale, pass, cursor_write: cursorWrite, ...out, lander });
    }

    // ─── MODE: search ───────────────────────────────────────────────────
    if (mode === "search") {
      const data = await searchTypesense(query, startPage, perPage, filter || undefined);

      const mapped = data.hits.map((h) => mapDocument(h.document));

      return okJson({
        success: true,
        mode: "search",
        query,
        page: startPage,
        per_page: perPage,
        found: data.found,
        returned: mapped.length,
        search_time_ms: data.search_time_ms,
        results: mapped.map((m) => ({
          listing_url: m.listing_url,
          title: m.listing_title,
          year: m.listing_year,
          make: m.listing_make,
          model: m.listing_model,
          price: m.listing_price,
          thumbnail: m.thumbnail_url,
          chassis: (m.raw_data as Record<string, unknown>).chassis || null,
          is_sold: (m.raw_data as Record<string, unknown>).is_sold || false,
          hammer_price: (m.raw_data as Record<string, unknown>).hammer_price || null,
          currency: (m.raw_data as Record<string, unknown>).currency || null,
          country: (m.raw_data as Record<string, unknown>).country || null,
          sale_date: (m.raw_data as Record<string, unknown>).sale_date || null,
        })),
      });
    }

    // ─── MODE: ingest ───────────────────────────────────────────────────
    if (mode === "ingest") {
      const supabase = createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        projectSecretKey() ?? "",
      );

      const stats = {
        pages_fetched: 0,
        total_found: 0,
        total_fetched: 0,
        upserted: 0,
        skipped_no_title: 0,
        errors: [] as string[],
      };

      let currentPage = startPage;
      const maxPagesLimit = Number(max_pages) || 0;
      const startTime = Date.now();
      const TIMEOUT_MS = 55_000; // 55s safety margin (Supabase edge functions timeout at 60s)

      // Paginate through results
      while (true) {
        // Check timeout
        if (Date.now() - startTime > TIMEOUT_MS) {
          stats.errors.push(`Timeout after ${stats.pages_fetched} pages — resume from page ${currentPage}`);
          break;
        }

        // Check page limit
        if (maxPagesLimit > 0 && stats.pages_fetched >= maxPagesLimit) {
          break;
        }

        console.log(`[bonhams-typesense] Fetching page ${currentPage} (batch_size=${perPage})`);

        let data: TypesenseResponse;
        try {
          data = await searchTypesense(query, currentPage, perPage, filter || undefined);
        } catch (err: unknown) {
          const msg = err instanceof Error ? err.message : String(err);
          stats.errors.push(`Page ${currentPage}: ${msg}`);
          break;
        }

        if (stats.pages_fetched === 0) {
          stats.total_found = data.found;
        }

        if (!data.hits || data.hits.length === 0) {
          break; // No more results
        }

        stats.pages_fetched++;
        stats.total_fetched += data.hits.length;

        // Map and filter
        const rows: MappedVehicle[] = [];
        for (const hit of data.hits) {
          const doc = hit.document;
          // Skip docs with empty/useless titles
          if (!doc.title || doc.title.length < 3) {
            stats.skipped_no_title++;
            continue;
          }
          rows.push(mapDocument(doc));
        }

        if (rows.length > 0 && !dry_run) {
          // Upsert to import_queue in batches of 50 (avoid payload too large)
          for (let i = 0; i < rows.length; i += 50) {
            const batch = rows.slice(i, i + 50);
            const { error } = await supabase
              .from("import_queue")
              .upsert(batch, {
                onConflict: "listing_url",
                ignoreDuplicates: false, // Update existing with fresh data
              });
            if (error) {
              stats.errors.push(`Upsert batch at page ${currentPage}: ${error.message}`);
              console.error(`[bonhams-typesense] Upsert error:`, error.message);
            } else {
              stats.upserted += batch.length;
            }
          }
        } else if (dry_run) {
          stats.upserted += rows.length; // count what would be upserted
        }

        // If we got fewer results than requested, we've hit the end
        if (data.hits.length < perPage) {
          break;
        }

        currentPage++;
      }

      const elapsed = ((Date.now() - startTime) / 1000).toFixed(1);

      return okJson({
        success: true,
        mode: "ingest",
        dry_run,
        query,
        filter: filter || null,
        stats: {
          ...stats,
          elapsed_seconds: elapsed,
          resume_page: currentPage + 1,
        },
        next: stats.total_fetched < stats.total_found
          ? {
              message: `More results available. Resume with page=${currentPage + 1}`,
              remaining: stats.total_found - (startPage - 1) * perPage - stats.total_fetched,
            }
          : null,
      });
    }

    // ─── MODE: archive ──────────────────────────────────────────────────
    // Typesense for URL discovery → archiveFetch (Firecrawl) for raw page archival.
    // "Fetch once, extract forever." Stores raw HTML/markdown in listing_page_snapshots.
    if (mode === "archive") {
      const supabase = createClient(
        Deno.env.get("SUPABASE_URL") ?? "",
        projectSecretKey() ?? "",
      );

      const stats = {
        pages_fetched: 0,
        urls_discovered: 0,
        archived: 0,
        already_cached: 0,
        archive_errors: 0,
        errors: [] as string[],
      };

      const startTime = Date.now();
      const TIMEOUT_MS = 50_000; // 50s — leave room for final archiveFetch calls

      // Phase 1: Get URLs from Typesense (free, fast)
      let currentPage = startPage;
      const maxPagesLimit = Number(max_pages) || 2; // default 2 pages for archive
      const urls: Array<{ url: string; title: string }> = [];

      while (urls.length < perPage * maxPagesLimit) {
        if (Date.now() - startTime > TIMEOUT_MS / 2) break; // save half the time for archiving
        if (maxPagesLimit > 0 && stats.pages_fetched >= maxPagesLimit) break;

        let data: TypesenseResponse;
        try {
          data = await searchTypesense(query, currentPage, perPage, filter || undefined);
        } catch (err: unknown) {
          const msg = err instanceof Error ? err.message : String(err);
          stats.errors.push(`Typesense page ${currentPage}: ${msg}`);
          break;
        }

        stats.pages_fetched++;
        if (!data.hits || data.hits.length === 0) break;

        for (const hit of data.hits) {
          const doc = hit.document;
          if (!doc.title || doc.title.length < 3) continue;
          urls.push({ url: buildLotUrl(doc), title: doc.title });
        }

        if (data.hits.length < perPage) break;
        currentPage++;
      }

      stats.urls_discovered = urls.length;

      // Phase 2: Check which URLs are already archived
      const urlList = urls.map((u) => u.url);
      const { data: existing } = await supabase
        .from("listing_page_snapshots")
        .select("listing_url")
        .in("listing_url", urlList.slice(0, 500)) // Supabase IN limit
        .eq("success", true);

      const alreadyArchived = new Set((existing ?? []).map((r: any) => r.listing_url));
      const toArchive = urls.filter((u) => !alreadyArchived.has(u.url));
      stats.already_cached = urls.length - toArchive.length;

      // Phase 3: archiveFetch each unarchived URL (Firecrawl for Bonhams SPA)
      for (const item of toArchive) {
        if (Date.now() - startTime > TIMEOUT_MS) {
          stats.errors.push(`Timeout after archiving ${stats.archived} pages`);
          break;
        }

        try {
          const result = await archiveFetch(item.url, {
            platform: "bonhams",
            useFirecrawl: true,
            includeMarkdown: true,
            waitForJs: 5000,
            maxAgeSec: 86400 * 30, // 30 day cache — Bonhams lots don't change often
            callerName: "extract-bonhams-typesense",
            metadata: { title: item.title, source: "typesense-discovery" },
          });

          if (result.cached) {
            stats.already_cached++;
          } else if (result.html && result.html.length > 1000) {
            stats.archived++;
          } else {
            stats.archive_errors++;
            stats.errors.push(`${item.url}: empty or garbage HTML (${result.html?.length ?? 0} bytes)`);
          }
        } catch (err: unknown) {
          stats.archive_errors++;
          const msg = err instanceof Error ? err.message : String(err);
          stats.errors.push(`${item.url}: ${msg}`);
        }
      }

      const elapsed = ((Date.now() - startTime) / 1000).toFixed(1);

      return okJson({
        success: true,
        mode: "archive",
        query,
        filter: filter || null,
        stats: {
          ...stats,
          elapsed_seconds: elapsed,
          resume_page: currentPage + 1,
        },
        next: toArchive.length > stats.archived
          ? { message: `More URLs to archive. Resume with page=${currentPage + 1}` }
          : null,
      });
    }

    return unknownMode(mode);

  } catch (err: unknown) {
    const message = err instanceof Error ? err.message : "Unknown error";
    console.error("[bonhams-typesense] Fatal error:", message);
    return okJson({ success: false, error: message }, 500);
  }
}
