/**
 * The taken_at of a photo copied from a listing, and what kind of date it is.
 *
 * A listing date is the day the seller posted the car, not the camera's clock, so the row says so in
 * exif_data.date_source. With no listing date the photo has no known date: taken_at is null, never the day of the copy.
 * No reader uses the marker yet. "created_at_fallback", the one value vehicle_image_taken_at_is_load_time() knows, means
 * the load time and would be wrong here.
 */
export const LISTING_DATE_SOURCE = "listing_date";

export type ListingImageDate = { takenAt: string | null; exif: { date_source?: typeof LISTING_DATE_SOURCE } };

export function listingImageDate(requestDate: unknown, originDate: unknown): ListingImageDate {
  for (const date of [requestDate, originDate]) {
    if (typeof date === "string" && date.trim()) return { takenAt: date, exif: { date_source: LISTING_DATE_SOURCE } };
  }
  return { takenAt: null, exif: {} };
}
