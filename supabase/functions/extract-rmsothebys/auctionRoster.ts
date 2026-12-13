// RM Sotheby's sales, read from RM's own pages instead of a hand-typed list.
//
// Before (measured 2026-12-09): rmsothebys-discovery (job 450) rotated through ten codes typed into its command on
// 2026-10-18, and sale days came from knownAuctions.ts, typed the same way. RM's results page (rmsothebys.com/results/)
// listed 30 sales held in 2026, 16 of them with no vehicle_events row at all (HF26, ZU26, WM26, WP26, TC26, S0526..S0926,
// MW26, DL26, ...); the upcoming page (rmsothebys.com/upcoming/) listed AZ27, BA27, BC27, CC27, MI27, FF27 and S0227, none read.
// The job exited 200 every hour and read only the ten codes it was given.
//
// Now the roster is every code linked from those two pages (direct fetch, no Firecrawl, archived through archiveFetch),
// and a sale's days come from its own page's schema.org Event (startDate / endDate), which RM states as ISO dates
// (read 2026-12-09: HF26 2026-10-07..2026-10-08, AZ27 2027-01-28..2027-01-29, S1226 2026-12-02..2026-12-02). For an online
// sale RM's Event can state only the closing day (P226 "22 - 29/30 October 2026" -> 2026-10-30..2026-10-30); the days
// are taken as stated. knownAuctions.ts still wins where it holds a line (each line cites the page header it was read from).
// A page with no parseable Event gives no days, and the lot's clocks are then left off, never guessed.

export interface RosterSale {
  /** RM's auction code, upper case ("HF26", "S1226", "0726"). */
  code: string;
  /** Where the code was linked from. */
  pages: Array<'results' | 'upcoming'>;
}

export interface SaleDays {
  name: string | null;
  /** First day RM's Event states, YYYY-MM-DD. */
  date: string;
  /** Last day RM's Event states, YYYY-MM-DD (equal to date for a one-day sale). */
  lastDate: string;
  locality: string | null;
}

// "/auctions/hf26/" or "/auctions/hf26/lots/r0001-..." -> "hf26". Lot links of a sale count: they name its code too.
const CODE_LINK = /\/auctions\/([a-z0-9]{2,8})\//gi;

/** Every auction code a roster page links to, upper case, once each, in page order. */
export function rosterCodes(html: string): string[] {
  const out: string[] = [];
  const seen = new Set<string>();
  for (const m of html.matchAll(CODE_LINK)) {
    const code = m[1].toUpperCase();
    if (!seen.has(code)) {
      seen.add(code);
      out.push(code);
    }
  }
  return out;
}

/** The roster from the results page and the upcoming page: each code once, with the pages that link it. */
export function mergeRoster(results: string | null, upcoming: string | null): RosterSale[] {
  const byCode = new Map<string, RosterSale>();
  const add = (html: string | null, page: 'results' | 'upcoming') => {
    if (!html) return;
    for (const code of rosterCodes(html)) {
      const s = byCode.get(code) ?? { code, pages: [] };
      if (!s.pages.includes(page)) s.pages.push(page);
      byCode.set(code, s);
    }
  };
  add(upcoming, 'upcoming');
  add(results, 'results');
  return [...byCode.values()];
}

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;

function isoDay(v: unknown): string | null {
  if (typeof v !== 'string') return null;
  const day = v.trim().slice(0, 10);
  if (!ISO_DAY.test(day)) return null;
  const t = Date.parse(`${day}T00:00:00Z`);
  return Number.isFinite(t) && new Date(t).toISOString().slice(0, 10) === day ? day : null;
}

/** The sale's days from its auction page's schema.org Event; null when the page states none that parse. */
export function saleDaysFromAuctionPage(html: string): SaleDays | null {
  for (const m of html.matchAll(/<script[^>]*application\/ld\+json[^>]*>([\s\S]*?)<\/script>/gi)) {
    let doc: unknown;
    try {
      doc = JSON.parse(m[1]);
    } catch {
      continue;
    }
    for (const node of Array.isArray(doc) ? doc : [doc]) {
      if (!node || typeof node !== 'object') continue;
      const n = node as Record<string, unknown>;
      if (String(n['@type'] ?? '').trim() !== 'Event') continue;
      const start = isoDay(n.startDate);
      const end = isoDay(n.endDate) ?? start;
      if (!start || !end || end < start) continue;
      const loc = n.location as Record<string, unknown> | undefined;
      const addr = loc && typeof loc === 'object' ? (loc.address as Record<string, unknown> | undefined) : undefined;
      const locality = addr && typeof addr.addressLocality === 'string' && addr.addressLocality.trim() ? addr.addressLocality.trim() : null;
      const name = typeof n.headline === 'string' && n.headline.trim() ? n.headline.trim() : null;
      return { name, date: start, lastDate: end, locality };
    }
  }
  return null;
}

/**
 * The sales a sweep reads this run: every sale in progress or closed in the last `settleDays` days (read every run, so a
 * result lands within the hour), then one more from the whole roster in turn (`turn`, e.g. hours since the epoch), so
 * every sale on RM's two pages is re-read about once per roster length in hours.
 * `days` holds the sale days known so far (knownAuctions.ts or the sale's own page); a sale with none is read only in turn.
 */
export function pickSweep(
  roster: RosterSale[],
  days: Map<string, { date: string; lastDate: string }>,
  today: string,
  turn: number,
  settleDays = 3,
): { settling: string[]; turn: string | null } {
  const settleFrom = new Date(Date.parse(`${today}T00:00:00Z`) - settleDays * 86400000).toISOString().slice(0, 10);
  const settling = roster
    .filter((s) => {
      const d = days.get(s.code);
      return !!d && d.date <= today && d.lastDate >= settleFrom;
    })
    .map((s) => s.code);
  const order = [...roster].map((s) => s.code).sort();
  const pick = order.length > 0 ? order[((turn % order.length) + order.length) % order.length] : null;
  return { settling, turn: pick && !settling.includes(pick) ? pick : null };
}

/**
 * Which slice of a sale's vehicle lots one sweep writes. A whole large sale in one call ran out of worker resources on
 * 2026-12-09 (WORKER_RESOURCE_LIMIT: HF26 168 vehicle lots, MO26 192; WM26 95 and MI26 89 passed), so a sweep writes
 * at most `limit` lots of a sale and the next turn writes the next slice. Returns the offset for this turn.
 */
export function sweepSliceOffset(lotCount: number, limit: number, turn: number): number {
  if (lotCount <= limit || limit <= 0) return 0;
  const slices = Math.ceil(lotCount / limit);
  return (((turn % slices) + slices) % slices) * limit;
}
