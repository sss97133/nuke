import { vehicleEventWriterFor } from "../_shared/vehicleEventWrite.ts";
import type { IntakeBudget } from "./ledger.ts";
import { purplewaveDescription, purplewaveName } from "./purplewaveDescription.ts";
import { retainFetchedCapture } from "../_shared/archiveFetch.ts";

export const PURPLEWAVE_METHOD = "purplewave_public_snapshot_v1";
// Publisher payment terms inspected 2026-11-08; this is house currency evidence, not an API currency field.
const CURRENCY_SOURCE = "https://www.purplewave.com/auction/legal/terms";
/** More lots than the house lists (477 on 2026-12-31): its whole open list is one answer, so no lot can sit on a page behind another. */
const LIST_SIZE = 1000;
// A lot invokes identity intake plus observation intake (and their nested calls).
// The first live pass hit the platform trace limit at attempt18. Leave headroom
// under that shared call budget; the next poll goes on with the lots still without a record.
const MAX_NATIVE_LOTS = 8;
const writeEpisode = vehicleEventWriterFor("poll-listing-feeds:purplewave");
type Row = Record<string, unknown>;
type PageCapture = { id: string; sha256: string; read_at: string };
const text = (v: unknown) => typeof v === "string" && v.trim() ? v.trim() : null;
/** The house writes some of its numbers as text: the closing times of one sale, from 2026-12-30. */
const number = (v: unknown) => typeof v === "number" ? (Number.isFinite(v) ? v : null)
  : typeof v === "string" && /^\d{1,15}(\.\d+)?$/.test(v.trim()) ? Number(v) : null;
const time = (v: unknown) => {
  const n = number(v);
  return n !== null && n > 0 && n < 10_000_000_000 ? new Date(n * 1000).toISOString() : null;
};

/** Lots of the publisher's passenger-vehicle category, not its general equipment inventory. */
function listUrl(dateType: "upcoming" | "past", sale?: string): string {
  const params = new URLSearchParams({ searchType: "all", dateType,
    filters: `industry_category_id:277${sale ? `;auction:${sale}` : ""}`, page: "1", perPage: String(LIST_SIZE), showHalted: "false" });
  params.sort();
  return `https://www.purplewave.com/v1/search/search?${params}`;
}
/** Every open lot. */
export const purplewaveListUrl = () => listUrl("upcoming");
/** Every lot of one sale that is over, with its result. */
export const purplewaveResultsUrl = (sale: string) => listUrl("past", sale);

/** Resolve publisher-supplied filenames against its supplied photo directory. */
export function purplewaveImages(r: Row, item: string): string[] {
  const base = text(r.image_url) ?? text(r.securebaseurl);
  if (!base) return [];
  let directory: URL;
  try { directory = new URL(base); } catch { return []; }
  if (directory.protocol !== "https:" || directory.hostname !== "d323w7klwy72q3.cloudfront.net"
    || directory.port || directory.username || directory.password || directory.search || directory.hash
    || !/^\/i\/a\/\d{4}\/[A-Za-z0-9_-]+\/?$/.test(directory.pathname)) return [];
  const files = Array.isArray(r.image_files) ? r.image_files
    : typeof r.images === "string" ? r.images.trim().split(/\s+/) : [];
  const primary = text(r.image);
  const names = primary ? [primary, ...files] : files;
  const ownPhoto = new RegExp(`^${item}[A-Z]*\\.(?:JPG|JPEG|PNG)$`, "i");
  return [...new Set(names.filter((name): name is string =>
    typeof name === "string" && ownPhoto.test(name)))].map(name => `${base.replace(/\/$/, "")}/${name}`);
}

