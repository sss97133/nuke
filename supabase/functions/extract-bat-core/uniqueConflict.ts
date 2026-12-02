/**
 * Which fill-if-empty fields to drop from a vehicles update after a unique violation (23505).
 *
 * The update fills listing_url / discovery_url / vin only when the row lacks them. When another live row already
 * owns that value (a duplicate profile), the fill must be skipped so the rest of the lot re-read (essentials,
 * description, images, auction_events) still lands. The constraint named in the error decides the field; the old
 * handler keyed only on the error code and always dropped discovery_url, so a listing_url clash retried the same
 * failing write. Measured 2026-12-01: 27 extract-bat-core 500s in 6 h, every one
 * "vehicles update failed (after removing discovery_url): duplicate key ... idx_vehicles_listing_url_unique".
 */
const CONSTRAINT_FIELDS: Array<[RegExp, string]> = [
  [/idx_vehicles_listing_url_unique/, "listing_url"],
  [/vehicles_discovery_url_unique/, "discovery_url"],
  [/vehicles_vin_unique/, "vin"],
];

export function uniqueConflictFields(error: { code?: unknown; message?: unknown; details?: unknown } | null | undefined,
  payload: Record<string, unknown>): string[] {
  if (!error) return [];
  const code = error.code == null ? "" : String(error.code);
  const text = `${error.message ?? ""} ${error.details ?? ""}`;
  const named = CONSTRAINT_FIELDS.filter(([re]) => re.test(text)).map(([, field]) => field);
  if (named.length) return named.filter(field => payload[field] != null);
  // Unnamed unique violation: keep the prior behaviour (drop vin / discovery_url when they were being set).
  if (code !== "23505") return [];
  return ["vin", "discovery_url"].filter(field => payload[field] != null);
}
