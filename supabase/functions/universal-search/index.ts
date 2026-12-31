/**
 * UNIVERSAL SEARCH - The Magic Input Handler
 *
 * Handles any input: VIN, URL, year, text query, image
 * Returns rich results with thumbnails
 * AI fallback when traditional search fails
 */

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { candidatePage, preservePrimaryPage, MAX_SEARCH_OFFSET, type VehicleSource } from './pagination.ts';
import { parseRegionQuery, stateCode, type RegionQuery } from './regionQuery.ts';
import { parseBoundsQuery } from './boundsQuery.ts';
import { listingUrlKeys } from './listingUrl.ts';
import { liveBids } from './liveBid.ts';
import { laterSale, lotOutcome, lotResult, saysUnsold } from './lotResult.ts';

// Only a user's session JWT can name a user. A signed-out visitor sends the publishable key (not a JWT) or the legacy
// anon JWT; asking Auth about those always fails and costs a round trip on every signed-out search. The payload is read
// unverified, and only to skip that lookup: a forged role can only lose the owned-vehicle boost, never gain one.
export function mayBeUserSession(token: string): boolean {
  const parts = token.split('.');
  if (parts.length !== 3) return false;
  try {
    const payload = JSON.parse(atob(parts[1].replace(/-/g, '+').replace(/_/g, '/')));
    return payload?.role !== 'anon' && payload?.role !== 'service_role';
  } catch {
    return false;
  }
}

// search_vehicles_region clamps p_offset to 2000; a later page would repeat the last one.
const REGION_MAX_OFFSET = 2000;
import {
  checkRateLimit,
  getClientIp,
  rateLimitHeaders,
  rateLimitResponse,
} from '../_shared/rateLimit.ts';
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const RATE_LIMIT_CONFIG = {
  namespace: 'universal-search',
  windowSeconds: 60,
  maxRequests: 60, // 60 searches per minute per IP
};

interface SearchRequest {
  query: string;
  limit?: number;
  offset?: number;
  vehicle_source?: VehicleSource;
  /** Narrow vehicle hits: for_sale (listed now), sold, auction (auction houses). Omitted = all. */
  vehicle_scope?: 'for_sale' | 'sold' | 'auction';
  types?: string[]; // Filter to specific types: vehicle, organization, user, tag
  includeAI?: boolean; // Whether to use AI fallback
}

interface SearchResult {
  id: string;
  type: 'vehicle' | 'organization' | 'user' | 'tag' | 'external_identity' | 'vin_match';
  title: string;
  subtitle?: string;
  description?: string;
  image_url?: string;
  relevance_score: number;
  metadata?: Record<string, any>;
}

interface SearchResponse {
  success: boolean;
  results: SearchResult[];
  query_type: 'vin' | 'url' | 'year' | 'text' | 'empty';
  total_count: number | null;
  ai_suggestion?: string;
  search_time_ms: number;
  meta?: {
    total_count: number | null;
    returned_count: number;
    next_offset: number | null;
    vehicle_source: VehicleSource | null;
    offset: number;
    limit: number;
    has_more: boolean;
    pagination_limited: boolean;
  };
}

