/** Words of q that the make and model filters do not state already. "Ferrari" sent as q and as make is one condition, not two:
 *  Postgres multiplies them, expects 966 cars and reads all of them. */
export function wordsBeyondFilters(q: unknown, make: unknown, model: unknown): string[] {
  const words = (v: unknown) => String(v ?? "").split(/\s+/).map((w) => w.replace(/[^a-zA-Z0-9]/g, "")).filter(Boolean);
  const stated = new Set([...words(make), ...words(model)].map((w) => w.toLowerCase()));
  return words(q).filter((w) => !stated.has(w.toLowerCase()));
}

/** From this many expected matches on, newest first walks idx_vehicles_created_at_id and stops when the page is full. Below it
 *  the matches are read and sorted. Neither way does both: sorting every Ford times out, and so does walking the whole table for
 *  something almost no car is. The limit stands above what Postgres expects when it is wrong: 0.5% of the table (8,833 rows) for a
 *  word its statistics do not know, and make times years for a make in years it hardly built: Pontiac from 2012 is 2 cars where
 *  7,144 are expected, Toyota up to 1970 is 1,302 where 17,204 are, and walking to the 20th of those took over 10 s (all on
 *  2026-12-31). The walk puts a car without created_at
 *  first; the column allows that, but its default is now() and no car was without one on 2026-12-31. */
export const WALK_NEWEST_FROM = 20_000;

export function newestOrder(expected: number | null | undefined): { ascending: false; nullsFirst?: false } {
  return (expected ?? 0) >= WALK_NEWEST_FROM ? { ascending: false } : { ascending: false, nullsFirst: false };
}
