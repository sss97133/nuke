import type { Find } from './homeFinds';
import { currentLead } from './finds';
import { listingPrice } from './listingLabels';

// Capture only the aggregate behind this specific offer, at its first
// explicit save. Never reconstruct a distribution from notebook prose.
export type AskSample = {
  family: string; year: number; n: number; atOrBelow: number; median: number;
  price: number; buyNow: boolean; asOf: string; venues: Record<string, number>;
};

export function usableSample(s: AskSample, headline: string, savedAt: number) {
  if (!s || typeof s.family !== 'string' || !s.family.trim() || !Number.isInteger(s.year) ||
      !Number.isSafeInteger(s.n) || s.n < 10 || !Number.isSafeInteger(s.atOrBelow) ||
      s.atOrBelow < 0 || s.atOrBelow > s.n || !Number.isFinite(s.median) || s.median <= 0 ||
      !Number.isFinite(s.price) || s.price <= 0 || typeof s.buyNow !== 'boolean' ||
      typeof s.asOf !== 'string' || !(Date.parse(s.asOf) <= savedAt) ||
      !s.venues || typeof s.venues !== 'object' || Array.isArray(s.venues)) return false;
  const counts = Object.entries(s.venues);
  const title = listingPrice({ asking_price: s.price, price_kind: s.buyNow ? 'buy_it_now' : 'asking' });
  return (headline === title || headline.startsWith(title + ' · ')) &&
    counts.every(([name, n]) => name.trim() && Number.isSafeInteger(n) && n > 0) &&
    counts.reduce((total, [, n]) => total + n, 0) === s.n;
}

export function askSample(f: Find, savedAt: number): AskSample | undefined {
  if (f.kind !== 'ask' || f.review || !currentLead(f.row, savedAt)) return;
  const { position, asking_price: price, price_kind } = f.row;
  const a = position?.asked;
  if (!a || !price || a.at_or_below == null || !a.p50 || !position?.family ||
      !(savedAt - Date.parse(a.as_of) <= 48 * 3_600_000)) return;
  const s = { family: position.family, year: f.year, n: a.n, atOrBelow: a.at_or_below, price,
    buyNow: price_kind === 'buy_it_now', median: a.p50, asOf: a.as_of, venues: { ...a.by_source } };
  return usableSample(s, f.headline, savedAt) ? s : undefined;
}
