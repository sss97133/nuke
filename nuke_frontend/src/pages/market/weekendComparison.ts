import { z } from 'zod';
import { plural } from '../../kit/format';

export const christmas = '2026-12-27';
export const houses = {bat: 'Bring a Trailer', cars_and_bids: 'Cars & Bids'} as const;
export type House = keyof typeof houses;
export type Lens = 'bids' | 'sales';
export type Side = 'prior' | 'current' | 'year';
const side = z.enum(['current', 'prior', 'year']);
const count = z.number().int().nonnegative();
const day = z.string().regex(/^\d{4}-\d\d-\d\d$/);
const baseLot = z.object({
  key: side, event: z.string().uuid(), vehicle: z.string().uuid(),
  url: z.string().regex(/^https:\/\/(?:bringatrailer\.com\/listing|carsandbids\.com\/auctions)\/[a-zA-Z0-9_./%~-]+$/), year: z.number().int(),
  make: z.string().optional(), model: z.string().optional(), ends: z.number(), closeDay: day.optional(),
  image: z.string().regex(/^https:\/\/(?:[a-zA-Z0-9-]+\.)*(?:bringatrailer\.com|carsandbids\.com)\//).optional(),
});
const bidLot = baseLot.extend({
  ticks: z.array(z.number()), people: count, late: count, logged: z.boolean(),
  before: z.number().optional(), after: z.number().optional(),
});
const saleLot = baseLot.extend({
  outcome: z.enum(['sold','unsold','unknown']), usd: z.number().positive().optional(),
});
const change = z.object({
  lots: z.number(), bids: z.number().nullish(), perLot: z.number().nullish(), people: z.number().nullish(),
  activeShare: z.number().nullish(), sold: z.number().nullish(), sellThrough: z.number().nullish(), volume: z.number().nullish(),
});
const baseTotal = z.object({ key: side, make: z.string().nullable(), lots: count.positive(), changes: change.nullable() });
const bidTotal = baseTotal.extend({
  bids: count, perLot: z.number().nonnegative(), late: count, logged: count,
  capture: z.enum(['recorded','missing','after_cutoff']).optional(),
  hours: z.array(z.tuple([count, z.number().nonnegative()])).length(49).nullish(),
  active: count, people: count, unidentified: count, activeShare: z.number().min(0).max(100),
  quiet: count, missing: count, pairBids: count.nullable(),
});
const saleTotal = baseTotal.extend({
  sold: count, unsold: count, known: count, unknown: count, priced: count, volume: z.number().positive().nullable(),
  sellThrough: z.number().min(0).max(100).nullable(),
});
const common = z.object({
  asOf: z.number(), sunday: day, source: z.enum(['bat','cars_and_bids']),
  board: z.array(z.object({ day, lots: count.nullable(), change: z.number().nullable() })).length(3),
  periods: z.array(z.object({ key: side, first: day, last: day, cut: z.number() })),
});
const story = z.discriminatedUnion('view', [
  common.extend({ view: z.literal('bids'), totals: z.array(bidTotal), lots: z.array(bidLot) }),
  common.extend({ view: z.literal('sales'), totals: z.array(saleTotal), lots: z.array(saleLot) }),
]);
export type Story = z.infer<typeof story>;
export type Lot = Story['lots'][number];
export type Total = Story['totals'][number];
export type Period = Story['periods'][number];

export function decodeWeekend(raw: unknown, sunday: string, view: Lens, source: House, against: 'prior' | 'year' = 'prior'): Story {
  const read = story.parse(raw);
  const keys: Side[] = [view === 'sales' ? against : 'prior','current'];
  const periods = new Map(read.periods.map(p => [p.key, p]));
  const fail = () => { throw new Error('The market comparison is incomplete.'); };
  if (read.source !== source || read.sunday !== sunday || read.view !== view || read.board[2].day !== sunday ||
      read.periods.length !== keys.length || keys.some(k => !periods.has(k)) ||
      new Set(read.lots.map(l => l.event)).size !== read.lots.length) fail();

  // Every total must open exactly its own auction rows. Unknown outcomes
  // have no price and zero-bid auctions stay in the denominator.
  const groups = new Map<string, Lot[]>();
  for (const lot of read.lots) {
    const base = source === 'bat' ? 'https://bringatrailer.com/listing/' : 'https://carsandbids.com/auctions/';
    const host = new URL(base).hostname;
    if (!lot.url.startsWith(base) || !new URL(lot.url).href.startsWith(base)) fail();
    if (lot.image) {
      const domain = new URL(lot.image).hostname;
      if (domain !== host && !domain.endsWith('.' + host)) fail();
    }
    const clock = periods.get(lot.key);
    if (!clock) throw new Error('Missing week');
    if (lot.closeDay != null && (lot.closeDay < clock.first || lot.closeDay > clock.last ||
        new Date(lot.ends * 1000).toISOString() !== lot.closeDay + 'T00:00:00.000Z')) fail();
    if ('ticks' in lot && (
      lot.ticks.some((t,i) => t <= clock.cut - 172800 || t > clock.cut || (i > 0 && t < lot.ticks[i-1])) ||
      lot.people > lot.ticks.length || lot.late > lot.ticks.length ||
      (!lot.logged && (lot.ticks.length || lot.before || lot.after)) ||
      (lot.before != null && lot.before > clock.cut - 172800) || (lot.after != null && lot.after <= clock.cut)
    )) fail();
    if ('outcome' in lot && lot.outcome !== 'sold' && lot.usd != null) fail();
    for (const make of lot.make ? ['',lot.make] : ['']) {
      const k = lot.key + '/' + make;
      if (!groups.has(k)) groups.set(k, []);
      groups.get(k)!.push(lot);
    }
  }
  for (const row of read.totals) {
    const k = row.key + '/' + (row.make ?? '');
    const cars = groups.get(k) ?? [];
    if (row.lots !== cars.length) fail();
    if ('bids' in row) {
      const hours = row.hours;
      if ((row.capture === 'recorded') !== !!hours) fail();
      if (hours) {
        const cut = periods.get(row.key)!.cut;
        const buckets = Array<number>(49).fill(0);
        for (const lot of cars) if ('ticks' in lot) {
          for (const t of lot.ticks) buckets[Math.ceil((t - (cut - 172800)) / 3600)]++;
        }
        let seen = 0;
        for (const [i,[n,r]] of hours.entries()) {
          seen += buckets[i];
          if (n !== seen || Math.abs(seen/row.lots-r) > 0.000001) fail();
        }
        if (hours[48][1] !== row.perLot) fail();
      }
      if (row.missing !== row.lots-row.logged || row.quiet !== row.logged-row.active ||
          Math.abs(row.activeShare - 100*row.active/row.lots) > 0.00001 ||
          row.pairBids !== (cars.length < 2 ? null : cars.slice(0,2).reduce((n,l) => n + ('ticks' in l ? l.ticks.length : 0),0)) ||
          Math.abs(row.perLot - row.bids / row.lots) > 0.000001 ||
          row.people + row.unidentified > row.bids || row.people < Math.max(0,...cars.map(l => 'people' in l ? l.people : 0)) ||
          row.late !== cars.reduce((n,l) => n + ('late' in l ? l.late : 0),0) ||
          row.logged !== cars.filter(l => 'logged' in l && l.logged).length ||
          row.bids !== cars.reduce((n, l) => n + ('ticks' in l ? l.ticks.length : 0), 0) ||
          row.active !== cars.filter(l => 'ticks' in l && l.ticks.length > 0).length) fail();
    } else {
      const known = row.sold + row.unsold;
      if (row.known !== known || row.unknown !== row.lots-known || (known ? row.sellThrough == null || Math.abs(row.sellThrough - 100 * row.sold / known) > 0.00001 : row.sellThrough != null) ||
          row.sold !== cars.filter(l => 'outcome' in l && l.outcome === 'sold').length ||
          row.unsold !== cars.filter(l => 'outcome' in l && l.outcome === 'unsold').length ||
          row.priced !== cars.filter(l => 'usd' in l && l.usd != null).length ||
          Math.abs((row.volume ?? 0) - cars.reduce((n, l) => n + ('usd' in l ? l.usd ?? 0 : 0), 0)) > 0.005) fail();
    }
    groups.delete(k);
  }
  if (groups.size) fail();
  // Preserve the reader order until all checks pass. The evidence follows
  // closing time, with date-only sales last on their recorded calendar day.
  if (read.view === 'bids') read.lots.sort((a,b) => a.ends-b.ends);
  else {
    const localDay = new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Los_Angeles'});
    const dayOf = new Map(read.lots.map(l => [l.event,l.closeDay ?? localDay.format(l.ends*1000)]));
    read.lots.sort((a,b) => dayOf.get(b.event)!.localeCompare(dayOf.get(a.event)!) ||
      Number(!!a.closeDay)-Number(!!b.closeDay) || b.ends-a.ends);
  }
  return read;
}

const utc = (iso: string) => new Date(iso + 'T12:00:00Z');
export const shift = (iso: string, days: number) => new Date(utc(iso).getTime() + days * 86400000).toISOString().slice(0,10);
export const dateLabel = (iso: string, year = false) => utc(iso).toLocaleDateString('en-US', {
  month: 'short', day: 'numeric', year: year ? 'numeric' : undefined, timeZone: 'UTC',
});
export const clock = (s: number, year = false) => new Date(s * 1000).toLocaleString('en-US', {
  timeZone: 'America/Los_Angeles', month: 'short', day: 'numeric', year: year ? 'numeric' : undefined,
  hour: 'numeric', minute: '2-digit',
});
export function latestSunday(now: Date) {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Los_Angeles', hourCycle: 'h23',
    year: 'numeric',month: '2-digit',day: '2-digit',hour: '2-digit',minute: '2-digit' }).formatToParts(now);
  const get = (name: string) => parts.find(p => p.type === name)!.value;
  const day = [get('year'),get('month'),get('day')].join('-');
  const dow = utc(day).getUTCDay();
  return shift(day, dow === 0 && get('hour') + get('minute') < '1015' ? -7 : -dow);
}
export function isWeek(iso: string) {
  return /^\d{4}-\d{2}-\d{2}$/.test(iso) && iso >= '2000-01-01' && utc(iso).getUTCDay() === 0 && shift(iso,0) === iso;
}
export function periodLabel(p: Period, lens: Lens) {
  if (lens === 'bids') return dateLabel(shift(p.first,-1));
  return dateLabel(p.first) + '–' + (p.first.slice(0,7) === p.last.slice(0,7) ? Number(p.last.slice(-2)) : dateLabel(p.last)) +
    (p.key === 'year' ? ', ' + p.last.slice(0,4) : '');
}

