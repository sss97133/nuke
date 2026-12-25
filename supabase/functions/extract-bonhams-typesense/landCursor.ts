/** Where the land walk stands: the last page landed in the current pass. */
export interface WalkCursor {
  pass: number;
  last_page: number;
}

/** The page the next run reads, from the stored cursor (null = no cursor yet: page 1 of pass 0). */
export function startFrom(cursor: WalkCursor | null): { pass: number; page: number } {
  if (!cursor || !Number.isFinite(cursor.last_page) || cursor.last_page < 1) return { pass: cursor?.pass ?? 0, page: 1 };
  return { pass: Number.isFinite(cursor.pass) ? cursor.pass : 0, page: cursor.last_page + 1 };
}

/**
 * The cursor to store once `next` is landed or skipped, or null when it must not move: the run is behind what is stored (a
 * newer pass, or a later page of the same pass, stays). The cursor only goes forward.
 */
export function advance(stored: WalkCursor | null, next: WalkCursor): WalkCursor | null {
  if (stored && (stored.pass > next.pass || (stored.pass === next.pass && stored.last_page >= next.last_page))) return null;
  return next;
}
