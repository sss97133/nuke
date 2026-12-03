/**
 * feed-query/activity.ts — the activity segment of the one feed (feed consolidation step 2).
 *
 * The home feed is vehicle-grain (vehicle_valuation_feed, rebuilt every 2 h), so a new
 * listing, or a sale, never appears as a feed item until the vehicle's MV row changes.
 * Step 1 (migration 20261203050000, PR #4361) added the reader-side view
 * public.feed_event_items over vehicle_events: one item per qualified episode
 * (new_listing = event_status 'active', sold = event_status 'sold'), all sources in
 * one shape, joined to the MV for card identity/price/image. This module is the
 * feed-query reader for that view.
 *
 * Contract: feed-query with { segment: "activity" } returns the SAME response shape
 * as the default mode — { items, next_cursor, total_estimate, stats } — with items
 * in the activity shape below. The default (vehicle-grain) path is untouched when
 * segment is absent. An unknown segment value is a 400, never a silent fall-through
 * to the vehicle feed.
 *
 * Paging: keyset on the view's indexed grain, (event_at DESC, event_id ASC) — the
 * same `${value}::${id}` cursor shape the vehicle path uses. event_at is the view's
 * coalesced market time (sold_at/ended_at for sold, started_at for new listings).
 * Rows dated more than 14 days out are excluded, mirroring the vehicle path's
 * newest-sort guard: live check 2026-12-03 showed sold rows dated 2028/2034
 * (source sbx) topping an unbounded event_at DESC read of the view.
 * Filters: item_types (subset of new_listing|sold; anything else is dropped, and an
 * all-invalid list is a 400 via parse returning no types only when the caller sent
 * some) and included_sources / excluded_sources on source_platform, sanitized with
 * the vehicle path's rule (exact keys, "_" is literal — stripping it turned
 * facebook_marketplace into facebookmarketplace and matched nothing).
 *
 * price_change / new_images are NOT here: step 1's view deliberately excludes them
 * (price_change needs the vehicle_price_history join; new_images is a 66.9 M-row
 * fold) — they arrive as their own view/PR steps, not as branches in this reader.
 */

export const ACTIVITY_ITEM_TYPES = ["new_listing", "sold"] as const;
export type ActivityItemType = (typeof ACTIVITY_ITEM_TYPES)[number];

export interface FeedEventItemRow {
  event_id: string;
  item_type: string;
  vehicle_id: string;
  source_platform: string | null;
  source_listing_id: string | null;
  source_url: string | null;
  event_type: string | null;
  event_status: string | null;
  price_kind: string | null;
  current_price: number | null;
  buy_now_price: number | null;
  final_price: number | null;
  currency_code: string | null;
  event_at: string | null;
  created_at: string | null;
  year: number | null;
  make: string | null;
  model: string | null;
  series: string | null;
  trim: string | null;
  primary_image_url: string | null;
  thumbnail_url: string | null;
  display_price: number | null;
}

export const ACTIVITY_COLUMNS =
  "event_id, item_type, vehicle_id, source_platform, source_listing_id, source_url, " +
  "event_type, event_status, price_kind, current_price, buy_now_price, final_price, " +
  "currency_code, event_at, created_at, year, make, model, series, trim, " +
  "primary_image_url, thumbnail_url, display_price";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Same source-key rule as the vehicle path in index.ts: keep only characters real
 *  source keys use; matching is exact (in / not.in), never LIKE. */
export function activitySourceKey(s: string): string {
  return s.replace(/[^A-Za-z0-9 ._&-]/g, "").trim();
}

export interface ActivityRequest {
  limit: number;
  itemTypes: ActivityItemType[];
  includedSources: string[];
  excludedSources: string[];
  cursorVal: string | null;
  cursorId: string | null;
}

/** Parse + validate the activity fields of a feed-query body. Returns an error
 *  string for a malformed request (bad cursor id, item_types present but none
 *  valid), otherwise the normalized request. */
