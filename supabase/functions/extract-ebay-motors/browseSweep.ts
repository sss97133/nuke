/**
 * The eBay Browse intake, in the owner's order: tier 1 (1964-1973), tier 2 (1974-1991), then the rest.
 *
 *   sweep   search category 6001 per tier (Year aspect filter, newest first), stop at items already held, rank the new ones
 *           private-first, getItem each within the day's quota, and land it:
 *             listing_page_snapshots row (the raw getItem JSON, the capture)
 *             ingest (explicit fields, enrich:false)            -> the vehicle, its photos, duplicate matching
 *             ingest-observation via writeObservation (listing)  -> the observation, gap-fill
 *             vehicle_events listing episode by key              -> what the listings readers show
 *           A listing whose identity is incomplete, or that ingest rejects, is kept as an unresolved observation.
 *   revisit the oldest-checked live listings: gone (404) or past its end date -> `ended` (never a sale); only a comparable fixed seller price change is logged.
 *
 * Every write result is read: a failed write is an error in the run's report and a non-2xx answer.
 */
import { writeObservation } from "../_shared/observationWriter.ts";
import { vehicleEventWriterFor } from "../_shared/vehicleEventWrite.ts";
const writeVehicleEventByKey = vehicleEventWriterFor("extract-ebay-motors:browse-sweep");
import { mustWrite, softWrite } from "../_shared/writeResult.ts";
import { identityConflict } from "../_shared/identityMatch.ts";
import { recordRevision } from "../_shared/revision.ts";
import { findVinHolder, reportDeletedTarget, reportHeldVin } from "../_shared/vinHolder.ts";
import { onLiveVehicles } from "./liveEpisodes.ts";
import { htmlToText } from "../_shared/htmlToText.ts";
import { endedRow } from "../poll-listing-feeds/removal.ts";
import { aspectFilterFor, BrowseClient, CATEGORY_CARS_TRUCKS, ItemGone, QuotaExceeded, yearAspect } from "./browseApi.ts";
import { CLASS_RANK, classifySeller, currentEpisodePrice, type EbayItem, type IdentityClaim, linkVin, listingKey, originalPrice, tierOfYear, TIERS, toLanding, type SellerClass } from "./browseMap.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { landPlace, newPlaceCtx } from "./browsePlace.ts";
import { deletedLookup, handleHashes, type Lookup, REDACTED, tombstoneItem } from "./deletedMembers.ts";
import { ANCHORS, zip3Of } from "./browseCensus.ts";

export const PLATFORM = "ebay_motors";
const METHOD = "ebay_browse_api_v1";

export interface SweepOptions {
  tiers?: number[];            // default all, in order
  maxSearchPages?: number;     // per tier per run
  maxItems?: number;           // getItem calls per run
  reserveCalls?: number;       // left for revisits
  blindCap?: number;           // calls allowed when eBay will not report the remaining quota
  dryRun?: boolean;            // search and classify only; no getItem, no writes
  concurrency?: number;
  fromHeld?: number;           // also rank up to this many search-page landings with no full read yet (summaryOnlyCandidates)
}

export interface Report {
  action: string; ok: boolean; stopped: string | null; calls: number; remaining_before: number | null; remaining_after: number | null;
  year_aspect: string | null;
  per_tier: Record<string, { seen: number; held: number; new: number; fetched: number; landed: number }>;
  by_class: Record<string, number>; landed: number; blips: number; rejected: number; ingest_created: number; ingest_matched: number; linked_by_vin?: number; vin_conflicts?: number;
  places?: Record<string, number>;
  from_held?: number;
  private_held?: "selected" | "none" | "unavailable";
  linked_vin_conflicts?: number; // existing item link preserved, seller fields held for identity review
  renewed?: number;  // revisit: past its stored end, still open under the same number with a later one
  rotated?: number;  // acknowledged scheduling-only updates, never a quote or a removal
  errors: string[];
}
export const emptyReport = (action: string): Report => ({
  action, ok: true, stopped: null, calls: 0, remaining_before: null, remaining_after: null, year_aspect: null, per_tier: {}, by_class: {},
  landed: 0, blips: 0, rejected: 0, ingest_created: 0, ingest_matched: 0, errors: [],
});

const itemUrl = (key: string) => `https://www.ebay.com/itm/${key}`;
const placeCtx = newPlaceCtx();   // us_states and checked city points, read once per warm instance

export async function heldKeys(supabase: any, keys: string[]): Promise<Set<string>> {
  const held = new Set<string>();
  if (!keys.length) return held;
  const r = mustWrite("held snapshots read", await supabase.from("listing_page_snapshots").select("listing_url")
    .eq("platform", PLATFORM).eq("success", true).in("listing_url", keys.map(itemUrl)).limit(1000));
  for (const row of r.data ?? []) held.add(String(row.listing_url).split("/").pop()!);
  return held;
}

async function callIngest(input: Record<string, unknown>): Promise<{ status: string; vehicle_id?: string | null; reason?: string; error?: string }> {
  const secret = projectSecretKey() ?? "";
  const r = await fetch(`${Deno.env.get("SUPABASE_URL")}/functions/v1/ingest`, { // guardrail-allow: raw-fetch (our own function)
    method: "POST", headers: { Authorization: `Bearer ${secret}`, apikey: secret, "Content-Type": "application/json" }, body: JSON.stringify(input),
  });
  const j = await r.json().catch(() => ({ status: "error", error: `ingest HTTP ${r.status} (non-JSON body)` }));
  return j;
}

/** Land one fetched item. Returns what happened; throws only on a write the run must not continue past. */
export interface LandOpts {
  /** The capture is already stored (retain.ts stored the Firecrawl response): link it instead of inserting a getItem snapshot. */
  snapshotId?: string | null;
  /** Provenance label on the listing episode: 'ebay-browse-api' (default) or 'ebay-firecrawl'. */
  source?: string;
  /** Extra attributed facts for the observation's raw data and the episode's metadata (card text, listed label, ...). */
  extra?: Record<string, unknown>;
  method?: string;
  /** A search summary's identity, read by browseBulk.summaryIdentity (a summary has no item specifics). */
  identity?: IdentityClaim;
  /** The deleted-member lookup; browseBulk asks once per search page and answers each item from that one read. */
  lookup?: Lookup;
  /** A changed price on an unresolved listing is a new observation: the raw payload joins the dedup hash. */
  hashRawData?: boolean;
  /** At most this many photos go to ingest (the observation keeps every listed photo URL). */
  ingestImageCap?: number;
}