export type PurplewaveLot = ReturnType<typeof purplewaveLot>;
export function purplewaveLot(raw: unknown, readAt: string) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw Error("invalid PurpleWave lot");
  const r = raw as Row, auction = text(r.auction), item = text(r.item);
  const closed = number(r.closed), saleClosed = number(r.auction_closed);
  const year = number(r.year), make = text(r.make), model = text(r.model), end = time(r.endtime);
  const bid = number(r.current_bid), count = number(r.bid_count);
  if (!auction || !/^\d{6}[A-Z]?$/.test(auction) || !item || !/^[A-Z]{2}\d{4}$/.test(item)
    || (year !== null && year !== 0 && (!Number.isInteger(year) || year < 1885 || year > new Date(readAt).getUTCFullYear() + 2))
    || !end || !Number.isFinite(Date.parse(readAt)) || bid === null || bid < 0 || count === null || !Number.isInteger(count) || count < 0
    || ![0, 1].includes(closed as number) || ![0, 1].includes(saleClosed as number) || number(r.halted) !== 0
    || number(r.industry_category_id) !== 277) throw Error("PurpleWave lot identity/state incomplete");
  const url = `https://www.purplewave.com/auction/${auction}/item/${item}`;
  const images = purplewaveImages(r, item);
  return { raw: r, auction, item, key: `${auction}:${item}`, url, year, make, model, end, bid, count, nextBid: number(r.next_bid), pageCapture: null as PageCapture | null,
    // the sale's own terms: "All items sell regardless of price"
    noReserve: /\bsell regardless of price\b/i.test(text(r.summary) ?? ""),
    title: [year || null, make, model].filter(Boolean).join(" ") || `PurpleWave ${item}`, readAt, bidAt: time(r.winning_bid_time),
    ...purplewaveDescription(r.new_description, r.vin), name: purplewaveName(r.new_description, year), image: images[0] ?? null, images,
    // Soft-close extension clocks can move. Only the publisher's terminal flags end a lot.
    closed: closed === 1 || saleClosed === 1 };
}

/** A lot's link as its car holds it (ingest stores a link without the www), from its key "<auction>:<item>". */
export const purplewaveCarLink = (key: string) => `https://purplewave.com/auction/${key.replace(":", "/item/")}`;

/** What a car's origin_metadata says about the bidding: the standing bid, or what the first bid has to be while there is none. */
export const purplewaveBidding = (lot: PurplewaveLot) => ({ bid_count: lot.count, currency: "USD", currency_source: CURRENCY_SOURCE,
  current_bid: lot.count > 0 ? lot.bid : lot.nextBid, current_bid_kind: lot.count > 0 ? "high_bid" : lot.nextBid ? "opening_price" : "unknown",
  ...(lot.noReserve ? { no_reserve: true } : {}) });

/**
 * All lots of a list, in one request. A lot that cannot be read is named and costs the others nothing: from 2026-12-30 five lots
 * of one sale, first on the first page, stopped every read of the house.
 */
async function readLots(url: string, fetcher: typeof fetch, signal: AbortSignal) {
  const response = await fetcher(url, { signal,
    headers: { Accept: "application/json", "User-Agent": "NukeListingCollector/1.0 (+https://nuke.ag)" } }); // guardrail-allow: raw-fetch (public JSON API)
  if (!response.ok) throw Error(`PurpleWave HTTP ${response.status}; no fallback`);
  const body = await response.json(), readAt = new Date().toISOString();
  // a search with one hit answers with the lot itself, not with a list of one (sale 261111)
  const raw = Array.isArray(body) ? body : body?.item ? [body] : null;
  if (!raw) throw Error("PurpleWave response is not a lot array");
  const lots = new Map<string, PurplewaveLot>(), unread: string[] = [];
  for (const r of raw) {
    try { const lot = purplewaveLot(r, readAt); lots.set(lot.key, lot); }
    catch { unread.push(`${String(r?.auction ?? "?").slice(0, 12)}:${String(r?.item ?? "?").slice(0, 12)}`); }
  }
  return { lots: [...lots.values()], unread, readAt, cut: raw.length >= LIST_SIZE };
}

/** The house's whole open list. An answer without a readable lot is an error, never an empty house. */
export async function readPurplewaveList(fetcher: typeof fetch = fetch, signal: AbortSignal = AbortSignal.timeout(15_000)) {
  const list = await readLots(purplewaveListUrl(), fetcher, signal);
  if (!list.lots.length) throw Error(`PurpleWave list has no readable lot (${list.unread.length} returned)`);
  return list;
}

