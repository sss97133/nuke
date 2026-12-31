import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { corsHeaders } from "../_shared/cors.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { admitCards } from "./admission.ts";
import { fetchActivitySegment, parseActivityRequest } from "./activity.ts";

/**
 * feed-query — Server-side feed endpoint.
 *
 * Queries the `vehicle_valuation_feed` materialized view with server-side
 * filtering, keyset pagination, and denormalized thumbnails + descriptions.
 *
 * Performance notes (2026-04-01 rewrite):
 * - Non-auto make exclusion baked into MV WHERE clause (was runtime query)
 * - primary_image_url + thumbnail variants denormalized into MV (was 3 enrichment passes)
 * - description_snippet denormalized into MV (was separate vehicles query)
 * - portfolio_stats cached module-level with 5-min TTL
 * - Public vehicle and cover admission runs in batches before pagination
 */

// ---------------------------------------------------------------------------
// Module-level caches (survives warm invocations)
// ---------------------------------------------------------------------------
const CACHE_TTL = 5 * 60 * 1000; // 5 min

let cachedDealerIds: string[] | null = null;
let cachedDealerIdsAt = 0;

async function getDealerOrgIds(supabaseClient: any): Promise<string[]> {
  if (cachedDealerIds && Date.now() - cachedDealerIdsAt < CACHE_TTL) {
    return cachedDealerIds;
  }
  const { data } = await supabaseClient
    .from("organizations")
    .select("id")
    .eq("business_type", "dealer");
  const ids: string[] = (data ?? []).map((o: { id: string }) => o.id);
  cachedDealerIds = ids;
  cachedDealerIdsAt = Date.now();
  return ids;
}

let cachedPortfolioStats: any = null;
let cachedPortfolioStatsAt = 0;

async function getPortfolioStats(supabaseClient: any): Promise<any> {
  if (cachedPortfolioStats && Date.now() - cachedPortfolioStatsAt < CACHE_TTL) {
    return cachedPortfolioStats;
  }
  const { data: cacheRow } = await supabaseClient
    .from("portfolio_stats_cache")
    .select("*")
    .order("updated_at", { ascending: false })
    .limit(1)
    .single();

  if (cacheRow) {
    cachedPortfolioStats = {
      total_vehicles: cacheRow.total_vehicles ?? 0,
      total_value: cacheRow.total_value ?? 0,
      for_sale_count: cacheRow.for_sale_count ?? 0,
      active_auctions: cacheRow.active_auctions ?? 0,
      avg_price: cacheRow.avg_value || (cacheRow.total_vehicles > 0 ? Math.round(cacheRow.total_value / cacheRow.total_vehicles) : 0),
      vehicles_added_today: cacheRow.vehicles_added_today ?? 0,
      sales_count_today: cacheRow.sales_count_today ?? 0,
      sales_volume_today: cacheRow.sales_volume_today ?? 0,
      // When each figure was last computed: counts by refresh_feed_rollups (an estimate), value and for-sale by the old job.
      total_is_estimate: cacheRow.total_is_estimate === true,
      total_as_of: cacheRow.total_as_of ?? null,
      counts_updated_at: cacheRow.counts_updated_at ?? null,
      value_updated_at: cacheRow.value_updated_at ?? cacheRow.updated_at ?? null,
      for_sale_updated_at: cacheRow.for_sale_updated_at ?? null,
      for_sale_definition: cacheRow.for_sale_definition ?? null,
    };
  } else {
    cachedPortfolioStats = {
      total_vehicles: 0, total_value: 0, for_sale_count: 0,
      active_auctions: 0, avg_price: 0, vehicles_added_today: 0,
      sales_count_today: 0, sales_volume_today: 0,
    };
  }
  // LIVE: counted where the live sync keeps auctions (sale_status 'auction_live', end still ahead) on
  // idx_vehicles_auction_live. The cached figure came from vehicle_listings, which the sync no longer
  // mirrors into (it showed 3 while ~1,300 were live).
  const { count: liveCount } = await supabaseClient
    .from("vehicles")
    .select("id", { count: "exact", head: true })
    .eq("sale_status", "auction_live")
    .gt("auction_end_date", new Date().toISOString());
  if (typeof liveCount === "number") cachedPortfolioStats.active_auctions = liveCount;
  cachedPortfolioStatsAt = Date.now();
  return cachedPortfolioStats;
}