export async function landItem(supabase: any, raw: any, rep: Report, now = new Date().toISOString(), opts: LandOpts = {}): Promise<"landed" | "blip" | "rejected" | "skipped"> {
  // 0. a member eBay says deleted their account stays gone: their handle (and, on a listing they sold, the seller object and the
  //    description's contact details) is redacted before anything is stored (deletedMembers.ts). No answer, no landing.
  try { raw = (await tombstoneItem(opts.lookup ?? deletedLookup(supabase), raw)).raw; }
  catch (e) { rep.errors.push(`deleted-member check ${String(raw?.itemId).slice(0, 40)}: ${(e as Error).message}`.slice(0, 300)); return "skipped"; }
  const landing = toLanding(raw, htmlToText, opts.source, opts.identity);
  if (!landing) { rep.errors.push(`item without a numeric id: ${String(raw?.itemId).slice(0, 40)}`); return "skipped"; }
  if (landing.ingestInput && opts.ingestImageCap != null) landing.ingestInput.image_urls = landing.images.slice(0, Math.max(0, opts.ingestImageCap));

  // 1. the capture: the raw getItem JSON, kept whole (the Firecrawl door has already stored its page and passes the id)
  let snapshotId: string | null = opts.snapshotId ?? null;
  if (!opts.snapshotId) {
    const body = JSON.stringify(raw);
    const sha = [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(body)))].map((b) => b.toString(16).padStart(2, "0")).join("");
    // Hash member handles so a later deletion request can find the body without reading it.
    const handles = await handleHashes(body);
    const snap = await supabase.from("listing_page_snapshots").insert({
      platform: PLATFORM, listing_url: landing.url, fetched_at: now, fetch_method: "ebay_browse_getItem", http_status: 200, success: true,
      html: body, html_sha256: sha, content_length: body.length, metadata: { api: "buy/browse/v1/item", marketplace: raw.listingMarketplaceId ?? null, caller: "extract-ebay-motors",
        member_handles_sha256: handles.member, seller_handles_sha256: handles.seller },
    }).select("id").maybeSingle();
    snapshotId = snap.data?.id ?? null;
    const snapshotError = String(snap.error?.code) === "23505" ? null : snap.error;
    mustWrite(`snapshot ${landing.listingKey}`, { error: snapshotError });
  }

  // 2. the vehicle, through ingest (identity gate, VIN/URL duplicate matching, photos)
  let vehicleId: string | null = null;
  let outcome: "landed" | "blip" | "rejected" = "landed";
  // 2a. a VIN already held by a vehicle decides first (a car that sold on BaT and is now on eBay is one record):
  //     same car (identityMatch: VIN, make, year, model words agree) -> link to it, fill-only, no new vehicle;
  //     a different car under the same VIN, or two holders -> a revision item and an unresolved listing, never a new vehicle.
  //     Only a VIN strong for the car's era may pick a vehicle (linkVin); a weak one stays a claim on the observation and the
  //     listing goes to ingest, which links on the listing URL only and never on year/make/model.
  // 2a0. a listing id already linked to a vehicle stays on that vehicle (a second capture of the same item)
  let vinBlocked = false;
  const linked = await supabase.from("vehicle_events").select("vehicle_id").eq("source_platform", PLATFORM)
    .eq("source_listing_id", landing.listingKey).not("vehicle_id", "is", null).limit(10);
  if (linked.error) { rep.errors.push(`listing lookup ${landing.listingKey}: ${linked.error.message}`); return "skipped"; }
  // The keeper stands in for a merged vehicle. A listing linked only to a deleted one is refused: the VIN and ingest are not
  // asked for another car, no new vehicle is made, and the listing is kept as an unresolved observation.
  let resolved: Awaited<ReturnType<typeof onLiveVehicles>>;
  try { resolved = await onLiveVehicles(supabase, linked.data ?? []); }
  catch (e) { rep.errors.push(`listing vehicle ${landing.listingKey}: ${(e as Error).message}`); return "skipped"; }
  const linkedIds = [...new Set(resolved.live.map((r: any) => r.vehicle_id))];
  const deletedLot = linkedIds.length ? null : resolved.dead[0]?.vehicleId ?? null;
  if (linkedIds.length === 1) vehicleId = linkedIds[0] as string;
  const strong = linkVin(landing.vin.vin, landing.year);
  const heldVin = landing.vin.vin;
  let holdFields = false;
  let otherHolders: string[] = [];
  let deletedHolder: string | null = null;
  if (vehicleId && strong && (opts.source ?? "ebay-browse-api") === "ebay-browse-api") {
    // A summary may already have linked the item before getItem reveals the seller's VIN.
    // Keep that link. A second live holder blocks derived fields even on observation replay.
    // A deleted holder is no rival: it only keeps the VIN off this vehicle's column, as on the capture that linked the item.
    const held = await supabase.from("vehicles").select("id,status,deleted_at").in("vin", strong.keys)
      .or("status.is.null,status.neq.merged").limit(3);
    if (held.error || !Array.isArray(held.data)) {
      holdFields = true;
      rep.errors.push(`linked vin lookup ${landing.listingKey}: ${held.error?.message ?? "missing result"}`);
    } else {
      const others = held.data.filter((r: any) => r.id !== vehicleId);
      const isDead = (r: any) => !!r.deleted_at || r.status === "deleted";
      otherHolders = others.filter((r: any) => !isDead(r)).map((r: any) => r.id);
      if (!otherHolders.length) deletedHolder = others.find(isDead)?.id ?? null;
      if (otherHolders.length) {
        holdFields = true;
        rep.linked_vin_conflicts = (rep.linked_vin_conflicts ?? 0) + 1;
        rep.vin_conflicts = (rep.vin_conflicts ?? 0) + 1;
      }
    }
  } else if (!vehicleId && !deletedLot && strong && heldVin) {
    const holder = await findVinHolder(supabase, strong.keys);
    const holderIds = holder.kind === "live" ? [holder.id] : holder.kind === "ambiguous" ? holder.ids : [];
    const held = holder.kind === "error" ? { data: null, error: { message: holder.message } }
      : holderIds.length ? await supabase.from("vehicles").select("id,year,make,model,vin").in("id", holderIds) : { data: [], error: null };
    if (held.error) { rep.errors.push(`vin lookup ${landing.listingKey}: ${held.error.message}`); return "skipped"; }
    // Only a deleted vehicle holds it: the listing goes to ingest, which is never given the VIN, and the pair is filed below.
    if (holder.kind === "deleted") deletedHolder = holder.id;
    const rows = held.data ?? [];
    const incoming = { year: landing.year, make: landing.make, model: landing.model, vin: rows.length === 1 ? rows[0].vin : heldVin };
    const conflict = rows.length > 1 ? `${rows.length} vehicles hold vin ${heldVin}` : rows.length === 1 ? identityConflict(rows[0], incoming) : null;
    if (rows.length === 1 && !conflict) {
      vehicleId = rows[0].id; rep.linked_by_vin = (rep.linked_by_vin ?? 0) + 1;
    } else if (conflict) {
      vinBlocked = true; rep.vin_conflicts = (rep.vin_conflicts ?? 0) + 1;
      await recordRevision(supabase, { url: landing.url, missing: ["identity_match"], reason: "bad_data", next_action: "relink", raised_by: "extract-ebay-motors",
        vehicle_id: rows[0]?.id ?? null, snapshot_id: snapshotId, detail: { reason: "different_car", detail: conflict, vin: heldVin, holders: rows.map((r: any) => r.id) } });
    }
  }
  if (deletedLot) {
    outcome = "rejected"; rep.rejected++;
    await reportDeletedTarget(supabase, { url: landing.url, raised_by: "extract-ebay-motors", vehicle_id: deletedLot });
  }
  else if (vinBlocked) { outcome = "blip"; rep.blips++; }
  else if (vehicleId) { /* linked above */ }
  else if (landing.ingestInput) {
    const res = await callIngest(landing.ingestInput);
    if ((res.status === "created" || res.status === "matched" || res.status === "duplicate") && res.vehicle_id) {
      vehicleId = res.vehicle_id;
      if (res.status === "created") rep.ingest_created++; else rep.ingest_matched++;
    } else {
      outcome = "rejected"; rep.rejected++;
      rep.errors.push(`ingest ${res.status} for ${landing.listingKey}: ${(res.reason ?? res.error ?? "").slice(0, 160)}`);
      // an ingest *error* (not a deliberate rejection) is a failure of the run; a rejection is kept as an unresolved observation below
      if (res.status === "error") return "rejected";
    }
  } else { outcome = "blip"; rep.blips++; }

  // 3. the observation (vehicleId null => an unresolved listing, retained and not guessed)
  const obs = await writeObservation(supabase, { writer: "extract-ebay-motors",
    vehicleId, unresolved: vehicleId === null,
    source: { platform: PLATFORM, url: landing.url, sourceIdentifier: landing.listingKey },
    fields: landing.obsFields, observationKind: "listing", extractionMethod: opts.method ?? METHOD, observedAt: now,
    ...(opts.hashRawData ? { hashRawData: true } : {}),
    // a VIN too weak to pick a vehicle is too weak to write onto one: it stays a claim on this row
    testimonyOnly: holdFields ? Object.keys(landing.obsFields) : heldVin && (!strong || deletedHolder) ? ["vin"] : undefined,
    ...(deletedHolder && vehicleId ? { evidenceOnly: { vin: heldVin } } : {}),
    contentText: landing.descriptionText || raw.title,
    rawData: {
      snapshot_id: snapshotId, item_id: raw.itemId, title: raw.title, category_path: raw.categoryPath ?? null, condition: raw.condition ?? null,
      price: landing.price, location: raw.itemLocation ?? null, seller: raw.seller ?? null, seller_class_claim: landing.seller,
      buying_options: raw.buyingOptions ?? [], listing_posted_at: landing.postedAt, listing_ends_at: landing.endsAt,
      image_urls: landing.images, specifics: raw.localizedAspects ?? [], listing_vin: landing.vin, ...(opts.extra ?? {}),
    },
  } as any);
  if (obs.errors?.length) rep.errors.push(`observation ${landing.listingKey}: ${obs.errors.slice(0, 2).join("; ")}`);
  if (deletedHolder && heldVin) await reportHeldVin(supabase, { url: landing.url, raised_by: "extract-ebay-motors", vin: heldVin, heldBy: deletedHolder, vehicle_id: vehicleId });
  if (vehicleId && otherHolders.length) {
    // Require a revision receipt even when the observation is a duplicate. The RPC owns
    // URL deduplication and preserves resolved decisions. No automatic transfer or merge.
    const receipt = await supabase.rpc("record_revision_item", {
      p_url: landing.url, p_missing: ["identity_match"], p_reason: "duplicate_key", p_next_action: "relink",
      p_raised_by: "extract-ebay-motors", p_snapshot_id: snapshotId, p_vehicle_id: vehicleId,
      p_detail: { reason: "listing_identifier_held_elsewhere", holders: otherHolders,
        observation_id: obs.observationId ?? null, listing_id: landing.listingKey },
    });
    if (receipt.error || !receipt.data) {
      rep.errors.push(`linked vin revision ${landing.listingKey}: ${receipt.error?.message ?? "missing receipt"}`);
    }
  }

  // 4. the listing episode, and the asking price in the price log
  if (vehicleId && obs.observationId) {
    const ev = await writeVehicleEventByKey(supabase, {
      vehicle_id: vehicleId, source_platform: PLATFORM, source_listing_id: landing.listingKey, source_url: landing.url,
      event_type: "listing", event_status: "active", currency_code: landing.price.currency, bid_count: Number.isInteger(raw.bidCount) && raw.bidCount >= 0 ? raw.bidCount : null, current_price: currentEpisodePrice(raw),
      metadata: { ...landing.eventMetadata,
        // This general landing has not admitted an auction-state snapshot. Never inherit an older proof pointer for a new quote.
        ...(raw.buyingOptions?.includes("AUCTION") ? { auction_observation_id: null, auction_snapshot_id: null,
          current_bid: raw.currentBidPrice?.value ?? null, current_bid_kind: raw.bidCount == null ? "unknown" : raw.bidCount > 0 ? "high_bid" : "opening_price",
          buy_it_now: raw.buyingOptions?.includes("FIXED_PRICE") ? raw.price?.value ?? null : null, capture_kind: "auction_quote_pending_admission" } : {}),
        ...(opts.extra ? { page: opts.extra } : {}), observation_id: obs.observationId, snapshot_id: snapshotId, source_observed_at: now, last_checked_at: now },
    }, { preserveEventStatus: true, sourceObservedAt: now });
    if (ev.action === "error") rep.errors.push(`listing event ${landing.listingKey}: ${ev.error}`);
    if ((ev.action === "inserted" || ev.action === "updated") && !raw.buyingOptions?.includes("AUCTION") && landing.price.amount != null && landing.price.kind === "buy_it_now") {
      softWrite(`price log ${landing.listingKey}`, await supabase.from("vehicle_price_history").insert({
        vehicle_id: vehicleId, price_type: "asking", value: landing.price.amount, source: PLATFORM, as_of: now, confidence: 70,
        proof_type: "listing", proof_url: landing.url, notes: `ebay item ${landing.listingKey}`,
      }), rep.errors);
    }
  } else if (vehicleId) {
    rep.errors.push(`listing event ${landing.listingKey}: no observation id, episode not written`);
  }

  // 5. where the listing says the car is (browsePlace.ts), on the capture's clock; Browse captures only (getItem or a search page)
  if (vehicleId && !holdFields && ["ebay-browse-api", "ebay-browse-search"].includes(opts.source ?? "ebay-browse-api")) {
    try {
      const p = await landPlace(supabase, placeCtx, { vehicleId, url: landing.url, observedAt: now, loc: raw.itemLocation,
        description: landing.descriptionText, observationId: obs.observationId ?? null, snapshotId });
      const k = p.disputed ? "disputed" : p.outcome === "written" ? `written_${p.grain}` : p.outcome;
      rep.places = { ...(rep.places ?? {}), [k]: (rep.places?.[k] ?? 0) + 1 };
    } catch (e) {
      rep.errors.push(`place ${landing.listingKey}: ${(e as Error).message}`.slice(0, 300));
    }
  }
  if (outcome === "landed") rep.landed++;
  return outcome;
}

