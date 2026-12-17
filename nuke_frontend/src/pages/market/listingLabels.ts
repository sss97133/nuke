import type { AskRow } from './useAskBoard';

// The classified reader subtracts one from n and at_or_below when
// comparing an older ad against its annual cohort. It leaves quartiles
// and by_source on the full cohort. The fold keeps one ask per vehicle,
// so a later venue for that vehicle could differ from the displayed ad.
// Keep source counts intact. Never guess which venue to decrement.
export function fullAskCount(n: number, sources: Record<string, number>) {
  if (!Number.isSafeInteger(n) || n < 1 || !sources || typeof sources !== 'object' || Array.isArray(sources)) return null;
  const entries = Object.entries(sources);
  if (!entries.every(([name, count]) => name.trim() && Number.isSafeInteger(count) && count > 0)) return null;
  const total = entries.reduce((sum, [, count]) => sum + count, 0);
  return Number.isSafeInteger(total) && (total === n || total === n + 1) ? total : null;
}

// The seller's stated amount can include cents. Keep the offer type
// with that amount, independently of how medians are rounded.
export function listingPrice(row: Pick<AskRow, 'asking_price' | 'price_kind'>, compact = false) {
  const price = row.asking_price;
  if (price == null || !Number.isFinite(price)) return 'Unpriced';
  const amount = '$' + price.toLocaleString('en-US', { minimumFractionDigits: Number.isInteger(price) ? 0 : 2 });
  return amount + (row.price_kind === 'buy_it_now' ? ' Buy It Now' : compact ? '' : ' asking');
}