/** The lots of a sale that is over; none while the house has not published its results. */
export const readPurplewaveResults = (sale: string, fetcher: typeof fetch = fetch, signal: AbortSignal = AbortSignal.timeout(20_000)) =>
  readLots(purplewaveResultsUrl(sale), fetcher, signal);

export function purplewaveObservation(lot: ReturnType<typeof purplewaveLot>, vehicleId?: string) {
  return { source_slug: "purplewave", kind: "listing", vehicle_id: vehicleId, observed_at: lot.readAt,
    source_url: lot.url, source_identifier: `${PURPLEWAVE_METHOD}:${lot.key}:${lot.readAt}`,
    extraction_method: PURPLEWAVE_METHOD, defer_analysis: true,
    ...(lot.pageCapture ? { raw_source_ref: `listing_page_snapshots:${lot.pageCapture.id}` } : {}),
    content_text: lot.description || lot.title,
    structured_data: { capture_kind: "auction_state_snapshot", individual_bid: false, source_claims_only: true,
      auction_id: lot.auction, native_item_id: lot.item, current_bid: lot.bid, bid_count: lot.count,
      currency: "USD", currency_source: CURRENCY_SOURCE,
      vin: lot.vin, vin_evidence: lot.vin_evidence,
      ...(lot.mileage !== null ? { mileage: lot.mileage, mileage_evidence: "house label: Miles: <n> on odometer" } : {}),
      ...(lot.transmission ? { transmission: lot.transmission } : {}),
      auction_end_date: lot.end, latest_bid_at: lot.bidAt, source_event_time_status: "snapshot_not_event",
      source_payload: lot.raw },
    extraction_metadata: { clock_basis: "public_api_received_at", received_at: lot.readAt, source_page_capture: lot.pageCapture,
      coverage: "open_passenger_vehicle_list; this lot's state at the read, not its bid history", paid_calls: 0 } };
}

export function purplewaveProjection(lot: ReturnType<typeof purplewaveLot>, row: any, observationId: string) {
  if (row?.platform_source !== "purplewave" || typeof row.listing_url !== "string"
    || row.listing_url.replace("https://purplewave.com/", "https://www.purplewave.com/").replace(/\/$/, "") !== lot.url
    || row.deleted_at != null || ["sold", "not_sold", "no_sale", "reserve_not_met", "cancelled", "withdrawn"].includes(row.sale_status)) return null;
  const prior = Date.parse(row.origin_metadata?.purplewave_observed_at ?? "");
  if (Number.isFinite(prior) && prior > Date.parse(lot.readAt)) return null;
  return { high_bid: lot.count > 0 ? Math.floor(lot.bid) : null, auction_end_date: lot.end,
    ...(lot.description && row.description === lot.raw.new_description && row.description !== lot.description
      ? { description: lot.description } : {}),
    // The house's own name for the lot is the first line of its description; the page has no other title.
    ...(row.title == null && lot.name ? { title: lot.name } : {}),
    auction_status: lot.closed ? "ended" : "active", sale_status: lot.closed ? "ended" : "auction_live",
    origin_metadata: { ...(row.origin_metadata ?? {}), purplewave_observed_at: lot.readAt,
      purplewave_observation_id: observationId, ...purplewaveBidding(lot) }, updated_at: lot.readAt };
}

/** Apply the same invocation deadline to every query, including the shared episode writer. */
function boundedDb(db: any, signal: AbortSignal) {
  return { functions: { invoke: (name: string, options: any) => db.functions.invoke(name, { ...options, signal }) },
    from: (table: string) => new Proxy(db.from(table), { get(target, name) {
      const member = target[name];
      if (typeof member !== "function") return member;
      return (...args: unknown[]) => { const next = member.apply(target, args); return next?.abortSignal ? next.abortSignal(signal) : next; };
    } }) };
}

