import { lazy, Suspense, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { isDay, offsetDay } from './marketRecords';
import { buckets, freshInspection, initialInspection, withoutVenue, type Inspection } from './paceSelection';
import './MarketLine.css';

const MarketInspection = lazy(() => import('./MarketInspection'));

// A point comes from the same settled vehicle fold for the combined and venue
// lines. One row per vehicle_id can hide resales. Never call it transaction volume.
export type MarketRange = '1w' | '1m' | '3m' | '1y' | '5y' | 'all';
export type PaceMeasure = 'sales' | 'usd';
export const MARKET_RANGES: { key: MarketRange; label: string }[] = [
  { key: '1w', label: '1W' }, { key: '1m', label: '1M' }, { key: '3m', label: '3M' },
  { key: '1y', label: '1Y' }, { key: '5y', label: '5Y' }, { key: 'all', label: 'ALL' },
];
export const isMarketRange = (v: unknown): v is MarketRange => MARKET_RANGES.some((r) => r.key === v);
/** Ranges under a year: the map shows plain figures for them, never a colored move (owner, 2026-12-10). */
export const isShortRange = (r: MarketRange) => r === '1w' || r === '1m' || r === '3m';

/** [day, sales, dollars, pace records/day, pace $/day]; a settling day carries counts and no pace. */
export type PacePoint = { day: string; n: number; usd: number; paceN: number | null; paceUsd: number | null };
type HouseCount = { house: string; recent: number; base: number };
type PaceSample = { from: string | null; baseFrom: string | null; allSources: number; byHouse: HouseCount[]; movement: { house: string; change: number; others: number } | null };
type Endpoints = {
  n30Start: number | null; n30End: number | null; usd30Start: number | null; usd30End: number | null;
  changeN: number | null; changeUsd: number | null; enough: boolean;
};
export type Venue = { house: string; days: PacePoint[]; weeks: PacePoint[]; ranges: Partial<Record<MarketRange, Endpoints>> };
type Prices = { house: string | null; through: string; n: number; usd: number; median: number; withoutTwo: number };
export type PaceRange = Endpoints & {
  sample: PaceSample | null;
  start: string; end: string; paceNStart: number | null; paceNEnd: number | null;
  paceUsdStart: number | null; paceUsdEnd: number | null;
  sold: number; usd: number;
};
export type PaceSeries = {
  venues: Venue[]; prices: Prices[];
  houses: string[]; asOf: string | null; settlingFrom: string | null; lastSettled: string | null; windowDays: number;
  days: PacePoint[]; weeks: PacePoint[]; ranges: Partial<Record<MarketRange, PaceRange>>;
};

const num = (x: unknown): number | null => (typeof x === 'number' && Number.isFinite(x) ? x
  : typeof x === 'string' && x.trim() !== '' && Number.isFinite(Number(x)) ? Number(x) : null);
const str = (x: unknown): string | null => (typeof x === 'string' && x ? x : null);

function sampleOf(raw: unknown, end: unknown): PaceSample | null {
  const s = raw as Record<string, unknown> | null;
  if (!s || s.through !== end || !Array.isArray(s.by_house) || !Number.isSafeInteger(s.all_sources)) return null;
  const byHouse: HouseCount[] = [];
  for (const row of s.by_house) {
    if (!str(row?.house) || !Number.isSafeInteger(row.recent) || !Number.isSafeInteger(row.base)) return null;
    byHouse.push(row);
  }
  const m = s.movement as Record<string, unknown> | null;
  const movement = m && typeof m.house === 'string' && m.house.trim() && Number.isSafeInteger(m.change) && Number.isSafeInteger(m.others)
    ? { house: m.house, change: m.change as number, others: m.others as number } : null;
  return { from: str(s.from), baseFrom: str(s.base_from), allSources: s.all_sources as number, byHouse, movement };
}

function points(raw: unknown): PacePoint[] {
  if (!Array.isArray(raw)) return [];
  const parsed: PacePoint[] = [];
  for (const r of raw) {
    if (!Array.isArray(r) || !isDay(r[0]) || r[0] <= (parsed.at(-1)?.day ?? '')) return [];
    const n = num(r[1]), usd = num(r[2]);
    if (n == null || usd == null || !Number.isSafeInteger(n) || !Number.isSafeInteger(usd) || n < 0 || usd < 0) return [];
    parsed.push({ day: r[0], n, usd, paceN: num(r[3]), paceUsd: num(r[4]) });
  }
  return parsed;
}

function endpoints(r: Record<string, unknown>): Endpoints {
  return {
    n30Start: num(r.n30_start), n30End: num(r.n30_end), usd30Start: num(r.usd30_start), usd30End: num(r.usd30_end),
    changeN: num(r.change_n), changeUsd: num(r.change_usd), enough: r.enough === true,
  };
}

// A stored pre-upgrade answer has only the combined line. Never substitute
// a missing venue, date or metric with another series or an invented zero.
function venueLines(raw: unknown, houses: string[], days: PacePoint[], weeks: PacePoint[]): Venue[] {
  if (!Array.isArray(raw) || !houses.length || raw.length !== houses.length) return [];
  const lines: Venue[] = [];
  const aligned = (a: PacePoint[], b: PacePoint[]) => a.length === b.length && a.every((p, i) =>
    p.day === b[i].day && (p.paceN == null) === (b[i].paceN == null) && (p.paceUsd == null) === (b[i].paceUsd == null));
  for (const [i, h] of raw.entries()) {
    if (h?.house !== houses[i] || !h.ranges) return [];
    const line: Venue = { house: h.house, days: points(h.days), weeks: points(h.weeks), ranges: {} };
    if (!aligned(line.days, days) || !aligned(line.weeks, weeks)) return [];
    for (const { key } of MARKET_RANGES) if (h.ranges[key]) line.ranges[key] = endpoints(h.ranges[key]);
    lines.push(line);
  }
  return lines;
}

function priceWindows(raw: unknown): Prices[] {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap(p => {
    if (!p || !str(p.through) || !(p.house === null || str(p.house)) || !Number.isSafeInteger(p.n) || p.n < 10 ||
      ![p.usd, p.median, p.without_two].every(x => Number.isFinite(x) && x > 0) || p.without_two >= p.usd) return [];
    return [{ house: p.house, through: p.through, n: p.n, usd: p.usd, median: p.median, withoutTwo: p.without_two }];
  });
}

/** The reader's value as a typed series; anything else is null. */
export function parsePaceSeries(value: unknown): PaceSeries | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const v = value as Record<string, unknown>;
  const ranges: Partial<Record<MarketRange, PaceRange>> = {};
  const rr = (v.ranges && typeof v.ranges === 'object' ? v.ranges : {}) as Record<string, Record<string, unknown>>;
  for (const { key } of MARKET_RANGES) {
    const r = rr[key];
    if (!r || typeof r !== 'object' || !str(r.start)) continue;
    ranges[key] = {
      ...endpoints(r), sample: sampleOf(r.sample, r.end),
      start: str(r.start)!, end: str(r.end) ?? str(r.start)!,
      paceNStart: num(r.pace_n_start), paceNEnd: num(r.pace_n_end),
      paceUsdStart: num(r.pace_usd_start), paceUsdEnd: num(r.pace_usd_end),
      sold: num(r.sold) ?? 0, usd: num(r.usd) ?? 0,
    };
  }
  const houses = Array.isArray(v.houses) ? v.houses.filter((h): h is string => typeof h === 'string') : [];
  const days = points(v.days), weeks = points(v.weeks);
  return {
    houses, venues: venueLines(v.by_venue, houses, days, weeks), prices: priceWindows(v.price_windows),
    asOf: str(v.as_of), settlingFrom: str(v.settling_from), lastSettled: str(v.last_settled),
    windowDays: num(v.window_days) ?? 30, days, weeks, ranges,
  };
}