export const number = (n: number) => n.toLocaleString('en-US');
export const usd = (n: number) => '$' + n.toLocaleString('en-US',{maximumFractionDigits: 0});
export function bidDelay(seconds: number) {
  if (seconds < 60) return 'less than a minute';
  const minutes = Math.floor(seconds/60);
  if (minutes < 60) return minutes === 1 ? '1 minute' : minutes + ' minutes';
  const hours = Math.floor(minutes/60);
  if (!(minutes % 60)) return hours === 1 ? '1 hour' : hours + ' hours';
  return hours + 'h ' + (minutes % 60) + 'm';
}

export const lotName = (l: Lot) => [l.year,l.make,l.model].filter(Boolean).join(' ');
export const lotNote = (l: Lot) => 'ticks' in l
  ? !l.logged ? 'Bid log unavailable' : l.ticks.length ? plural(l.ticks.length,'bid') : 'No bids recorded in 48h'
  : l.outcome === 'sold' ? (l.usd != null ? 'Sold · ' + usd(l.usd) : 'Sold') : l.outcome === 'unsold' ? 'Unsold' : 'Result unknown';
/** The reader provides percentage movements, or points for a change in a share. */
export function movement(value: number | null | undefined, points = false) {
  if (value == null) return null;
  const magnitude = Math.abs(value).toFixed(points ? 1 : 0);
  const sign = Number(magnitude) === 0 ? '' : value > 0 ? '+' : '-';
  return sign + magnitude + (points ? ' pts' : '%');
}
// The venue and each selected group have independent capture limits.
// Check both, including responses cached before the hourly series existed.
export function capture(story: Story, row?: Total) {
  if (story.view !== 'bids' || !row || !('bids' in row)) return 'missing';
  const house = story.totals.find(t => !t.make && t.key === row.key);
  if (!house?.bids || !row.logged) return 'missing';
  if (house.bids === house.late || (row.bids && row.bids === row.late)) return 'after_cutoff';
  return row.capture ?? 'recorded';
}