export async function pool<T>(items: T[], n: number, fn: (t: T) => Promise<void>) {
  let i = 0;
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, async () => { while (i < items.length) await fn(items[i++]); }));
}

// ---- which listings get a full read first ---------------------------------------------------------------------------

export type Cand = {
  key: string; id: string; cls: SellerClass; tier: number; endsAt: number | null; area: number; live?: number;
  // Scheduling only. Seller numbers are scoped to one read and never identify a vehicle.
  capture?: string; seller?: number; model?: string; stockYear?: number; vehicleId?: string;
};
/** Newest live first (2026-12-03): a fresh search find (-1) before held summaries in classified_asks_live seen_at order, then the rest. */
export function byLiveThenDetail(a: Cand, b: Cand): number {
  return (a.live ?? Number.MAX_SAFE_INTEGER) - (b.live ?? Number.MAX_SAFE_INTEGER) || byDetailPriority(a, b);
}
/** The census anchors' 3-digit ZIP prefixes, Las Vegas (the owner's) first: a listing there ranks before the rest of its tier. */
const ANCHOR_ZIP3 = ANCHORS.map(([zip]) => zip.slice(0, 3));
export const areaRank = (postal: unknown): number => {
  const z = zip3Of(postal);
  const i = z ? ANCHOR_ZIP3.indexOf(z) : -1;
  return i < 0 ? ANCHOR_ZIP3.length : i;
};
/** An auction's end (ms) when the listing is auction-format, else null; and its area rank. */
export function rankOf(s: { buyingOptions?: unknown; itemEndDate?: unknown; itemLocation?: { postalCode?: unknown } | null }) {
  const t = Date.parse(String(s.itemEndDate ?? ""));
  const auction = Array.isArray(s.buyingOptions) && s.buyingOptions.includes("AUCTION");
  return { endsAt: auction && Number.isFinite(t) ? t : null, area: areaRank(s.itemLocation?.postalCode) };
}
const endsFirst = (a: number | null, b: number | null) => a === b ? 0 : a === null ? 1 : b === null ? -1 : a - b;
export function byDetailPriority(a: Cand, b: Cand): number {
  return a.tier - b.tier || endsFirst(a.endsAt, b.endsAt) || CLASS_RANK[a.cls] - CLASS_RANK[b.cls] || a.area - b.area;
}

