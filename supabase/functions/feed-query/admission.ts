// vehicle_valuation_feed is a snapshot. Recheck the current public record
// and its public card image before the candidate counts toward a page.
type Candidate = {
  vehicle_id: string;
  display_price: number | null;
  discovery_source: string | null;
  primary_image_url: string | null;
  sale_status: string | null;
};
type Vehicle = {
  id: string;
  is_public: boolean | null;
  deleted_at: string | null;
  listing_kind: string;
  image_count: number | null;
  primary_image_url: string | null;
  listing_url: string | null;
  sale_status: string | null;
};
type Cover = {
  vehicle_id: string;
  image_url: string | null;
  medium_url: string | null;
  thumbnail_url: string | null;
};

function imageUrl(url: string | null): string | null {
  if (!url) return null;
  try {
    const parsed = new URL(url);
    return parsed.protocol === "https:" && !parsed.username && !parsed.password ? url : null;
  } catch {
    return null;
  }
}

// Live BaT listings can have a source cover before the gallery arrives.
// A rejected gallery image must not fall through to a cached vehicle URL.
function listingCover(row: Candidate, vehicle: Vehicle): string | null {
  const url = vehicle.primary_image_url;
  if (vehicle.image_count !== 0 || vehicle.sale_status !== "auction_live" ||
    row.sale_status !== "auction_live" || row.discovery_source !== "bringatrailer" ||
    !vehicle.listing_url?.startsWith("https://bringatrailer.com/listing/") ||
    !url?.startsWith("https://bringatrailer.com/wp-content/uploads/") || row.primary_image_url !== url) return null;
  return imageUrl(url);
}

export function admitCards<T extends Candidate>(
  candidates: T[], vehicles: Vehicle[], covers: Cover[], requireImage: boolean,
): T[] {
  const live = new Map(vehicles.map((v) => [v.id, v]));
  const photos = new Map(covers.map((c) => [c.vehicle_id, c]));
  return candidates.flatMap((row) => {
    const v = live.get(row.vehicle_id);
    if (!v || v.is_public !== true || v.deleted_at !== null || v.listing_kind !== "vehicle") return [];
    const photo = photos.get(row.vehicle_id);
    const url = photo
      ? imageUrl(photo.medium_url) ?? imageUrl(photo.image_url) ?? imageUrl(photo.thumbnail_url)
      : listingCover(row, v);
    if (!url && (requireImage || !(Number(row.display_price) > 0))) return [];
    return [{ ...row, primary_image_url: url }];
  });
}
