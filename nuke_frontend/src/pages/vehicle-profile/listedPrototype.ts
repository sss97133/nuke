import type { Vehicle } from './types';

type Subject = Pick<Vehicle, 'id' | 'vin' | 'year' | 'listing_url' | 'discovery_url' | 'discovery_source'
  | 'is_public' | 'listing_kind' | 'merged_into_vehicle_id' | 'deleted_at' | 'listing_title' | 'make'
  | 'model' | 'import_metadata' | 'status'>;

// A donor statement belongs to the source. It cannot fill in either identity field.
// The retained writer emits this marker only with the original title and donor text.
export function listingPrototype(v: Subject | null | undefined) {
  if (!v?.id || v.year !== null || v.vin !== null || v.is_public !== true || v.deleted_at || v.merged_into_vehicle_id ||
      v.status !== 'active' || v.listing_kind !== 'vehicle' || !v.make || !v.model || !v.listing_title ||
      v.discovery_source !== 'cars-and-bids') return null;
  const url = v.listing_url;
  if (!url || !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      v.discovery_url?.replace(/\/$/, '').toLowerCase() !== url.toLowerCase()) return null;

  const meta = v.import_metadata;
  const marker = meta?.manufacturer_prototype;
  if (meta?.platform !== 'carsandbids' || meta.from_cache !== true ||
      !marker || typeof marker !== 'object' || Array.isArray(marker)) return null;
  const source = marker as Record<string, unknown>;
  const year = source.donor_year;
  if (source.title !== v.listing_title || source.make !== v.make || source.model !== v.model ||
      typeof year !== 'number' || !Number.isInteger(year) || year < 1900 || year > 2099 ||
      source.donor_statement !== `using a ${year} ${v.make} ${v.model} donor vehicle`) return null;
  return { listing: url, donor: `${year} ${v.make} ${v.model}` };
}
