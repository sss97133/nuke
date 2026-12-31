import { writeObservation, type ObservationInput } from "../_shared/observationWriter.ts";
import { heldVinObservation } from "../_shared/vinHolder.ts";
import { mileageClaimFrom } from "../_shared/odometerText.ts";
import { milesFromCabText } from "./titleMileage.ts";

const TEXT_FIELDS = new Set([
  "description", "import_metadata", "highlights", "equipment", "modifications", "known_flaws", "recent_service_history",
]);

const jsonKey = (value: unknown) => JSON.stringify(value, (_key, v) =>
  v && typeof v === "object" && !Array.isArray(v)
    ? Object.fromEntries(Object.entries(v).sort(([a], [b]) => a.localeCompare(b))) : v);

export interface CabObservation {
  vehicleId: string;
  listingUrl: string;
  listingId: string | null;
  capturedAt: string;
  vehicleData: Record<string, unknown>;
  keepVehicleUrls?: boolean;
  // A later auction on an existing chassis contributes no vehicle projection.
  repeatCaptureDigest?: string;
  existingReceipt?: string;
  // The stated VIN when a deleted vehicle has it: kept as testimony and evidence, never written to the vehicle's column.
  heldVin?: string | null;
  // The page's own mileage field; its qualifier ("shown, TMU") is testimony, never a vehicle column.
  mileageText?: string;
}

/** Use the existing writer, then verify its persisted receipt before reporting a load. */
export async function loadCabObservation(supabase: any, capture: CabObservation, writer = writeObservation) {
  const clock = Date.parse(capture.capturedAt);
  if (!Number.isFinite(clock) || !capture.listingId) throw new Error("C&B observation needs its source ID and capture clock");
  const observedAt = capture.capturedAt;
  const fields = Object.fromEntries(Object.entries(capture.vehicleData).filter(([key]) => !TEXT_FIELDS.has(key)));
  const claim = mileageClaimFrom(capture.mileageText);
  if (claim && !capture.existingReceipt) fields.mileage_claim = claim; // a receipt written earlier keeps the fields it has
  const input: ObservationInput = {
    writer: "extract-cars-and-bids-core",
    vehicleId: capture.vehicleId,
    source: { platform: "cars-and-bids", url: capture.listingUrl, sourceIdentifier: capture.listingId, trustScore: 0.8 },
    fields,
    contentText: typeof capture.vehicleData.description === "string" ? capture.vehicleData.description : undefined,
    rawData: {
      source_captured_at: observedAt,
      ...(capture.repeatCaptureDigest ? { html_sha256: capture.repeatCaptureDigest } : {}),
      import_metadata: capture.vehicleData.import_metadata ?? null,
    },
    // The shared writer can fill empty columns in parallel with the receipt
    // insert. Only the guarded vehicle update may project a pinned result.
    ...heldVinObservation(capture.heldVin),
    ...(capture.repeatCaptureDigest ? { testimonyOnly: Object.keys(fields) } : capture.keepVehicleUrls ? { testimonyOnly: [
      ...(capture.heldVin ? ["vin"] : []),
      "listing_url", "discovery_url", "sale_price", "sold_price", "winning_bid", "high_bid",
      "sale_date", "auction_end_date", "sale_status", "auction_outcome", "auction_status", "reserve_status", "bid_count",
    ] } : {}),
    hashRawData: true,
    observedAt,
    observationKind: "listing",
    extractionMethod: "dom_parse",
  };
  const result = (capture.keepVehicleUrls || capture.repeatCaptureDigest) && capture.existingReceipt
    ? { observationId: capture.existingReceipt, duplicate: true, errors: [] }
    : await writer(supabase, input);
  if (!result.observationId || result.errors.length) {
    throw new Error(`C&B observation load failed: ${result.errors.join("; ") || "no persisted receipt"}`);
  }
  const { data: row, error } = await supabase.from("vehicle_observations")
    .select("id,vehicle_id,source_url,source_identifier,kind,observed_at,is_superseded,structured_data,content_text,extraction_metadata")
    // PostgreSQL retains microseconds that JavaScript's Date comparison truncates.
    .eq("id", result.observationId).eq("observed_at", observedAt).maybeSingle();
  if (error || !row || row.vehicle_id !== capture.vehicleId || row.source_url !== capture.listingUrl ||
      row.source_identifier !== capture.listingId || row.kind !== "listing" || row.is_superseded === true ||
      Date.parse(row.observed_at) !== clock || (row.content_text ?? undefined) !== input.contentText ||
      !Object.entries(input.fields).every(([key, value]) => jsonKey(row.structured_data?.[key]) === jsonKey(value)) ||
      jsonKey(row.extraction_metadata?.raw) !== jsonKey(input.rawData)) {
    throw new Error("C&B observation receipt does not match the retained source or is superseded");
  }
  return { observationId: result.observationId, duplicate: result.duplicate ?? false };
}

/**
 * The mileage figure and the page's qualifier on it, from one retained page of a car that already exists: one record and
 * its two evidence rows. Both keys are kept off the vehicle row, and nothing else of the page is read or written.
 */
export async function recordCabMileageClaim(supabase: any, page: {
  vehicleId: string; listingUrl: string; listingId: string | null; capturedAt: string; snapshotId: string; mileageText?: string;
}, writer = writeObservation) {
  const claim = mileageClaimFrom(page.mileageText);
  if (!claim) return { claim: null, mileage: null, observationId: null, duplicate: false, evidenceIds: [] as string[] };
  if (!page.listingId || !Number.isFinite(Date.parse(page.capturedAt))) throw new Error("C&B claim needs its source ID and capture clock");
  const mileage = milesFromCabText(page.mileageText);
  const fields = { ...(mileage ? { mileage } : {}), mileage_claim: claim };
  const result = await writer(supabase, {
    writer: "extract-cars-and-bids-core",
    vehicleId: page.vehicleId,
    source: { platform: "cars-and-bids", url: page.listingUrl, sourceIdentifier: page.listingId, trustScore: 0.8 },
    fields, testimonyOnly: Object.keys(fields), evidenceOnly: fields,
    observationKind: "specification",
    extractionMethod: "mileage_field",
    observedAt: page.capturedAt,
    sourceSnapshotId: page.snapshotId,
    citationExcerpt: page.mileageText,
  });
  if (!result.observationId || result.errors.length) {
    throw new Error(`C&B claim not recorded: ${result.errors.join("; ") || "no persisted record"}`);
  }
  return { claim, mileage, observationId: result.observationId, duplicate: result.duplicate ?? false, evidenceIds: result.evidenceIds };
}