export function parseActivityRequest(body: {
  limit?: number;
  item_types?: string[];
  included_sources?: string[];
  excluded_sources?: string[];
  cursor?: string;
}): { request: ActivityRequest } | { error: string } {
  const limit = Math.min(Math.max(body.limit ?? 50, 1), 200);

  let itemTypes: ActivityItemType[] = [...ACTIVITY_ITEM_TYPES];
  if (body.item_types !== undefined) {
    if (!Array.isArray(body.item_types)) return { error: "item_types must be an array" };
    itemTypes = body.item_types.filter(
      (t): t is ActivityItemType => (ACTIVITY_ITEM_TYPES as readonly string[]).includes(t),
    );
    if (itemTypes.length === 0) {
      return { error: `item_types must include at least one of: ${ACTIVITY_ITEM_TYPES.join(", ")}` };
    }
  }

  const clean = (xs?: string[]) =>
    Array.isArray(xs) ? xs.map(activitySourceKey).filter(Boolean).slice(0, 50) : [];
  const includedSources = clean(body.included_sources);
  const excludedSources = clean(body.excluded_sources);

  let cursorVal: string | null = null;
  let cursorId: string | null = null;
  if (body.cursor) {
    const [val, id] = body.cursor.split("::");
    if (!val || !id || Number.isNaN(Date.parse(val)) || !UUID_RE.test(id)) {
      return { error: "Invalid cursor" };
    }
    cursorVal = val;
    cursorId = id;
  }

  return { request: { limit, itemTypes, includedSources, excludedSources, cursorVal, cursorId } };
}

/** The price a card shows for an activity item: a sale shows what it sold for, a
 *  new listing shows its live asking/current price, and the MV's display_price is
 *  the fallback when the episode carries neither. */
export function activityDisplayPrice(row: FeedEventItemRow): number | null {
  if (row.item_type === "sold") return row.final_price ?? row.display_price ?? row.current_price ?? null;
  return row.current_price ?? row.buy_now_price ?? row.display_price ?? null;
}

/** Map one feed_event_items row to the activity item shape. `id` is the vehicle id
 *  (the card's identity, as in the vehicle path); `event_id` keeps the episode's
 *  own identity so two episodes of one vehicle stay distinct items. */
export function activityItem(row: FeedEventItemRow) {
  return {
    id: row.vehicle_id,
    event_id: row.event_id,
    item_type: row.item_type,
    year: row.year,
    make: row.make,
    model: row.model,
    series: row.series,
    trim: row.trim,
    display_price: activityDisplayPrice(row),
    price_source: row.item_type === "sold" ? "sale" : (row.price_kind ?? "listing"),
    current_price: row.current_price,
    buy_now_price: row.buy_now_price,
    final_price: row.final_price,
    currency_code: row.currency_code,
    thumbnail_url: row.thumbnail_url ?? row.primary_image_url ?? null,
    primary_image_url: row.primary_image_url ?? null,
    discovery_source: row.source_platform,
    discovery_url: row.source_url,
    listing_url: row.source_url,
    source_listing_id: row.source_listing_id,
    event_type: row.event_type,
    listing_status: row.event_status,
    is_sold: row.item_type === "sold",
    event_at: row.event_at,
    created_at: row.created_at,
  };
}

export function activityCursor(last: FeedEventItemRow): string {
  return `${last.event_at}::${last.event_id}`;
}

/** Run the activity query against feed_event_items. Never throws: a query error is
 *  returned for the handler to map (timeout -> 503, other -> 500, as the vehicle
 *  path does). */
export async function fetchActivitySegment(
  // deno-lint-ignore no-explicit-any
  supabase: any,
  request: ActivityRequest,
  now: Date = new Date(),
): Promise<
  | { items: ReturnType<typeof activityItem>[]; next_cursor: string | null }
  // deno-lint-ignore no-explicit-any
  | { error: any }
> {
  const horizon = new Date(now.getTime() + 14 * 24 * 60 * 60 * 1000).toISOString();
  let query = supabase
    .from("feed_event_items")
    .select(ACTIVITY_COLUMNS)
    .in("item_type", request.itemTypes)
    .lte("event_at", horizon)
    .order("event_at", { ascending: false })
    .order("event_id", { ascending: true });

  if (request.includedSources.length > 0) {
    query = query.in("source_platform", request.includedSources);
  }
  if (request.excludedSources.length > 0) {
    const list = request.excludedSources.map((s) => `"${s}"`).join(",");
    // not.in drops NULL source_platform rows; excluding a source must not hide unsourced items.
    query = query.or(`source_platform.is.null,source_platform.not.in.(${list})`);
  }
  if (request.cursorVal && request.cursorId) {
    query = query.or(
      `event_at.lt.${request.cursorVal},and(event_at.eq.${request.cursorVal},event_id.gt.${request.cursorId})`,
    );
  }

  const { data, error } = await query.limit(request.limit + 1);
  if (error) return { error };

  const rows = (data ?? []) as FeedEventItemRow[];
  const hasMore = rows.length > request.limit;
  const pageRows = hasMore ? rows.slice(0, request.limit) : rows;
  return {
    items: pageRows.map(activityItem),
    next_cursor: hasMore && pageRows.length > 0 ? activityCursor(pageRows[pageRows.length - 1]) : null,
  };
}