/**
 * A bulk page is one sighting. Its asks get distinct feed ranks from the order their inserts finished.
 * Keep the newest prefix, except for repeat sellers within that same capture and detail priority. Pin the
 * first of each seller and known make/model. A missing seller is never evidence of a repeat.
 */
export function selectDetails(candidates: readonly Cand[], limit: number, turn: number): Cand[] {
  const ranked = [...candidates].sort(byLiveThenDetail);
  const todo = ranked.slice(0, Math.max(0, limit));
  if (!todo.length || todo.length === ranked.length) return todo;

  const counts = new Map<number, number>(), models = new Set<string>();
  const load = (c: Cand) => c.seller == null ? 0 : counts.get(c.seller) ?? 0;
  const remember = (c: Cand) => {
    if (c.seller != null) counts.set(c.seller, load(c) + 1);
    if (c.model) models.add(c.model);
  };
  const selected = new Set(todo);
  const groups = new Map<string, { repeats: Cand[]; waiting: Cand[] }>();
  for (const c of ranked) {
    const picked = selected.has(c);
    const repeat = load(c) > 0 && (!c.model || models.has(c.model));
    if (picked) remember(c);
    if (!c.capture || c.live == null || c.live < 0 || c.endsAt != null) continue;
    const group = JSON.stringify([c.capture, c.tier, c.cls, c.area]);
    if (picked && repeat) {
      if (!groups.has(group)) groups.set(group, { repeats: [], waiting: [] });
      groups.get(group)!.repeats.push(c);
    } else if (!picked) groups.get(group)?.waiting.push(c);
  }

  // A broader range of models must never increase the largest seller's share of the original budget.
  const peak = Math.max(0, ...counts.values());
  for (const { repeats, waiting } of groups.values()) {
    if (!waiting.length) continue;
    for (const c of repeats) {
      selected.delete(c);
      counts.set(c.seller!, load(c) - 1);
    }
    const eligible = [...repeats, ...waiting].filter(c => load(c) < peak);
    const take = (c: Cand) => {
      if (selected.size >= todo.length || selected.has(c) || load(c) >= peak) return;
      selected.add(c);
      remember(c);
    };
    // One score-blind turn over interchangeable keys, including thin summaries. For a stable pool
    // every eligible key gets that turn once per cycle. No carry-over when the page/window changes.
    take(eligible[turn % eligible.length]);
    for (const c of eligible) if (c.seller != null && !load(c)) take(c);
    for (const c of eligible) if (c.model && !models.has(c.model)) take(c);
    for (const c of eligible) take(c); // original repeat slots always fit
  }
  return ranked.filter(c => selected.has(c)); // dispatch the winning keys in the original newest-first order
}

/**
 * Listings landed from a search page (episode metadata.source 'ebay-browse-search', browseBulk.ts) that no getItem has read yet,
 * still open at least an hour: up to `max` vintage auctions ending soonest, and up to `max` asks live on the feed
 * (classified_asks_live), newest seen first (2026-12-03: 82% of 33,827 live eBay asks held only a search summary, so their
 * cards had no specs; an ended listing never spends quota). A fixed-price listing with no
 * end date (good 'til cancelled: 58 of the first 60 bulk landings, 2026-10-21) counts as open. A seller-declared For Sale By
 * (the bulk pass's aspect filter) decides the class; otherwise the heuristic claim the landing kept.
 */
