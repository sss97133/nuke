/**
 * The ledger-shaped envelope on a Facebook Marketplace listing observation — natural-landing step 3.
 *
 * Craigslist observations qualify for retained projection because their raw envelope is a ledger:
 * `raw.post_id === source_identifier === the id in the source URL`, `raw.attributes.raw` is the verbatim
 * attribute block, and `raw.source_capture` is the retained receipt (see retainedCraigslistCapture.ts).
 * A Facebook observation carried only `{capture, input}` and, for browser captures, a source_identifier
 * suffixed with the capture id (`<item_id>:<capture_id>`) — so no FB observation could ever satisfy a
 * qualification check of that shape, whatever its fields said.
 *
 * This module builds the FB analogue for the one writer of FB listing observations
 * (direct.ts `writeListingObservation`, also used by integrate.ts):
 *
 *   raw.item_id        === source_identifier === the id in https://www.facebook.com/marketplace/item/<id>/
 *   raw.listed_at      the capture's own source_listed_at, else null — never derived from
 *                      listed_days_ago, which is a lower bound ("Listed 3 days ago"), not a clock
 *   raw.updated_at     null: no FB capture carries an updated clock, so the field is honestly absent-valued
 *   raw.attributes     the seller-stated attributes this input carries, plus `raw.attributes.raw`:
 *                      those same stated values verbatim as strings, keyed by their input names
 *   raw.source_capture { capture_id, observed_at } — the browser capture's receipt, or
 *                      { capture_id: null, observed_at } for an agent/direct submission, whose receipt
 *                      is the submission itself at its observed clock
 *
 * The previous `{capture, input}` material is retained alongside the envelope in rawData (testimony is
 * never dropped), it just stops being the whole envelope.
 *
 * Extraction method: the FB qualification branch in step 4 names `fb_direct_input` — the dedicated FB
 * method string, the role `html_parse` plays for Craigslist. It is NOT renamed here: db-stats'
 * intakeStatus reader filters live FB intake on `extraction_method='fb_direct_input'`, and a rename
 * would silently zero that reader. Confidence likewise stays the writer's (source trust 0.4, +0.05 for
 * long content text): a CL-shaped FB branch uses the CL floor (0.4), not BaT's 0.6, because FB
 * confidence is 0.40–0.45 by construction.
 *
 * `facebookCaptureQualified` below is the envelope half of that step-4 branch, written and tested here
 * against stored-row shapes; step 4 wires it into the ingest-observation dispatcher beside
 * retainedCraigslistCaptureQualified and adds the SQL witness half. Nothing in this PR calls it in
 * production yet — it is the tested contract step 4 consumes.
 */
import type { BrowserCapture } from "./capture.ts";
import type { ListingFacts } from "./listingFacts.ts";

/** The dedicated extraction-method string the step-4 FB qualification branch names. Do not rename. */
export const FB_LISTING_EXTRACTION_METHOD = "fb_direct_input";

export interface FacebookLedgerEnvelope {
  item_id: string;
  listed_at: string | null;
  updated_at: string | null;
  attributes: {
    year?: number; make?: string; model?: string; mileage?: number;
    exterior_color?: string; interior_color?: string; transmission?: string; fuel_type?: string;
    title_status?: string; body_style?: string; doors?: number; condition_stated?: string;
    owner_count?: number; listed_days_ago?: number; listed_label?: string;
    location?: string; seller_name?: string; asking_price?: number;
    raw: Record<string, string>;
  };
  source_capture: { capture_id: string | null; observed_at: string };
}

/** The fields an FB listing input states, before envelope shaping. Mirrors writeListingObservation's field set. */
export interface FacebookEnvelopeInput {
  facebook_id?: string;
  capture?: BrowserCapture;
  parsed_year?: number; parsed_make?: string; parsed_model?: string;
  price?: number; current_price?: number; mileage?: number;
  exterior_color?: string; interior_color?: string; transmission?: string; fuel_type?: string;
  location?: string; seller_name?: string;
  listing_facts?: ListingFacts;
}

/**
 * The observation's source identity: the bare Marketplace item id, for every submission shape.
 * Previously a browser capture's identifier carried a `:<capture_id>` suffix, which broke the
 * item_id === source_identifier === URL id equality every ledger qualification check relies on.
 * The capture id is not lost: it lives in the envelope's source_capture receipt and in the
 * fb_listing_sightings row keyed by (capture, listing).
 */
