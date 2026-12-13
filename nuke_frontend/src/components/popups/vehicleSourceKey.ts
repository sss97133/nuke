/**
 * The key a vehicle's source link opens SourcePopup with (popup_source_intel counts vehicles.platform_source).
 * Values that say how a row arrived, not where it was listed, name no source: they are skipped, so the link falls
 * through to the next field or is not shown.
 */
const NOT_A_SOURCE = new Set(['manual_entry', 'unknown', 'user-submission', 'correct_vehicle_sale_provenance', 'url_scraper']);

function named(value: string | null | undefined): string | null {
  const v = (value ?? '').trim();
  return v !== '' && !NOT_A_SOURCE.has(v.toLowerCase()) ? v : null;
}

export function vehicleSourceKey(
  platformSource: string | null | undefined,
  discoverySource: string | null | undefined,
  profileOrigin: string | null | undefined,
): string | null {
  return named(platformSource) ?? named(discoverySource) ?? named(profileOrigin);
}
