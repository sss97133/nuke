// Pure helpers for /worth-it. Every figure comes from the worth_it_cars reader (20261220204500); nothing is typed in.

export type WorthItCar = {
  slug: string;
  year: number | null;
  make: string | null;
  model: string | null;
  bought_usd: number;
  bought_on: string | null;
  spend_usd: number;
  spend_kind: 'at_least' | 'estimate' | 'total' | string;
  witness_class: string | null;
  quote: string | null;
  sold_usd: number;
  sold_on: string | null;
  result_usd: number;
  buy_listing_url: string | null;
  sell_listing_url: string | null;
  statement_read_at: string | null;
};

/** Within this many dollars either way, a car broke even. */
export const EVEN_BAND_USD = 1000;

export type Outcome = 'made' | 'even' | 'lost';

export function outcomeOf(result: number): Outcome {
  if (Math.abs(result) < EVEN_BAND_USD) return 'even';
  return result > 0 ? 'made' : 'lost';
}

export function usd(v: number): string {
  return `$${Math.round(Math.abs(v)).toLocaleString('en-US')}`;
}

export function monthYear(iso: string | null): string {
  if (!iso) return '';
  const [y, m] = iso.slice(0, 10).split('-').map(Number);
  if (!y || !m) return '';
  return new Date(Date.UTC(y, m - 1, 1)).toLocaleString('en-US', { month: 'short', year: 'numeric', timeZone: 'UTC' });
}

/** "over" for a floor the seller stated, "about" for an estimate, nothing for a stated total. */
export function spendPrefix(kind: string): string {
  if (kind === 'at_least') return 'over ';
  if (kind === 'estimate') return 'about ';
  return '';
}

export function carName(c: Pick<WorthItCar, 'year' | 'make' | 'model'>): string {
  return [c.year, c.make, c.model].filter((x) => x !== null && x !== undefined && String(x).trim()).join(' ');
}

export function resultLine(result: number): string {
  const o = outcomeOf(result);
  if (o === 'even') return 'Broke even';
  return `${o === 'made' ? 'Made' : 'Lost'} ${usd(result)}`;
}

export type Summary = { cars: number; made: number; even: number; lost: number; spend: number; gain: number; net: number };

export function summarize(rows: WorthItCar[]): Summary {
  const s: Summary = { cars: rows.length, made: 0, even: 0, lost: 0, spend: 0, gain: 0, net: 0 };
  for (const r of rows) {
    s[outcomeOf(r.result_usd)] += 1;
    s.spend += Number(r.spend_usd);
    s.gain += Number(r.sold_usd) - Number(r.bought_usd);
    s.net += Number(r.result_usd);
  }
  return s;
}

/** Only http(s) links are drawn. */
export function safeUrl(u: string | null): string | null {
  return u && /^https?:\/\//i.test(u) ? u : null;
}
