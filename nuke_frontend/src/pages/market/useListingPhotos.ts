import { useQueries, type UseQueryResult } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';

export type ListingPhoto = { vehicle_id: string; image_url: string | null; source_url: string | null };
export type PhotoFrame = { src: string; kind: 'listing' | 'vehicle' | 'gallery' };

// A board page contains up to 60 vehicles. A single gallery can exceed PostgREST's
// row limit. Read the ordered set to its first exact count, including a cut inside
// one gallery. A failed tail must be retryable instead of caching an incomplete page.
const PAGE_SIZE = 1000;

export async function readListingPhotos(vehicleIds: string[], signal?: AbortSignal): Promise<ListingPhoto[]> {
  if (!vehicleIds.length) return [];
  const photos: ListingPhoto[] = [];
  let total: number | undefined;
  do {
    signal?.throwIfAborted();
    const start = photos.length;
    let request = supabase.from('vehicle_images_public')
      .select('vehicle_id,image_url,source_url', start === 0 ? { count: 'exact' } : undefined)
      .in('vehicle_id', vehicleIds)
      .eq('vehicle_image_gallery_eligible', true)
      .is('is_sensitive', false)
      .not('is_document', 'is', true)
      .not('is_duplicate', 'is', true)
      .not('is_superseded', 'is', true)
      .order('vehicle_id').order('position', { ascending: true, nullsFirst: false }).order('id')
      .range(start, Math.min(start + PAGE_SIZE, total ?? PAGE_SIZE) - 1);
    if (signal) request = request.abortSignal(signal);
    const { data, error, count } = await request;
    if (error) throw error;
    if (total === undefined) {
      if (count == null || !Number.isSafeInteger(count) || count < 0) throw new Error('Missing gallery size.');
      total = count;
    }
    if (!data || (!data.length && start < total)) throw new Error('Incomplete gallery page.');
    photos.push(...data);
  } while (photos.length < total);
  return photos;
}

// A vehicle can be listed repeatedly. Only a board cover or a photo tied to
// this exact ad (apart from trailing slashes) belongs to this listing. Keep
// other published photos accessible with a separate vehicle gallery label.
export function photoList(
  lead: string | null, rows: readonly ListingPhoto[] | undefined, listingUrl: string | null, vehiclePhoto?: string | null,
): PhotoFrame[] {
  const out: PhotoFrame[] = [];
  const seen = new Set<string>();
  const add = (value: string | null, kind: PhotoFrame['kind']) => {
    if (!value) return;
    try {
      const url = new URL(value);
      if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || seen.has(url.href)) return;
      seen.add(url.href);
      out.push({ src: url.href, kind });
    } catch { /* Relative or malformed address. */ }
  };
  add(lead, 'listing');
  const ad = listingUrl?.replace(/\/+$/, '');
  const other: ListingPhoto[] = [];
  for (const row of rows ?? []) {
    if (ad?.startsWith('https://') && row.source_url?.replace(/\/+$/, '') === ad) add(row.image_url, 'listing');
    else other.push(row);
  }
  if (!lead && vehiclePhoto) add(vehiclePhoto, 'vehicle');
  for (const row of other) add(row.image_url, 'gallery');
  return out;
}

// Loading more leaves earlier board pages cached. A retry rereads only
// the failed pages and leaves the board's own covers available throughout.
function byVehicle(results: UseQueryResult<ListingPhoto[]>[]) {
  const photos = new Map<string, ListingPhoto[]>();
  for (const result of results) for (const row of result.data ?? []) {
    const list = photos.get(row.vehicle_id);
    if (list) list.push(row); else photos.set(row.vehicle_id, [row]);
  }
  const failed = results.filter(result => result.isError && !result.isFetching);
  return { photos, retry: failed.length ? () => { for (const result of failed) void result.refetch(); } : null };
}

export function useListingPhotos(pages: readonly (readonly string[])[], viewer: string) {
  return useQueries({
    queries: pages.map(ids => ({
      queryKey: ['listing-photos', 'public-gallery', viewer, ids],
      queryFn: ({ signal }: { signal: AbortSignal }) => readListingPhotos([...ids], signal),
      enabled: ids.length > 0,
      staleTime: 10 * 60_000,
      retry: 1,
    })),
    combine: byVehicle,
  });
}
