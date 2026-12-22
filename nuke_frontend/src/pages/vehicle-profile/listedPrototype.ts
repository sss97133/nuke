import type { Vehicle } from './types';
import type { ProfileRead } from './profileDocument';

type Subject = Pick<Vehicle, 'id' | 'vin' | 'year' | 'listing_url' | 'discovery_url'
  | 'is_public' | 'listing_kind' | 'merged_into_vehicle_id' | 'deleted_at' | 'make' | 'model' | 'status'>;

const record = (x: unknown): x is Record<string, unknown> => !!x && typeof x === 'object' && !Array.isArray(x);

// Only the current viewer's profile document can supply the donor notice.
// The parent is a cross-check against a stale response or a changed identity.
export function listingPrototype(v: Subject | null | undefined, read: ProfileRead | null | undefined) {
  if (!v?.id || !read || read.vehicle_id !== v.id || v.year !== null || v.vin !== null || v.is_public !== true ||
      v.deleted_at || v.merged_into_vehicle_id || v.status !== 'active' || v.listing_kind !== 'vehicle' ||
      !v.make || !v.model) return null;
  const mastheads = read.sections.filter(s => s.kind === 'masthead');
  if (mastheads.length !== 1 || mastheads[0].year !== null) return null;
  const claim = mastheads[0].prototype_donor;
  if (!record(claim) || claim.method !== 'cab_prototype_donor_v1' || claim.role !== 'listing_claim' ||
      claim.make !== v.make || claim.model !== v.model || !record(claim.source)) return null;
  const { donor_year: year, source } = claim;
  const url = source.url;
  if (typeof year !== 'number' || !Number.isInteger(year) || year < 1900 || year > 2099 ||
      source.kind !== 'listing' || typeof source.observation_id !== 'string' ||
      !/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(source.observation_id) ||
      typeof source.observed_at !== 'string' || !Number.isFinite(Date.parse(source.observed_at)) ||
      typeof url !== 'string' || !/^https:\/\/carsandbids\.com\/auctions\/[a-zA-Z0-9]{8}\/[a-zA-Z0-9-]+$/.test(url) ||
      url.split('/')[4] !== source.listing_id || url !== v.listing_url ||
      v.discovery_url?.replace(/\/$/, '').toLowerCase() !== url.toLowerCase()) return null;
  return { listing: url, donor: `${year} ${v.make} ${v.model}` };
}