export function facebookObservationSourceIdentifier(body: FacebookEnvelopeInput): string | undefined {
  return body.facebook_id;
}

export function facebookLedgerEnvelope(body: FacebookEnvelopeInput, observedAt: string): FacebookLedgerEnvelope {
  const v = body.listing_facts?.vehicle;
  const t = body.listing_facts?.title;
  const asking = body.current_price ?? body.price;
  const stated: Record<string, unknown> = {
    year: body.parsed_year, make: body.parsed_make, model: body.parsed_model, mileage: body.mileage,
    exterior_color: body.exterior_color, interior_color: body.interior_color,
    transmission: body.transmission, fuel_type: body.fuel_type,
    title_status: v?.title_status, body_style: t?.body_style, doors: t?.doors,
    condition_stated: v?.condition, owner_count: v?.owners?.count,
    listed_days_ago: body.listing_facts?.listed_days_ago, listed_label: body.listing_facts?.listed_label,
    location: body.location, seller_name: body.seller_name, asking_price: asking,
  };
  const attributes: FacebookLedgerEnvelope["attributes"] = { raw: {} };
  for (const [key, value] of Object.entries(stated)) {
    if (value != null) {
      (attributes as Record<string, unknown>)[key] = value;
      attributes.raw[key] = String(value);
    }
  }
  return {
    item_id: body.facebook_id!,
    // The capture's own listed clock when the page stated one; a "Listed N days ago" label is a
    // lower bound and is kept as listed_days_ago/listed_label in attributes, never promoted to a clock.
    listed_at: body.capture?.source_listed_at ?? null,
    updated_at: null,
    attributes,
    source_capture: { capture_id: body.capture?.capture_id ?? null, observed_at: observedAt },
  };
}

const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const FB_URL_PATTERN = /^https:\/\/(?:www\.)?facebook\.com\/marketplace\/item\/[0-9]+\/$/;

/**
 * The envelope half of FB qualification, mirroring retainedCraigslistCaptureQualified field for field:
 * same stored-row shape in (observation p, vehicle v, source s), same checks, FB values. Step 4 wires
 * this into the dispatcher; the SQL witness half is step 4's and is not in this PR.
 */
export function facebookCaptureQualified(
  p: Record<string, any>,
  v: Record<string, any> | null,
  s: Record<string, any> | null,
  clockMicroseconds: (value: unknown) => bigint | number | null,
): boolean {
  const r = p?.extraction_metadata?.raw, a = r?.attributes;
  let url: URL; try { url = new URL(p?.source_url); } catch { return false; }
  const urlItem = url.pathname.match(/\/marketplace\/item\/([0-9]+)\/$/)?.[1];
  return UUID.test(p?.id ?? "") && UUID.test(p?.vehicle_id ?? "") && p.kind === "listing" &&
    p.extraction_method === FB_LISTING_EXTRACTION_METHOD && p.is_superseded === false &&
    p.property_id == null && p.subject_type === "vehicle" && p.subject_id == null && !!v &&
    v.id === p.vehicle_id && v.is_public === true && v.deleted_at == null && v.listing_kind !== "non_vehicle_item" &&
    !!s && s.id === p.source_id && s.slug === "facebook_marketplace" &&
    Array.isArray(s.supported_observations) && s.supported_observations.includes("listing") &&
    typeof p.source_url === "string" && FB_URL_PATTERN.test(p.source_url) && !url.search && !url.hash &&
    !url.username && !url.password &&
    typeof r?.item_id === "string" && /^[0-9]{1,20}$/.test(r.item_id) &&
    p.source_identifier === r.item_id && urlItem === r.item_id &&
    !!a?.raw && typeof a.raw === "object" && !Array.isArray(a.raw) &&
    !!r?.source_capture && typeof r.source_capture === "object" && !Array.isArray(r.source_capture) &&
    typeof r.source_capture.observed_at === "string" && clockMicroseconds(r.source_capture.observed_at) !== null &&
    (r.source_capture.capture_id === null || UUID.test(r.source_capture.capture_id ?? "")) &&
    clockMicroseconds(p.ingested_at) !== null &&
    (p.observed_at === null || clockMicroseconds(p.observed_at) !== null) &&
    Number.isFinite(p.confidence_score) && p.confidence_score >= .4 && p.confidence_score <= 1;
}
