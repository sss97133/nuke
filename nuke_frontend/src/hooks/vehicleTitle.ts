import { canonicalVehicleTitle } from '../pages/vehicle-profile/canonicalDisplayName';

// Kept out of usePageTitle.ts so every page that sets a title does not load the vehicle display-name code.
/**
 * Utility to generate vehicle page title from vehicle data
 */
export function getVehicleTitle(vehicle: {
  id?: string | null;
  year?: number | null;
  make?: string | null;
  model?: string | null;
  normalized_model?: string | null;
  trim?: string | null;
  series?: string | null;
  transmission?: string | null;
  transmission_model?: string | null;
  listing_title?: string | null;
  bat_listing_title?: string | null;
  description?: string | null;
  body_style?: string | null;
  color?: string | null;
  listing_kind?: string | null;
} | null, read?: { vehicle_id: string; description?: { text: string } | null } | null): string {
  if (!vehicle) {
    return 'Vehicle Profile';
  }

  const listingKind = String(vehicle.listing_kind ?? '').trim().toLowerCase();
  const listingTitle = String(vehicle.listing_title ?? '').trim();
  const make = String(vehicle.make ?? '').trim();
  const model = String(vehicle.model ?? '').trim();
  const isPlaceholderIdentity = (() => {
    const m = make.toLowerCase();
    const mo = model.toLowerCase();
    return (
      !make ||
      !model ||
      m === 'n/a' ||
      m === 'na' ||
      m === 'unknown' ||
      mo === 'n/a' ||
      mo === 'na' ||
      mo === 'unknown'
    );
  })();

  // For non-vehicle lots (parts/tools/memorabilia), prefer the source listing title.
  if (listingKind === 'non_vehicle_item' && listingTitle) {
    return listingTitle;
  }
  // If our year/make/model identity is obviously placeholder/polluted, prefer listing_title.
  if (isPlaceholderIdentity && listingTitle) {
    return listingTitle;
  }

  // The profile can have a captured description even when the vehicle row
  // has none. Use the same evidence for prefixed names as the visible header.
  const captured = vehicle.id && read?.vehicle_id === vehicle.id && vehicle.year &&
    [listingTitle, vehicle.bat_listing_title].some(label => label?.includes(' ' + vehicle.year + ' '))
    ? read.description?.text : null;
  const title = canonicalVehicleTitle(vehicle, {
    listingTitle: listingTitle || null,
    batListingTitle: String(vehicle.bat_listing_title ?? '').trim() || null,
    description: String(vehicle.description ?? '').trim() || captured || null,
    bodyStyle: vehicle.body_style ?? null,
    color: vehicle.color ?? null,
  });
  if (!title) return 'Vehicle Profile';

  // Browser tabs typically show ~60 chars before truncating; with " | Nuke" suffix that's ~52.
  const MAX_TAB_LENGTH = 55;
  if (title.length <= MAX_TAB_LENGTH) return title;
  // If the canonical name is long, drop trailing words rather than the listing trim.
  const words = title.split(/\s+/);
  while (words.length > 3 && words.join(' ').length > MAX_TAB_LENGTH) words.pop();
  return words.join(' ') || title;
}