// Keep simultaneous callers on one request. A later visit to the same scope
// can pick up a new fold without reloading the whole site. No retry loop.
const cache = new Map<string, { read: Promise<PaceSeries | null>; expires: number }>();
const scopeKey = (brand: string | null, family: string | null) => JSON.stringify([brand, family]);
const reuseMs = 5 * 60_000;
export function readPaceSeries(brand: string | null, familyKey: string | null): Promise<PaceSeries | null> {
  const key = scopeKey(brand, familyKey);
  const now = Date.now();
  for (const [k, item] of cache) if (item.expires <= now) cache.delete(k);
  const cached = cache.get(key);
  if (cached) return cached.read;
  const read = Promise.resolve().then(() => supabase.rpc('market_pace_series', { p_brand: brand, p_family_key: familyKey }))
    .then(({ data, error }) => (error ? null : parsePaceSeries(data)))
    .catch(() => null);
  const entry = { read, expires: now + reuseMs };
  cache.set(key, entry);
  void read.then((r) => { if (!r && cache.get(key) === entry) cache.delete(key); });
  return read;
}

export function useMarketPace(brand: string | null, familyKey: string | null) {
  const [attempt, setAttempt] = useState(0);
  const [state, setState] = useState<{ key: string; data: PaceSeries | null } | null>(null);
  const key = JSON.stringify([brand, familyKey, attempt]);
  useEffect(() => {
    let live = true;
    setState(null);
    readPaceSeries(brand, familyKey).then((data) => { if (live) setState({ key, data }); });
    return () => { live = false; };
  }, [brand, familyKey, key]);
  // Never label a previous scope with the newly selected make or family.
  return { data: state?.key === key ? state.data : null, loading: state?.key !== key,
    retry: () => { cache.delete(scopeKey(brand, familyKey)); setAttempt(n => n + 1); } };
}