export async function summaryOnlyCandidates(supabase: any, max: number, now: number): Promise<Cand[]> {
  const soon = new Date(now + 3_600_000).toISOString();
  const cols = "id,vehicle_id,source_listing_id,item_id:metadata->>item_id,tier:metadata->>tier,ends:metadata->>listing_ends_at,opts:metadata->buying_options,loc:metadata->>location,cls:metadata->seller_class_claim->>value,fsb:metadata->page->for_sale_by->>value";
  const liveCols = cols + ",page_id:metadata->page->search_page->>snapshot_id,observed:metadata->>source_observed_at,seller:metadata->>seller_username"
    + ",year:metadata->page->identity_claims->year->>value,make:metadata->page->category->>make,model:metadata->page->category->>model";
  const open = (fields = cols) => supabase.from("vehicle_events").select(fields)
    .eq("source_platform", PLATFORM).eq("event_type", "listing").eq("metadata->>source", "ebay-browse-search").neq("event_status", "ended");
  const base = () => open().not("metadata->>tier", "is", null);
  const [auc, live] = await Promise.all([
    base().contains("metadata", { buying_options: ["AUCTION"] }).gt("metadata->>listing_ends_at", soon)
      .order("metadata->>listing_ends_at", { ascending: true }).limit(max),
    supabase.from("classified_asks_live").select("event_id").eq("source_platform", PLATFORM)
      .order("seen_at", { ascending: false }).limit(max),
  ]);
  for (const r of [auc, live]) if (r.error) throw new Error(`summary-only listings read failed: ${r.error.message}`);
  const liveIds: string[] = (live.data ?? []).map((r: any) => String(r.event_id ?? "")).filter((id: string) => /^[0-9a-f-]{36}$/.test(id));
  const rank = new Map(liveIds.map((id, i) => [id, i]));
  const liveRows: any[] = [];
  for (let i = 0; i < liveIds.length; i += 100) {
    const r = await open(liveCols).in("id", liveIds.slice(i, i + 100));   // a live ask with no tier still counts
    if (r.error) throw new Error(`summary-only listings read failed: ${r.error.message}`);
    liveRows.push(...(r.data ?? []));
  }
  liveRows.sort((a, b) => (rank.get(a.id) ?? 0) - (rank.get(b.id) ?? 0));
  const out = new Map<string, Cand>();
  const sellers = new Map<string, number>();
  for (const r of [...liveRows, ...(auc.data ?? [])]) {
    const key = String(r.source_listing_id ?? "");
    if (!/^\d+$/.test(key) || out.has(key)) continue;
    const cls: SellerClass = r.fsb === "Private Seller" ? "likely_private" : r.fsb === "Dealer" ? "likely_dealer"
      : (["likely_private", "unknown", "likely_dealer"].includes(r.cls) ? r.cls : "unknown");
    const handle = typeof r.seller === "string" ? r.seller.trim().toLowerCase() : "";
    if (handle && handle !== REDACTED.toLowerCase() && !sellers.has(handle)) sellers.set(handle, sellers.size);
    const capture = r.page_id && r.observed && fixedFormat(r.opts) ? JSON.stringify([r.page_id, r.observed]) : undefined;
    out.set(key, { key, vehicleId: r.vehicle_id, id: r.item_id || `v1|${key}|0`, cls, tier: Number(r.tier) || 9,
      ...rankOf({ buyingOptions: r.opts, itemEndDate: r.ends, itemLocation: { postalCode: r.loc } }),
      ...(r.id && rank.has(r.id) ? { live: rank.get(r.id)!, capture, seller: sellers.get(handle),
        stockYear: r.ends == null && /^\d{4}$/.test(r.year) ? Number(r.year) : undefined,
        model: r.make && r.model ? JSON.stringify([r.make, r.model]) : undefined } : {}) });
  }
  return [...out.values()];
}

// Keep the Dec 3 newest-first queue, including the first of every known seller and model.
// Only a full batch can lend one spot, at most 5%. Two similar asks are still separate cars.
export function repeatSlot(todo: readonly Cand[], year: number): Cand | undefined {
  if (todo.length < 20) return;
  const seen = new Set<string>();
  let last: Cand | undefined;
  for (const c of todo) {
    // Never wait on a lookup ahead of an auction, including a mixed or undated one.
    if (c.live != null && c.live < 0) continue; // all fresh dispatches precede held asks
    if (c.live == null || c.endsAt != null || !c.capture) { last = undefined; continue; }
    if (c.cls !== "likely_dealer" || c.tier !== 9 || c.seller == null || !c.model ||
      !c.stockYear || c.stockYear < year - 4 || c.stockYear > year + 1) continue;
    const group = JSON.stringify([c.capture, c.seller, c.model, c.stockYear, c.area]);
    if (seen.has(group)) last = c;
    seen.add(group);
  }
  return last;
}

// The bulk pass stores a Private Seller search page per vintage year. Give the first
// three tiers 3, 2 and 1 turns per six sweeps, advancing each tier's years independently.
export function privatePage(turn: number) {
  const cadence = [1, 2, 1, 3, 1, 2];
  const pos = turn % cadence.length, tier = cadence[pos];
  const visits = (slots: number[]) => slots.filter(id => id === tier).length;
  const index = Math.floor(turn / cadence.length) * visits(cadence) + visits(cadence.slice(0, pos));
  const years = TIERS.find(t => t.id === tier)!.years;
  const year = years[index % years.length];
  // Exact stored lookup key only. Contract-tested against browseBulk.pageUrl without
  // importing the bulk writer here (it already imports the sweep).
  const params = new URLSearchParams({ category_ids: CATEGORY_CARS_TRUCKS,
    aspect_filter: aspectFilterFor("Model Year", [year]) + ",For Sale By:{Private Seller}",
    sort: "newlyListed", limit: "200", offset: "0" });
  return { year, lap: Math.floor(index / years.length), url: `https://api.ebay.com/buy/browse/v1/item_summary/search?${params}` };
}

function rotatingKeys(keys: string[], offset: number, limit: number): string[] {
  if (keys.length <= limit) return keys;
  const start = offset % keys.length;
  return keys.slice(start).concat(keys.slice(0, start)).slice(0, limit);
}