export function comparisonGap(story: Story, a?: Total, b?: Total) {
  if (!a || !b) return 'Both periods need eligible auctions. Try another make or week.';
  if ('sold' in a && 'sold' in b) return a.sellThrough == null || b.sellThrough == null ? 'A week has no recorded outcomes.' : null;
  const statuses = [capture(story,a),capture(story,b)];
  if (statuses.includes('after_cutoff')) return 'For at least one weekend, every recorded bid arrived after the cutoff. The count may still change.';
  if (statuses.includes('missing')) return 'A weekend is missing timed bid records.';
  return null;
}

export function rangeLabel(p: Period, lens: Lens) {
  if (lens === 'sales') return periodLabel(p,lens);
  const a = shift(p.first,-3), b = shift(p.first,-1);
  return dateLabel(a) + '–' + (a.slice(0,7) === b.slice(0,7) ? Number(b.slice(-2)) : dateLabel(b));
}

export function throughHour(raw: string | null) {
  return raw && /^(?:[0-9]|[1-3][0-9]|4[0-7])$/.test(raw) ? Number(raw) : 48;
}

export function through(lot: Lot, cut: number, hour: number): Lot {
  if (!('ticks' in lot) || hour === 48) return lot;
  return {...lot,ticks: lot.ticks.filter(t => t <= cut-(48-hour)*3600)};
}