/** Reuse the intake's identity resolver; never submit the current bid as an asking/sale price. */
export async function landPurplewaveLot(client: any, lot: ReturnType<typeof purplewaveLot>, signal = AbortSignal.timeout(30_000)) {
  signal.throwIfAborted();
  const db = boundedDb(client, signal);
  if (!lot.year || !lot.make || !lot.model) {
    // A source with an unknown year/make stays an attributed unresolved blip.
    // Do not invent identity from an equipment title or use a fuzzy YMM match.
    const pending = await db.functions.invoke("ingest-observation", { body: purplewaveObservation(lot) });
    if (pending.error || pending.data?.success !== true || !pending.data.observation_id) throw Error("PurpleWave unresolved snapshot admission failed");
    return { vehicle_id: null, observation_id: pending.data.observation_id, episode_id: null, created: false };
  }
  const identity = await db.functions.invoke("ingest", { body: { url: lot.url, enrich: false,
    year: lot.year, make: lot.make, model: lot.model, description: lot.description || lot.title,
    ...(lot.vin ? { vin: lot.vin } : {}),
    ...(lot.mileage !== null ? { mileage: lot.mileage } : {}),
    ...(lot.transmission ? { transmission: lot.transmission } : {}),
    ...(lot.image ? { image_url: lot.image, image_urls: lot.images } : {}) } });
  const vehicleId = identity.data?.vehicle_id;
  if (!identity.error && identity.data?.status === "rejected"
    && typeof identity.data?.reason === "string" && identity.data.reason.startsWith("quality_gate_reject")) {
    // A deterministic quality-gate refusal fails the same way on every retry. Keep the lot as an attributed
    // unresolved snapshot (no vehicle, no episode), once: retrying one such lot held the whole feed
    // from 2026-11-13 to 2026-12-01.
    const pending = await db.functions.invoke("ingest-observation", { body: {
      ...purplewaveObservation(lot),
      extraction_metadata: { ...purplewaveObservation(lot).extraction_metadata, identity_refusal: identity.data.reason } } });
    if (pending.error || pending.data?.success !== true || !pending.data.observation_id) throw Error("PurpleWave refused-identity snapshot admission failed");
    return { vehicle_id: null, observation_id: pending.data.observation_id, episode_id: null, created: false,
      identity_refused: identity.data.reason as string };
  }
  if (identity.error || !vehicleId || !["created", "matched", "updated", "duplicate"].includes(identity.data?.status))
    throw Error(`PurpleWave identity unresolved: ${identity.data?.reason ?? identity.error?.message ?? identity.data?.status}`);
  const payload = purplewaveObservation(lot, vehicleId);
  const admitted = await db.functions.invoke("ingest-observation", { body: payload });
  if (admitted.error || admitted.data?.success !== true || !admitted.data.observation_id) throw Error("PurpleWave snapshot admission failed");
  const observationId = admitted.data.observation_id;
  const read = await db.from("vehicle_observations").select("id,vehicle_id,source_url,structured_data")
    .eq("id", observationId).eq("observed_at", lot.readAt).eq("is_superseded", false).maybeSingle();
  if (read.error || read.data?.vehicle_id !== vehicleId || read.data?.source_url !== lot.url
    || read.data?.structured_data?.current_bid !== lot.bid) throw Error("PurpleWave snapshot readback failed");
  const episode = await writeEpisode(db, { vehicle_id: vehicleId, source_platform: "purplewave",
    source_listing_id: lot.key, source_url: lot.url, event_type: "auction", event_status: lot.closed ? "ended" : "active",
    current_price: lot.count > 0 ? lot.bid : null, high_bid: lot.count > 0 ? lot.bid : null, bid_count: lot.count,
    currency_code: "USD", currency_source: CURRENCY_SOURCE,
    metadata: { source_observation_id: observationId, source_observed_at: lot.readAt,
      auction_end_date: lot.end, latest_bid_at: lot.bidAt, currency: "USD", currency_source: CURRENCY_SOURCE,
      capture_kind: "auction_state_snapshot", sale_outcome: "unknown" },
  }, { sourceObservedAt: lot.readAt });
  if (episode.action === "skipped" && episode.reason === "older source observation")
    return { vehicle_id: vehicleId, observation_id: observationId, episode_id: null,
      created: identity.data.status === "created", newer_state_preserved: true };
  if (!("id" in episode) || !episode.id) throw Error("PurpleWave episode projection failed");
  // Mutable discovery projection, only after the attributed observation and episode were acknowledged.
  const vehicle = await db.from("vehicles").select("id,platform_source,listing_url,sale_status,origin_metadata,deleted_at,description,title").eq("id", vehicleId).maybeSingle();
  if (vehicle.error || !vehicle.data) throw Error("PurpleWave vehicle ownership read failed");
  const patch = purplewaveProjection(lot, vehicle.data, observationId);
  if (patch) {
    let update = db.from("vehicles").update(patch).eq("id", vehicleId).eq("platform_source", "purplewave")
      .eq("listing_url", vehicle.data.listing_url).is("deleted_at", null);
    update = vehicle.data.sale_status == null ? update.is("sale_status", null) : update.eq("sale_status", vehicle.data.sale_status);
    if (patch.description) update = update.eq("description", vehicle.data.description);
    update = vehicle.data.origin_metadata == null ? update.is("origin_metadata", null) : update.eq("origin_metadata", JSON.stringify(vehicle.data.origin_metadata));
    const projection = await update.select("id");
    if (projection.error || projection.data?.length !== 1) throw Error("PurpleWave auction projection changed concurrently; retry");
  }
  return { vehicle_id: vehicleId, observation_id: observationId, episode_id: episode.id, created: identity.data.status === "created" };
}