// Input type detection
function detectInputType(query: string): 'vin' | 'url' | 'year' | 'text' | 'empty' {
  const trimmed = query.trim();
  if (!trimmed) return 'empty';

  // VIN: 17 alphanumeric, no I/O/Q
  if (/^[A-HJ-NPR-Z0-9]{17}$/i.test(trimmed)) return 'vin';

  // URL patterns
  if (/^https?:\/\//i.test(trimmed) || /^www\./i.test(trimmed)) return 'url';
  // Only match bare domains with known TLDs (avoids false positives like "gt.coupe")
  if (/^[a-z0-9-]+\.(com|org|net|io|co|edu|gov|uk|de|fr|ca|au|us|info|biz|me|tv)\b/i.test(trimmed)) return 'url';

  // Year: exactly 4 digits, reasonable range
  if (/^\d{4}$/.test(trimmed)) {
    const year = parseInt(trimmed, 10);
    if (year >= 1886 && year <= new Date().getFullYear() + 2) return 'year';
  }

  return 'text';
}

interface CohortTarget {
  year: number;
  make: string;
  model: string;
}

/**
 * Parse a query into a year-make-model cohort target ("1969 Chevrolet Camaro").
 * Mirrors the frontend heuristic in nuke_frontend/src/hooks/useSearchPage.ts.
 * Requires a leading 4-digit year (1885–current+1), a make token, and at least
 * one model token. Returns null when the query isn't a clean YMM — we never
 * guess a cohort from a partial query.
 */
function parseCohort(q: string): CohortTarget | null {
  const t = q.trim();
  const m = t.match(/^(1[89]\d{2}|20\d{2})\s+([A-Za-z][A-Za-z-]*)\s+(.+?)\s*$/);
  if (!m) return null;
  const year = parseInt(m[1], 10);
  if (year < 1885 || year > new Date().getFullYear() + 1) return null;
  const make = m[2];
  const model = m[3].trim();
  if (!model) return null;
  return { year, make, model };
}

/**
 * Register a cohort subject and build the cohort_card for the response.
 * Never throws — a cohort-registration failure must not break search.
 */
/**
 * Resolve a "year + model" query (no explicit make, e.g. "1966 mustang") into a
 * cohort by looking the model up in canonical_models (by canonical name or alias)
 * and borrowing its make. This is how most people actually search — make omitted.
 * Returns null if the model can't be resolved to a single canonical make.
 */
async function resolveCohortFromModel(supabase: any, query: string): Promise<CohortTarget | null> {
  const m = query.trim().match(/^(1[89]\d{2}|20\d{2})\s+(.+?)\s*$/);
  if (!m) return null;
  const year = parseInt(m[1], 10);
  if (year < 1885 || year > new Date().getFullYear() + 1) return null;
  const rest = m[2].trim();
  if (rest.length < 2) return null;
  // Exact-ish canonical model match first, then alias membership.
  let { data } = await supabase
    .from('canonical_models').select('make, canonical_model').ilike('canonical_model', rest).limit(1);
  if (!data?.length) {
    ({ data } = await supabase
      .from('canonical_models').select('make, canonical_model').contains('aliases', [rest.toLowerCase()]).limit(1));
  }
  if (!data?.length) return null;
  return { year, make: data[0].make, model: data[0].canonical_model };
}

async function buildCohortCard(supabase: any, query: string): Promise<any | undefined> {
  const c = parseCohort(query) ?? await resolveCohortFromModel(supabase, query);
  if (!c) return undefined;
  try {
    const { data: subjectId, error } = await supabase.rpc('register_make_model_subject', {
      p_make: c.make,
      p_model: c.model,
      p_year: c.year,
    });
    if (error || !subjectId) {
      if (error) console.error('register_make_model_subject failed (non-fatal):', error.message);
      return undefined;
    }
    return {
      type: 'cohort',
      year: c.year,
      make: c.make,
      model: c.model,
      subject_id: subjectId,
      label: `${c.year} ${c.make} ${c.model}`,
      path: `/cohort/${encodeURIComponent(c.make.toLowerCase())}/${encodeURIComponent(c.model.toLowerCase())}/${c.year}`,
    };
  } catch (e) {
    console.error('Cohort registration failed (non-fatal):', e);
    return undefined;
  }
}

// Normalize and tokenize query for search
function tokenizeQuery(query: string): string[] {
  return query
    .toLowerCase()
    .replace(/[^\w\s-]/g, ' ')
    .split(/\s+/)
    .filter(t => t.length > 1 || /^[a-z0-9]$/.test(t))
    .filter(t => !['the', 'a', 'an', 'and', 'or', 'for', 'with', 'in', 'on'].includes(t));
}

// Corrects a known typo or nickname in each query word before the ranked search, from expand_search_query (the
// synonym map search_vehicles_deep uses): "chevorlet" → "chevrolet", "chevy" → "chevrolet". Only one-word
// replacements are taken, so an expansion such as "gt" → "gran turismo" never turns one required term into two.
// Measured 2026-10-14 logged out: "chevorlet" took 61.0 s and found 4 vehicles, because the ranked search found
// under half a page and the deep and fuzzy readers ran; "chevrolet" took 0.85 s and found 15. The correction is a
// pure function of the words, so every page of one query searches the same terms. A failed lookup keeps the word.
async function correctTokens(supabase: any, tokens: string[]): Promise<string[]> {
  if (tokens.length === 0 || tokens.length > 8) return tokens;
  return await Promise.all(tokens.map(async (token) => {
    try {
      const { data, error } = await supabase.rpc('expand_search_query', { raw_query: token });
      const word = typeof data === 'string' ? data.trim() : '';
      return !error && word && !/\s/.test(word) ? word : token;
    } catch {
      return token;
    }
  }));
}

// Escape for PostgreSQL ILIKE
function escapeIlike(s: string): string {
  return s.replace(/([%_\\])/g, '\\$1');
}

// Escape for PostgREST .or() filter values - strip chars that break filter syntax
function escapePostgrestValue(s: string): string {
  return s.replace(/[",().\\]/g, '');
}

class PublicVehicleReadError extends Error {}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  const startTime = Date.now();

  try {
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      projectSecretKey() ?? ''
    );

    // ── Rate limiting ──────────────────────────────────────────────────────────
    const clientIp = getClientIp(req);
    const rl = await checkRateLimit(supabase, clientIp, RATE_LIMIT_CONFIG);
    if (!rl.allowed) {
      return rateLimitResponse(rl, corsHeaders, RATE_LIMIT_CONFIG.maxRequests);
    }
    const rlHeaders = rateLimitHeaders(rl, RATE_LIMIT_CONFIG.maxRequests);
    // ──────────────────────────────────────────────────────────────────────────

    // ── Extract authenticated user's vehicle IDs for boosting ────────────────
    let userVehicleIds: Set<string> = new Set();
    const authHeader = req.headers.get('authorization') || '';
    if (authHeader.startsWith('Bearer ') && mayBeUserSession(authHeader.replace('Bearer ', ''))) {
      const token = authHeader.replace('Bearer ', '');
      try {
        // This public function runs without gateway JWT verification. Only the
        // Auth-verified identity may authorize service-role owned-vehicle reads.
        const { data: authData, error: authError } = await supabase.auth.getUser(token);
        const userId = authData?.user?.id;
        if (!authError && userId) {
          const { data: links } = await supabase
            .from('user_vehicle_links')
            .select('vehicle_id')
            .eq('user_id', userId);
          if (links?.length) {
            userVehicleIds = new Set(links.map((l: any) => l.vehicle_id));
          }
        }
      } catch { /* anonymous/invalid token — no boost */ }
    }
    // ──────────────────────────────────────────────────────────────────────────

    // Support both GET (?query=...) and POST (JSON body)
    const url = new URL(req.url);
    const urlParams = url.searchParams;
    const body: SearchRequest = req.method === 'GET' ? {} as any : await req.json().catch(() => ({} as any));

    const query: string = urlParams.get('query') || urlParams.get('q') || body.query || '';
    const limitRaw = urlParams.get('limit') ?? body.limit;
    const limit: number = limitRaw == null ? 100 : Number(limitRaw);
    const offsetRaw = urlParams.get('offset') ?? body.offset;
    const offset: number = offsetRaw == null ? 0 : Number(offsetRaw);
    const requestedSource = urlParams.get('vehicle_source') ?? body.vehicle_source;
    const types: string[] | undefined = urlParams.get('types')?.split(',') ?? body.types;
    const includeAI: boolean = urlParams.has('includeAI') ? urlParams.get('includeAI') !== 'false' : (body.includeAI ?? true);
    const locationFilter: string | undefined = urlParams.get('location') || (body as any).location || undefined;
    const bodyStyleFilter: string | undefined = urlParams.get('body_style') || (body as any).body_style || undefined;
    const scopeRaw = urlParams.get('vehicle_scope') ?? body.vehicle_scope;
    const vehicleScope = scopeRaw === 'for_sale' || scopeRaw === 'sold' || scopeRaw === 'auction' ? scopeRaw : undefined;

    if (!Number.isSafeInteger(offset) || offset < 0 || offset > MAX_SEARCH_OFFSET || !Number.isSafeInteger(limit) || limit < 1 ||
      (requestedSource != null && !['ranked', 'direct', 'ilike', 'year', 'region', 'within'].includes(requestedSource))) {
      return new Response(JSON.stringify({ success: false, error: 'Invalid search pagination; offset must be between 0 and 10000', results: [] }),
        { status: 400, headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }

    if (!query || typeof query !== 'string' || !query.trim()) {
      return new Response(JSON.stringify({
        success: false,
        error: 'Query is required',
        results: [],
        query_type: 'empty',
        total_count: 0,
        search_time_ms: Date.now() - startTime
      }), { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }

    // Cap query length to prevent abuse and slow searches
    const sanitizedQuery = query.length > 500 ? query.slice(0, 500) : query;
    // Cap limit to reasonable range
    const sanitizedLimit = Math.max(1, Math.min(typeof limit === 'number' ? limit : 20, 200));

    const queryType = detectInputType(sanitizedQuery);
    if (requestedSource && ((requestedSource === 'year') !== (queryType === 'year'))) {
      return new Response(JSON.stringify({ success: false, error: 'Search pagination source does not match query', results: [] }),
        { status: 400, headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }
    const trimmedQuery = sanitizedQuery.trim();
    const results: SearchResult[] = [];

    // Shared rich vehicle SELECT — includes all fields needed for tier calculation and UI display
    const VEHICLE_SELECT = 'id, year, make, model, vin, color, status, sale_price, current_value, asking_price, primary_image_url, seller_name, bat_seller, data_quality_score, view_count, bat_view_count, profile_origin, discovery_source, sale_status, auction_outcome, auction_status, auction_end_date, ownership_verified, comment_count, mileage, transmission, engine_size, canonical_vehicle_type, canonical_body_style, body_style, trim, image_count, observation_count, city, state, listing_location, updated_at';

    // Keep eligibility and optional match groups in one logical expression.
    // Repeated PostgREST .or() calls must not replace or weaken the public gate.
    const publicVehicleFilter = (q: any, matchGroups: string[] = []) => {
      const eligibility = 'listing_kind.is.null,listing_kind.neq.non_vehicle_item';
      const expression = matchGroups.length
        ? `and(or(${eligibility}),${matchGroups.map(group => `or(${group})`).join(',')})`
        : eligibility;
      return q.eq('is_public', true).is('deleted_at', null).or(expression);
    };

    // Exclude non-automobile types from all search results
    const NON_AUTO_TYPES = new Set(['MOTORCYCLE', 'BOAT', 'TRAILER', 'ATV', 'BUS', 'RV', 'SNOWMOBILE', 'OTHER', 'EQUIPMENT']);
    const isNonAutomobile = (v: any): boolean => {
      const vtype = (v.canonical_vehicle_type || '').toUpperCase();
      const bstyle = (v.canonical_body_style || '').toUpperCase();
      return NON_AUTO_TYPES.has(vtype) || NON_AUTO_TYPES.has(bstyle);
    };

    // RPCs can contain stale indexed parents. Resolve only this bounded batch
    // against the current public parent before using any of its payload.
    const publicVehiclesByIds = async (ids: string[], select = VEHICLE_SELECT) => {
      const uniqueIds = [...new Set(ids)];
      if (!uniqueIds.length) return [];
      if (uniqueIds.length > 200) throw new PublicVehicleReadError('Vehicle eligibility batch is too large');
      try {
        const { data, error } = await publicVehicleFilter(supabase.from('vehicles').select(select)).in('id', uniqueIds);
        if (error || !Array.isArray(data)) throw new Error('Invalid eligibility response');
        return data;
      } catch {
        throw new PublicVehicleReadError('Vehicle eligibility lookup failed; retry the same page');
      }
    };

    // A sale_price with no sold status or outcome can be an ask, a high bid or a real sale. Two things settle it: the car
    // page's own reader (vehicle_price_facts, the house's sale marker) and a sold event at that price. A car whose row says
    // its last lot did not sell gets that lot's word and bid instead (lotResult.ts). Only those two kinds of row are asked
    // about. A failed read leaves the first unmarked, so a card prints the amount without SOLD, and the second at its word.
    const markSales = async (found: SearchResult[]) => {
      const cars = found.filter((r) => (r.type === 'vehicle' || r.type === 'vin_match') && r.metadata);
      const unsold = cars.filter((r) => saysUnsold(r.metadata!)).slice(0, 100);
      const open = cars.filter((r) => r.type === 'vehicle' && Number(r.metadata!.sale_price) > 0 && !saysUnsold(r.metadata!)
        && ![r.metadata!.sale_status, r.metadata!.auction_outcome].includes('sold')).slice(0, 100);
      const ids = [...new Set([...open, ...unsold].map((r) => r.id))];
      if (!ids.length) return;
      const [facts, events, ends] = await Promise.all([
        supabase.rpc('vehicle_price_facts', { p_vehicle_ids: ids }),
        supabase.from('vehicle_events').select('vehicle_id, event_type, event_status, sale_outcome, final_price, current_price, currency_code, ended_at, sold_at, duplicate_of_event_id, identity_check, source_suspect, sale_truth_role, source_url, sold_at_precision, precision_note:metadata->>sold_at_precision')
          .in('vehicle_id', ids).or('event_type.eq.auction,event_status.eq.sold,sale_outcome.eq.sold'),
        unsold.length ? supabase.from('vehicles').select('id, auction_end_date').in('id', unsold.map((r) => r.id)) : { data: [], error: null },
      ]);
      const failed = facts.error || events.error || ends.error;
      if (failed) console.error('Sale check failed:', failed.message);
      const fact = new Map<string, any>((facts.data || []).map((f: any) => [f.vehicle_id, f]));
      const lots = (id: string) => (events.data || []).filter((e: any) => e.vehicle_id === id);
      for (const r of open) {
        const price = Number(r.metadata!.sale_price);
        r.metadata!.sale_confirmed = fact.get(r.id)?.price_kind === 'sold' || lots(r.id).some((e: any) =>
          lotOutcome(e) === 'sold' && Math.abs(Number(e.final_price) - price) <= 1) || undefined;
      }
      const endOf = new Map((ends.data || []).map((v: any) => [v.id, v.auction_end_date]));
      await Promise.all(unsold.map(async (r) => {
        let later = laterSale({ ...r.metadata!, auction_end_date: endOf.get(r.id) }, lots(r.id));
        if (later) {
          const doubt = await supabase.rpc('vehicle_sale_price_untrusted', { p_vehicle_id: r.id, p_sale_price: later.price });
          if (doubt.error) console.error('Sale trust check failed:', doubt.error.message);
          if (doubt.data !== false) later = undefined;
        }
        Object.assign(r.metadata!, lotResult(r.metadata!, fact.get(r.id), lots(r.id), later));
      }));
    };

    // A live lot carries its own bid, currency and close (liveBid.ts). A failed read leaves the card at BID with no number.
    const markLiveBids = async (found: SearchResult[]) => {
      const ids = [...new Set(found.filter((r) => r.metadata?.sale_status === 'auction_live').map((r) => r.id))].slice(0, 100);
      if (!ids.length) return;
      const [events, cars, houses] = await Promise.all([
        supabase.from('vehicle_events').select('vehicle_id, event_type, bid_count, source_platform, current_price, currency_code, ended_at, sold_at, final_price, duplicate_of_event_id, identity_check, source_suspect, updated_at')
          .in('vehicle_id', ids).in('event_status', ['active', 'live']),
        supabase.from('vehicles').select('id, auction_end_date').in('id', ids),
        supabase.from('live_board_houses').select('house, bid_max_age, last_full_read_at, last_full_read_lots').not('bid_max_age', 'is', null),
      ]);
      const failed = events.error || cars.error || houses.error;
      if (failed) return console.error('Live bid read failed:', failed.message);
      const bids = liveBids(events.data as any[], new Map((cars.data || []).map((c: any) => [c.id, c.auction_end_date])), houses.data as any[]);
      for (const r of found) if (r.metadata?.sale_status === 'auction_live') Object.assign(r.metadata, bids.get(r.id));
    };
    const markPrices = (found: SearchResult[]) => Promise.all([markSales(found), markLiveBids(found)]);

    // Build a rich metadata object from a vehicle row.
    // image_count and observation_count are denormalized columns on vehicles,
    // kept in sync by triggers on vehicle_images and vehicle_observations.
    // The platform a vehicle was listed on, as one code per platform (the phone maps it to a logo).
    const listingSource = (v: any): string | undefined => {
      // discovery_source is null on rows made by manual entry; their events still name the platform (attachEventPlatforms).
      const raw = String(v.discovery_source || v._event_platform || '').toLowerCase();
      if (!raw) return undefined;
      if (raw.includes('craigslist')) return 'craigslist';
      if (raw.includes('facebook')) return 'facebook_marketplace';
      if (raw === 'bat' || raw.startsWith('bat_') || raw.includes('bringatrailer') || raw.includes('bring_a_trailer')) return 'bat';
      if (raw.includes('carsandbids') || raw.includes('cars_and_bids')) return 'cars_and_bids';
      if (raw.includes('ebay')) return 'ebay_motors';
      return raw.replace(/[^a-z0-9_-]/g, '_');
    };
    // The platform a listing came from, read from its events when the vehicle row carries no discovery_source:
    // the newest event with a source_platform. One bounded read for the whole page; a failure leaves the rows as they are.
    const attachEventPlatforms = async (rows: any[]) => {
      const ids = [...new Set(rows.filter((v: any) => v?.id && !String(v.discovery_source || '').trim()).map((v: any) => v.id))];
      if (!ids.length) return;
      const { data, error } = await supabase.from('vehicle_events')
        .select('vehicle_id, source_platform')
        .in('vehicle_id', ids).not('source_platform', 'is', null)
        .order('created_at', { ascending: false }).limit(ids.length * 10);
      if (error) { console.error('event platform lookup failed (non-fatal):', error.message); return; }
      const newest = new Map<string, string>();
      for (const e of data || []) if (!newest.has(e.vehicle_id)) newest.set(e.vehicle_id, e.source_platform);
      for (const v of rows) if (newest.has(v.id)) v._event_platform = newest.get(v.id);
    };
    const AUCTION_SOURCES = new Set(['bat', 'cars_and_bids', 'mecum', 'barrett_jackson', 'barrett-jackson', 'rm_sothebys',
      'rm-sothebys', 'gooding', 'bonhams', 'pcarmarket', 'collecting_cars', 'collecting-cars', 'broad_arrow', 'ebay_motors']);
    const CLOSED_RECORD = new Set(['merged', 'duplicate', 'rejected', 'archived', 'inactive']);
    // An open mark past the lot's own stored close is a close nobody has confirmed: neither live nor ended.
    const auctionStatus = (v: any) => ['active', 'live'].includes(v.auction_status) && Date.parse(v.auction_end_date ?? '') < Date.now()
      ? undefined : v.auction_status || undefined;
    const inVehicleScope = (v: any) => {
      if (!vehicleScope) return true;
      if (vehicleScope === 'for_sale') {
        return (v.sale_status === 'available' || auctionStatus(v) === 'active' || auctionStatus(v) === 'live')
          && !CLOSED_RECORD.has(v.status);
      }
      if (vehicleScope === 'sold') return v.sale_status === 'sold';
      return !!v.auction_status || AUCTION_SOURCES.has(listingSource(v) || '');
    };
    const buildVehicleMetadata = (v: any) => ({
      year: v.year,
      make: v.make,
      model: v.model,
      color: v.color,
      vin: v.vin,
      owner: v.seller_name || v.bat_seller || undefined,
      sale_price: v.sale_price,
      current_value: v.current_value,
      asking_price: v.asking_price,
      data_quality_score: v.data_quality_score,
      // Use bat_view_count as view_count fallback for BAT imports
      view_count: v.view_count || v.bat_view_count || 0,
      profile_origin: v.profile_origin,
      ownership_verified: v.ownership_verified || false,
      // Denormalized counts from vehicles table — no runtime enrichment needed
      event_count: v.observation_count || v.comment_count || 0,
      image_count: v.image_count || (v.primary_image_url ? 1 : 0),
      observation_count: v.observation_count || 0,
      mileage: v.mileage,
      transmission: v.transmission,
      engine_size: v.engine_size,
      body_style: v.body_style || v.canonical_body_style || undefined,
      trim: v.trim || undefined,
      source: listingSource(v),
      // sale_price alone is not a sale (it can hold an ask); a card prints SOLD only from these two.
      sale_status: v.sale_status || undefined,
      auction_outcome: v.auction_outcome || undefined,
      auction_status: auctionStatus(v),
      city: v.city,
      state: v.state,
      location: v.city && v.state ? `${v.city}, ${v.state}` : v.listing_location || undefined,
      updated_at: v.updated_at,
    });

    // ============================================
    // VIN SEARCH - Direct lookup (case-insensitive, exact + partial)
    // ============================================
    if (queryType === 'vin') {
      const vin = trimmedQuery.toUpperCase();

      // Reuse the existing normalized public VIN locator and its upper(trim(vin))
      // index. Re-read bounded IDs through current search eligibility; never
      // expose the locator's possibly stale parent or price payload directly.
      const { data: exactCandidates, error: exactError } = await supabase.rpc('vehicle_by_vin_public', { p_vin: vin });
      if (exactError || !Array.isArray(exactCandidates) || exactCandidates.length > 5
        || exactCandidates.some(v => typeof v?.id !== 'string')) throw new PublicVehicleReadError('Vehicle VIN search failed');
      const exactIds = [...new Set(exactCandidates.map(v => v.id))];
      const current = new Map<string, any>((await publicVehiclesByIds(exactIds)).map((v: any): [string, any] => [v.id, v]));
      let vehicles = exactIds.map(id => current.get(id)).filter((v): v is any =>
        !!v && typeof v.vin === 'string' && v.vin.trim().toUpperCase() === vin);

      // If no exact match, try partial match (last 6-8 digits, or substring)
      if (!vehicles.length && vin.length >= 5) {
        const { data: partialVehicles, error: partialError } = await publicVehicleFilter(supabase
          .from('vehicles')
          .select(VEHICLE_SELECT))
          .ilike('vin', `%${escapeIlike(vin)}%`)
          .not('year', 'is', null)
          .not('make', 'is', null)
          .limit(10);
        if (partialError) throw new PublicVehicleReadError('Vehicle VIN search failed');
        vehicles = partialVehicles || [];
      }

      if (vehicles.length) {
        for (const v of vehicles) {
          if (isNonAutomobile(v)) continue;
          const price = saysUnsold(v) ? null : v.sale_price || v.current_value || v.asking_price;
          const isExact = (v.vin || '').trim().toUpperCase() === vin;
          results.push({
            id: v.id,
            type: 'vin_match',
            title: `${v.year || ''} ${v.make || ''} ${v.model || ''}`.trim() || 'Vehicle',
            subtitle: `VIN: ${v.vin}`,
            image_url: v.primary_image_url,
            relevance_score: isExact ? 1.0 : 0.85,
            metadata: { ...buildVehicleMetadata(v), status: v.status, subtitle: price ? `$${price.toLocaleString()}` : undefined }
          });
        }
      }

      await markPrices(results);
      return new Response(JSON.stringify({
        success: true,
        results,
        query_type: 'vin',
        total_count: results.length,
        search_time_ms: Date.now() - startTime
      }), { headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }

    // ============================================
    // URL - a listing Nuke already holds opens its vehicle; anything else is routed to extraction
    // ============================================
    // vehicles.listing_url is stored in canonical_listing_url form (indexed, unique among live rows). The pasted
    // link is tried as typed and in that form, through the same public filter as every other vehicle read.
    // listing_url_vehicle_ids (20261204211700) also resolves a Craigslist post page by its post id, which the stored
    // share link does not carry; while that reader is missing or failing, the listing_url key match answers alone.
    if (queryType === 'url') {
      const keys = listingUrlKeys(trimmedQuery);
      const results: SearchResult[] = [];
      if (keys.length) {
        const { data: resolved, error: resolveError } = await supabase
          .rpc('listing_url_vehicle_ids', { p_url: trimmedQuery });
        if (resolveError) console.error('listing_url_vehicle_ids failed (non-fatal, listing_url keys only):', resolveError.message);
        const ids: string[] | null = resolveError || !Array.isArray(resolved)
          ? null
          : [...new Set(resolved.map((r: any) => r.vehicle_id).filter(Boolean))].slice(0, 50) as string[];
        let byUrl: any[] = [];
        if (ids === null || ids.length) {
          const base = publicVehicleFilter(supabase.from('vehicles').select(VEHICLE_SELECT));
          const { data, error: urlError } = await (ids ? base.in('id', ids) : base.in('listing_url', keys).limit(5));
          if (urlError) throw new PublicVehicleReadError('Vehicle URL lookup failed');
          byUrl = data || [];
          // the reader ranks a listing_url match before a post-id match; keep its order, then cut to five
          if (ids) byUrl = byUrl.sort((a, b) => ids.indexOf(a.id) - ids.indexOf(b.id)).slice(0, 5);
        }
        for (const v of byUrl) {
          if (isNonAutomobile(v)) continue;
          const price = v.sale_price || v.current_value || v.asking_price;
          results.push({
            id: v.id,
            type: 'vehicle',
            title: `${v.year || ''} ${v.make || ''} ${v.model || ''}`.trim() || 'Vehicle',
            subtitle: price ? `$${price.toLocaleString()}` : undefined,
            image_url: v.primary_image_url,
            relevance_score: 1.0,
            metadata: { ...buildVehicleMetadata(v), status: v.status }
          });
        }
      }
      await markPrices(results);
      return new Response(JSON.stringify({
        success: true,
        results,
        query_type: 'url',
        total_count: results.length,
        ...(results.length ? {} : { ai_suggestion: 'This looks like a URL. Route to extraction pipeline.' }),
        metadata: { url: trimmedQuery },
        search_time_ms: Date.now() - startTime
      }), { headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }

    // ============================================
    // REGION SEARCH - "Ford Bronco in Texas", "trucks within 100 mi of 89101"
    // ============================================
    // A region phrase (or location=<state>) goes to search_vehicles_region over vehicle_place_search, the fold of each
    // vehicle's newest listing place. A city the reader cannot place falls through to the ordinary search below, so
    // "Ford Bronco in red" still finds Broncos.
    const wantsVehicles = !types || types.includes('vehicle');
    const region: RegionQuery | null = queryType === 'text' && wantsVehicles
      ? (parseRegionQuery(trimmedQuery) ?? (locationFilter && stateCode(locationFilter)
          ? { words: trimmedQuery, state: stateCode(locationFilter)! } : null))
      : null;
    if (requestedSource === 'region' && !region) {
      return new Response(JSON.stringify({ success: false, error: 'Search pagination source does not match query', results: [] }),
        { status: 400, headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }
    if (region && (requestedSource == null || requestedSource === 'region')) {
      const regionLimit = Math.min(sanitizedLimit, 100);
      const { data: rr, error: rErr } = await supabase.rpc('search_vehicles_region', {
        p_query: region.words || null, p_state: region.state ?? null, p_zip: region.zip ?? null,
        p_city: region.city ?? null, p_radius_mi: region.radiusMi ?? null,
        p_limit: regionLimit, p_offset: offset,
      });
      if (!rErr && rr && Array.isArray(rr.vehicles)) {
        // The reader pages its own ordered set: it caps a page at 100 (rr.limit) and an offset at 2000, and drops a row
        // whose vehicle is no longer public after paging. So the next page starts a full window on, and its total says
        // whether more exist.
        const served = Math.min(regionLimit, typeof rr.limit === 'number' ? rr.limit : regionLimit);
        const rows = rr.vehicles.slice(0, served);
        const hasMore = typeof rr.total === 'number' ? offset + served < rr.total : rr.vehicles.length >= served;
        // The region reader sends sale_price without the status that says whether it is a sale.
        const sold = new Map((await publicVehiclesByIds(rows.map((v: any) => v.id), 'id, sale_status, auction_outcome')
          .catch(() => [])).map((v: any) => [v.id, v]));
        const regionResults: SearchResult[] = rows.map((v: any, i: number) => {
          const where = [v.city, v.state].filter(Boolean).join(', ');
          const dist = v.distance_mi != null ? `${v.distance_mi} mi` : null;
          return {
            id: v.id,
            type: 'vehicle' as const,
            title: [v.year, v.make, v.model].filter(Boolean).join(' ') || 'Vehicle',
            subtitle: [where, dist, v.source].filter(Boolean).join(' · '),
            image_url: v.primary_image_url || undefined,
            relevance_score: 1 - i / 1000,
            metadata: {
              year: v.year, make: v.make, model: v.model, trim: v.trim,
              asking_price: v.asking_price, sale_price: v.sale_price,
              sale_status: sold.get(v.id)?.sale_status || undefined,
              auction_outcome: sold.get(v.id)?.auction_outcome || undefined,
              city: v.city, state: v.state, location: where || undefined,
              distance_mi: v.distance_mi, place_source: v.source, listed_at: v.listed_at,
              listing_url: v.listing_url, place_precision: v.place_precision,
            },
          };
        });
        await markPrices(regionResults);
        const nextOffset = hasMore && offset + served <= REGION_MAX_OFFSET ? offset + served : null;
        return new Response(JSON.stringify({
          success: true,
          results: regionResults,
          query_type: 'text',
          total_count: rr.total ?? null,
          meta: {
            total_count: rr.total ?? null, returned_count: regionResults.length, offset, limit: regionLimit,
            has_more: hasMore, next_offset: nextOffset, pagination_limited: hasMore && nextOffset === null,
            vehicle_source: 'region', region: rr.region, by_source: rr.by_source,
            unplaced_in_state: rr.unplaced_in_state ?? null, as_of: rr.as_of, reader: rr.reader,
          },
          search_time_ms: Date.now() - startTime,
        }), { headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
      }
      if (requestedSource === 'region') {
        return new Response(JSON.stringify({ success: false, error: rErr?.message || 'Region search failed', results: [] }),
          { status: rErr?.code === '22023' ? 400 : 500, headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
      }
      // Not a place the reader knows (or the reader failed): the ordinary search runs on the whole query.
    }

    // ============================================
    // YEAR SEARCH - Vehicles from that year
    // ============================================
    if (queryType === 'year') {
      const year = parseInt(trimmedQuery, 10);

      const { data: yearCandidates, error: yearError } = await publicVehicleFilter(supabase
        .from('vehicles')
        .select(VEHICLE_SELECT))
        .eq('year', year)
        .not('make', 'is', null)
        .not('model', 'is', null)
        // Newest record first. updated_at would rank a car by when we last touched its row, so a correction would surface it.
        .order('created_at', { ascending: false })
        .order('id', { ascending: false })
        .range(offset, offset + sanitizedLimit);
      if (yearError) throw new Error('Vehicle year search failed; retry the same page');
      const yearPage = candidatePage<any>(yearCandidates || [], offset, sanitizedLimit);
      const vehicles = yearPage.rows;

      if (vehicles?.length) {
        for (const v of vehicles) {
          if (isNonAutomobile(v)) continue;
          const price = v.sale_price || v.current_value || v.asking_price;
          results.push({
            id: v.id,
            type: 'vehicle',
            title: `${v.year} ${v.make || ''} ${v.model || ''}`.trim(),
            subtitle: price ? `$${price.toLocaleString()}` : undefined,
            image_url: v.primary_image_url,
            relevance_score: 0.95,
            metadata: buildVehicleMetadata(v),
          });
        }
      }

      // A bare-year query (e.g. "1969") never parses as a clean YMM, so this
      // returns undefined — included for parity with the text path.
      const cohortCard = offset === 0 ? await buildCohortCard(supabase, trimmedQuery) : undefined;

      await markPrices(results);
      return new Response(JSON.stringify({
        success: true,
        results,
        query_type: 'year',
        total_count: null,
        meta: { total_count: null, returned_count: results.length, offset, limit: sanitizedLimit,
          has_more: yearPage.has_more, next_offset: yearPage.next_offset, vehicle_source: 'year',
          pagination_limited: yearPage.pagination_limited },
        cohort_card: cohortCard,
        search_time_ms: Date.now() - startTime
      }), { headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }

    // ============================================
    // TEXT SEARCH - Full search across all entities
    // ============================================
    // "Ford Bronco 1966-1977 under 25k": the limits go to search_vehicles_within, the rest are the words to match.
    const bounds = queryType === 'text' ? parseBoundsQuery(trimmedQuery) : null;
    if (requestedSource === 'within' && !bounds) {
      return new Response(JSON.stringify({ success: false, error: 'Search pagination source does not match query', results: [] }),
        { status: 400, headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });
    }
    const tokens = tokenizeQuery(bounds?.words ?? trimmedQuery);
    const searchPattern = `%${escapeIlike(trimmedQuery)}%`;
    const allowedTypes = types || ['vehicle', 'organization', 'user', 'tag', 'external_identity'];

    // Optional filters are ANDed with eligibility and query matching in one OR
    // expression below, including combinations of location and body style.
    const vehicleMatchGroups = (): string[] => {
      const groups: string[] = [];
      if (locationFilter) {
        const loc = escapeIlike(escapePostgrestValue(locationFilter));
        if (locationFilter.length === 2) {
          // 2-letter state code
          groups.push(`state.ilike.${loc}`);
        } else {
          // City name or longer location string
          groups.push(`city.ilike.%${loc}%,state.ilike.%${loc}%,listing_location.ilike.%${loc}%`);
        }
      }
      if (bodyStyleFilter) {
        const bs = escapeIlike(escapePostgrestValue(bodyStyleFilter));
        groups.push(`body_style.ilike.%${bs}%,canonical_body_style.ilike.%${bs}%`);
      }
      return groups;
    };

    // Parallel searches
    const searches: Promise<void>[] = [];
    let vehiclePage = candidatePage<any>([], offset, sanitizedLimit);
    let vehicleSource: VehicleSource | null = null;
    let vehicleSearchFailed = false;
    const primaryVehicleIds = new Set<string>();
    // Position of each vehicle in search_vehicles_fts's relevance order. The SQL reader ranks
    // (match tier, term coverage, text rank, photos, freshness, for-sale, completeness, views);
    // these rows keep that order here instead of being re-scored by title heuristics or photos.
    const rpcRank = new Map<string, number>();
    const firstPage = offset === 0;
    const vehicleLimit = firstPage && allowedTypes.some(type => type !== 'vehicle')
      ? Math.max(sanitizedLimit - 6, Math.ceil(sanitizedLimit * 0.75)) : sanitizedLimit;

    // --- VEHICLES (full-text search with ts_rank) ---
    // The deep search below waits for this branch (vehicleSearchDone) and runs only when it found too few cars.
    let vehicleSearchDone: Promise<void> = Promise.resolve();
    if (allowedTypes.includes('vehicle')) {
      vehicleSearchDone = (async () => {
        // Convert query to tsquery format: "BMW M3 E30" → "BMW & M3 & E30"
        const searchTokens = await correctTokens(supabase, tokens);
        const tsqueryTerms = searchTokens.map(t => t.replace(/[^a-zA-Z0-9]/g, '')).filter(t => t.length > 0);
        const tsqueryStr = tsqueryTerms.join(' & ');

        let vehicles: any[] = [];

        const useCandidates = (rows: any[], source: VehicleSource) => {
          vehiclePage = candidatePage(rows, offset, vehicleLimit);
          vehicleSource = source;
          return vehiclePage.rows;
        };
        const directSearch = async () => {
          const { data, error } = await publicVehicleFilter(supabase.from('vehicles').select(VEHICLE_SELECT))
            .not('year', 'is', null).not('make', 'is', null).not('model', 'is', null)
            .textSearch('search_vector', tsqueryStr, { type: 'plain', config: 'english' })
            .order('id', { ascending: true }).range(offset, offset + vehicleLimit);
          if (error) throw new Error('Vehicle fallback search failed; retry the same page');
          return useCandidates(data || [], 'direct');
        };

        // Typed price limits are applied in the read, so a page is never filled with cars the visitor ruled out.
        // A failed first page falls back to the ordinary search below.
        const withinSearch = async (): Promise<boolean> => {
          const { data, error } = await supabase.rpc('search_vehicles_within', {
            p_words: tsqueryStr, p_price_min: bounds!.priceMin ?? null, p_price_max: bounds!.priceMax ?? null,
            p_year_min: bounds!.yearMin ?? null, p_year_max: bounds!.yearMax ?? null,
            p_limit: vehicleLimit + 1, p_offset: offset,
          });
          if (error) {
            if (requestedSource) throw new Error('Vehicle search within the typed limits failed; retry the same page');
            console.error('search_vehicles_within failed:', error.message);
            return false;
          }
          const ids = useCandidates(data || [], 'within').map((r: any) => r.vehicle_id);
          const byId = new Map((await publicVehiclesByIds(ids)).map((v: any) => [v.id, v]));
          vehicles = ids.filter((id: string) => byId.has(id)).map((id: string) => ({ ...(byId.get(id) as any), relevance: 0.9 }));
          vehicles.forEach((v: any, i: number) => rpcRank.set(v.id, i));
          return true;
        };

        // Continue the reader selected on page one. Never change sources after
        // consuming offsets: their populations/orderings are not interchangeable.
        const within = !!bounds && !!tsqueryStr && (requestedSource == null || requestedSource === 'within') && await withinSearch();
        if (within) {
          // vehicles are set, in the reader's order
        } else if (requestedSource === 'direct') {
          vehicles = await directSearch();
        } else if (requestedSource !== 'ilike' && tsqueryStr) {
          const { data, error } = await supabase.rpc('search_vehicles_fts', {
            query_text: tsqueryStr, limit_count: vehicleLimit + 1, offset_count: offset,
          });
          if (error) {
            if (!firstPage || requestedSource) throw new Error('Ranked vehicle search failed; retry the same page');
            vehicles = await directSearch();
          } else {
            // Consume raw candidates before relevance/display filters. This
            // uses the SQL reader's single ordered candidate stream.
            const ranked = useCandidates(data || [], 'ranked').filter((r: any) => (r.relevance || 0) >= 0.85);
            if (ranked.length) {
              const enriched = await publicVehiclesByIds(ranked.map((r: any) => r.id));
              const byId = new Map((enriched || []).map((v: any) => [v.id, v]));
              vehicles = ranked.map((r: any) => ({ ...byId.get(r.id), relevance: r.relevance })).filter((v: any) => v.id);
              vehicles.forEach((v: any, i: number) => rpcRank.set(v.id, i));
            }
          }
        }

        // ILIKE fallback — structured field matching is more reliable than FTS for
        // multi-token queries like "Porsche 997 GT3". Skip for single-token queries
        // when FTS already returned enough results (ILIKE on broad terms like "mustang"
        // scans 30K+ rows and takes 15+ seconds to sort).
        // Select ILIKE only on the first page; an explicit ILIKE continuation
        // keeps its sale_price/id order instead of switching to ranked search.
        // Skip a new ILIKE fallback when it does more harm than good:
        //  - single-token queries ("mustang"): the ranked FTS RPC already covers these,
        //    and broad ILIKE merges junk (e.g. "Mustang-Style Pedal Car") that then floats up.
        // First-page selection remains limited to multi-token precision queries.
        const skipIlike = within || requestedSource !== 'ilike' && (!firstPage || !!requestedSource || tokens.length < 2 || vehicles.length >= Math.ceil(vehicleLimit / 2));
        if (!skipIlike) {
          const yearMatch = trimmedQuery.match(/^(\d{4})\s+(.+)$/);
          const matchGroups = vehicleMatchGroups();
          let ilikeQuery = supabase
            .from('vehicles')
            .select(VEHICLE_SELECT)
            // Filter stub vehicles (no year/make/model) from search results
            .not('year', 'is', null)
            .not('make', 'is', null)
            .not('model', 'is', null);

          if (yearMatch) {
            // "1973 Porsche 911" → year=1973 AND (make|model ILIKE '%porsche 911%')
            const year = parseInt(yearMatch[1], 10);
            const rest = escapeIlike(escapePostgrestValue(yearMatch[2].toLowerCase()));
            ilikeQuery = ilikeQuery.eq('year', year);
            matchGroups.push(`make.ilike.%${rest}%,model.ilike.%${rest}%,color.ilike.%${rest}%`);
          } else if (tokens.length >= 2) {
            // Build filter: first token assumed to be make, rest is model — AND also try all
            // tokens against model independently (catches "Porsche 997 GT3" → model ILIKE '%997%')
            const t0 = escapeIlike(escapePostgrestValue(tokens[0]));
            // All tokens after the first joined as model substring
            const tRest = escapeIlike(escapePostgrestValue(tokens.slice(1).join(' ')));
            // Each individual token for broader model matching
            const tokenClauses = tokens
              .map(t => `model.ilike.%${escapeIlike(escapePostgrestValue(t))}%`)
              .join(',');

            matchGroups.push(
              // Primary: make=token[0], model contains rest
              `and(make.ilike.%${t0}%,model.ilike.%${tRest}%),` +
              // Reverse: model=token[0], make contains rest
              `and(model.ilike.%${t0}%,make.ilike.%${tRest}%),` +
              // Color + model/make: "white bronco" → color=white, model=bronco
              `and(color.ilike.%${t0}%,model.ilike.%${tRest}%),` +
              `and(color.ilike.%${t0}%,make.ilike.%${tRest}%),` +
              `and(model.ilike.%${t0}%,color.ilike.%${tRest}%),` +
              // Broad: make matches any token (e.g. "gt3" alone won't match but "porsche" will)
              `and(make.ilike.%${t0}%,${tokenClauses.split(',')[1] || tokenClauses})` +
              // Two-word make ("aston martin db4 gt zagato", "land rover defender"): the primary clause above looks
              // for a model containing "martin db4 gt zagato", which no correctly stored row has. Measured 2026-11-13:
              // that query returned 17 rows without the 1962 DB4 GT Zagato the ranked reader had found.
              (tokens.length >= 3
                ? `,and(make.ilike.%${t0} ${escapeIlike(escapePostgrestValue(tokens[1]))}%,` +
                  `model.ilike.%${escapeIlike(escapePostgrestValue(tokens.slice(2).join(' ')))}%)`
                : '')
            );
          } else {
            // Single token: search both make, model, and color
            const t = escapePostgrestValue(searchPattern);
            matchGroups.push(`make.ilike.${t},model.ilike.${t},color.ilike.${t}`);
          }

          const { data: ilikeResults, error: ilikeError } = await publicVehicleFilter(ilikeQuery, matchGroups)
            .order('sale_price', { ascending: false, nullsFirst: false })
            .order('id', { ascending: true })
            .range(offset, offset + vehicleLimit);

          if (ilikeError) {
            if (requestedSource === 'ilike') throw new Error('Vehicle precision search failed; retry the same page');
            console.error('ILIKE query error:', ilikeError.message);
          } else if (ilikeResults?.length || requestedSource === 'ilike') {
            // The selected ILIKE population now owns continuation as well. Rows the ranked reader already
            // returned on this first page stay in the page, ahead of the ILIKE rows (their relevance and
            // rpcRank are untouched): ILIKE matches only make/model/color text, so replacing the ranked page
            // dropped rows ranked on candidate edges and search_vector ("1975 k10" lost the 1975 Silverado K10).
            const rankedKept: any[] = firstPage && !requestedSource ? vehicles : [];
            const keptIds = new Set(rankedKept.map((v: any) => v.id));
            const ilikeRows = useCandidates(ilikeResults || [], 'ilike');
            vehicles = [...rankedKept, ...ilikeRows.filter((v: any) => !keptIds.has(v.id))];
          }
        }

        // Platform from events where discovery_source is null, before the scope filter reads it.
        if (vehicles?.length) await attachEventPlatforms(vehicles);

        // JS-level post-filter for location/body_style (FTS results bypass PostgREST filters)
        if (vehicles?.length && (locationFilter || bodyStyleFilter || vehicleScope)) {
          vehicles = vehicles.filter((v: any) => {
            if (!inVehicleScope(v)) return false;
            if (locationFilter) {
              const loc = locationFilter.toLowerCase();
              const matchesLoc = loc.length === 2
                ? (v.state || '').toLowerCase() === loc
                : [v.city, v.state, v.listing_location].some(
                    (f: string | null) => f && f.toLowerCase().includes(loc)
                  );
              if (!matchesLoc) return false;
            }
            if (bodyStyleFilter) {
              const bs = bodyStyleFilter.toLowerCase();
              if (!(v.body_style || '').toLowerCase().includes(bs) &&
                  !(v.canonical_body_style || '').toLowerCase().includes(bs)) return false;
            }
            return true;
          });
        }

        if (vehicles?.length) {
          // Deduplicate by ID only — year+make+model dedup incorrectly collapsed distinct
          // vehicles (e.g. all 1973 Porsche 911s became one result). ID dedup at the end
          // of the function handles final deduplication.
          const seenIds = new Set<string>();

          for (const v of vehicles) {
            if (seenIds.has(v.id)) continue;
            if (isNonAutomobile(v)) continue;
            seenIds.add(v.id);
            primaryVehicleIds.add(v.id);

            const titleLower = `${v.year} ${v.make} ${v.model}`.toLowerCase();
            const queryLower = trimmedQuery.toLowerCase();

            // Score based on match quality (rows from the ranked reader keep its relevance)
            let score = v.relevance || (v._from_ilike ? 0.75 : 0.5);
            if (rpcRank.has(v.id)) { /* ranked in SQL */ }
            else if (titleLower === queryLower) score = Math.max(score, 1.0);
            else if (titleLower.startsWith(queryLower)) score = Math.max(score, 0.9);
            else if (v.make?.toLowerCase() === queryLower || v.model?.toLowerCase() === queryLower) score = Math.max(score, 0.85);
            // Boost if ALL search terms appear in the title
            else if (tsqueryTerms.every(t => titleLower.includes(t.toLowerCase()))) score = Math.max(score, 0.8);

            // Boost user's own vehicles to the top of results
            if (userVehicleIds.has(v.id)) score = Math.max(score, 1.5);

            const price = v.sale_price || v.current_value || v.asking_price;
            results.push({
              id: v.id,
              type: 'vehicle',
              title: `${v.year || ''} ${v.make || ''} ${v.model || ''}`.trim() || 'Vehicle',
              subtitle: price ? `$${price.toLocaleString()}` : v.vin ? `VIN: ${v.vin.slice(-6)}` : undefined,
              image_url: v.primary_image_url,
              relevance_score: score,
              metadata: buildVehicleMetadata(v),
            });
          }
        }
      })();
      searches.push(vehicleSearchDone.catch(error => { vehicleSearchFailed = true; throw error; }));
    }

    // --- USER'S OWN VEHICLES (parallel search for authenticated users) ---
    if (firstPage && allowedTypes.includes('vehicle') && userVehicleIds.size > 0) {
      searches.push((async () => {
        // Fetch ALL user's vehicles, then client-side match against query
        // This avoids complex PostgREST filter issues and is fast (small set: <50 vehicles per user)
        const { data: userVehicles, error: uvError } = await supabase
          .from('vehicles')
          .select(VEHICLE_SELECT)
          .in('id', [...userVehicleIds]);

        if (!userVehicles?.length) return;

        const queryLower = trimmedQuery.toLowerCase();
        const queryTokens = tokenizeQuery(trimmedQuery);

        for (const v of userVehicles) {
          if (isNonAutomobile(v)) continue;
          // Check if this vehicle matches the search query (client-side)
          const fields = [
            v.year?.toString(),
            v.make,
            v.model,
            v.color,
            v.vin,
          ].filter(Boolean).map((s: string) => s.toLowerCase());
          const allText = fields.join(' ');

          const matches = queryTokens.every(t => allText.includes(t));
          if (!matches) continue;

          const price = v.sale_price || v.current_value || v.asking_price;
          results.push({
            id: v.id,
            type: 'vehicle' as const,
            title: `${v.year || ''} ${v.make || ''} ${v.model || ''}`.trim() || 'Vehicle',
            subtitle: price ? `$${price.toLocaleString()}` : v.vin ? `VIN: ${v.vin.slice(-6)}` : undefined,
            image_url: v.primary_image_url,
            relevance_score: 1.5, // Always boost user's own vehicles to top
            metadata: buildVehicleMetadata(v),
          });
        }
      })());
    }

    // --- ORGANIZATIONS ---
    if (firstPage && allowedTypes.includes('organization')) {
      searches.push((async () => {
        const { data: orgs } = await supabase
          .from('businesses')
          .select('id, business_name, business_type, slug, website, logo_url, city, state, country')
          .eq('is_public', true)
          .ilike('business_name', searchPattern)
          .limit(Math.ceil(sanitizedLimit / 4));

        for (const org of orgs || []) {
          const nameLower = (org.business_name || '').toLowerCase();
          const queryLower = trimmedQuery.toLowerCase();

          let score = 0.5;
          if (nameLower === queryLower) score = 1.0;
          else if (nameLower.startsWith(queryLower)) score = 0.9;

          const location = [org.city, org.state || org.country].filter(Boolean).join(', ');
          let websiteHost: string | undefined;
          if (org.website) {
            try { websiteHost = new URL(org.website).hostname; } catch { /* malformed URL */ }
          }

          // Format business type label
          const typeLabel = org.business_type === 'collection' ? 'Collection'
            : org.business_type === 'dealership' || org.business_type === 'dealer' ? 'Dealer'
            : org.business_type === 'auction_house' ? 'Auction House'
            : org.business_type ? org.business_type.replace(/_/g, ' ').replace(/\b\w/g, (c: string) => c.toUpperCase())
            : null;

          results.push({
            id: org.id,
            type: 'organization',
            title: org.business_name,
            subtitle: typeLabel ? `${typeLabel} · ${location || websiteHost || ''}` : (location || websiteHost),
            image_url: org.logo_url,
            relevance_score: score,
            metadata: { website: org.website, business_type: org.business_type, slug: org.slug }
          });
        }
      })());
    }

    // --- USERS/PROFILES ---
    if (firstPage && allowedTypes.includes('user')) {
      searches.push((async () => {
        const { data: profiles } = await supabase
          .from('profiles')
          .select('id, username, full_name, avatar_url, bio')
          .or(`username.ilike."${escapePostgrestValue(searchPattern)}",full_name.ilike."${escapePostgrestValue(searchPattern)}"`)
          .limit(Math.ceil(sanitizedLimit / 4));

        for (const p of profiles || []) {
          const displayName = p.full_name || p.username || 'User';
          const matchField = (p.full_name || '').toLowerCase().includes(trimmedQuery.toLowerCase())
            ? p.full_name : p.username;

          let score = 0.5;
          if (matchField?.toLowerCase() === trimmedQuery.toLowerCase()) score = 1.0;
          else if (matchField?.toLowerCase().startsWith(trimmedQuery.toLowerCase())) score = 0.85;

          results.push({
            id: p.id,
            type: 'user',
            title: displayName,
            subtitle: p.username ? `@${p.username}` : undefined,
            description: p.bio?.slice(0, 100),
            image_url: p.avatar_url,
            relevance_score: score,
            metadata: { username: p.username }
          });
        }
      })());
    }

    // --- EXTERNAL IDENTITIES (BaT users, etc.) ---
    if (firstPage && allowedTypes.includes('external_identity')) {
      searches.push((async () => {
        // The table's columns are handle and display_name. The select named username and avatar_url, which do
        // not exist, so PostgREST refused every call and identity search returned nothing from 2026-01-23 until
        // 2026-10-14; the error is now logged instead of swallowed.
        const { data: identities, error: identityError } = await supabase
          .from('external_identities')
          .select('id, handle, display_name, platform, profile_url')
          .or(`handle.ilike."${escapePostgrestValue(searchPattern)}",display_name.ilike."${escapePostgrestValue(searchPattern)}"`)
          .limit(Math.ceil(sanitizedLimit / 4));
        if (identityError) console.error('universal-search: external identity search failed', identityError.message);

        for (const ei of identities || []) {
          const displayName = ei.display_name || ei.handle || 'Unknown';

          results.push({
            id: `external_${ei.id}`,
            type: 'external_identity',
            title: displayName,
            subtitle: `${ei.platform} ${ei.handle ? `@${ei.handle}` : ''}`.trim(),
            image_url: undefined,
            relevance_score: 0.6,
            metadata: { platform: ei.platform, profile_url: ei.profile_url }
          });
        }
      })());
    }

    // --- TAGS/CATEGORIES (squarebody, etc.) ---
    if (firstPage && allowedTypes.includes('tag')) {
      searches.push((async () => {
        // Search in image_tags for common tags (repointed from ghost vehicle_image_tags 2026-07-12)
        const { data: tags } = await supabase
          .from('image_tags')
          .select('tag_name, confidence')
          .ilike('tag_name', searchPattern)
          .order('confidence', { ascending: false })
          .limit(10);

        // Dedupe and create tag results.
        // image_tags.confidence is an integer 0-100; normalize to 0-1 to match the
        // relevance_score scale used elsewhere in this function.
        const uniqueTags = new Map<string, number>();
        for (const t of tags || []) {
          const name = t.tag_name.toLowerCase();
          if (!uniqueTags.has(name)) {
            uniqueTags.set(name, (t.confidence ?? 50) / 100);
          }
        }

        for (const [tagName, confidence] of uniqueTags) {
          results.push({
            id: `tag_${tagName}`,
            type: 'tag',
            title: tagName.charAt(0).toUpperCase() + tagName.slice(1),
            subtitle: 'Category / Tag',
            relevance_score: confidence * 0.7,
            metadata: { tag: tagName }
          });
        }
      })());
    }

    // --- DEEP SEARCH (comments, descriptions, evidence via vehicle_search_index) ---
    // Deep and fuzzy rows carry no listing state, so a scoped search skips them.
    if (firstPage && !vehicleScope && allowedTypes.includes('vehicle') && queryType === 'text') {
      searches.push((async () => {
        try {
          // search_vehicles_deep ranks every text match in vehicle_search_index (1.6 GB): 'porsche 911' matched
          // 17,952 rows and took 35.5 s, holding every search to that (2026-09-28: 'porsche 911' 42–55 s end to
          // end). It adds description / comment / evidence matches, which a make-model query already answered
          // by the main vehicle search does not need: run it only when that search found fewer than half a page.
          await vehicleSearchDone;
          const vehicleSlots = Math.max(sanitizedLimit - 6, Math.ceil(sanitizedLimit * 0.75));
          if (results.filter(r => r.type === 'vehicle').length >= Math.ceil(vehicleSlots / 2)) return;
          const { data: deepResults, error: deepErr } = await supabase.rpc('search_vehicles_deep', {
            p_query: trimmedQuery,
            p_limit: 20,
            p_offset: 0,
          });
          if (deepErr || !deepResults?.length) return;
          const deepCandidates = deepResults.slice(0, 20);
          const eligibleParents = await publicVehiclesByIds(
            deepCandidates.map((d: any) => d.vehicle_id), 'id, canonical_vehicle_type, canonical_body_style, sale_status, auction_outcome, asking_price, discovery_source');
          const eligible = new Map(eligibleParents.filter((v: any) => !isNonAutomobile(v)).map((v: any) => [v.id, v]));
          for (const d of deepCandidates) {
            const parent: any = eligible.get(d.vehicle_id);
            if (!parent) continue;
            if (isNonAutomobile(d)) continue;
            // Only add if not already in results (the main vehicle search may have found it too)
            if (results.some(r => r.id === d.vehicle_id)) {
              // If already present, enrich with match_source info
              const existing = results.find(r => r.id === d.vehicle_id);
              if (existing && d.match_source && d.match_source !== 'vehicle') {
                existing.metadata = existing.metadata || {};
                existing.metadata.deep_match_source = d.match_source;
                existing.metadata.deep_snippet = d.snippet;
                // Boost score slightly for multi-source match (not for rows ranked in SQL)
                if (!rpcRank.has(existing.id)) existing.relevance_score = Math.min(existing.relevance_score + 0.1, 1.5);
              }
              continue;
            }

            const price = d.sale_price;
            results.push({
              id: d.vehicle_id,
              type: 'vehicle',
              title: `${d.year || ''} ${d.make || ''} ${d.model || ''}`.trim() || 'Vehicle',
              subtitle: price ? `$${Number(price).toLocaleString()}` : d.vin ? `VIN: ${d.vin.slice(-6)}` : undefined,
              image_url: d.primary_image_url,
              relevance_score: Math.max(d.relevance || 0.6, 0.6),
              metadata: {
                year: d.year,
                make: d.make,
                model: d.model,
                vin: d.vin,
                sale_price: price ? Number(price) : null,
                asking_price: parent.asking_price ?? null,
                sale_status: parent.sale_status || undefined,
                auction_outcome: parent.auction_outcome || undefined,
                source: listingSource(parent),
                primary_image_url: d.primary_image_url,
                deep_match_source: d.match_source,
                deep_snippet: d.snippet,
              },
            });
          }
        } catch (e) {
          if (e instanceof PublicVehicleReadError) { vehicleSearchFailed = true; throw e; }
          console.error('Deep search failed (non-fatal):', e);
        }
      })());
    }

    // Wait for all searches - use allSettled so one failure doesn't kill others
    const settled = await Promise.allSettled(searches);
    for (const r of settled) {
      if (r.status === 'rejected') {
        console.error('Search category failed:', r.reason?.message || r.reason);
      }
    }

    if (vehicleSearchFailed) throw new Error('Vehicle search failed; retry the same page');

    // Sort by relevance. Other results get a photo boost; vehicles ranked in SQL already weigh
    // photos, so they get the same flat boost and keep their SQL order among themselves.
    const effectiveScore = (r: SearchResult) =>
      r.relevance_score + (rpcRank.has(r.id) || r.image_url ? 0.15 : 0);
    const compareResults = (a: SearchResult, b: SearchResult) =>
      effectiveScore(b) - effectiveScore(a)
      || (rpcRank.get(a.id) ?? Number.MAX_SAFE_INTEGER) - (rpcRank.get(b.id) ?? Number.MAX_SAFE_INTEGER)
      || a.id.localeCompare(b.id);
    results.sort(compareResults);

    // --- FUZZY FALLBACK (typo tolerance) ---
    // If we have fewer than 3 vehicle results, try trigram fuzzy search
    if (firstPage && !vehicleScope && allowedTypes.includes('vehicle') && queryType === 'text' && results.filter(r => r.type === 'vehicle').length < 3) {
      try {
        const { data: fuzzyResults } = await supabase.rpc('search_vehicles_fuzzy', {
          p_query: trimmedQuery,
          p_limit: 10,
        });
        if (fuzzyResults?.length) {
          const fuzzyCandidates = fuzzyResults.slice(0, 10);
          const eligibleParents = await publicVehiclesByIds(
            fuzzyCandidates.map((f: any) => f.vehicle_id), 'id, canonical_vehicle_type, canonical_body_style, sale_status, auction_outcome, asking_price, discovery_source');
          const eligible = new Map(eligibleParents.filter((v: any) => !isNonAutomobile(v)).map((v: any) => [v.id, v]));
          for (const f of fuzzyCandidates) {
            const parent: any = eligible.get(f.vehicle_id);
            if (!parent) continue;
            if (isNonAutomobile(f)) continue;
            if (results.some(r => r.id === f.vehicle_id)) continue;
            const price = f.sale_price;
            results.push({
              id: f.vehicle_id,
              type: 'vehicle',
              title: `${f.year || ''} ${f.make || ''} ${f.model || ''}`.trim() || 'Vehicle',
              subtitle: price ? `$${Number(price).toLocaleString()}` : undefined,
              image_url: f.primary_image_url,
              relevance_score: f.relevance || 0.5,
              metadata: {
                year: f.year, make: f.make, model: f.model, vin: f.vin,
                sale_price: price ? Number(price) : null,
                asking_price: parent.asking_price ?? null,
                sale_status: parent.sale_status || undefined,
                auction_outcome: parent.auction_outcome || undefined,
                source: listingSource(parent),
                primary_image_url: f.primary_image_url,
                deep_match_source: 'fuzzy',
              },
            });
          }
          // Re-sort after adding fuzzy results
          results.sort(compareResults);
        }
      } catch (e) {
        if (e instanceof PublicVehicleReadError) throw e;
        console.error('Fuzzy search failed (non-fatal):', e);
      }
    }

    // Keep every displayed primary candidate already consumed by next_offset.
    const dedupedResults = preservePrimaryPage(results, primaryVehicleIds, sanitizedLimit);
    await markPrices(dedupedResults);

    // A single match is normal for a vintage VIN. Local suggestions can
    // also accompany an empty server page, so offer help without denying a match.
    const aiSuggestion = firstPage && includeAI && dedupedResults.length === 0 && trimmedQuery.length > 2
      ? 'Try searching for a specific year, make, or model.'
      : undefined;

    // Clean year-make-model query → auto-register cohort subject + attach card.
    // Only runs when parseCohort succeeds (never for VINs, URLs, bare years, or
    // single-word queries). Failures are swallowed inside buildCohortCard.
    const cohortCard = offset === 0 ? await buildCohortCard(supabase, trimmedQuery) : undefined;

    return new Response(JSON.stringify({
      success: true,
      results: dedupedResults,
      query_type: 'text',
      total_count: null,
      ai_suggestion: aiSuggestion,
      cohort_card: cohortCard,
      search_time_ms: Date.now() - startTime,
      meta: {
        total_count: null,
        returned_count: dedupedResults.length,
        offset,
        limit: sanitizedLimit,
        has_more: vehiclePage.has_more,
        pagination_limited: vehiclePage.pagination_limited,
        next_offset: vehiclePage.next_offset,
        vehicle_source: vehicleSource,
        consumed_candidates: vehiclePage.consumed,
        pagination_scope: 'primary_vehicle_candidates',
      },
    }), { headers: { ...corsHeaders, ...rlHeaders, 'Content-Type': 'application/json' } });

  } catch (error: any) {
    console.error('Universal search error:', error);
    return new Response(JSON.stringify({
      success: false,
      error: error?.message || String(error),
      results: [],
      query_type: 'text',
      total_count: 0,
      search_time_ms: Date.now() - startTime
    }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' }
    });
  }
});