// Warm-up flag
let connectionWarmed = false;

function json(data: unknown, status = 200, extraHeaders: Record<string, string> = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json", ...extraHeaders },
  });
}

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

interface FeedRequest {
  segment?: string;
  item_types?: string[];
  segment_id?: string;
  q?: string;
  year_min?: number;
  year_max?: number;
  makes?: string[];
  models?: string[];
  body_styles?: string[];
  price_min?: number;
  price_max?: number;
  is_4x4?: boolean;
  for_sale?: boolean;
  sold_only?: boolean;
  hide_sold?: boolean;
  has_images?: boolean;
  excluded_sources?: string[];
  included_sources?: string[];
  added_today?: boolean;
  sort?: string;
  direction?: "asc" | "desc";
  cursor?: string;
  limit?: number;
  zip?: string;
  radius_miles?: number;
  user_state?: string;
  include_non_auto?: boolean;
  include_no_photos?: boolean;
  include_dealers?: boolean;
  min_price?: number;
}

/** A Postgres timestamp string as microseconds since the epoch (Date.parse keeps only milliseconds). */
function tsMicros(ts: string): number {
  const ms = Date.parse(ts);
  if (Number.isNaN(ms)) return 0;
  const frac = /T[\d:]+\.(\d+)/.exec(ts)?.[1] ?? "";
  return ms * 1000 + Number((frac + "000000").slice(3, 6));
}

// Valid sort fields mapped to MV columns
const SORT_MAP: Record<string, { column: string; defaultDir: "asc" | "desc"; view?: string }> = {
  // event_at = COALESCE(sale_date, auction_end_at, created_at): the market event, not when the row reached
  // Nuke (the BaT lot loader creates historical lots with created_at = now). Migration 20260927220000.
  newest:     { column: "event_at",    defaultDir: "desc" },
  oldest:     { column: "event_at",    defaultDir: "asc" },
  updated:    { column: "updated_at",  defaultDir: "desc" },
  deal_score: { column: "deal_score",  defaultDir: "desc" },
  heat_score: { column: "heat_score",  defaultDir: "desc" },
  price_high: { column: "display_price", defaultDir: "desc" },
  price_low:  { column: "display_price", defaultDir: "asc" },
  year:       { column: "year",        defaultDir: "desc" },
  make:       { column: "make",        defaultDir: "asc" },
  mileage:    { column: "mileage",     defaultDir: "asc" },
  feed_rank:  { column: "feed_rank_score", defaultDir: "desc" },
  find_score: { column: "find_score",  defaultDir: "desc", view: "vehicle_valuation_feed_with_finds" },
};

