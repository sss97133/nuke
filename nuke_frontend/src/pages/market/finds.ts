import type { AskRow } from './useAskBoard';

const hour = 3600_000;
export const historyWindowMs = 7 * 24 * hour;
export const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;

export function profileFromKey(key: string) {
  const [kind, id, lot, extra] = key.split('.');
  return extra == null && uuid.test(id) && ((kind === 'lot' && /^[\w-]{1,250}$/.test(lot || '')) ||
    (kind === 'ask' && uuid.test(lot))) ? '/vehicle/' + id : null;
}

const clean = (s?: string | null) => s?.trim().toLowerCase().replace(/[\s-]+/g, ' ') ?? '';
export type Look = {
  id: string; make: string; model: string; family: string; year: number | null; at: number;
};
export type Subject = {
  id: string; make?: string | null; model?: string | null; family?: string | null; year?: number | null;
};

export function subject(row: AskRow): Subject {
  return { id: row.vehicle_id, make: row.make, model: row.model, family: row.position?.family_id, year: row.year };
}

// One vote per distinct open. A person looking through ten images of one
// car has given us one example. A rendered tile is never an example.
export function remember(looks: Look[], car: Subject, now: number): Look[] {
  const make = clean(car.make);
  if (!car.id || !make || make === 'unknown') return looks;
  const entry = { id: car.id, make, model: clean(car.model), family: clean(car.family), year: car.year ?? null, at: now };
  return [entry, ...looks.filter(x => x.id !== entry.id && x.at <= now && now - x.at < historyWindowMs)].slice(0, 24);
}

export function shownRecently(value: string | null | undefined, now: number, hours: number) {
  const t = Date.parse(value ?? '');
  return t <= now && t >= now - hours * hour;
}

// A page can sit open after the server's as-of or the seller's expiry.
export function currentLead(row: AskRow, now: number) {
  const a = row.position?.asked, s = row.position?.sold, price = row.asking_price;
  // The reader qualifies and expires a comparison across all surfaces.
  // Never reconstruct one from an old board, even with usable bands.
  return !!(Date.parse(row.low_ask_until ?? '') > now && row.vehicle_id && row.event_id && row.make && row.model && row.image && row.url &&
    (row.price_kind === 'asking' || row.price_kind === 'buy_it_now' ||
      (row.price_kind == null && row.source !== 'ebay_motors')) &&
    row.year && row.position?.family && row.position.family_id && row.position.basis === 'asked' &&
    shownRecently(row.witnessed_at, now, 72) && Date.parse(row.live_until ?? '') > now &&
    price && Number.isFinite(price) && price > 0 && ![1,123,1234,12345,123456].includes(price) &&
    a && s && a.n >= 10 && s.n >= 5 && a.at_or_below != null && Number.isInteger(a.at_or_below) &&
    a.at_or_below >= 0 && a.at_or_below <= a.n / 10 &&
    [a,s].every(p => p.thin === false && p.year_from === row.year && p.year_to === row.year &&
      Number.isInteger(p.n) && p.p25 != null && p.p50 != null && p.p75 != null &&
      [p.p25, p.p50, p.p75].every(Number.isFinite) &&
      price < p.p25 && p.p25 <= p.p50 && p.p50 <= p.p75 && shownRecently(p.as_of, now, 168)));
}

// Some opens (including the auction tape) carry only a model label.
// Compare complete letter/number codes across separators only when the
// listing's own family label agrees. This affects local affinity only.
const modelCode = (label: string) => label.replace(/^([a-z]+)[ /](\d+)$/, '$1$2');

function match(row: AskRow, looks: Look[]) {
  const make = clean(row.make), model = clean(row.model), family = clean(row.position?.family_id);
  let same = 0, related = 0, era = 0, modelEra = 0;
  for (const [i, look] of looks.entries()) {
    // Recent independent choices matter more than a long-ago click.
    const weight = 1 / (1 + i);
    const close = row.year && look.year && Math.abs(look.year - row.year) <= 5;
    if (close) era += weight;
    if (make !== look.make) continue;
    // A shared badge across distant years is weak evidence. Leave these
    // offers available for discovery without boosting them for this open.
    if (row.year && look.year && Math.abs(row.year - look.year) > 15) continue;
    const sameModel = model && (model === look.model || (
      modelCode(model) === modelCode(look.model) && modelCode(model) === clean(row.position?.family)
    ));
    if (family && look.family ? family === look.family : sameModel) {
      same += weight;
      // Use the nearest years only within a model the visitor actually opened.
      // An unrelated open in 2024 should not steer a 1967 Corvette toward a C8.
      if (row.year && look.year) {
        const gap = Math.abs(row.year - look.year);
        modelEra += weight * (gap <= 5 ? 1 : gap <= 15 ? 0.5 : 0);
      }
    } else related += weight;
  }
  return { same, related, era, modelEra };
}

// A ranking within already qualified leads, never a grade or valuation.
// Give the first two places to the strongest affinity. Leave every third
// one open to a different source or family. Never use photo volume.
export function rankFinds(pool: AskRow[], history: Look[], now: number, take = 6) {
  const looks = history.filter(l => l.at <= now && now - l.at < historyWindowMs);
  const seen = new Set(looks.map(l => l.id));
  const candidates = pool.flatMap(row => {
    if (!currentLead(row, now) || seen.has(row.vehicle_id)) return [];
    seen.add(row.vehicle_id);
    const { same, related, era, modelEra } = match(row, looks);
    const title = clean(row.title_status);
    const caution = !!(title && !['clean','clean title','clear'].includes(title)) || !!row.odometer;
    const floor = row.position!.asked!.at_or_below === 0;
    const interest = 8 * Math.min(1, same) + 5 * Math.min(1, modelEra)
      + 3 * Math.min(1, related) + (same ? 0 : 3 * Math.min(1, era));
    // Favour a clear comparison over generic dealer stock on a cold start.
    const basis = (floor ? 2 : 0) + (row.seller_type === 'private seller' ? 1 : 0)
      - (row.seller_type === 'dealer' ? 1 : 0) - (caution ? 2 : 0) - (row.source === 'craigslist' && !row.observation_id ? 1 : 0);
    const reason = same ? 'More ' + row.position!.family : related ? 'More ' + row.make : era ? 'Within five model years' : null;
    return [{ row, interest, basis, reason, family: row.position!.family_id }];
  });
  const result: typeof candidates = [];
  while (candidates.length && result.length < take) {
    const group = result.slice(result.length - result.length % 3);
    const explore = group.length === 2;
    const score = (c: typeof candidates[number]) => c.basis + (explore ? 0 : c.interest)
      - (group.some(x => x.row.source === c.row.source) ? 2 : 0)
      - (group.some(x => x.family === c.family) ? 10 : 0);
    // Preserve the reader's newest-first order on ties.
    let best = 0;
    for (let i = 1; i < candidates.length; i++) if (score(candidates[i]) > score(candidates[best])) best = i;
    result.push(candidates.splice(best, 1)[0]);
  }
  return result;
}
