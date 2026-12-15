import { clearPaceSelection, PACE_KEYS } from '../../lib/search/marketPaceParams';
import type { MarketRange, PaceMeasure, PacePoint, PaceSeries, Venue } from './MarketLine';
import { isDay, offsetDay, type MarketBucket } from './marketRecords';

export type RecordView = 'day' | 'week' | 'out' | 'window';
export type Inspection = {
  measure: PaceMeasure; house: string | null; exclude: boolean;
  pin: { day: string; view: RecordView } | null; check?: string; basis?: string; peer?: string;
};
export const initialInspection: Inspection = { measure: 'sales', house: null, exclude: false, pin: null };

export function readInspection(p: URLSearchParams): Inspection | null {
  if (PACE_KEYS.some(k => p.has(k)) && (
    [...PACE_KEYS, 'make', 'family', 'range'].some(k => p.getAll(k).length > 1) ||
    (p.has('make') && !p.get('make')?.trim()) ||
    (p.has('family') && (!p.get('make')?.trim() || p.get('make')?.trim().toLowerCase() === 'all' || !p.get('family')?.trim())) ||
    (p.has('range') && !['1w', '1m', '3m', '1y', '5y', 'all'].includes(p.get('range')!))
  )) return null;
  const day = p.get('paceDay'), view = p.get('paceView'), unit = p.get('paceUnit');
  const house = p.get('paceHouse'), without = p.get('paceWithout'), check = p.get('paceCheck');
  const basis = p.get('paceBasis'), peer = p.get('pacePeer');
  if (peer != null && (!check || !/^[a-f0-9]{64}$/.test(peer))) return null;
  if (basis != null && (!check || !/^1[.][0-9.~_-]{1,360}$/.test(basis))) return null;
  if ((house !== null && without !== null) || (unit !== null && unit !== 'usd') ||
      house === '' || without === '' || (check != null && (!day || !/^[a-f0-9]{64}$/.test(check)))) return null;
  let pin: Inspection['pin'] = null;
  if (day !== null || view !== null) {
    if (!isDay(day) || !(view === 'day' || view === 'week' || view === 'out' || view === 'window')) return null;
    pin = { day, view };
  }
  return { measure: unit === 'usd' ? 'usd' : 'sales', house: house ?? without, exclude: without !== null,
    pin, ...(check ? { check } : {}), ...(basis ? { basis } : {}), ...(peer ? { peer } : {}) };
}

// Editing a shared question creates a fresh selection. The checks apply
// only to the selection that the sender actually opened.
export const freshInspection = ({ pin, measure, house, exclude }: Inspection): Inspection => ({ pin, measure, house, exclude });

export function inspectionParams(current: URLSearchParams, next: Inspection) {
  const p = new URLSearchParams(current);
  clearPaceSelection(p);
  if (next.measure === 'usd') p.set('paceUnit', 'usd');
  if (next.house) p.set(next.exclude ? 'paceWithout' : 'paceHouse', next.house);
  if (next.pin) {
    p.set('paceDay', next.pin.day);
    p.set('paceView', next.pin.view);
    if (next.check) {
      p.set('paceCheck', next.check);
      if (next.peer) p.set('pacePeer', next.peer);
      if (next.basis) p.set('paceBasis', next.basis);
    }
  }
  return p;
}

export function inspectionUrl(brand: string | null, familyKey: string | null, range: MarketRange, view: Inspection) {
  const p = new URLSearchParams();
  if (brand) p.set('make', brand);
  if (brand && familyKey) p.set('family', familyKey);
  if (range !== '1y') p.set('range', range);
  return '/?' + inspectionParams(p, view);
}

function denseTotal(days: PacePoint[], i: number) {
  if (i < 29 || days[i - 29].day !== offsetDay(days[i].day, -29)) return null;
  let n = 0, usd = 0;
  for (let j = i - 29; j <= i; j++) { n += days[j].n; usd += days[j].usd; }
  return { n, usd };
}

const difference = (a: number | null, b: number | null) =>
  a != null && b != null && a >= b && Number.isSafeInteger(a - b) ? a - b : null;

