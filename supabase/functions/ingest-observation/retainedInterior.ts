import { mccormickTarget, MCCORMICK_PARSER } from "../_shared/mccormickParser.ts";
import { RETAINED_POWERTRAIN_FIELDS, retainedPowertrainValue } from "./retainedPowertrain.ts";
import { observationClockMicroseconds } from "../_shared/observationContentHash.ts";
import { DESCRIPTION_POWERTRAIN_VERSION, DESCRIPTION_ENGINE_FAMILY_LABEL_VERSION, ENGINE_FAMILY_LABEL_VERSION, proposedRetainedEngineFamilyLabelWitness, retainedDescriptionCaptureQualified, retainedDescriptionWitness } from "./retainedDescriptionPowertrain.ts";
import { RETAINED_ODOMETER_VERSION, retainedOdometerWitness } from "./retainedOdometer.ts";
import { RETAINED_IDENTITY_KEYS, RETAINED_IDENTITY_LABEL_VERSION, retainedListingIdentityValue } from "./retainedListingIdentity.ts";
import { RETAINED_PRESENTATION_VERSION, descriptionPresentationWitness } from "./retainedDescriptionPresentation.ts";
import { deriveRetainedCraigslistOdometer } from "./retainedCraigslistOdometer.ts";
import { deriveRetainedCraigslistYear } from "./retainedCraigslistYear.ts";
import { DESCRIPTION_IDENTITY_VERSION,retainedDescriptionIdentityWitness } from "./retainedDescriptionIdentity.ts";
import { DESCRIPTION_YEAR_VERSION,retainedDescriptionYearWitness } from "./retainedDescriptionYear.ts";

export const RETAINED_INTERIOR_MODE = "retained_listing_interior_color_v1";
export const RETAINED_EXTERIOR_MODE = "retained_listing_exterior_color_v1";
export const RETAINED_INTERIOR_METHOD = "retained_listing_property_projection_v1";
export const RETAINED_PROPERTY_KEYS = ["interior_color", "exterior_color", ...Object.keys(RETAINED_POWERTRAIN_FIELDS), "engine_family_label", "mileage_miles", ...RETAINED_IDENTITY_KEYS];
export const RETAINED_PROPERTY_MODES = RETAINED_PROPERTY_KEYS.map(key => `retained_listing_${key}_v1`);
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
/** Sources with their own custody path in this file; a profile row never admits them. */
export const RETAINED_CUSTODY_SLUGS = ["bat", "mecum", "barrett-jackson", "mccormicks", "craigslist"];

/** A selector is not testimony. The server derives every output field from a pinned row. */
export function retainedInteriorSelector(input: Record<string, unknown>): string | null {
  return Object.keys(input).every(key => ["mode", "source_observation_id"].includes(key)) &&
    (typeof input.mode === "string" && RETAINED_PROPERTY_MODES.includes(input.mode)) && typeof input.source_observation_id === "string" &&
    UUID.test(input.source_observation_id) ? input.source_observation_id : null;
}

