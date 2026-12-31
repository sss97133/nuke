// Keyset pages over one column, rows without a value last in either direction. Postgres puts NULL first when it sorts
// descending, so price (high to low) opened on cars with no price, and since a NULL cannot be a cursor the list ended after
// that one page. Rows with a value are read first, then the rows without one by id. Splitting the read keeps the column's
// own index usable, which ORDER BY ... NULLS LAST would not.

/** Where a page starts. `tail`: among the rows without a value. */
export type Place = { tail: boolean; after: [string, string] | null };

const NO_VALUE = "null";

/**
 * The columns read this way; each has an index on the view (idx_vvf_display_price, idx_vvf_heat_vid, idx_vvf_mileage_vid).
 * Without one a read walks the whole view, 16 to 17 s on 2026-12-31. Deals keeps its order until it is settled whether its
 * score is shown at all (#6035).
 */
export const VALUES_FIRST = new Set(["display_price", "heat_score", "mileage"]);

export function placeOf(cursor: string | undefined): Place {
  const [key, id] = (cursor ?? "").split("::");
  if (!key || !id) return { tail: false, after: null };
  return { tail: key === NO_VALUE, after: [key, id] };
}

export const cursorAt = (key: unknown, vehicleId: string, column: string): string =>
  `${key ?? (VALUES_FIRST.has(column) ? NO_VALUE : "")}::${vehicleId}`;

// deno-lint-ignore no-explicit-any
export function fromPlace(query: any, column: string, ascending: boolean, place: Place): any {
  const { tail, after } = place;
  if (tail) {
    const q = query.is(column, null).order("vehicle_id", { ascending: true });
    return after ? q.gt("vehicle_id", after[1]) : q;
  }
  const q = (VALUES_FIRST.has(column) ? query.not(column, "is", null) : query).order(column, { ascending }).order("vehicle_id", { ascending: true });
  return after
    ? q.or(`${column}.${ascending ? "gt" : "lt"}.${after[0]},and(${column}.eq.${after[0]},vehicle_id.gt.${after[1]})`)
    : q;
}

/** The place after a read, or null when the list is finished. `full`: the read returned as many rows as it asked for. */
export function placeAfter(
  // deno-lint-ignore no-explicit-any
  place: Place, last: any, column: string, full: boolean,
): Place | null {
  if (!VALUES_FIRST.has(column) && (!full || last?.[column] == null)) return null;
  if (full && last) return { tail: place.tail, after: [String(last[column]), String(last.vehicle_id)] };
  return place.tail ? null : { tail: true, after: null };
}