// Only use the seller-free list of keys. A page is a lead, never sufficient to
// identify a car, establish a live ask, or override a successful item capture.
export async function privateVintage(sb: any, queue: readonly Cand[], now: number, turn: number): Promise<Cand | undefined> {
  const hour = 3_600_000, width = 8;
  const { year, lap, url } = privatePage(turn);
  const signal = AbortSignal.timeout(1500);
  const read = async (q: any, limit: number): Promise<any[]> => {
    const { data, error } = await q.limit(limit).abortSignal(signal);
    if (error || !Array.isArray(data) || signal.aborted) throw new Error("held lookup unavailable");
    return data;
  };
  const [page] = await read(sb.from("listing_page_snapshots")
    .select("id,fetched_at,fetch_method,success,chunk:metadata->chunk,keys:metadata->item_keys")
    .eq("platform", PLATFORM).eq("listing_url", url).order("fetched_at", { ascending: false }), 1);
  if (!page?.id || page.success !== true || page.fetch_method !== "ebay_browse_search_page" ||
    page.chunk?.y !== String(year) || page.chunk.fsb !== "Private Seller" || !Array.isArray(page.keys) ||
    !page.keys.length || page.keys.length > 200 || !page.keys.every((k: unknown) => typeof k === "string" && /^\d+$/.test(k)) ||
    !(Date.parse(page.fetched_at) >= now - 72 * hour && Date.parse(page.fetched_at) <= now)) return;

  // Walk the stored page in bounded slices. Check both URL forms before reading event metadata.
  const keys = [...new Set<string>(page.keys)];
  const sample = rotatingKeys(keys, lap * width, width)
    .filter(k => !queue.some(c => c.key === k || c.id === `v1|${k}|0`));
  if (!sample.length) return;
  const urls = sample.flatMap(k => [itemUrl(k), `https://ebay.com/itm/${k}`]);
  const captures = await read(sb.from("listing_page_snapshots").select("listing_url").eq("platform", PLATFORM)
    .eq("success", true).in("listing_url", urls), urls.length + 1);
  if (captures.length > urls.length || captures.some(c => !urls.includes(c.listing_url))) return;
  const held = new Set(captures.map(c => c.listing_url.split("/").pop()));
  // Advance within recurring slices too. Three stale first keys must not pin a small page.
  const walk = Math.floor(lap / Math.ceil(keys.length / width));
  const unread = rotatingKeys(sample.filter(k => !held.has(k)), walk, 3);
  if (!unread.length) return;

  // Prove uniqueness in both directions. Never infer absence from a truncated response.
  const links = await read(sb.from("vehicle_events").select("id,vehicle_id,source_listing_id")
    .eq("source_platform", PLATFORM).in("source_listing_id", unread), unread.length + 1);
  if (links.length > unread.length) return;
  const unique = links.filter(l => l.vehicle_id && unread.includes(l.source_listing_id) &&
    links.filter(r => r.source_listing_id === l.source_listing_id || r.vehicle_id === l.vehicle_id).length === 1 &&
    !queue.some(c => c.vehicleId === l.vehicle_id));
  const ids = unique.map(l => l.vehicle_id);
  if (!ids.length) return;
  const [board, events] = await Promise.all([
    read(sb.from("classified_asks_live")
      .select("vehicle_id,event_id,observation_id,year,seen_at,witnessed_at,live_until,ends_at,url:card->>url")
      .eq("source_platform", PLATFORM).in("vehicle_id", ids), ids.length),
    read(sb.from("vehicle_events")
      .select("id,vehicle_id,source_listing_id,source_url,event_type,event_status,ended_at,sold_at,identity_check,source_suspect,bid_count" +
        ",src:metadata->>source,item_id:metadata->>item_id,ob:metadata->>observation_id,snap:metadata->>snapshot_id" +
        ",page:metadata->page->search_page->>snapshot_id,stamp:metadata->>last_seen_snapshot_id" +
        ",checked:metadata->>last_checked_at,via:metadata->>last_checked_via" +
        ",fsb:metadata->page->for_sale_by->>value,basis:metadata->page->for_sale_by->>basis,conflict:metadata->page->>identity_conflict" +
        ",claim_year:metadata->page->identity_claims->year->>value,year_basis:metadata->page->identity_claims->year->>basis,tier:metadata->>tier" +
        ",opts:metadata->buying_options,price_kind:metadata->>price_kind,ends:metadata->>listing_ends_at,bids:metadata->>bid_count" +
        ",current_bid:metadata->>current_bid,auction_snapshot:metadata->>auction_snapshot_id,auction_observation:metadata->>auction_observation_id" +
        ",capture_kind:metadata->>capture_kind").eq("source_platform", PLATFORM).in("vehicle_id", ids), ids.length + 1),
  ]);
  if (events.length > ids.length) return;

  for (const a of board.sort((x, y) => Date.parse(y.seen_at) - Date.parse(x.seen_at))) {
    const seen = Date.parse(a.seen_at), witness = Date.parse(a.witnessed_at);
    if (!a.event_id || !a.observation_id || a.year !== year || a.ends_at !== null || !(Date.parse(a.live_until) > now + hour) ||
      !(seen >= now - 720 * hour && seen <= now && witness >= now - 72 * hour && witness <= now)) continue;
    const matches = events.filter(e => e.vehicle_id === a.vehicle_id);
    if (matches.length !== 1) continue;
    const e = matches[0], key = e.source_listing_id, tier = tierOfYear(a.year);
    if (!unique.some(l => l.vehicle_id === a.vehicle_id && l.id === e.id && l.source_listing_id === key) ||
      e.id !== a.event_id || e.ob !== a.observation_id || !e.page || e.page !== e.snap ||
      (e.page !== page.id && e.stamp !== page.id) ||
      e.event_type !== "listing" || e.event_status !== "active" || e.ended_at !== null || e.sold_at !== null ||
      e.identity_check === "mismatch" || e.source_suspect?.length || e.conflict != null ||
      e.src !== "ebay-browse-search" || (e.via != null && e.via !== "ebay_browse_search_page") ||
      Date.parse(e.checked) !== witness || !fixedFormat(e.opts) || e.ends != null ||
      e.price_kind !== "buy_it_now" || e.bid_count != null || e.bids != null || e.current_bid != null ||
      e.auction_snapshot != null || e.auction_observation != null || e.capture_kind != null ||
      e.fsb !== "Private Seller" || e.basis !== "ebay For Sale By aspect filter" || !tier || tier > 3 ||
      e.year_basis !== "ebay Model Year aspect filter" || e.claim_year !== String(a.year) || e.tier !== String(tier) ||
      e.item_id !== `v1|${key}|0` || e.source_url !== itemUrl(key) || a.url !== e.source_url) continue;
    return { key, id: e.item_id, vehicleId: a.vehicle_id, cls: "likely_private", tier, endsAt: null, area: areaRank(null) };
  }
}

