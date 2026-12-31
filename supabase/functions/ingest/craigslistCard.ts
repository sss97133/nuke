/**
 * ingest/craigslistCard.ts — the listing episode for a Craigslist search card (poll-listing-feeds/cards.ts).
 *
 * A card is what a stored search page shows for one post: its title, price, hood text, share URL and, from the page's
 * JSON-LD, a photo and a place. No post page is fetched, so the post id is unknown; the episode is keyed by the share
 * token (`card:<token>`), which is what the card carries. When the detail ingest later reads the post, it matches this
 * vehicle through the episode's share URL (Tier 2b) and lands its own episode keyed by the post id.
 *
 * The episode says where it came from (metadata.source 'craigslist_search_card', the stored search page, the card's
 * title and hood verbatim) and how long a sighting holds: metadata.sighting_live_hours, read by
 * classified_ask_live_until, so a card no page shows again drops off the board that long after it was last seen.
 */
import { vehicleEventWriterFor, type VehicleEventWriteResult } from "../_shared/vehicleEventWrite.ts";
import type { ObservationInput, WriteResult } from "../_shared/observationWriter.ts";
import { isCurrencyCode, statedCurrency } from "../_shared/craigslistAttributes.ts";

const writeVehicleEventByKey = vehicleEventWriterFor("ingest:craigslist-card");

export interface CraigslistCardInput {
  token: string;
  snapshot_id: string;
  search_url?: string | null;
  observed_at: string;
  title: string;
  hood?: string | null;
  place?: { locality: string | null; region: string | null; latitude: number | null; longitude: number | null } | null;
  /** The ISO code the search page states for the card's price. Absent when it states none. */
  currency?: string;
  sighting_live_hours: number;
  /** Held Craigslist vehicles the card lander found with the same year, make, model word, price and state: a likely
   * cross-post. Such a card lands as an unresolved listing observation (no vehicle), never as a new vehicle. */
  twins?: string[];
}

const SHARE = /^https:\/\/www\.craigslist\.org\/view\/d\/[a-z0-9-]+\/([A-Za-z0-9]{10,40})$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** The card, or null when it does not describe the share URL it came with. Nothing is guessed from a bad card. */
export function validCard(url: string | null | undefined, raw: unknown): CraigslistCardInput | null {
  if (!raw || typeof raw !== "object") return null;
  const c = raw as Record<string, any>;
  const token = SHARE.exec(String(url ?? ""))?.[1];
  if (!token || c.token !== token) return null;
  if (typeof c.snapshot_id !== "string" || !UUID.test(c.snapshot_id)) return null;
  const at = Date.parse(String(c.observed_at ?? ""));
  if (!Number.isFinite(at) || at > Date.now() + 60_000) return null;
  const hours = Number(c.sighting_live_hours);
  if (!Number.isInteger(hours) || hours < 1 || hours > 745) return null;
  if (typeof c.title !== "string" || !c.title.trim()) return null;
  const p = c.place && typeof c.place === "object" ? c.place : null;
  const num = (v: unknown, lim: number) => typeof v === "number" && Number.isFinite(v) && Math.abs(v) <= lim ? v : null;
  const place = p ? {
    locality: typeof p.locality === "string" && p.locality.trim() ? p.locality.trim().slice(0, 120) : null,
    region: typeof p.region === "string" && /^[A-Z]{2}$/.test(p.region) ? p.region : null,
    latitude: num(p.latitude, 90), longitude: num(p.longitude, 180),
  } : null;
  if (place && (place.latitude === null || place.longitude === null)) place.latitude = place.longitude = null;
  let twins: string[] | undefined;
  if (c.twins != null) {
    if (!Array.isArray(c.twins) || c.twins.length > 10 || !c.twins.every((t: unknown) => typeof t === "string" && UUID.test(t))) return null;
    if (c.twins.length) twins = [...new Set(c.twins as string[])];
  }
  return {
    token, snapshot_id: c.snapshot_id, search_url: typeof c.search_url === "string" ? c.search_url.slice(0, 500) : null,
    observed_at: new Date(at).toISOString(), title: c.title.trim().slice(0, 300),
    hood: typeof c.hood === "string" && c.hood.trim() ? c.hood.trim().slice(0, 120) : null,
    place: place && (place.region || place.latitude !== null) ? place : null, sighting_live_hours: hours,
    ...(isCurrencyCode(c.currency) ? { currency: c.currency } : {}),
    ...(twins ? { twins } : {}),
  };
}

export interface CardLanding {
  listing_event: VehicleEventWriteResult | { action: "error"; error: string };
  place: "written" | "duplicate" | "none" | "error";
}