// ---------------------------------------------------------------------------
// Main handler
// ---------------------------------------------------------------------------

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabase = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      projectSecretKey() ?? "",
    );

    // Warm up DB connection pool on cold start
    if (!connectionWarmed) {
      await supabase.from("portfolio_stats_cache").select("updated_at").limit(1);
      connectionWarmed = true;
    }

    const body: FeedRequest =
      req.method === "POST" ? await req.json().catch(() => ({})) : {};

    // ----- Activity segment (feed consolidation step 2) -----
    // { segment: "activity" } pages feed_event_items (step 1's view over
    // vehicle_events) in the same response shape. The vehicle-grain path below
    // is untouched when segment is absent; an unknown segment is a 400, never
    // a silent fall-through to the vehicle feed.
    if (body.segment !== undefined) {
      if (body.segment !== "activity") {
        return json({ error: `Unknown segment: ${body.segment}` }, 400);
      }
      const parsed = parseActivityRequest(body);
      if ("error" in parsed) return json({ error: parsed.error }, 400);
      const result = await fetchActivitySegment(supabase, parsed.request);
      if ("error" in result) {
        const isTimeout = result.error.message?.includes("timeout") ||
          result.error.message?.includes("canceling statement") ||
          result.error.code === "57014";
        if (isTimeout) {
          console.warn("[feed-query] Activity query timed out; scope preserved");
          return json({ error: "The selected records could not be read in time. Try again; the requested scope has not been changed." }, 503);
        }
        console.error("[feed-query] Activity query error:", result.error);
        return json({ error: result.error.message }, 500);
      }
      let stats;
      try {
        stats = await getPortfolioStats(supabase);
      } catch {
        stats = {
          total_vehicles: result.items.length, total_value: 0, for_sale_count: 0,
          active_auctions: 0, avg_price: 0, vehicles_added_today: 0,
          sales_count_today: 0, sales_volume_today: 0,
        };
      }
      const isFiltered = !!(body.cursor || body.item_types?.length ||
        body.included_sources?.length || body.excluded_sources?.length);
      return json({
        items: result.items,
        next_cursor: result.next_cursor,
        total_estimate: stats.total_vehicles,
        stats,
        segment: "activity",
      }, 200, { "Cache-Control": isFiltered ? "private, max-age=30" : "public, max-age=60, s-maxage=300" });
    }

    const limit = Math.min(Math.max(body.limit ?? 50, 1), 200);
    // The model estimate and the deal labels computed from it are given only while pricing_config says so.
    const { data: shown } = await supabase.rpc("estimate_shown");
    const estimateShown = shown === true;
    const askedSort = body.sort && SORT_MAP[body.sort] ? body.sort : "feed_rank";
    const withheldSort = !estimateShown && askedSort === "deal_score";
    const sortKey = withheldSort ? "feed_rank" : askedSort;
    const sortDef = SORT_MAP[sortKey];
    const direction = !withheldSort && (body.direction === "asc" || body.direction === "desc")
      ? body.direction
      : sortDef.defaultDir;
    const ascending = direction === "asc";

    // ----- Build query on MV (all data pre-joined) -----
    const feedView = sortDef.view ?? "vehicle_valuation_feed";
    const extraCols = sortKey === "find_score"
      ? ", find_score, find_signal_breakdown, find_model_total, find_red_flag_count, find_mod_count, find_cross_platform_count, find_condition_grade"
      : "";
    const isSearching = !!(body.q && body.q.trim());
    const showDealers = body.include_dealers === true || isSearching;
    const dealerIds = showDealers ? [] : await getDealerOrgIds(supabase);

    // Definition membership remains in force when a visitor narrows or resets
    // the feed. Keyword membership is OR within the definition, AND with user filters.
    let segment: { year_min: number | null; year_max: number | null; makes: string[] | null; model_keywords: string[] | null } | null = null;
    if (body.segment_id) {
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(body.segment_id)) {
        return json({ error: "Invalid segment id" }, 400);
      }
      const { data, error: segmentError } = await supabase
        .from("market_segments_index")
        .select("year_min, year_max, makes, model_keywords")
        .eq("segment_id", body.segment_id).maybeSingle();
      if (segmentError) return json({ error: "Segment definition unavailable" }, 503);
      if (!data) return json({ error: "Segment not found" }, 404);
      segment = data;
    }

    // Every filter, no order, cursor or limit: "newest" runs it twice (see below), every other sort once.
    const buildBase = () => {
    let query = supabase
      .from(feedView)
      .select(`
        vehicle_id,
        year, make, model, series, trim,
        transmission, drivetrain, body_style, canonical_body_style,
        mileage, vin,
        is_for_sale, sale_status, sale_date,
        created_at, updated_at, auction_end_at, event_at,
        discovery_url, discovery_source, profile_origin, origin_organization_id,
        city, state, listing_location,
        canonical_vehicle_type, has_photos,
        primary_image_url, thumbnail_url, medium_url, full_image_url,
        description_snippet,
        display_price, price_source, is_sold,
        asking_price, sale_price, current_value,
        nuke_estimate, nuke_estimate_low, nuke_estimate_high, nuke_estimate_confidence,
        price_tier,
        deal_score, deal_score_label,
        heat_score, heat_score_label,
        is_record_price, segment_record_price,
        feed_rank_score
        ${extraCols}
      `);

    // ----- QUALITY GATES -----

    // Vehicle type filter (non-auto makes already excluded in MV WHERE clause)
    if (body.include_non_auto !== true) {
      query = query.or(
        "canonical_vehicle_type.in.(CAR,TRUCK,SUV,VAN,MINIVAN)," +
        "canonical_vehicle_type.is.null"
      );
    }

    // Dealer exclusion (runtime — dealer list changes frequently) drops dealer rows from what each page fetched
    // (see page()), not in SQL. PostgREST's not.in becomes NOT origin_organization_id = ANY(<156 ids>), which the
    // planner estimated at 1 row of 805,000, so each "newest" stream seq-scanned the whole view: 54,364 buffers
    // (425 MB) per stream per call, 5.4 s mean, 44 GB of reads 2026-12-02 20:05Z to 2026-12-03 07:40Z. Without it
    // the same reads walk idx_vvf_event_at / idx_vvf_created. A row with no origin organization is not a dealer row:
    // NOT ... = ANY dropped those 170,553 rows (21% of the view) only through SQL NULL semantics, so they are shown.

    // A card needs a photo or a price. Rows with neither are left out whatever their origin (2026-12-03: 50,230 of
    // the no-organization rows and 32,211 of the rest). A 50-row spread sample of no-organization rows read as anon
    // was all public, undeleted listing_kind 'vehicle', and 18 of 50 had neither a photo nor a price.
    query = query.or("has_photos.eq.true,primary_image_url.not.is.null,display_price.not.is.null");

    // Quality floor
    const qualityMinPrice = body.min_price ?? 500;
    if (qualityMinPrice > 0 && body.price_min === undefined) {
      query = query.or(`display_price.gte.${qualityMinPrice},display_price.is.null`);
    }

    // ----- User Filters -----

    if (segment) {
      if (segment.year_min != null) query = query.gte("year", segment.year_min);
      if (segment.year_max != null) query = query.lte("year", segment.year_max);
      const safe = (value: string) => value.replace(/[%_"\\]/g, "");
      if (segment.makes?.length) query = query.or(segment.makes.map((make: string) => `make.ilike."${safe(make)}"`).join(","));
      if (segment.model_keywords?.length) query = query.or(segment.model_keywords.map((model: string) => `model.ilike."%${safe(model)}%"`).join(","));
    }

    if (typeof body.year_min === "number" && Number.isFinite(body.year_min)) {
      query = query.gte("year", body.year_min);
    }
    if (typeof body.year_max === "number" && Number.isFinite(body.year_max)) {
      query = query.lte("year", body.year_max);
    }

    if (body.makes && body.makes.length > 0 && body.makes.length <= 20) {
      const toTitle = (s: string) =>
        s.toLowerCase().replace(/(^|[\s-])\w/g, (c) => c.toUpperCase());
      const variants = body.makes.flatMap((m) => {
        const safe = m.replace(/[%_'"\\]/g, "");
        const upper = safe.toUpperCase();
        const title = toTitle(safe);
        return upper === title ? [upper] : [upper, title];
      });
      query = query.in("make", [...new Set(variants)]);
    }

    if (body.models && body.models.length > 0 && body.models.length <= 50) {
      const modelFilters = body.models
        .map((m) => `model.ilike.%${m.replace(/[%_]/g, "")}%`)
        .join(",");
      query = query.or(modelFilters);
    }

    if (body.body_styles && body.body_styles.length > 0) {
      query = query.in("canonical_body_style", body.body_styles);
    }

    if (typeof body.price_min === "number" && Number.isFinite(body.price_min)) {
      query = query.gte("display_price", body.price_min);
    }
    if (typeof body.price_max === "number" && Number.isFinite(body.price_max)) {
      query = query.lte("display_price", body.price_max);
    }

    if (body.is_4x4 === true) {
      query = query.or(
        "drivetrain.ilike.%4wd%,drivetrain.ilike.%4x4%,drivetrain.ilike.%awd%",
      );
    }

    if (body.for_sale === true) {
      query = query.eq("is_for_sale", true);
    }

    if (body.sold_only === true) {
      query = query.eq("is_sold", true);
    }

    if (body.hide_sold === true) {
      query = query.or("is_sold.is.null,is_sold.eq.false");
    }

    // A card shows primary_image_url. Live BaT lots carry the listing's cover image there without
    // has_photos (no vehicle_images rows yet), and has_photos alone hid 1,168 of 1,169 live auctions.
    if (body.has_images !== false) {
      query = query.or("has_photos.eq.true,primary_image_url.not.is.null");
    }

    // newest/oldest: an end date more than 14 days out is a bad string, not a live auction (BaT runs
    // 7 days); keep such rows out of the date sorts so they don't sit on top of "newest".
    if (sortKey === "newest" || sortKey === "oldest") {
      query = query.lte("event_at", new Date(Date.now() + 14 * 24 * 60 * 60 * 1000).toISOString());
    }

    if (body.added_today === true) {
      const yesterday = new Date(Date.now() - 24 * 60 * 60 * 1000).toISOString();
      query = query.gte("created_at", yesterday);
    }

    // discovery_source values are matched exactly (in / not.in), never with LIKE, so "_" is a literal:
    // stripping it turned facebook_marketplace into facebookmarketplace and matched nothing. Keep only
    // characters real source keys use; each value is double-quoted inside the PostgREST list.
    const sourceKey = (s: string) => s.replace(/[^A-Za-z0-9 ._&-]/g, "").trim();
    const sourceList = (xs: string[]) => xs.map((x) => `"${x}"`).join(",");

    if (body.excluded_sources && body.excluded_sources.length > 0) {
      const excluded = body.excluded_sources
        .map(sourceKey)
        .filter(Boolean)
        .map((s) => (s === "dealer_sites" ? "dealer_site" : s === "dealer_listings" ? "dealer_listing" : s));
      if (excluded.length > 0) {
        // neq drops NULL discovery_source rows; hiding one source must not hide unsourced rows.
        query = query.or(`discovery_source.is.null,discovery_source.not.in.(${sourceList(excluded)})`);
      }
    }

    if (body.included_sources && body.included_sources.length > 0) {
      const safeSources = body.included_sources.map(sourceKey).filter(Boolean);
      if (safeSources.length > 0) {
        query = query.in("discovery_source", safeSources);
      }
    }

    // ----- Full-text search -----
    if (body.q && body.q.trim()) {
      const terms = body.q.trim().split(/\s+/).filter(Boolean);
      for (const term of terms) {
        const safe = term.replace(/[%_'"\\]/g, "");
        if (!safe) continue;
        query = query.or(
          `make.ilike.%${safe}%,model.ilike.%${safe}%,series.ilike.%${safe}%,vin.ilike.%${safe}%`,
        );
      }
    }

    return query;
    };

    // ----- Keyset pagination -----
    const [cursorVal, cursorId] = (body.cursor ?? "").split("::");
    // deno-lint-ignore no-explicit-any
    // Look ahead one admitted row per stream. At the refill budget, stop
    // both streams at the last admitted key of the shorter scan. Never
    // publish a rejected vehicle id as a continuation token.
    const dealerSet = new Set(!showDealers ? dealerIds : []);
    // deno-lint-ignore no-explicit-any
    const page = async (build: () => any, column: string): Promise<{ data: any[] | null; error: any; partial?: boolean }> => {
      // deno-lint-ignore no-explicit-any
      const kept: any[] = [];
      let after: [string, string] | null = cursorVal && cursorId ? [cursorVal, cursorId] : null;
      for (let read = 0; read < 4; read++) {
        let q = build().order(column, { ascending }).order("vehicle_id", { ascending: true });
        if (after) {
          q = q.or(
            `${column}.${ascending ? "gt" : "lt"}.${after[0]},and(${column}.eq.${after[0]},vehicle_id.gt.${after[1]})`,
          );
        }
        const want = read > 0 && !kept.length ? Math.max(50, limit + 1) : limit + 1 - kept.length;
        const res = await q.limit(want);
        if (res.error) return { data: null, error: res.error };
        // deno-lint-ignore no-explicit-any
        const got: any[] = res.data ?? [];
        const candidates = got.filter((row) => !dealerSet.has(row.origin_organization_id));
        if (candidates.length) {
          const ids = candidates.map((row) => row.vehicle_id);
          const [current, covers] = await Promise.all([
            supabase.from("vehicles")
              .select("id,is_public,deleted_at,listing_kind,image_count,primary_image_url,listing_url,sale_status")
              .in("id", ids).eq("is_public", true).is("deleted_at", null).eq("listing_kind", "vehicle"),
            supabase.rpc("vehicle_card_images", { p_vehicle_ids: ids }),
          ]);
          if (current.error || covers.error) return { data: null, error: current.error ?? covers.error };
          kept.push(...admitCards(candidates, current.data ?? [], covers.data ?? [], body.has_images !== false));
        }
        const last = got[got.length - 1];
        if (got.length < want || kept.length > limit || last?.[column] == null) return { data: kept, error: null };
        after = [String(last[column]), String(last.vehicle_id)];
      }
      // A wholly rejected scan has no safe public cursor. Surface an
      // incomplete read instead of claiming there are no matches.
      if (!kept.length) return { data: null, error: { code: "admission_incomplete", message: "Admission scan incomplete" } };
      return { data: kept, error: null, partial: true };
    };

    // "newest" (descending) is two keyset streams merged on one key. A lot whose end is still ahead has no market
    // event yet, so it is keyed by when it was listed (created_at); every other row by event_at. Ordered by event_at
    // alone, the ~2,300 open lots that end up to 14 days out sat above every classified listed today (measured
    // 2026-12-02: today's craigslist rows began on page ~47 of the default feed).
    const nowIso = new Date().toISOString();
    const splitNewest = sortKey === "newest" && !ascending;
    const nowMicros = tsMicros(nowIso);
    // An open lot is one the view's last refresh still calls auction_live, or whose end is ahead. A lot that ended since
    // that refresh has no recorded outcome yet, so it stays keyed by its listing until the next refresh dates its end
    // (2026-12-02 16:23 UTC: 77 such ebay-motors rows, ended 3-14 min earlier, filled page 1 as "LIVE · ENDED").
    // deno-lint-ignore no-explicit-any
    const isOpen = (row: any): boolean =>
      row.sale_status === "auction_live" || (!!row.event_at && tsMicros(row.event_at) > nowMicros);
    // deno-lint-ignore no-explicit-any
    const keyOf = (row: any): string =>
      splitNewest && isOpen(row) ? row.created_at : (row[sortDef.column] ?? "");

    // ----- Execute main query -----
    let rows: any[];
    let queryError: any = null;
    let partial = false;
    if (splitNewest) {
      // SOLD ONLY reads the ended stream alone. A sold row is not an open lot: 4 of 433,407 sold rows were also
      // open on 2026-12-13 (a refresh behind), while the planner expected 4,223, so the open stream walked all
      // 1,166,517 rows of idx_vvf_created looking for 51 matches and the request took 31.2 s as anon.
      const noOpenLots = body.sold_only === true;
      const [ended, open] = await Promise.all([
        page(() => buildBase().lte("event_at", nowIso).or("sale_status.is.null,sale_status.neq.auction_live"), "event_at"),
        noOpenLots
          ? Promise.resolve({ data: [], error: null, partial: false })
          : page(() => buildBase().or(`event_at.gt.${nowIso},sale_status.eq.auction_live`), "created_at"),
      ]);
      queryError = ended.error ?? open.error;
      const compare = (a: any, b: any) => {
        const d = tsMicros(keyOf(b)) - tsMicros(keyOf(a));
        return d !== 0 ? d : (a.vehicle_id < b.vehicle_id ? -1 : a.vehicle_id > b.vehicle_id ? 1 : 0);
      };
      const boundary = [ended, open].filter(stream => stream.partial)
        .map(stream => stream.data!.at(-1)).sort(compare)[0];
      partial = !!boundary;
      rows = [...(ended.data ?? []), ...(open.data ?? [])]
        .filter(row => !boundary || compare(row, boundary) <= 0).sort(compare);
    } else {
      const res = await page(buildBase, sortDef.column);
      partial = !!res.partial;
      queryError = res.error;
      rows = res.data ?? [];
    }

    if (queryError) {
      if (queryError.code === "admission_incomplete") {
        return json({ error: "No eligible page within the scan limit. The selected scope is unchanged." }, 503);
      }
      const isTimeout = queryError.message?.includes("timeout") ||
        queryError.message?.includes("canceling statement") ||
        queryError.code === "57014";

      if (isTimeout) {
        console.warn("[feed-query] Selected query timed out; scope preserved");
        return json({ error: "The selected records could not be read in time. Try again; the requested scope has not been changed." }, 503);
      } else {
        console.error("[feed-query] Query error:", queryError);
        return json({ error: queryError.message }, 500);
      }
    }
    const hasMore = partial || rows.length > limit;
    const items = hasMore ? rows.slice(0, limit) : rows;

    // ----- Enrich: auction state only (images + descriptions now in MV) -----
    const vehicleIds = items.map((r: any) => r.vehicle_id);

    const auctionMap = new Map<string, any>();
    if (vehicleIds.length > 0) {
      const { data: auctionData } = await supabase
        .from("vehicle_events")
        .select("vehicle_id, current_price, bid_count, event_status, ended_at, source_url")
        .in("vehicle_id", vehicleIds)
        .gt("ended_at", new Date().toISOString())
        .order("updated_at", { ascending: false })
        .limit(vehicleIds.length * 2);

      for (const listing of auctionData ?? []) {
        if (!auctionMap.has(listing.vehicle_id)) {
          auctionMap.set(listing.vehicle_id, listing);
        }
      }
    }

    // Live auctions the sync keeps on the vehicle row itself (no vehicle_events row): the current bid is
    // high_bid (sale_price on rows the sync has not rewritten since 20260927195000) and the listing URL.
    const liveIds = items
      .filter((r: any) => r.sale_status === "auction_live" && !auctionMap.has(r.vehicle_id))
      .map((r: any) => r.vehicle_id);
    const liveMap = new Map<string, any>();
    if (liveIds.length > 0) {
      const { data: liveRows } = await supabase
        .from("vehicles")
        .select("id, high_bid, sale_price, listing_url")
        .in("id", liveIds);
      for (const lr of liveRows ?? []) liveMap.set(lr.id, lr);
    }

    // ----- Transform to response shape -----
    const feedItems = items.map((row: any) => {
      const auction = auctionMap.get(row.vehicle_id);
      const live = liveMap.get(row.vehicle_id);

      // Only the cover selected during public admission can reach a card.
      const thumbnail_url = row.primary_image_url ?? null;

      // Build location string
      let location: string | null = null;
      if (row.city && row.state) {
        location = `${row.city}, ${row.state}`;
      } else if (row.state) {
        location = row.state;
      } else if (row.listing_location) {
        location = row.listing_location;
      }

      return {
        id: row.vehicle_id,
        year: row.year,
        make: row.make,
        model: row.model,
        series: row.series,
        trim: row.trim,
        vin: row.vin,
        mileage: row.mileage,
        body_style: row.body_style,
        canonical_body_style: row.canonical_body_style,
        transmission: row.transmission,
        drivetrain: row.drivetrain,

        display_price: row.display_price,
        price_source: row.price_source ?? "none",
        sale_price: row.sale_price,
        asking_price: row.asking_price,
        current_value: row.current_value,
        sale_date: row.sale_date,
        sale_status: row.sale_status,
        is_for_sale: row.is_for_sale ?? false,

        nuke_estimate: estimateShown ? row.nuke_estimate : null,
        nuke_estimate_confidence: estimateShown ? row.nuke_estimate_confidence : null,
        deal_score: estimateShown ? row.deal_score : null,
        deal_score_label: estimateShown ? row.deal_score_label : null,
        heat_score: row.heat_score,
        heat_score_label: row.heat_score_label,
        is_record_price: row.is_record_price ?? false,
        feed_rank_score: row.feed_rank_score,

        thumbnail_url,
        discovery_url: row.discovery_url,
        discovery_source: row.discovery_source,
        profile_origin: row.profile_origin,
        origin_organization_id: row.origin_organization_id,

        location,
        city: row.city,
        state: row.state,

        // Auction state: live from vehicle_events; an ended auction keeps its own end time from the MV
        auction_end_date: auction?.ended_at ?? row.auction_end_at ?? null,
        event_at: row.event_at ?? null,
        current_bid: auction?.current_price ?? live?.high_bid ?? live?.sale_price ?? null,
        bid_count: auction?.bid_count ?? null,
        listing_status: auction?.event_status ?? (live ? "active" : null),
        listing_url: auction?.source_url ?? live?.listing_url ?? null,

        // Description from MV (pre-truncated to 300 chars)
        description: row.description_snippet ?? null,

        created_at: row.created_at,
        updated_at: row.updated_at,

        // FINDS data (only present when sort=find_score)
        ...(row.find_score != null ? {
          find_score: row.find_score,
          find_signal_breakdown: row.find_signal_breakdown,
          find_model_total: row.find_model_total,
          find_red_flag_count: row.find_red_flag_count,
          find_mod_count: row.find_mod_count,
          find_cross_platform_count: row.find_cross_platform_count,
          find_condition_grade: row.find_condition_grade,
        } : {}),
      };
    });

    // ----- Build cursor for next page -----
    let next_cursor: string | null = null;
    if (hasMore && items.length > 0) {
      const lastItem = items[items.length - 1] as any;
      next_cursor = `${keyOf(lastItem)}::${lastItem.vehicle_id}`;
    }

    // ----- Stats (cached module-level) -----
    let stats;
    try {
      stats = await getPortfolioStats(supabase);
    } catch {
      stats = {
        total_vehicles: feedItems.length, total_value: 0, for_sale_count: 0,
        active_auctions: 0, avg_price: 0, vehicles_added_today: 0,
        sales_count_today: 0, sales_volume_today: 0,
      };
    }

    // Cache-Control
    const isFiltered = !!(
      body.segment_id ||
      isSearching ||
      body.cursor ||
      body.makes?.length ||
      body.models?.length ||
      body.body_styles?.length ||
      body.price_min != null ||
      body.price_max != null ||
      body.for_sale ||
      body.sold_only ||
      body.hide_sold ||
      body.added_today ||
      body.is_4x4 ||
      body.zip ||
      body.user_state ||
      body.included_sources?.length ||
      body.excluded_sources?.length
    );
    const cacheControl = isFiltered
      ? "private, max-age=30"
      : "public, max-age=60, s-maxage=300";

    return json({
      items: feedItems,
      next_cursor,
      total_estimate: stats.total_vehicles,
      stats,
      estimate_shown: estimateShown,
    }, 200, { "Cache-Control": cacheControl });
  } catch (e: any) {
    console.error("[feed-query] Unhandled error:", e);
    return json({ error: e.message }, 500);
  }
});
