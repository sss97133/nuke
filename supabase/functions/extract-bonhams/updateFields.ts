// What a Bonhams lot may write on a vehicle that already exists. The walk re-lands every lot on each pass, and the search
// index does not carry every field: a null means the source was not read for it, so it never replaces a value on file.
// (2026-12-22: of 63 values the ledger held for 700 sampled Bonhams cars, 62 were blank on the car.)
// On a vehicle that is not this lot's own (joined by VIN, first listed elsewhere) the lot only fills what is empty. It
// does not move the car's home page to Bonhams, republish or reactivate it, or replace a later sale: the lot is kept
// whole as its own episode and observation. Taking the home page also failed the whole update when another row held the
// lot's URL (vehicles_discovery_url_unique: 94 refusals in 7 hours on 2026-12-22).
const DESCRIPTIVE = [
  "year", "make", "model", "vin", "series", "trim", "color", "interior_color", "transmission", "engine_type", "body_style", "description",
] as const;
const FILL_ONLY = ["primary_image_url", "highlights"] as const;
const HOME = ["listing_url", "discovery_url", "discovery_source", "profile_origin", "origin_metadata"] as const;
const LIFECYCLE = ["is_public", "status"] as const;
const SALE = ["sale_price", "sale_date", "sale_status", "auction_end_date", "auction_outcome"] as const;
const ODOMETER = [
  "mileage", "odometer_reading", "odometer_unit", "odometer_source_url", "mileage_normalized_miles", "mileage_normalized_method",
  "mileage_normalized_confidence", "mileage_normalized_source",
] as const;

/** Columns to read from the existing vehicle before an update. */
export const EXISTING_COLUMNS = [...DESCRIPTIVE, ...FILL_ONLY, "mileage", "discovery_url", "sale_price", "sale_date"].join(",");

const empty = (v: unknown) => v === null || v === undefined || String(v).trim() === "";

export function updateFields<T extends Record<string, unknown>>(
  incoming: T, existing: Record<string, unknown>, sameLot: boolean,
): T {
  const out: Record<string, unknown> = { ...incoming };
  for (const f of DESCRIPTIVE) if (empty(out[f]) || (!sameLot && !empty(existing[f]))) delete out[f];
  // One reading: its unit, source and normalized miles travel with it or not at all.
  if (empty(out.mileage) || (!sameLot && !empty(existing.mileage))) for (const f of ODOMETER) delete out[f];
  if (sameLot) return out as T;
  for (const f of FILL_ONLY) if (!empty(existing[f])) delete out[f];
  for (const f of LIFECYCLE) delete out[f];
  if (!empty(existing.discovery_url)) for (const f of HOME) delete out[f];
  const laterSale = out.sale_status === "sold" && !empty(out.sale_price) &&
    (empty(existing.sale_price) || (!empty(existing.sale_date) && String(out.sale_date ?? "").slice(0, 10) > String(existing.sale_date).slice(0, 10)));
  if (!laterSale) for (const f of SALE) delete out[f];
  return out as T;
}