/** The points a range draws: daily up to a year, weekly beyond; settling days included (shaded), before the start not. */
export function visiblePoints(s: PaceSeries, range: MarketRange, series: PaceSeries | Venue = s): PacePoint[] {
  const r = s.ranges[range];
  const start = r?.start ?? null;
  const src = range === '5y' || range === 'all' ? series.weeks : series.days;
  const tail = range === '5y' || range === 'all' ? series.days.filter((p) => s.settlingFrom != null && p.day >= s.settlingFrom) : [];
  return [...src, ...tail].filter((p) => start == null || p.day >= start);
}

const money = (n: number) => n >= 1e9 ? `$${(n / 1e9).toFixed(1)}B` : n >= 1e6 ? `$${(n / 1e6).toFixed(n >= 1e8 ? 0 : 1)}M`
  : n >= 1e3 ? `$${Math.round(n / 1e3)}K` : `$${Math.round(n)}`;
export const paceText = (v: number | null, m: PaceMeasure) => v == null ? '—'
  : m === 'usd' ? `${money(v)}/day` : `${v >= 10 ? Math.round(v).toLocaleString('en-US') : v.toFixed(1)} records/day`;
export const changeText = (c: number | null) => c == null ? '' : Math.round(c * 1000) === 0 ? '0.0%'
  : `${c > 0 ? '▲' : '▼'}${Math.abs(c * 100).toFixed(Math.abs(c) < 1 ? 1 : 0)}%`;
const dayLabel = (d: string, withYear = false) => {
  const t = new Date(`${d}T00:00:00Z`);
  return t.toLocaleDateString('en-US', { month: 'short', day: 'numeric', ...(withYear ? { year: 'numeric' } : {}), timeZone: 'UTC' });
};

// The SQL reader supplies both deltas and chooses the house. Never explain dollars with counts.
export function houseMovement(r: PaceRange, range: MarketRange, measure: PaceMeasure): string | null {
  const item = r.sample?.movement;
  if (!item || range === 'all' || measure !== 'sales' || !r.enough) return null;
  const signed = (n: number) => (n > 0 ? '+' : n < 0 ? '−' : '') + Math.abs(n).toLocaleString('en-US');
  return `${item.house} ${signed(item.change)} · Other houses ${signed(item.others)}`;
}

const count = (n: number) => n.toLocaleString('en-US');
const usd = (n: number) => '$' + count(n);
const preciseChange = (ratio: number) => Math.round(ratio * 10000) === 0 ? '0.00%'
  : (ratio > 0 ? '▲' : '▼') + Math.abs(ratio * 100).toFixed(2) + '%';
const delta = (n: number, asMoney = false) => (n > 0 ? '+' : n < 0 ? '−' : '') + (asMoney ? money(Math.abs(n)) : count(Math.abs(n)));

function pricePair(data: PaceSeries, r: PaceRange, e: Endpoints, house: string | null, range: MarketRange) {
  if (range === 'all' || !e.enough) return null;
  const earlier = data.prices.find(p => p.house === house && p.through === r.start && p.n === e.n30Start && p.usd === e.usd30Start);
  const latest = data.prices.find(p => p.house === house && p.through === r.end && p.n === e.n30End && p.usd === e.usd30End);
  return earlier && latest ? { earlier, latest } : null;
}