export function shareReading(story: Story, a?: Total, b?: Total) {
  const gap = comparisonGap(story,a,b);
  if (gap || !a || !b) return gap ?? '';
  return [b,a].map(t => {
    const p = story.periods.find(item => item.key === t.key)!;
    const label = rangeLabel(p,story.view);
    if ('bids' in t) return label + ' · ' + t.perLot.toFixed(2) + ' bids per vehicle (' +
      plural(t.bids,'bid') + ' on ' + plural(t.lots,'vehicle') + ')';
    return label + ' · ' + t.sellThrough!.toFixed(1) + '% sold (' + number(t.sold) + ' of ' + plural(t.known,'known result') + ')';
  }).join('\n');
}

export function hasPosts(story: Story, side: Side) {
  return story.view === 'sales' || story.totals.some(t => t.key === side && !t.make && t.bids > 0);
}
export function previewBoard(raw: unknown, sunday: string, source: House) {
  const result = common.extend({view:z.literal('board')}).parse(raw);
  if (result.source !== source || result.sunday !== sunday || result.board[2].day !== sunday) throw new Error('Different weekend');
  return result.board;
}

// Measures open the rows used to count them. Keep quieter vehicles and
// incomplete observations reachable without paging through the leaders.
export function lotFilters(total: Total | undefined, hasWindow: boolean) {
  if (!total) return [];
  const options = 'active' in total
    ? hasWindow ? [
      { id: 'active', label: 'With bids', count: total.active },
      { id: 'quiet', label: 'No bids recorded', count: total.quiet },
      { id: 'missing', label: 'No log', count: total.missing },
    ] : []
    : [
      { id: 'known', label: 'Known results', count: total.known },
      { id: 'sold', label: 'Sold', count: total.sold },
      { id: 'priced', label: 'USD confirmed', count: total.priced },
      { id: 'unsold', label: 'Missed reserve', count: total.unsold },
      { id: 'unknown', label: 'Unknown', count: total.unknown },
    ];
  return options.filter(o => o.count > 0 && o.count < total.lots);
}
export function inFilter(lot: Lot, filter: string | null) {
  if (!filter) return true;
  if ('outcome' in lot) {
    if (filter === 'known') return lot.outcome === 'sold' || lot.outcome === 'unsold';
    return filter === 'priced' ? lot.usd != null : lot.outcome === filter;
  }
  if (filter === 'active') return lot.ticks.length > 0;
  return filter === 'missing' ? !lot.logged : filter === 'quiet' && lot.logged && !lot.ticks.length;
}
