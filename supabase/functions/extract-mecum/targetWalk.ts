/**
 * The walk of the Mecum target list (source_targets, id order) that batch_from_targets lands from, with its reads passed in.
 *
 * Two places are kept, one source_walk_cursors row each (source_slug mecum; last_page holds a target id):
 *   targets_new  the last target read at the end of the list. Read first in every run, so a new target never waits for a lap.
 *   targets_lap  the last target read in the current lap over the targets up to targets_new. At the end it starts again
 *                from the beginning as the next pass, so every older target is looked at once per lap.
 * A place moves past a target once it is settled (it has an event or a queue row) or was tried in this run. It stops
 * before a target the run found unsettled and did not get to, so nothing is skipped until the next lap.
 */

export const PAGE_SIZE = 200;
/** Pages of targets looked up per run, new and lap together. Each is up to 40 lookups (20 chunks of 10, two tables). */
export const PAGES_PER_RUN = 2;
export const CHUNK = 10;

export interface Target { id: number; listing_url: string }
export interface Place { pass: number; last: number }
export interface Places { fresh: Place; lap: Place }

export interface WalkReads {
  /** Up to PAGE_SIZE targets with id > after (and <= upTo when given), in id order. Throws when the read fails. */
  page: (after: number, upTo: number | null) => Promise<Target[]>;
  /** The targets of one chunk that have no event and no queue row. Throws when a lookup fails: unread is never "unsettled". */
  unsettled: (chunk: Target[]) => Promise<Target[]>;
}

interface Stream { from: Place; last: number; ended: boolean; unsettled: number[] }
export interface Scan { picked: Target[]; pages: number; lookedUp: number; fresh: Stream; lap: Stream }

const stream = (from: Place): Stream => ({ from, last: from.last, ended: false, unsettled: [] });

export async function scanTargets(places: Places, want: number, reads: WalkReads): Promise<Scan> {
  const s: Scan = { picked: [], pages: 0, lookedUp: 0, fresh: stream(places.fresh), lap: stream(places.lap) };

  const walk = async (st: Stream, upTo: number | null) => {
    while (!st.ended && s.pages < PAGES_PER_RUN && s.picked.length < want) {
      const targets = await reads.page(st.last, upTo);
      if (targets.length < PAGE_SIZE) st.ended = true;
      if (!targets.length) return;
      s.pages += 1;
      s.lookedUp += targets.length;
      for (let i = 0; i < targets.length; i += CHUNK) {
        for (const t of await reads.unsettled(targets.slice(i, i + CHUNK))) {
          st.unsettled.push(t.id);
          if (s.picked.length < want) s.picked.push(t);
        }
      }
      st.last = targets[targets.length - 1].id;
    }
  };

  await walk(s.fresh, null);
  // The lap stays behind the place the run started from, so one target is never looked up twice in a run.
  await walk(s.lap, places.fresh.last);
  return s;
}

/** Where a stream stands after the run: before its first unsettled target that was not tried, else at the last one read. */
function reached(st: Stream, tried: Set<number>): { last: number; whole: boolean } {
  const open = st.unsettled.filter((id) => !tried.has(id));
  return open.length ? { last: Math.max(st.from.last, Math.min(...open) - 1), whole: false } : { last: st.last, whole: true };
}

/** The places to store after the run, null = unchanged. A lap that read its last target starts the next pass at the beginning. */
export function placesAfter(scan: Scan, tried: Set<number>): { fresh: Place | null; lap: Place | null } {
  const f = reached(scan.fresh, tried);
  const l = reached(scan.lap, tried);
  const fresh = f.last > scan.fresh.from.last ? { pass: scan.fresh.from.pass, last: f.last } : null;
  const lap = scan.lap.ended && l.whole
    ? { pass: scan.lap.from.pass + 1, last: 1 } // 1 = the lowest the table's check allows, below every target id
    : l.last > scan.lap.from.last ? { pass: scan.lap.from.pass, last: l.last } : null;
  return { fresh, lap };
}

/** How often one claimed sale is re-read when its lot fails, before the row is left as failed. */
export const MAX_REVERIFY_TRIES = 3;

/**
 * What enqueue_reverify does with an event whose lot already has a queue row. Its cursor is the newest *inserted* row, so
 * events whose row already existed are examined again on every call: without this, the last of them was re-read for ever.
 */
export function reverifyRequeue(
  row: { status: string; next_action?: string | null; extractor_version?: string | null; raw_data?: { event_id?: string; tries?: number } | null },
  eventId: string,
  tag: string,
): { requeue: false } | { requeue: true; tries: number } {
  if (row.status === "processing") return { requeue: false };
  const sameEvent = row.extractor_version === tag && row.raw_data?.event_id === eventId;
  if (!sameEvent) return { requeue: true, tries: 1 };
  const tries = row.raw_data?.tries ?? 1; // rows queued before tries was kept were read at least once
  if (row.status !== "failed" || row.next_action || tries >= MAX_REVERIFY_TRIES) return { requeue: false };
  return { requeue: true, tries: tries + 1 };
}