function PaceContext({ data, r, range, measure, venue }: {
  data: PaceSeries; r: PaceRange; range: MarketRange; measure: PaceMeasure; venue: Venue | null;
}) {
  const { sample } = r;
  const e = venue ? venue.ranges[range] : r;
  if (!e || e.n30End == null || r.n30End == null) return null;
  const prices = pricePair(data, r, e, venue?.house ?? null, range);
  const compare = range !== 'all' && e.n30Start != null;
  const dollars = measure === 'usd';
  const mix = venue ? null : houseMovement(r, range, measure);
  const rows = sample?.byHouse.map(h => {
    const amounts = data.venues.find(v => v.house === h.house)?.ranges[range];
    return { house: h.house, earlier: dollars ? amounts?.usd30Start : h.base, latest: dollars ? amounts?.usd30End : h.recent };
  });
  const fmt = dollars ? money : count;
  const before = dollars ? r.usd30Start : r.n30Start;
  const current = dollars ? r.usd30End : r.n30End;
  const interval = (from: string | null | undefined, to: string) => (from ? dayLabel(from, from.slice(0, 4) !== to.slice(0, 4)) + ' – ' : '') + dayLabel(to, true);
  return (
    <details className="market-line__sample">
      <summary>
        <span>Latest 30 days · {count(e.n30End)} priced vehicle records</span>
        {mix && <span className="market-line__mix">{mix}</span>}
        {dollars && prices && <span className="market-line__mix">{preciseChange(prices.latest.withoutTwo / prices.earlier.withoutTwo - 1)} without the top two in each period</span>}
        <span className="market-line__limits">Online market coverage unknown</span>
      </summary>
      <div className="market-line__explanation">
        <strong>{venue?.house ?? 'Measured auctions'} · {data.windowDays}-day windows</strong>
        <div>{compare && <>Earlier {interval(sample?.baseFrom, r.start)} · </>}Latest {interval(sample?.from, r.end)}</div>
        {compare && r.start >= (sample?.from ?? r.end) && <div>The two windows overlap.</div>}
        {prices && <table aria-label="Price comparison">
          <thead><tr><th>Measure</th><th>Earlier</th><th>Latest</th><th>Change</th></tr></thead>
          <tbody>{([
            ['Records', 'n'], ['Total USD', 'usd'], ['Excl. top two', 'withoutTwo'], ['Median', 'median'],
          ] as const).map(([label, key]) => {
            const a = prices.earlier[key], b = prices.latest[key];
            const show = key === 'n' ? count : key === 'median' ? usd : money;
            return <tr key={key}><th scope="row">{label}</th><td title={count(a)}>{show(a)}</td><td title={count(b)}>{show(b)}</td>
              <td>{key === 'n' ? changeText(b / a - 1) : preciseChange(b / a - 1)}</td></tr>;
          })}</tbody>
        </table>}
        {prices && <div>The third row excludes each period’s two highest prices. The median includes them.</div>}
        {rows?.length && rows.every(h => h.latest != null && (!compare || h.earlier != null)) ? (
          <table aria-label={dollars ? 'Recorded dollars by venue' : 'Priced vehicle records by venue'}>
            <thead><tr><th>Venue · {dollars ? 'USD' : 'records'}</th>{compare && <th>Earlier</th>}<th>Latest</th>{compare && <th>Net</th>}</tr></thead>
            <tbody>{rows.map(h => <tr key={h.house} className={h.house === venue?.house ? 'market-line__selected' : undefined}>
              <th scope="row">{h.house}</th>{compare && <td>{fmt(h.earlier!)}</td>}<td>{fmt(h.latest!)}</td>
              {compare && <td>{delta(h.latest! - h.earlier!, dollars)}</td>}
            </tr>)}</tbody>
            {current != null && (!compare || before != null) && <tfoot><tr>
              <th scope="row">Combined</th>{compare && <td>{fmt(before!)}</td>}<td>{fmt(current)}</td>
              {compare && <td>{delta(current - before!, dollars)}</td>}
            </tr></tfoot>}
          </table>
        ) : null}
        <div>Nuke counts one result per vehicle record. A resale can replace an earlier result. Changes in coverage can move the lines, and a zero can mean missing data.</div>
        {sample && <div>Across the measured venues Nuke counted {count(r.n30End)} of {count(sample.allSources)} dated, priced records in its latest window. The total number of online sales is unknown.</div>}
        <div>Lines show daily averages. Bars show totals for each {range === 'all' || range === '5y' ? 'week' : 'day'}. {data.settlingFrom && <>Results from {dayLabel(data.settlingFrom, true)} are still arriving.</>}</div>
      </div>
    </details>
  );
}


const GAP = 6;
/** Plot heights: a phone keeps the map in reach under the line. */
const heights = (width: number) => (width < 520 ? { H_LINE: 96, H_VOL: 24 } : { H_LINE: 150, H_VOL: 36 });