/** The card's listing episode and its place row. Never throws; the outcome is returned. */
export async function landCraigslistCard(
  supabase: any,
  a: { vehicleId: string; listingUrl: string; card: CraigslistCardInput; price: number | null },
  write: typeof writeVehicleEventByKey = writeVehicleEventByKey,
): Promise<CardLanding> {
  const c = a.card;
  let listing_event: CardLanding["listing_event"];
  try {
    listing_event = await write(supabase, {
      vehicle_id: a.vehicleId,
      source_platform: "craigslist",
      source_listing_id: `card:${c.token}`,
      source_url: a.listingUrl,
      event_type: "listing",
      event_status: "unknown",
      ...(a.price != null && a.price > 0 ? { current_price: a.price, ...statedCurrency(c.currency, c.snapshot_id) } : {}),
      metadata: {
        source: "craigslist_search_card",
        card_snapshot_id: c.snapshot_id,
        ...(c.search_url ? { card_search_url: c.search_url } : {}),
        card_title: c.title,
        ...(c.hood ? { card_hood: c.hood } : {}),
        source_observed_at: c.observed_at,
        last_checked_at: c.observed_at,
        last_checked_via: "craigslist_search_card",
        sighting_live_hours: c.sighting_live_hours,
      },
    } as any, { preserveEventStatus: true, sourceObservedAt: c.observed_at });
  } catch (e) {
    listing_event = { action: "error", error: e instanceof Error ? e.message : String(e) };
  }

  let place: CardLanding["place"] = "none";
  const p = c.place;
  if (p && (p.region || p.latitude !== null)) {
    const text = [p.locality, p.region].filter(Boolean).join(", ") || null;
    const row = {
      vehicle_id: a.vehicleId, source_type: "listing", source_platform: "craigslist", source_url: a.listingUrl,
      observed_at: c.observed_at, location_text_raw: text, location_text_clean: text, country_code: "US",
      region_code: p.region, city: p.locality, postal_code: null, latitude: p.latitude, longitude: p.longitude,
      precision: p.locality || p.latitude !== null ? "city" : "region",
      confidence: p.latitude !== null ? 0.8 : 0.6,
      metadata: { method: "search_card_json_ld", snapshot_id: c.snapshot_id },
    };
    try {
      let seen = supabase.from("vehicle_location_observations").select("id")
        .eq("vehicle_id", a.vehicleId).eq("source_platform", "craigslist").eq("source_url", a.listingUrl);
      seen = p.latitude === null ? seen.is("latitude", null) : seen.eq("latitude", p.latitude);
      const { data, error } = await seen.limit(1);
      if (error) place = "error";
      else if (data?.length) place = "duplicate";
      else place = (await supabase.from("vehicle_location_observations").insert(row)).error ? "error" : "written";
    } catch { place = "error"; }
  }
  return { listing_event, place };
}

export interface CardTwinLanding {
  observation: "written" | "duplicate" | "error";
  observation_id?: string;
  errors: string[];
}

/**
 * A card that looks like a cross-post of a held vehicle: the post lands as a `listing` observation with no vehicle
 * (the home vehicle_observations has for unresolved listings, as craigslistBlip.ts uses), naming the candidate
 * vehicles. Nothing is minted. Never throws.
 */
export async function landCardTwin(
  deps: { supabase: any; writeObservation: (supabase: any, input: ObservationInput) => Promise<WriteResult> },
  a: { listingUrl: string; card: CraigslistCardInput; year: number | null; make: string | null; model: string | null;
       price: number | null; imageUrls?: string[] | null },
): Promise<CardTwinLanding> {
  const c = a.card;
  try {
    const fields: Record<string, string | number | boolean> = {
      listing_title: c.title, unresolved_reason: "cross_post_candidate", twin_vehicle_ids: (c.twins ?? []).join(","),
      card_token: c.token,
    };
    if (a.year) fields.year_claim = a.year;
    if (a.make) fields.make_claim = a.make;
    if (a.model) fields.model_claim = a.model;
    if (a.price != null && a.price > 0) fields.asking_price = a.price;
    if (c.hood) fields.card_hood = c.hood;
    const p = c.place;
    if (p?.locality) fields.place_city = p.locality;
    if (p?.region) fields.place_region = p.region;
    if (p && p.latitude !== null) { fields.place_latitude = p.latitude; fields.place_longitude = p.longitude!; }
    const r = await deps.writeObservation(deps.supabase, { writer: "ingest",
      vehicleId: null,
      unresolved: true,
      source: { platform: "craigslist", url: a.listingUrl },
      fields,
      observationKind: "listing",
      extractionMethod: "html_parse",
      observedAt: c.observed_at,
      rawData: {
        source: "craigslist_search_card", card_snapshot_id: c.snapshot_id, ...(c.search_url ? { card_search_url: c.search_url } : {}),
        twin_vehicle_ids: c.twins ?? [], ...(a.imageUrls?.length ? { image_urls: a.imageUrls } : {}),
      },
    });
    if (!r.observationId) return { observation: "error", errors: r.errors.slice(0, 5) };
    return { observation: r.duplicate ? "duplicate" : "written", observation_id: r.observationId, errors: r.errors.slice(0, 5) };
  } catch (e) {
    return { observation: "error", errors: [e instanceof Error ? e.message : String(e)] };
  }
}