/** The lots that already have a record of ours (a vehicle_events episode), by the house's own key. */
async function lotsOnFile(db: any, lots: PurplewaveLot[]): Promise<Set<string>> {
  const held = new Set<string>();
  for (let i = 0; i < lots.length; i += 150) {
    const { data, error } = await db.from("vehicle_events").select("source_listing_id").eq("source_platform", "purplewave")
      .in("source_listing_id", lots.slice(i, i + 150).map(lot => lot.key));
    if (error) throw Error(`PurpleWave record lookup failed: ${error.message}`);
    for (const row of data ?? []) held.add(row.source_listing_id);
  }
  return held;
}

/**
 * Adds the open lots that have no record yet, the first to close first. The bids of a lot on file are not read here:
 * sync-live-auctions reads the same list for all of them (purplewaveBoard.ts).
 *
 * search_criteria.native_aside names the open lots that got no car. One without a year, make and model, or one the quality gate
 * refused, is not asked again; one that failed is tried again after the others have had their turn, so it holds nobody up.
 */
export async function pollPurplewave(db: any, feed: any, budget: IntakeBudget, allocation: number, fetcher = fetch) {
  const result = { feed: feed.display_name, source: "purplewave", items_found: 0, waiting: 0, new_ingested: 0,
    snapshots_admitted: 0, unresolved: 0, identity_refused: 0, newer_state_preserved: 0, failed: [] as string[], unread: [] as string[],
    native_limit: MAX_NATIVE_LOTS, error: null as string | null, coverage: "each open lot once; bids are the live board's" };
  const config = feed.search_criteria ?? {};
  // native_page, _offset and _capture were the paged reader's place in the list (until 2026-12-31)
  const { native_page: _page, native_offset: _offset, native_capture: _capture, native_aside: before, ...kept } = config;
  let aside: { unnamed: string[]; refused: string[]; failed: string[] } = { unnamed: [], refused: [], failed: [], ...before };
  try {
    if (!feed.enabled || allocation <= 0 || budget.refusal("purplewave")) throw Error("PurpleWave intake held or allocation exhausted");
    const preparationSignal = AbortSignal.timeout(20_000);
    const pageDb = { ...boundedDb(db, preparationSignal),
      storage: { from: () => ({ download: async () => ({ data: null, error: "page capture must retain inline JSON" }) }) } };
    const source = await pageDb.from("observation_sources").select("species,supported_observations").eq("slug", "purplewave").maybeSingle();
    if (source.error || source.data?.species !== "timed_auction" || !source.data?.supported_observations?.includes("listing")) throw Error("PurpleWave source not registered");
    const list = await readPurplewaveList(fetcher, preparationSignal);
    result.items_found = list.lots.length + list.unread.length;
    result.unread = list.unread;

    const held = await lotsOnFile(pageDb, list.lots);
    const open = new Map(list.lots.filter(lot => !held.has(lot.key)).map(lot => [lot.key, lot]));
    const named = (lot: PurplewaveLot) => !!(lot.year && lot.make && lot.model);
    const still = (keys: string[]) => keys.filter(key => open.has(key));
    aside = { unnamed: still(aside.unnamed).filter(key => !named(open.get(key)!)), refused: still(aside.refused), failed: still(aside.failed) };
    const waiting = [...open.values()].filter(lot => !aside.unnamed.includes(lot.key) && !aside.refused.includes(lot.key))
      .sort((a, b) => aside.failed.indexOf(a.key) - aside.failed.indexOf(b.key) || a.end.localeCompare(b.end));
    result.waiting = waiting.length;

    const turn = waiting.slice(0, Math.min(allocation, MAX_NATIVE_LOTS));
    if (turn.length) {
      // The documents of the lots landed now, as the house sent them: not the other lots of its list.
      const retained = await retainFetchedCapture(pageDb, { platform: "purplewave", url: purplewaveListUrl(),
        html: JSON.stringify({ read_at: list.readAt, lots: turn.map(lot => lot.raw) }), httpStatus: 200, fetchedAt: list.readAt,
        metadata: { capture_kind: "purplewave_new_lots", representation: "native_json_with_capture_clock", lots: turn.length, open_lots: result.items_found } });
      if ("reason" in retained) throw Error(`PurpleWave page retention failed: ${retained.reason}`);
      preparationSignal.throwIfAborted();
      for (const lot of turn) lot.pageCapture = { id: retained.snapshot_id, sha256: retained.html_sha256, read_at: list.readAt };
    }
    let firstFailure: string | null = null;
    for (const lot of turn) {
      const grant = budget.reserve("purplewave");
      if (!grant) break;
      const started = Date.now();
      try {
        const landed = await landPurplewaveLot(db, lot, AbortSignal.timeout(grant.timeout_ms));
        budget.record("purplewave", Date.now() - started, { status: landed.created ? "created" : "matched", vehicle_id: landed.vehicle_id ?? undefined });
        aside.failed = aside.failed.filter(key => key !== lot.key);
        if (!landed.vehicle_id) {
          result.unresolved++;
          const refused = "identity_refused" in landed && !!landed.identity_refused;
          if (refused) result.identity_refused++;
          (refused ? aside.refused : aside.unnamed).push(lot.key);
        }
        if ("newer_state_preserved" in landed && landed.newer_state_preserved) result.newer_state_preserved++;
        if (landed.created) result.new_ingested++;
        result.snapshots_admitted++;
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        budget.record("purplewave", Date.now() - started, { status: "error", error: message });
        firstFailure ??= message;
        result.failed.push(lot.key);
        aside.failed = [...aside.failed.filter(key => key !== lot.key), lot.key].slice(-40);
      }
    }
    if (firstFailure && !result.snapshots_admitted) throw Error(firstFailure);
  } catch (e) { result.error = e instanceof Error ? e.message : String(e); }
  try {
    const now = new Date().toISOString();
    let progress = boundedDb(db, AbortSignal.timeout(5000)).from("listing_feeds").update({ search_criteria: { ...kept, native_aside: aside },
      last_polled_at: now, updated_at: now, last_poll_count: result.items_found, error_count: result.error ? (feed.error_count ?? 0) + 1 : 0,
      last_error: result.error ?? (result.unread.length ? `PurpleWave lots not readable (${result.unread.length}): ${result.unread.slice(0, 5).join(", ")}` : null) })
      .eq("id", feed.id);
    progress = feed.search_criteria == null ? progress.is("search_criteria", null) : progress.eq("search_criteria", JSON.stringify(config));
    const saved = await progress.select("id");
    if (saved.error || saved.data?.length !== 1) throw Error("PurpleWave progress changed concurrently or could not be saved");
  } catch (e) { result.error = e instanceof Error ? e.message : String(e); }
  return result;
}