export async function sweep(supabase: any, client: BrowseClient, o: SweepOptions = {}): Promise<Report> {
  const rep = emptyReport(o.dryRun ? "sweep_dry_run" : "sweep");
  const maxPages = o.maxSearchPages ?? 3, maxItems = o.maxItems ?? 25, reserve = o.reserveCalls ?? 400, conc = o.concurrency ?? 3;
  try {
    const q = await client.remainingToday();
    rep.remaining_before = q?.remaining ?? null;
    let budget = q ? q.remaining - reserve : (o.blindCap ?? 60);
    if (budget < 5) { rep.stopped = `quota: ${q?.remaining ?? "?"} calls left, ${reserve} reserved for revisits`; return rep; }
    const spend = () => budget - client.calls;

    const ya = yearAspect(await client.aspectRefinements());
    if (!ya) { rep.ok = false; rep.errors.push("category 6001 refinements list no Year aspect"); return rep; }
    rep.year_aspect = ya.name;

    const cands: Cand[] = [];
    for (const tier of TIERS.filter((t) => !o.tiers || o.tiers.includes(t.id))) {
      const years = tier.years.filter((y) => ya.counts.size === 0 || (ya.counts.get(y) ?? 0) > 0);
      const t = (rep.per_tier[tier.id] = { seen: 0, held: 0, new: 0, fetched: 0, landed: 0 });
      if (!years.length) continue;
      for (let page = 0; page < maxPages && spend() > 1; page++) {
        const res = await client.search({ aspectFilter: aspectFilterFor(ya.name, years), offset: page * 200, limit: 200 });
        const sums = res.itemSummaries.filter((s) => s.itemId && listingKey(s));
        t.seen += sums.length;
        const held = await heldKeys(supabase, sums.map((s) => listingKey(s)!));
        const fresh = sums.filter((s) => !held.has(listingKey(s)!));
        t.held += sums.length - fresh.length; t.new += fresh.length;
        for (const s of fresh) {
          const cls = classifySeller(s).class; rep.by_class[cls] = (rep.by_class[cls] ?? 0) + 1;
          if (!cands.some((c) => c.key === listingKey(s))) cands.push({ key: listingKey(s)!, id: s.itemId!, cls, tier: tier.id, ...rankOf(s), live: -1 });
        }
        if (fresh.length === 0 || !res.next || (page + 1) * 200 >= 9800) break;   // reached what we already hold
      }
    }
    // Listings the bulk pass landed from search pages (browseBulk.ts) that have no full read yet.
    if (o.fromHeld) {
      const more = await summaryOnlyCandidates(supabase, o.fromHeld, Date.now());
      const held = new Set<string>();
      for (let i = 0; i < more.length; i += 200) for (const k of await heldKeys(supabase, more.slice(i, i + 200).map((c) => c.key))) held.add(k);
      for (const c of more) if (!held.has(c.key) && !cands.some((x) => x.key === c.key)) cands.push(c);
      rep.from_held = more.length;
    }
    if (o.dryRun) { rep.stopped = "dry run"; return rep; }

    // newest first: listings this run's search found unheld, then held summaries live on the feed by seen_at (2026-12-03);
    // within each, and for the rest: tier (the owner's order), auctions ending soonest (a full read after the end may never
    // come), private-first, then the anchor areas (Las Vegas first)
    const now = Date.now(), turn = Math.floor(now / (15 * 60_000)); // one turn per scheduled sweep
    const limit = Math.min(maxItems, spend());
    const todo = selectDetails(cands, limit, turn);
    const slot = o.fromHeld && !o.tiers && todo.length === limit
      ? repeatSlot(todo, new Date(now).getUTCFullYear()) : undefined;
    // Start at the repeat, after dispatching fresh/urgent keys. Workers reaching later asks
    // share its one bounded lookup so a fallback also keeps the original dispatch order.
    let lookup: Promise<Cand | undefined> | undefined;
    await pool(todo, conc, async (original) => {
      if (original === slot) {
        lookup = privateVintage(supabase, cands, Date.now(), turn).catch(() => {
          rep.private_held = "unavailable";
          return undefined;
        });
      }
      const pick = lookup ? await lookup : undefined;
      if (original === slot) rep.private_held ??= pick ? "selected" : "none";
      const c = original === slot && pick ? pick : original;
      if (client.calls >= budget + 2) return;
      try {
        const raw = await client.getItem(c.id);
        (rep.per_tier[c.tier] ??= { seen: 0, held: 0, new: 0, fetched: 0, landed: 0 }).fetched++;
        if (c !== original && (raw.itemId !== c.id || listingKey(raw) !== c.key || !fixedFormat(raw.buyingOptions) ||
          raw.currentBidPrice != null || raw.bidCount || (raw.itemEndDate != null && !(Date.parse(raw.itemEndDate) > Date.now())))) {
          rep.errors.push(`${c.key}: held detail no longer matches an open fixed ask`);
          return;
        }
        const r = await landItem(supabase, raw, rep);
        if (r === "landed") rep.per_tier[c.tier].landed++;
      } catch (e) {
        if (e instanceof QuotaExceeded) throw e;
        if (e instanceof ItemGone) return;           // listed, then gone before we read it: nothing to land
        rep.errors.push(`${c.key}: ${(e as Error).message}`.slice(0, 300));
      }
    });
    const waiting = cands.length - todo.length + (rep.private_held === "selected" ? 1 : 0);
    if (waiting > 0) rep.stopped = `budget: ${waiting} new listings wait for the next run`;
  } catch (e) {
    if (e instanceof QuotaExceeded) rep.stopped = `quota: ${e.message}`;
    else { rep.ok = false; rep.errors.push((e as Error).message.slice(0, 400)); }
  }
  rep.calls = client.calls;
  const after = await client.remainingToday().catch(() => null);
  rep.remaining_after = after?.remaining ?? null;
  if (rep.errors.length) rep.ok = false;
  return rep;
}

function fixedFormat(options: unknown): boolean {
  return Array.isArray(options) && options.includes("FIXED_PRICE")
    && options.every(x => x === "FIXED_PRICE" || x === "BEST_OFFER");
}

/** A missing original or a change of denomination establishes a baseline, never a reduction. */
function revisitQuote(row: any, raw: EbayItem) {
  const price = raw.price;
  if (!fixedFormat(raw.buyingOptions) || raw.currentBidPrice != null || (raw.bidCount ?? 0) !== 0) return null;
  const amount = currentEpisodePrice(raw);
  if (price?.currency !== "USD" || amount == null || !/^\d+(?:\.\d+)?$/.test(price.value ?? "")) return null;
  const own = originalPrice(raw);
  if ((price.convertedFromCurrency != null || price.convertedFromValue != null)
    && (!own.converted || own.currency === price.currency || !/^[A-Z]{3}$/.test(own.currency ?? "") || own.amount == null
      || !/^\d+(?:\.\d+)?$/.test(price.convertedFromValue ?? ""))) return null;

  const meta = row.metadata ?? {};
  const previous = meta.price_original ?? meta.page?.price_original;
  const before = Number(previous == null ? row.current_price : previous.amount);
  const currency = previous == null ? (meta.currency ?? row.currency_code) : previous.currency;
  const comparable = (row.currency_code ?? meta.currency) === "USD" && (meta.currency ?? "USD") === "USD"
    && fixedFormat(meta.buying_options) && meta.price_kind === "buy_it_now"
    && meta.current_bid == null && (row.bid_count ?? 0) === 0 && (meta.bid_count ?? 0) === 0 && !meta.auction_observation_id
    && Number(row.current_price) > 0 && Number.isFinite(before) && before > 0
    && (own.converted ? previous?.converted === true : before === Number(row.current_price))
    && currency === own.currency;
  return { amount, own, before, comparable, moved: comparable && before !== own.amount };
}

/** Bind even a 404 to the item we asked for. Ignore www, a title slug and tracking parameters.
 *  getItem answers with itemWebUrl on api.ebay.com (https://api.ebay.com/itm/<slug>/<key>, seen 2026-12-31). */
function matchesItemUrl(source: string, key: string, item: string): boolean {
  const url = new URL(source);
  if (url.username || url.password || url.protocol !== "https:" || !["www.ebay.com", "ebay.com", "m.ebay.com", "api.ebay.com"].includes(url.host)
    || url.pathname.match(/^\/itm\/(?:[^/]+\/)?(\d+)\/?$/)?.[1] !== key) return false;
  return url.searchParams.getAll("var").every(v => v === item.split("|")[2]);
}

function revisitKey(row: any): string | null {
  const key = String(row.source_listing_id);
  const item = row.metadata?.item_id ?? `v1|${key}|0`;
  return /^v1\|\d+\|\d+$/.test(item) && item.split("|")[1] === key && matchesItemUrl(row.source_url, key, item) ? item : null;
}