export default function MarketLine({ brand, familyKey, scopeLabel, range, onRange, inspection, onInspect, broaderScope }: {
  broaderScope?: boolean; inspection?: Inspection | null; onInspect?: (view: Inspection) => void;
  brand: string | null; familyKey: string | null; scopeLabel: string; range: MarketRange; onRange: (r: MarketRange) => void;
}) {
  const { data, loading, retry } = useMarketPace(brand, familyKey);
  const [local, setLocal] = useState(initialInspection);
  const selected = onInspect ? inspection ?? initialInspection : local;
  const { measure, house, exclude, pin: committed } = selected;
  const changeView = onInspect ?? setLocal;
  const setHouse = (name: string | null) => changeView({ ...freshInspection(selected), house: name, exclude: false });
  const source = data?.venues.find(v => v.house === house && v.ranges[range]) ?? null;
  const venue = useMemo(() => data && source && exclude ? withoutVenue(data, source, range) : source,
    [data, source, exclude, range]);
  const [preview, setPreview] = useState<number | null>(null);
  const boxRef = useRef<HTMLDivElement | null>(null);
  const [width, setWidth] = useState(640);
  const pendingPoint = useRef<{ day: string; index: number } | null>(null);
  useEffect(() => {
    pendingPoint.current = null;
    setPreview(null);
  }, [range, brand, familyKey, measure, house, exclude]);
  useEffect(() => {
    const pending = pendingPoint.current;
    pendingPoint.current = null;
    // Keep an arrow or drag that has already moved past our own navigation.
    // Back, Forward and other changes should follow the URL as usual.
    setPreview(i => pending && pending.day === committed?.day && i !== pending.index ? i : null);
  }, [committed?.day]);
  useEffect(() => setLocal(previous => ({ ...previous, house: null })), [brand, familyKey]);

  const pts = useMemo(() => data ? visiblePoints(data, range, venue ?? data) : [], [data, range, venue]);
  const active = useMemo(() => committed ? pts.findIndex(p => p.day === committed.day) : -1, [pts, committed]);
  const pin = preview ?? (active >= 0 ? active : null);
  const weekly = range === '5y' || range === 'all';
  const anniversary = weekly && committed?.view === 'window' && committed.day === data?.ranges[range]?.start;
  const invalid = !!(data && onInspect && (!inspection || (house && !venue) || (committed && active < 0 && !anniversary)));
  useLayoutEffect(() => {
    const el = boxRef.current;
    if (!el) return;
    if (el.clientWidth) setWidth(Math.max(240, el.clientWidth));
    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(240, Math.round(e.contentRect.width))));
    ro.observe(el);
    return () => ro.disconnect();
  }, [data != null, invalid]);
  const traces = useMemo(() => data && !venue ? data.venues.map(v => ({
    house: v.house, points: visiblePoints(data, range, v),
  })) : [], [data, range, venue]);
  const { H_LINE, H_VOL } = heights(width);
  const val = useCallback((p: PacePoint) => (measure === 'usd' ? p.paceUsd : p.paceN), [measure]);
  const vol = useCallback((p: PacePoint) => (measure === 'usd' ? p.usd : p.n), [measure]);
  const geo = useMemo(() => {
    if (pts.length < 2) return null;
    const vals = pts.map(val).filter((v): v is number => v != null);
    if (!vals.length) return null;
    let lo = traces.length ? 0 : Math.min(...vals), hi = Math.max(...vals);
    if (hi === lo) { hi += Math.max(1, hi * 0.05); lo = Math.max(0, lo - Math.max(1, lo * 0.05)); }
    const pad = (hi - lo) * 0.08;
    lo = Math.max(0, lo - pad); hi += pad;
    const vmax = Math.max(1, ...pts.map(vol));
    const step = width / (pts.length - 1);
    const x = (i: number) => i * step;
    const y = (v: number) => H_LINE - ((v - lo) / (hi - lo)) * H_LINE;
    const draw = (points: PacePoint[]) => {
      let path = '', next = 'M';
      points.forEach((p, i) => {
        const v = val(p);
        if (v == null) { next = 'M'; return; }
        path += next + x(i).toFixed(1) + ',' + y(v).toFixed(1);
        next = 'L';
      });
      return path;
    };
    const lines = traces.map(t => ({ house: t.house, path: draw(t.points) }));
    const settleIdx = data?.settlingFrom ? pts.findIndex((p) => p.day >= data.settlingFrom!) : -1;
    return { lo, hi, vmax, step, x, y, path: draw(pts), lines, settleIdx };
  }, [pts, traces, val, vol, width, data?.settlingFrom, H_LINE]);

  const indexAt = useCallback((clientX: number) => {
    const el = boxRef.current;
    if (!el || !geo) return null;
    const rect = el.getBoundingClientRect();
    return Math.max(0, Math.min(pts.length - 1, Math.round((clientX - rect.left) / geo.step)));
  }, [geo, pts.length]);
  const bars = useMemo(() => {
    if (!geo) return null;
    const bw = Math.max(1, geo.step - (geo.step > 4 ? 1 : 0));
    return pts.map((p, i) => {
      const h = (vol(p) / geo.vmax) * H_VOL;
      return h > 0 ? <rect key={p.day} className="market-line__bar" x={geo.x(i) - bw / 2}
        y={H_LINE + GAP + H_VOL - h} width={bw} height={h} /> : null;
    });
  }, [pts, geo, vol, H_LINE, H_VOL]);

  const commit = (index: number | null, bar: boolean) => {
    if (!data || !onInspect || index === null || !pts[index]) return;
    const day = pts[index].day;
    const choices = buckets(data, venue, range, day);
    const choice = choices.find(c => c.view === (bar ? weekly ? 'week' : 'day' : 'window'));
    if (!choice) return; // Still settling, or too little history for this line point.
    // Keep the cursor here until the router supplies the committed day.
    // Clearing it now would start the next arrow at the chart's far edge.
    setPreview(index);
    if (committed?.day !== day || committed.view !== choice.view) {
      if (committed?.day !== day) pendingPoint.current = { day, index };
      changeView({ ...freshInspection(selected), pin: { day, view: choice.view } });
    }
  };
  const drag = useRef<{ id: number; bar: boolean } | null>(null);
  const cancel = () => { drag.current = null; setPreview(null); };
  const onDown = (e: React.PointerEvent) => {
    if (e.button !== 0 || drag.current || !geo) return;
    drag.current = { id: e.pointerId, bar: e.clientY - e.currentTarget.getBoundingClientRect().top >= H_LINE + GAP };
    (e.currentTarget as Element).setPointerCapture?.(e.pointerId);
    setPreview(indexAt(e.clientX));
  };
  const onMove = (e: React.PointerEvent) => {
    if (drag.current ? drag.current.id === e.pointerId : e.pointerType === 'mouse') setPreview(indexAt(e.clientX));
  };
  const onUp = (e: React.PointerEvent) => {
    if (!drag.current || e.pointerId !== drag.current.id) return;
    const { bar } = drag.current;
    drag.current = null;
    commit(indexAt(e.clientX), bar);
  };
  const onKey = (e: React.KeyboardEvent) => {
    if (!pts.length) return;
    const cur = pin ?? pts.length - 1;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      e.preventDefault();
      setPreview(Math.max(0, Math.min(pts.length - 1, cur + (e.key === 'ArrowLeft' ? -1 : 1))));
    } else if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      commit(pin ?? pts.findIndex(p => p.day === data?.lastSettled), e.key === ' ');
    } else if (e.key === 'Escape') {
      cancel();
      if (committed) changeView({ ...freshInspection(selected), pin: null });
    }
  };

  const representedFrom = committed ? offsetDay(committed.day,
    committed.view === 'out' ? -30 : committed.view === 'window' ? -29 : committed.view === 'week' ? -6 : 0) : '';
  const firstInView = useMemo(() => representedFrom ? pts.findIndex(p => p.day >= representedFrom) : -1,
    [pts, representedFrom]);

  if (!data && !loading) return (
    <section className="market-line__retry" aria-label={`${scopeLabel} market line`}>
      <span role="status">{scopeLabel} · Chart unavailable</span>
      <button type="button" onClick={retry}>Retry chart</button>
    </section>
  );
  if (invalid) return (
    <section className="market-line__retry">
      <span role="status">{committed ? dayLabel(committed.day, true) + ' · ' : ''}This selection is outside the available chart.{weekly && ' Weekly dates move with the latest results.'}</span>
      <button type="button" onClick={() => changeView(initialInspection)}>Reset chart</button>
    </section>
  );
  const r = data?.ranges[range];
  const e = venue ? venue.ranges[range] : r;
  const endpoint = venue ? venue.days.find(p => p.day === r?.end) : null;
  const latest = venue ? (endpoint ? val(endpoint) : null) : r ? (measure === 'usd' ? r.paceUsdEnd : r.paceNEnd) : null;
  const reported = e && range !== 'all' ? (measure === 'usd' ? e.changeUsd : e.changeN) : null;
  const base = measure === 'usd' ? e?.usd30Start : e?.n30Start;
  const now = measure === 'usd' ? e?.usd30End : e?.n30End;
  // Respect SQL's comparison gate. Format from unrounded amounts to avoid double rounding.
  const change = reported != null && base && now != null ? now / base - 1 : reported;
  const displayedChange = measure === 'usd' && change != null ? preciseChange(change) : changeText(change);
  const pinned = pin != null ? pts[pin] : null;
  const unavailableRange = (key: MarketRange) => exclude && (key === 'all' || key === '5y');
  const pinnedSettling = !!(pinned && data?.settlingFrom && pinned.day >= data.settlingFrom);
  const tone = (name: string) => 'market-line__ink-' + data?.houses.indexOf(name);
  const total = measure === 'usd' ? r?.usd30End : r?.n30End;
  const share = (v: Venue) => {
    const end = v.ranges[range];
    const value = measure === 'usd' ? end?.usd30End : end?.n30End;
    return total && value != null ? (value > 0 && value / total < 0.001 ? '<0.1%' : (100 * value / total).toFixed(value ? 1 : 0) + '%') : '';
  };

  return (
    <section className="market-line" aria-busy={loading && !!onInspect} aria-label={`${scopeLabel} market line`}>
      {broaderScope && <div className="market-line__scope">{scopeLabel} · All model years and variants</div>}
      <div className="market-line__head">
        <div className="market-line__face" aria-live="polite">
          {pinned ? <>
            <span className="market-line__value">{pinnedSettling ? (measure === 'usd' ? money(pinned.usd) : count(pinned.n) + ' records') : paceText(val(pinned), measure)}</span>
            <span className="market-line__sub">
              {dayLabel(pinned.day, true)} · {pinnedSettling ? 'results still arriving'
                : `${measure === 'usd' ? money(pinned.usd) : pinned.n.toLocaleString('en-US')} ${measure === 'usd' ? 'USD' : 'records'} ${weekly ? 'that week' : 'that day'}`}
            </span>
          </> : <>
            <span className="market-line__value">{paceText(latest, measure)}</span>
            <span className="market-line__sub">
              {e && !e.enough ? <span className="market-line__few">too few to tell</span>
                : change != null && <span className="market-line__change">{displayedChange} vs {dayLabel(r!.start, true)}</span>}
              {r && <span className="market-line__period">{data!.windowDays}-day avg to {dayLabel(r.end)}</span>}
            </span>
          </>}
        </div>
        <div className="market-line__controls">
          <div className="market-line__seg" role="group" aria-label="Measure">
            {(['sales', 'usd'] as const).map((m) => (
              <button key={m} type="button" aria-pressed={measure === m} onClick={() => changeView({ ...selected, measure: m })}>{m === 'sales' ? 'Records' : 'Dollars'}</button>
            ))}
          </div>
          <select className="market-line__range" aria-label="Chart range" value={range}
            onChange={event => { if (isMarketRange(event.currentTarget.value)) onRange(event.currentTarget.value); }}>
            {MARKET_RANGES.map(x => <option key={x.key} value={x.key} disabled={unavailableRange(x.key)}>{x.label}</option>)}
          </select>
          <div className="market-line__seg" role="group" aria-label="Range">
            {MARKET_RANGES.map((x) => (
              <button key={x.key} type="button" aria-pressed={range === x.key} disabled={unavailableRange(x.key)} onClick={() => onRange(x.key)}>{x.label}</button>
            ))}
          </div>
        </div>
      </div>
      {data && r && data.venues.length > 0 && (
        <div className="market-line__legend" role="group" aria-label={`Venue share of latest ${data.windowDays} days in ${measure === 'usd' ? 'dollars' : 'records'}`}>
          <button type="button" aria-pressed={!venue} onClick={() => setHouse(null)}>Combined</button>
          {data.venues.map(v => <button key={v.house} className={tone(v.house)} type="button"
            data-omitted={exclude && house === v.house || undefined}
            aria-label={v.house + ' ' + share(v) + (exclude && house === v.house ? ' excluded' : '')} aria-pressed={venue === v}
            disabled={!v.ranges[range]} onClick={() => setHouse(venue === v ? null : v.house)}>
            {v.house === 'Bring a Trailer' ? <><span className="market-line__full">Bring a Trailer</span><abbr title="Bring a Trailer">BaT</abbr></> : v.house}
            <span className="market-line__share">{share(v)}</span>
          </button>)}
        </div>
      )}
      {exclude && house && <div className="market-line__exclusion">
        <strong>Without {house}</strong>
        <span>Daily ranges only</span>
        <button type="button" onClick={() => setHouse(null)}>Restore</button>
      </div>}
      <div ref={boxRef} className="market-line__plot" tabIndex={0} role="img"
        aria-label={`${scopeLabel} · ${venue?.house ?? 'Measured auctions'} · ${paceText(latest, measure)}${change != null && e?.enough ? `, ${displayedChange} over ${range.toUpperCase()}` : ''}. Arrow keys read each ${weekly ? 'week' : 'day'}. Enter opens the rolling window, Space opens the bar.`}
        onPointerDown={onDown} onPointerMove={onMove} onPointerUp={onUp} onPointerCancel={cancel} onBlur={cancel}
        onPointerLeave={(e) => { if (e.pointerType === 'mouse' && !drag.current) setPreview(null); }} onKeyDown={onKey}>
        {geo ? (
          <svg width={width} height={H_LINE + GAP + H_VOL} viewBox={`0 0 ${width} ${H_LINE + GAP + H_VOL}`} aria-hidden="true">
            {committed && active >= 0 && firstInView >= 0 &&
              (committed.view !== 'out' || pts[firstInView]?.day === representedFrom) && (
                <rect className="market-line__selection" x={Math.max(0, geo.x(firstInView) - geo.step / 2)}
                  y="0" height={H_LINE + GAP + H_VOL}
                  width={Math.max(3, (committed.view === 'out' ? 1 : active - firstInView + 1) * geo.step)} />
            )}
            {geo.settleIdx >= 0 && (
              <rect className="market-line__settling" x={Math.max(0, geo.x(geo.settleIdx) - geo.step / 2)} y={0}
                width={width - Math.max(0, geo.x(geo.settleIdx) - geo.step / 2)} height={H_LINE + GAP + H_VOL} />
            )}
            {[geo.lo, (geo.lo + geo.hi) / 2, geo.hi].map((v, i) => (
              <g key={i}>
                <line className="market-line__grid" x1={0} x2={width} y1={geo.y(v)} y2={geo.y(v)} />
                <text className="market-line__tick" x={width - 2} y={Math.max(10, geo.y(v) - 3)} textAnchor="end">
                  {measure === 'usd' ? money(v) : v >= 10 ? Math.round(v) : v.toFixed(1)}
                </text>
              </g>
            ))}
            <path className={`market-line__path ${venue ? tone(venue.house) : ''}`} d={geo.path} />
            {geo.lines.map(line => <path key={line.house} data-venue={line.house}
              className={`market-line__trace ${tone(line.house)}`} d={line.path} />)}
            {bars}
            {pin != null && pts[pin] && (
              <g>
                <line className="market-line__cross" x1={geo.x(pin)} x2={geo.x(pin)} y1={0} y2={H_LINE + GAP + H_VOL} />
                {val(pts[pin]) != null && <circle className="market-line__dot" cx={geo.x(pin)} cy={geo.y(val(pts[pin])!)} r={4} />}
              </g>
            )}
          </svg>
        ) : <div className="market-line__empty" style={{ height: H_LINE + GAP + H_VOL }}>{loading ? 'reading…' : 'no priced records in this range'}</div>}
      </div>
      <div className="market-line__foot">
        <span>{pts[0] ? dayLabel(pts[0].day, true) : ''}</span>
        <span>{venue?.house ?? (data?.venues.length ? `Auction mix · ${data.windowDays}-day ${measure === 'usd' ? 'dollars' : 'records'}` : data?.houses.join(', '))}{data?.settlingFrom ? ` · settling from ${dayLabel(data.settlingFrom)}` : ''}</span>
        <span>{pts.length ? dayLabel(pts[pts.length - 1].day, true) : ''}</span>
      </div>
      {onInspect && data?.asOf && data.lastSettled && r && (
        <Suspense fallback={<div className="market-line__loading" />}>
          <MarketInspection data={data} range={range} venue={venue} scopeLabel={scopeLabel}
            brand={brand} familyKey={familyKey} selected={selected} points={pts}
            onChange={onInspect} onRefresh={retry} />
        </Suspense>
      )}
      {r && data && <PaceContext data={data} r={r} range={range} measure={measure} venue={venue} />}
    </section>
  );
}