export function deriveRetainedInterior(source: Record<string, any>, vehicle: Record<string, any> | null,
  registeredSource: Record<string, any> | null, mode: string = RETAINED_INTERIOR_MODE, profileAdmitted = false) {
  if (!RETAINED_PROPERTY_MODES.includes(mode)) return null;
  const exterior = mode === RETAINED_EXTERIOR_MODE;
  const propertyKey = mode.slice("retained_listing_".length, -3);
  const powertrain = propertyKey in RETAINED_POWERTRAIN_FIELDS;
  const engineFamily = propertyKey === "engine_family_label";
  const odometer = propertyKey === "mileage_miles";
  if(odometer && registeredSource?.slug==="craigslist")return deriveRetainedCraigslistOdometer(source,vehicle,registeredSource);
  if(propertyKey==="year" && registeredSource?.slug==="craigslist")return deriveRetainedCraigslistYear(source,vehicle,registeredSource);
  const identity = RETAINED_IDENTITY_KEYS.includes(propertyKey);
  // Native McCormick identity labels reuse the retained-property owner.
  // PostgreSQL independently proves current row, capture hash/clock and parent
  // eligibility at admission and read time. No price or raw-field projection.
  const mccormickTargetRow = registeredSource?.slug === "mccormicks" ? mccormickTarget(source?.source_url ?? "") : null;
  const mccormickNative = Boolean(identity && mccormickTargetRow
    && source?.source_url === mccormickTargetRow.url
    && source?.extraction_method === MCCORMICK_PARSER
    && source.structured_data?.parser === MCCORMICK_PARSER
    && source.structured_data?.source_id === mccormickTargetRow.id
    && source.structured_data?.source_claims_only === true
    && source.structured_data?.source_event_at === null
    && source.structured_data?.evidence_scope == null
    && source.extraction_metadata?.parser === MCCORMICK_PARSER
    && /^[0-9a-f]{64}$/.test(source.extraction_metadata?.html_sha256 ?? "")
    && source.raw_source_ref === `listing_page_snapshots:${source.extraction_metadata?.snapshot_id}`
    && UUID.test(source.extraction_metadata?.snapshot_id ?? "")
    && source.source_identifier === `auctionid:${mccormickTargetRow.id}:${source.extraction_metadata.html_sha256}`
    && observationClockMicroseconds(source.observed_at) !== null
    && observationClockMicroseconds(source.observed_at) === observationClockMicroseconds(source.structured_data?.source_captured_at));
  if (registeredSource?.slug === "mccormicks" && !mccormickNative) return null;
  // Mecum's retained public index supplies literal identity labels, not a VIN
  // witness, page-description capture or specification inference.
  const mecumIndex = ["year", "make", "model"].includes(propertyKey) &&
    registeredSource?.slug === "mecum" && source?.extraction_method === "public_lot_index";
  // Native Mecum JSON already retains named specification fields. Project
  // those extractor claims as such; do not mine the synthesized index summary.
  const mecumNative = registeredSource?.slug === "mecum" && source?.extraction_method === "next_data_json_parse";
  const mecumRetained = mecumIndex || mecumNative;
  // extract-bat-core stores the same retained specification fields on closed
  // auctions as sale_result. Their source assertions remain usable without
  // reconstructing a missing body or turning the auction into a fresh listing.
  const batSaleResult = registeredSource?.slug === "bat" && source?.kind === "sale_result" &&
    source?.extraction_method === "html_match";
  const nativeFields = ["mecum", "barrett-jackson"].includes(registeredSource?.slug) &&
    source?.extraction_method === "retained_native_fields_v1" &&
    source.structured_data?.source_profile === "retained_native_fields_v1" &&
    source.structured_data?.extractor === "batch-extract-snapshots" &&
    /^[0-9a-f]{64}$/.test(source.structured_data?.source_capture_sha256 ?? "") &&
    /^listing_page_snapshots:[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(source.raw_source_ref ?? "") &&
    observationClockMicroseconds(source.structured_data?.source_captured_at) !== null &&
    observationClockMicroseconds(source.structured_data?.source_captured_at) === observationClockMicroseconds(source.observed_at);
  // retained_listing_source_profiles (2026-12-20): Postgres retained_listing_profile_admits already proved this
  // stored row matches an enabled profile (source, extraction method, URL pattern, trust, public vehicle). Only the
  // extractor's named structured fields are projected; sources with their own custody above never take this path.
  const profileRetained = profileAdmitted === true && source?.kind === "listing" &&
    !RETAINED_CUSTODY_SLUGS.includes(registeredSource?.slug) &&
    !["html_description_capture", "html_match"].includes(source?.extraction_method);
  const presentation = ["interior_color","exterior_color","drivetrain_layout"].includes(propertyKey);
  const description = source?.extraction_method === "html_description_capture";
  if (engineFamily && !description) return null;
  if (odometer && !description) return null;
  if (identity && description && propertyKey === "vin") return null;
  const nativeIdentity=description&&["make","model"].includes(propertyKey)?retainedDescriptionIdentityWitness(source,propertyKey):null;
  const nativeYear=description&&propertyKey==="year"?retainedDescriptionYearWitness(source):null;
  const reading = description && odometer && retainedDescriptionCaptureQualified(source) ? retainedOdometerWitness(source.content_text) : null;
  const witness = description ? nativeYear ?? nativeIdentity ?? (engineFamily ? proposedRetainedEngineFamilyLabelWitness(source) : odometer ? reading : presentation && retainedDescriptionCaptureQualified(source) ? descriptionPresentationWitness(propertyKey,source.content_text) : retainedDescriptionWitness(source, propertyKey)) : null;
  const sourceField = description ? "content_text" : identity ? propertyKey : powertrain ? RETAINED_POWERTRAIN_FIELDS[propertyKey as keyof typeof RETAINED_POWERTRAIN_FIELDS] : exterior ? "color" : "interior_color";
  const rawValue = description ? witness?.source_value : source?.structured_data?.[sourceField];
  const value = description ? witness?.value : identity ? retainedListingIdentityValue(propertyKey, rawValue) : powertrain ? retainedPowertrainValue(propertyKey, rawValue) : rawValue;
  let url: URL;
  try { url = new URL(source?.source_url); } catch { return null; }
  const sourceUrlMatches = mccormickNative || profileRetained ? true : registeredSource?.slug === "barrett-jackson" && nativeFields
    ? ["barrett-jackson.com", "www.barrett-jackson.com"].includes(url.hostname) && /^\/[^/]+\/docket\/vehicle\/[^/]+\/?$/.test(url.pathname)
    : mecumRetained || nativeFields
    ? ["mecum.com", "www.mecum.com"].includes(url.hostname) && /^\/lots\/[0-9]+\/[^/]+\/?$/.test(url.pathname)
    : url.hostname === "bringatrailer.com" && /^\/listing\/[^/]+\/?$/.test(url.pathname);
  if (!UUID.test(source?.id ?? "") || !UUID.test(source?.vehicle_id ?? "") ||
      (source.kind !== "listing" && !batSaleResult && !(mecumRetained && source.kind === "sale_result")) || source.is_superseded !== false ||
      (!description && !mecumRetained && !nativeFields && !mccormickNative && !profileRetained && source.extraction_method !== "html_match") || source.property_id != null ||
      source.subject_type !== "vehicle" || source.subject_id != null ||
      !vehicle || vehicle.id !== source.vehicle_id || vehicle.is_public !== true ||
      vehicle.deleted_at != null || vehicle.listing_kind === "non_vehicle_item" ||
      !registeredSource || registeredSource.id !== source.source_id || (registeredSource.slug !== "bat" && !mecumRetained && !nativeFields && !mccormickNative && !profileRetained) ||
      url.protocol !== "https:" || !sourceUrlMatches || (!mccormickNative && url.search) || url.hash || url.username || url.password ||
      observationClockMicroseconds(source.ingested_at) === null ||
      (source.observed_at !== null && observationClockMicroseconds(source.observed_at) === null) ||
      (!identity && (typeof rawValue !== "string" || !rawValue.trim() || rawValue.length > 500 || /^(unknown|n\/a|unspecified)$/i.test(rawValue.trim()))) || value == null ||
      !Number.isFinite(source.confidence_score) || source.confidence_score < 0.6 || source.confidence_score > 1) return null;
  return {
    source_slug: mccormickNative ? "mccormicks" : profileRetained ? registeredSource.slug : nativeFields ? registeredSource.slug : mecumRetained ? "mecum" : "bat", kind: odometer ? "condition" : "specification", vehicle_id: source.vehicle_id,
    property_key: propertyKey, source_url: source.source_url,
    source_identifier: `${mode}:${source.id}`,
    observed_at: source.ingested_at, extraction_method: RETAINED_INTERIOR_METHOD,
    raw_source_ref: `vehicle_observations:${source.id}`,
    content_text: nativeIdentity ? `Retained publisher vehicle label: ${rawValue}\nMake is an exact recognized publisher token; model is the remaining publisher subject label and can include trim/body words. Physical identity and catalog model remain unresolved.` : nativeYear ? `Retained native listing subject year label: ${rawValue}\nIdentity and model year remain unverified; later chassis and event years do not establish this label.` : identity ? "Retained extractor vehicle identity label. This is an unverified extractor label, not a physical identity resolution; original per-field parsing versus heuristics and event time are unknown." : odometer ? `Retained odometer display claim: ${rawValue}\nTrue mileage and reading event time are unknown. Approximate source counts remain approximate; kilometer displays normalize to the nearest mile.` : description ? `Retained listing description claim: ${rawValue}\nNo independent corroboration or factory/current verification; source event time is unknown.` : powertrain ? "Retained extractor powertrain claim, deterministically normalized from the original listing observation. Original per-field parsing versus description heuristics is unknown. No independent corroboration or factory/current verification; source event time is unknown." : exterior ? "Retained extractor exterior-color claim from the original listing observation. Per-field parsing versus description heuristics is not retained; this is not established verbatim seller text. No independent corroboration or verification of factory configuration, current condition or originality; source event time is unknown." : "Retained listing claim, projected from the original observation. No independent corroboration or verification of factory configuration, current condition, material or originality; source event time is unknown.",
    agent_inferred: true, defer_analysis: true, agent_cost_cents: 0,
    structured_data: {
      [propertyKey]: value, source_observation_id: source.id,
      ...(identity ? { source_value: rawValue, normalization_version: nativeIdentity?DESCRIPTION_IDENTITY_VERSION:nativeYear?DESCRIPTION_YEAR_VERSION:RETAINED_IDENTITY_LABEL_VERSION,
        identity_role: "extractor_vehicle_label", identity_resolution_status: "unverified",
        source_event_time_status: "unknown" } : {}),
      ...(nativeIdentity?{source_profile:"bat_description_identity_label_v1",identity_label_basis:"native_listing_subject_introduction",
        source_year_token:nativeIdentity.source_year_token,source_subject_label:nativeIdentity.source_subject_label,
        source_make_label:nativeIdentity.source_make_label,model_label_scope:"publisher_subject_label_remainder"}:{}),
      ...(nativeYear?{source_profile:"bat_description_year_label_v1",year_label_basis:"native_listing_subject_introduction",
        source_year_token:nativeYear.source_year_token,source_subject_label:nativeYear.source_subject_label}:{}),
      ...(propertyKey === "vin" ? { vin_identifier_namespace: "standard_17_character_vin_label",
        vin_format_status: "17_character_format", vin_checksum_status: "not_evaluated" } : {}),
      ...(powertrain ? { source_value: rawValue, normalization_version: "retained_powertrain_v1" } : {}),
      ...(engineFamily ? { source_value: rawValue, normalization_version: ENGINE_FAMILY_LABEL_VERSION,
        label_role: "publisher_powering_engine_label", engine_identity_status: "unverified",
        source_event_time_status: "unknown", source_captured_at: source.structured_data.source_captured_at,
        source_capture_basis: source.structured_data.source_capture_basis } : {}),
      ...(reading ? { source_value: rawValue, normalization_version: "retained_odometer_miles_v1",
        source_reading_value: reading.source_reading_value, source_reading_unit: reading.source_reading_unit,
        reported_precision_miles: reading.reported_precision_miles, value_is_approximate: reading.value_is_approximate,
        reading_role: reading.reading_role, true_mileage_status: reading.true_mileage_status,
        source_observed_at_basis: "source_capture", source_event_time_status: "unknown" } : {}),
      ...(description && presentation && !powertrain ? { source_value:rawValue,normalization_version:"retained_color_text_v1" } : {}),
      ...(description && presentation ? { source_event_time_status:"unknown" } : {}),
      ...(description ? { source_witness_version: nativeIdentity?DESCRIPTION_IDENTITY_VERSION:nativeYear?DESCRIPTION_YEAR_VERSION:engineFamily ? DESCRIPTION_ENGINE_FAMILY_LABEL_VERSION : odometer ? RETAINED_ODOMETER_VERSION : presentation ? RETAINED_PRESENTATION_VERSION : DESCRIPTION_POWERTRAIN_VERSION,
        source_capture_sha256: source.structured_data.source_capture_sha256 } : {}),
      analysis_kind: "retained_listing_property_projection", projection_version: mode,
      property_key: propertyKey, source_field: sourceField, claim_role: "listing_claim",
      factory_configuration_status: "unknown", current_configuration_status: "unknown",
      independent_source: false,
      source_recorded_at: source.ingested_at, source_observed_at: source.observed_at,
      observed_at_basis: "source_testimony_recorded_at", source_extraction_method: source.extraction_method,
      source_confidence_score: source.confidence_score,
      limitation: nativeIdentity ? "Exact recognized manufacturer token and remaining model label from the native publisher introduction, retaining trim/body words, full sentence, source subject and year token. No alias/taxonomy match, physical identity resolution or factory/current verification. Unsupported manufacturer spellings remain unbound. Capture clocks are not listing event dates." : nativeYear ? "Literal year token from the original publisher introduction, with the full bounded sentence and subject label retained. No make/model inference, physical identity resolution, chassis-year reconciliation or event date is established." : identity ? "Exact retained extractor identity label. Original title/detail parsing versus heuristics is unknown. This claim does not resolve VIN, trim, generation, originality or physical identity and does not mutate the vehicle record. Capture/recording clocks do not establish the listing event date." : odometer ? "Publisher-described odometer display only; true accumulated mileage is unknown, including replacement, discrepancy or TMU cases. Source shorthand/approximation and original unit survive; kilometers normalize to the nearest integer mile. Conflicting/hypothetical readings are omitted. Capture/recording clocks do not establish the reading event date." : description ? "Verbatim explicit property assertion from retained description text; ambiguous, qualified or conflicting assertions are omitted. Source capture time is not an event date. Factory/current configuration remains unknown." : powertrain ? "Explicit retained text only; ambiguous or unqualified values are omitted. Displacement uses liters, cc/1000 or ci*0.016387064, rounded to six decimals. Per-field extraction provenance, factory/current configuration and source event time remain unverified." : exterior ? "Exact retained extractor exterior-color claim. Original extraction may use explicit exterior fields or deterministic description heuristics; per-field provenance is not retained. No new extraction or verification. Factory configuration, originality and current condition remain unknown; source event time is unverified." : "Exact retained listing specification; no new extraction or verification. Color text may include seller-described upholstery. Does not establish factory configuration, originality, current condition or material. Source event time is unverified.",
    } as Record<string, unknown> & { limitation: string; source_field: string; source_observation_id: string },
  };
}