/** Daily pass over live listings: those past their stored end first, then oldest-checked. */
export async function revisit(supabase: any, client: BrowseClient, o: { max?: number; concurrency?: number } = {}): Promise<Report> {
  const rep = emptyReport("revisit");
  rep.rotated = 0;
  rep.renewed = 0;
  const max = o.max ?? 150;
  try {
    const q = await client.remainingToday();
    rep.remaining_before = q?.remaining ?? null;
    const limit = Math.min(max, q ? q.remaining - 5 : 40);
    if (limit < 1) { rep.stopped = "quota"; return rep; }
    const open = () => supabase.from("vehicle_events")
      .select("id,vehicle_id,source_listing_id,source_url,current_price,currency_code,bid_count,metadata,updated_at,vehicle_event_metadata_digest")
      .eq("source_platform", PLATFORM).eq("event_type", "listing").eq("event_status", "active")
      .is("sold_at", null).is("ended_at", null);
    // idx_vehicle_events_ebay_browse_open_ends serves the first read; source and neq repeat its predicate. An ad eBay answers
    // without an end keeps its old one here, so one looked at in the last week waits instead of coming first every day.
    const due = mustWrite("past-end listings read", await open().eq("metadata->>source", "ebay-browse-search").neq("event_status", "ended")
      .lt("metadata->>listing_ends_at", new Date().toISOString()).lt("updated_at", new Date(Date.now() - 7 * 86_400_000).toISOString())
      .order("metadata->>listing_ends_at", { ascending: true }).limit(limit)).data ?? [];
    const rest = due.length < limit
      ? mustWrite("live listings read", await open().order("updated_at", { ascending: true }).limit(limit)).data ?? [] : [];
    const held = new Set(due.map((r: any) => r.id));
    const live = [...due, ...rest.filter((r: any) => !held.has(r.id))].slice(0, limit);
    await pool(live, o.concurrency ?? 3, async (row: any) => {
      const key = String(row.source_listing_id);
      try {
        const itemId = revisitKey(row);
        if (!itemId || !row.vehicle_id) throw new Error("unbound eBay item");
        const now = new Date().toISOString();
        const meta = row.metadata ?? {};
        if ([meta.last_checked_at, meta.source_observed_at, meta.source_read_at].some(t => t != null && !(Date.parse(t) < Date.parse(now)))) return;
        const policy = { sourceObservedAt: now, compactMetadataCas: true, expectedListing: {
          id: row.id, updatedAt: row.updated_at, currentPrice: row.current_price,
          currency: row.currency_code, bidCount: row.bid_count, digest: row.vehicle_event_metadata_digest,
        } };
        let raw: EbayItem | null = null;
        try {
          raw = await client.getItem(itemId);
          if (!raw) throw new Error("empty item response");
        } catch (e) {
          if (!(e instanceof ItemGone) || e.itemId !== itemId) throw e;
        }
        if (raw !== null && (raw.itemId !== itemId || listingKey(raw) !== key
          || (raw.itemWebUrl != null && !matchesItemUrl(raw.itemWebUrl, key, itemId)))) throw new Error("item response mismatch");
        if (raw?.itemEndDate != null && !Number.isFinite(Date.parse(raw.itemEndDate))) throw new Error("invalid item end");
        if (raw === null || (raw.itemEndDate && Date.parse(raw.itemEndDate) <= Date.now())) {
          const patch = endedRow({ vehicle_id: row.vehicle_id, source_listing_id: key, source_url: row.source_url },
            { status: raw === null ? 404 : 200, observed_at: now, snapshot_id: null });
          if (raw) patch.ended_at = new Date(raw.itemEndDate!).toISOString(); // eBay's own end, not the day we looked
          const w = await writeVehicleEventByKey(supabase, { ...patch, source_platform: PLATFORM }, policy);
          if (w.action === "error") rep.errors.push(`ended ${key}: ${w.error}`);
          else if (w.action === "updated") rep.landed++;
          return;
        }
        const base = { vehicle_id: row.vehicle_id, source_platform: PLATFORM, source_listing_id: key,
          source_url: row.source_url, event_type: "listing", updated_at: now };
        const pastSchedule = !raw.itemEndDate && meta.listing_ends_at && Date.parse(meta.listing_ends_at) <= Date.now();
        if (pastSchedule) rep.errors.push(`${key}: scheduled end passed without a new end`);
        const auction = Array.isArray(raw.buyingOptions) && raw.buyingOptions.includes("AUCTION");
        if (!pastSchedule && auction && fixedFormat(meta.buying_options) && meta.price_kind === "buy_it_now" && !meta.auction_observation_id) {
          // A confirmed switch invalidates the former ask. The auction writer alone admits bids.
          const w = await writeVehicleEventByKey(supabase, {
            ...base, current_price: null,
            metadata: { price_kind: "unknown", buying_options: raw.buyingOptions, price_snapshot_id: null,
              price_original: null, last_seen_snapshot_id: null, price_changed_at: null, price_before: null, price_original_before: null },
          }, policy);
          if (w.action === "error") rep.errors.push(`auction ${key}: ${w.error}`);
          return;
        }
        const quote = pastSchedule || auction ? null : revisitQuote(row, raw);
        if (!quote) {
          // Oldest updated_at goes first. A bound response without an admissible ask must
          // yield its turn without advancing the board's witness clocks or any bid proof.
          const w = await writeVehicleEventByKey(supabase, base, {
            ...policy, expectedListing: { ...policy.expectedListing, attemptOnly: true },
          });
          if (w.action === "error") rep.errors.push(`rotate ${key}: ${w.error}`);
          else if (w.action === "updated" && w.id === row.id) rep.rotated = (rep.rotated ?? 0) + 1;
          return;
        }
        const { amount, own, before, comparable, moved } = quote;
        const w = await writeVehicleEventByKey(supabase, {
          ...base, current_price: amount, currency_code: "USD", bid_count: null,
          metadata: {
            last_checked_at: now, source_observed_at: now, item_id: itemId, buying_options: raw.buyingOptions,
            price_kind: "buy_it_now", currency: "USD", price_original: own,
            ...(amount !== Number(row.current_price) || moved || !comparable ? { price_snapshot_id: null } : {}),
            last_checked_via: "ebay_browse_getItem", last_seen_snapshot_id: null, bid_count: null,
            ...(!comparable ? { price_changed_at: null, price_before: null, price_original_before: null } : {}),
            ...(String(meta.capture_kind).startsWith("auction_") ? { capture_kind: null, clock: null, source_read_at: null,
              source_bid_at: null, item_end_date: null } : {}),
            current_bid: null, current_bid_kind: null, buy_it_now: null, auction_observation_id: null, auction_snapshot_id: null,
            ...(raw.itemEndDate ? { listing_ends_at: raw.itemEndDate } : {}),
            ...(moved ? { price_changed_at: now, price_before: row.current_price, price_original_before: before } : {}),
          },
        }, { ...policy, preserveEventStatus: true });
        if (w.action === "error") throw new Error(w.error);
        if (w.action === "updated" && raw.itemEndDate && meta.listing_ends_at && Date.parse(meta.listing_ends_at) <= Date.parse(now)) rep.renewed = (rep.renewed ?? 0) + 1;
        if (w.action !== "updated" || w.id !== row.id || !moved) return;
        mustWrite(`price log ${key}`, await supabase.from("vehicle_price_history").insert({
          vehicle_id: row.vehicle_id, price_type: "asking", value: amount, source: PLATFORM, as_of: now, confidence: 70,
          proof_type: "listing", proof_url: row.source_url, notes: `ebay item ${key} revisit` +
            (own.converted ? `; seller's price ${own.currency} ${own.amount}, value is eBay's USD conversion` : ""),
        }));
        rep.ingest_matched++;
      } catch (e) {
        if (e instanceof QuotaExceeded) throw e;
        rep.errors.push(`${key}: ${(e as Error).message}`.slice(0, 300));
      }
    });
  } catch (e) {
    if (e instanceof QuotaExceeded) rep.stopped = `quota: ${e.message}`;
    else { rep.ok = false; rep.errors.push((e as Error).message.slice(0, 400)); }
  }
  rep.calls = client.calls;
  if (rep.errors.length) rep.ok = false;
  return rep;
}