// How long ago, the way a feed says it: now, 12 min, 1 h 12 min, 5 h, 2 d. Minutes count while a listing is fresh,
// the first three hours (owner, 2026-10-15: "if listing is less than an hour put the minutes"); a full date and time is
// noise. Unknown stays unknown.
export function ageOf(value: string | null | undefined, now = Date.now()): string | null {
  const t = value ? Date.parse(value) : NaN;
  if (!Number.isFinite(t)) return null;
  const s = Math.max(0, (now - t) / 1000);
  if (s < 60) return 'now';
  if (s < 3600) return `${Math.floor(s / 60)} min`;
  if (s < 3 * 3600) { const m = Math.floor((s % 3600) / 60); return `${Math.floor(s / 3600)} h${m ? ` ${m} min` : ''}`; }
  if (s < 86400) return `${Math.floor(s / 3600)} h`;
  return `${Math.floor(s / 86400)} d`;
}
// A listing's name as a reader expects to see it: a word typed in lower case gets its capital, a word with digits is a
// code (SR5, F-150, K1500), and so is a short word with no vowel (XLT, GT, SS); a word already capitalised stays as the
// seller wrote it.
export function tidyName(value: string | null | undefined): string {
  return (value ?? '').split(/(\s+)/).map((w) => /\d/.test(w) ? w.toUpperCase()
    // a short word with no vowel is a trim code (xlt, gt, ss, ltz), not a word
    : /^[b-df-hj-np-tv-xz]{2,4}$/.test(w) ? w.toUpperCase()
    : /^[a-z][a-z'.-]*$/.test(w) && w.length > 1 ? w[0].toUpperCase() + w.slice(1) : w).join('');
}
// The reader's as_of is when it read this snapshot. Posting age does not establish successful source capture.
export function freshness(readAt: string | null | undefined, now = Date.now()): string {
  const t = readAt ? Date.parse(readAt) : NaN;
  if (!Number.isFinite(t) || t > now) return 'refresh';
  const age = ageOf(readAt, now);
  return age === 'now' ? 'read just now' : `read ${age} ago`;
}
// Live means our intake captured a listing within one cycle (poll-listing-feeds runs every 15 minutes): the reader's
// newest_seen_at, the newest first sighting it can show (20261015150000), which is capture time, not posting time.
// Owner, 2026-10-15: the board reads live, or how far behind it is, not a clock. Null when the reader has no capture
// time; the control then states the read age.
const LIVE_MS = 20 * 60_000;
export function captureFreshness(seenAt: string | null | undefined, now = Date.now()): string | null {
  const t = seenAt ? Date.parse(seenAt) : NaN;
  if (!Number.isFinite(t) || t > now + 60_000) return null;
  return now - t < LIVE_MS ? 'live' : `${ageOf(seenAt, now)} behind`;
}
// When a listing went up: the reader's listed_at (20261015070000), else the post time when it precedes the first
// sighting, else the first sighting. Capture trails posting (median 6.5 h on 2026-10-15), so first seen is not age.
type Timed = { first_seen_at: string; posted_at?: string | null; listed_at?: string | null };
export function listedAt(row: Timed): string {
  if (row.listed_at) return row.listed_at;
  const posted = row.posted_at ? Date.parse(row.posted_at) : NaN;
  return Number.isFinite(posted) && posted < Date.parse(row.first_seen_at) ? row.posted_at as string : row.first_seen_at;
}
// The board admits a row by first sighting but sorts it by listedAt. Neither a
// missing post nor a post later than the first sighting can establish a posting age.
export function listingAgeLabel(row: Timed, now: number): string {
  const sighting = Date.parse(row.first_seen_at);
  const post = Date.parse(row.posted_at ?? '');
  const ago = (at: string) => {
    const age = ageOf(at, now);
    return age === 'now' ? 'just now' : age + ' ago';
  };
  const seen = Number.isFinite(sighting) && sighting <= now ? ago(row.first_seen_at) : null;
  const posted = row.posted_at && Number.isFinite(post) && post <= now && (!Number.isFinite(sighting) || post <= sighting)
    ? ago(row.posted_at) : null;
  if (!posted) return seen ? 'First seen ' + seen : 'Age unknown';
  return 'Posted ' + posted + (seen && seen !== posted ? ' · first seen ' + seen : '');
}
// The newest listing a board knows: the reader's newest_at, else its newest row.
export function newestOf(board: { newest_at?: string | null; rows: Timed[] } | undefined): string | null {
  if (!board) return null;
  if (board.newest_at) return board.newest_at;
  const times = board.rows.map(row => Date.parse(listedAt(row))).filter(Number.isFinite);
  return times.length ? new Date(Math.max(...times)).toISOString() : null;
}
// Listings that went up after a moment, counted from a newest-first page.
export function arrivalsAfter(rows: Timed[], since: string | null): number {
  const t = since ? Date.parse(since) : NaN;
  return Number.isFinite(t) ? rows.filter(row => Date.parse(listedAt(row)) > t).length : 0;
}
// The miles and title as the listing states them. A seller-disclosed broken odometer is not a mileage, so no number is
// shown for it; a rolled-over one says so beside the number. A title other than clean is said; clean goes unsaid.
export function listingFacts(row: Pick<AskRow, 'mileage' | 'listing_mileage' | 'odometer' | 'title_status'>): { miles: string | null; title: string | null } {
  const n = row.listing_mileage ?? row.mileage;
  const miles = row.odometer === 'broken' ? 'odometer broken'
    : n != null ? `${n.toLocaleString('en-US')} mi${row.odometer === 'rolled_over' ? ', rolled over' : ''}`
    : row.odometer === 'rolled_over' ? 'odometer rolled over' : null;
  const title = row.title_status && row.title_status !== 'clean' ? `${row.title_status} title` : null;
  return { miles, title };
}

// This declaration belongs to one eBay item and observation. Missing or
// conflicting declarations give us no basis to infer who is selling it.
export function sellerRole(row: Pick<AskRow, 'source' | 'seller_type'>) {
  if (row.source !== 'ebay_motors') return null;
  return row.seller_type === 'dealer' ? 'Dealer' : row.seller_type === 'private seller' ? 'Private seller' : null;
}

export function listedCondition(condition: AskRow['condition']) {
  return condition && (/^for /i.test(condition) ? 'Listed ' : 'Listed as ') + condition;
}

// Keep the same qualifications when an asking price leaves its card.
export function listingCautions(row: AskRow) {
  const facts = listingFacts(row);
  return [facts.title, listedCondition(row.condition), row.odometer && facts.miles].filter(Boolean).join(' · ');
}