// Compare both endpoint samples with one venue removed. Subtract only additive
// integers. Where the daily series lacks 29 days of lead-in, leave the line
// broken instead of subtracting independently rounded rates.
export function withoutVenue(data: PaceSeries, venue: Venue, range: MarketRange): Venue | null {
  const all = data.ranges[range], part = venue.ranges[range];
  if (!all || !part || data.windowDays !== 30 || range === '5y' || range === 'all') return null;
  const n30Start = difference(all.n30Start, part.n30Start), n30End = difference(all.n30End, part.n30End);
  const usd30Start = difference(all.usd30Start, part.usd30Start), usd30End = difference(all.usd30End, part.usd30End);
  if (n30Start == null || n30End == null || usd30Start == null || usd30End == null) return null;
  const enough = all.enough && n30Start >= 10 && n30End >= 10;
  const days: PacePoint[] = [];
  for (const [i, a] of data.days.entries()) {
    const b = venue.days[i];
    if (!b || b.day !== a.day || !isDay(a.day)) return null;
    const n = difference(a.n, b.n), usd = difference(a.usd, b.usd);
    if (n == null || usd == null) return null;
    const point: PacePoint = { day: a.day, n, usd, paceN: null, paceUsd: null };
    days.push(point);
    if (a.paceN == null || a.paceUsd == null) continue;
    const window = a.day === all.end ? { n: n30End, usd: usd30End }
      : a.day === all.start ? { n: n30Start, usd: usd30Start } : denseTotal(days, i);
    if (window) {
      point.paceN = Math.round(window.n * 100 / 30) / 100;
      point.paceUsd = Math.round(window.usd / 30);
    }
  }
  return {
    house: 'Without ' + venue.house, days, weeks: [],
    ranges: { [range]: { n30Start, n30End, usd30Start, usd30End, enough,
      changeN: enough && all.changeN != null ? n30End / n30Start - 1 : null,
      changeUsd: enough && usd30Start && all.changeUsd != null ? usd30End / usd30Start - 1 : null } },
  };
}

export type Inspectable = { view: RecordView; bucket: MarketBucket };
// A shared link binds the list to its server revision. It also checks the
// figures displayed alongside it, including both ends of a comparison. Only
// use these URL values to detect drift, never as evidence to display.
export function comparisonBasis(options: Inspectable[], view: RecordView, day: string, data: PaceSeries,
  venue: Venue | null, range: MarketRange) {
  const values = options.map(({ bucket: { days, through, expected } }) => {
    const pair = 'n' in expected ? [expected.n, expected.usd] : [expected.paceN, expected.paceUsd];
    return [days, through, ...pair].join('_');
  });
  const r = data.ranges[range];
  const e = venue ? venue.ranges[range] : r;
  if (view === 'window' && range !== 'all' && r && e && (day === r.start || day === r.end)) {
    values.push([r.start, r.end, e.n30Start, e.usd30Start, e.n30End, e.usd30End, +e.enough,
      r.n30Start, r.usd30Start, r.n30End, r.usd30End, +r.enough].join('_'));
  }
  return '1.' + values.join('~');
}

export function buckets(data: PaceSeries, venue: Venue | null, range: MarketRange, day: string): Inspectable[] {
  const r = data.ranges[range];
  if (!r || !isDay(day) || !data.lastSettled || day > data.lastSettled || data.windowDays !== 30) return [];
  const series = venue ?? data;
  const dailyIndex = series.days.findIndex(p => p.day === day);
  const daily = series.days[dailyIndex];
  const weekly = range === '5y' || range === 'all';
  const p = weekly ? series.weeks.find(x => x.day === day) : daily;
  // A five-year anniversary can fall between weekly ticks. Its exact
  // window is still present in the range, but no bar ends on that date.
  if (!p && (!weekly || day !== r.start)) return [];
  const items: Inspectable[] = [];
  const add = (view: RecordView, through: string, days: 1 | 7, record: PacePoint) => {
    items.push({ view, bucket: { through, days, expected: { n: record.n, usd: record.usd } } });
  };
  if (weekly && p) add('week', day, 7, p);
  if (daily) {
    add('day', day, 1, daily);
    const out = series.days[dailyIndex - 30];
    if (out && out.day === offsetDay(day, -30)) add('out', out.day, 1, out);
  }
  const ends = series.ranges[range];
  const n = day === r.end ? ends?.n30End : day === r.start ? ends?.n30Start : null;
  const usd = day === r.end ? ends?.usd30End : day === r.start ? ends?.usd30Start : null;
  const total = n != null && usd != null ? { n, usd } : denseTotal(series.days, dailyIndex);
  const expected = total ?? (p?.paceN != null && p.paceUsd != null ? { paceN: p.paceN, paceUsd: p.paceUsd } : null);
  if (expected) items.push({ view: 'window', bucket: { through: day, days: 30, expected } });
  return items;
}

// A bar entering a window is paired with the day going out. A range
// comparison pairs the two exact 30-day windows. No extra reads for hover.
export function pairedBucket(data: PaceSeries, venue: Venue | null, range: MarketRange, pin: Inspection['pin'],
  options: Inspectable[]): MarketBucket | null {
  if (!pin) return null;
  if (pin.view === 'day' || pin.view === 'out') {
    return options.find(o => o.view === (pin.view === 'day' ? 'out' : 'day'))?.bucket ?? null;
  }
  const r = data.ranges[range];
  if (pin.view !== 'window' || range === 'all' || !r || r.start === r.end ||
    (pin.day !== r.start && pin.day !== r.end)) return null;
  const other = pin.day === r.start ? r.end : r.start;
  return buckets(data, venue, range, other).find(o => o.view === 'window')?.bucket ?? null;
}
