import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import './MarketLine.css';

// The market line (owner, 2026-12-10: "follow the stand line graph method showing the immediate numbers"): one line per
// drill scope, the range buttons zoom it. Every number comes from market_pace_series (20261210113300): trailing 30-day
// sales and dollars per day at the measured houses, the settling days (lots ended and not landed) and the change of
// pace from the start of the visible range to the last settled day. The page computes no value; it picks and draws.

export type MarketRange = '1w' | '1m' | '3m' | '1y' | '5y' | 'all';
export type PaceMeasure = 'sales' | 'usd';
export const MARKET_RANGES: { key: MarketRange; label: string }[] = [
  { key: '1w', label: '1W' }, { key: '1m', label: '1M' }, { key: '3m', label: '3M' },
  { key: '1y', label: '1Y' }, { key: '5y', label: '5Y' }, { key: 'all', label: 'ALL' },
];
export const isMarketRange = (v: unknown): v is MarketRange => MARKET_RANGES.some((r) => r.key === v);
/** Ranges under a year: the map shows plain figures for them, never a colored move (owner, 2026-12-10). */
export const isShortRange = (r: MarketRange) => r === '1w' || r === '1m' || r === '3m';

/** [day, sales, dollars, pace sales/day, pace $/day]; a settling day carries counts and no pace. */
export type PacePoint = { day: string; n: number; usd: number; paceN: number | null; paceUsd: number | null };
type HouseCount = { house: string; recent: number; base: number };
type PaceSample = { allSources: number; byHouse: HouseCount[]; movement: { house: string; change: number; others: number } | null };
export type PaceRange = {
  n30Start: number | null; n30End: number | null; sample: PaceSample | null;
  start: string; end: string; paceNStart: number | null; paceNEnd: number | null;
  paceUsdStart: number | null; paceUsdEnd: number | null; changeN: number | null; changeUsd: number | null;
  sold: number; usd: number; enough: boolean;
};
export type PaceSeries = {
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
  return { allSources: s.all_sources as number, byHouse, movement };
}

function points(raw: unknown): PacePoint[] {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap((r) => {
    if (!Array.isArray(r) || typeof r[0] !== 'string') return [];
    return [{ day: r[0], n: num(r[1]) ?? 0, usd: num(r[2]) ?? 0, paceN: num(r[3]), paceUsd: num(r[4]) }];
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
      n30Start: num(r.n30_start), n30End: num(r.n30_end), sample: sampleOf(r.sample, r.end),
      start: str(r.start)!, end: str(r.end) ?? str(r.start)!,
      paceNStart: num(r.pace_n_start), paceNEnd: num(r.pace_n_end),
      paceUsdStart: num(r.pace_usd_start), paceUsdEnd: num(r.pace_usd_end),
      changeN: num(r.change_n), changeUsd: num(r.change_usd),
      sold: num(r.sold) ?? 0, usd: num(r.usd) ?? 0, enough: r.enough === true,
    };
  }
  return {
    houses: Array.isArray(v.houses) ? v.houses.filter((h): h is string => typeof h === 'string') : [],
    asOf: str(v.as_of), settlingFrom: str(v.settling_from), lastSettled: str(v.last_settled),
    windowDays: num(v.window_days) ?? 30, days: points(v.days), weeks: points(v.weeks), ranges,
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
    retry: () => setAttempt((n) => n + 1) };
}

/** The points a range draws: daily up to a year, weekly beyond; settling days included (shaded), before the start not. */
export function visiblePoints(s: PaceSeries, range: MarketRange): PacePoint[] {
  const r = s.ranges[range];
  const start = r?.start ?? null;
  const src = range === '5y' || range === 'all' ? s.weeks : s.days;
  const tail = range === '5y' || range === 'all' ? s.days.filter((p) => s.settlingFrom != null && p.day >= s.settlingFrom) : [];
  return [...src, ...tail].filter((p) => start == null || p.day >= start);
}

const money = (n: number) => n >= 1e9 ? `$${(n / 1e9).toFixed(1)}B` : n >= 1e6 ? `$${(n / 1e6).toFixed(n >= 1e8 ? 0 : 1)}M`
  : n >= 1e3 ? `$${Math.round(n / 1e3)}K` : `$${Math.round(n)}`;
export const paceText = (v: number | null, m: PaceMeasure) => v == null ? '—'
  : m === 'usd' ? `${money(v)}/day` : `${v >= 10 ? Math.round(v).toLocaleString('en-US') : v.toFixed(1)} sales/day`;
export const changeText = (c: number | null) => c == null ? '' : Math.round(c * 1000) === 0 ? '0.0%'
  : `${c > 0 ? '▲' : '▼'}${Math.abs(c * 100).toFixed(Math.abs(c) < 0.1 ? 1 : 0)}%`;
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

function PaceContext({ r, range, days, measure }: { r: PaceRange; range: MarketRange; days: number; measure: PaceMeasure }) {
  if (r.n30End == null) return null;
  const { sample } = r;
  const mix = houseMovement(r, range, measure);
  const compare = range !== 'all' && r.n30Start != null;
  return (
    <details className="market-line__sample">
      <summary>{r.n30End.toLocaleString('en-US')} {sample
        ? `of ${sample.allSources.toLocaleString('en-US')} priced sales`
        : 'measured sales'} · {days} days
        {mix && <span className="market-line__mix">{mix}</span>}
      </summary>
      <strong>Latest {days}-day average through {dayLabel(r.end, true)}</strong>
      {sample ? <>
        <div>Measured auction houses out of dated, priced vehicle records on this Nuke market chart. Total market share unknown.</div>
        {compare && <div>Compared with {r.n30Start!.toLocaleString('en-US')} measured sales in the {days} days through {dayLabel(r.start, true)}</div>}
        {mix && <div>Change in recorded sales against the earlier window. A zero can mean missing coverage.</div>}
        <table aria-label="Measured sales by house">
          <thead><tr><th>House</th>{compare && <th>Earlier</th>}<th>Latest</th></tr></thead>
          <tbody>{sample.byHouse.map((h) => <tr key={h.house}>
            <th scope="row">{h.house}</th>{compare && <td>{h.base.toLocaleString('en-US')}</td>}<td>{h.recent.toLocaleString('en-US')}</td>
          </tr>)}</tbody>
        </table>
      </> : <div>Wider sample unavailable</div>}
    </details>
  );
}

const GAP = 6;
/** Plot heights: a phone keeps the map in reach under the line. */
const heights = (width: number) => (width < 520 ? { H_LINE: 96, H_VOL: 24 } : { H_LINE: 150, H_VOL: 36 });

export default function MarketLine({ brand, familyKey, scopeLabel, range, onRange }: {
  brand: string | null; familyKey: string | null; scopeLabel: string; range: MarketRange; onRange: (r: MarketRange) => void;
}) {
  const { data, loading, retry } = useMarketPace(brand, familyKey);
  const [measure, setMeasure] = useState<PaceMeasure>('sales');
  const [pin, setPin] = useState<number | null>(null);
  const boxRef = useRef<HTMLDivElement | null>(null);
  const [width, setWidth] = useState(640);
  useEffect(() => {
    const el = boxRef.current;
    if (!el || typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(([e]) => setWidth(Math.max(240, Math.round(e.contentRect.width))));
    ro.observe(el);
    return () => ro.disconnect();
  }, [data != null]);
  useEffect(() => setPin(null), [range, brand, familyKey, measure]);

  const pts = useMemo(() => (data ? visiblePoints(data, range) : []), [data, range]);
  const { H_LINE, H_VOL } = heights(width);
  const val = useCallback((p: PacePoint) => (measure === 'usd' ? p.paceUsd : p.paceN), [measure]);
  const vol = useCallback((p: PacePoint) => (measure === 'usd' ? p.usd : p.n), [measure]);
  const geo = useMemo(() => {
    if (pts.length < 2) return null;
    const vals = pts.map(val).filter((v): v is number => v != null);
    if (!vals.length) return null;
    let lo = Math.min(...vals), hi = Math.max(...vals);
    if (hi === lo) { hi += Math.max(1, hi * 0.05); lo = Math.max(0, lo - Math.max(1, lo * 0.05)); }
    const pad = (hi - lo) * 0.08;
    lo = Math.max(0, lo - pad); hi += pad;
    const vmax = Math.max(1, ...pts.map(vol));
    const step = width / (pts.length - 1);
    const x = (i: number) => i * step;
    const y = (v: number) => H_LINE - ((v - lo) / (hi - lo)) * H_LINE;
    let path = '';
    pts.forEach((p, i) => {
      const v = val(p);
      if (v == null) return;
      path += `${path ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`;
    });
    const settleIdx = data?.settlingFrom ? pts.findIndex((p) => p.day >= data.settlingFrom!) : -1;
    return { lo, hi, vmax, step, x, y, path, settleIdx };
  }, [pts, val, vol, width, data?.settlingFrom, H_LINE]);

  const indexAt = useCallback((clientX: number) => {
    const el = boxRef.current;
    if (!el || !geo) return null;
    const rect = el.getBoundingClientRect();
    return Math.max(0, Math.min(pts.length - 1, Math.round((clientX - rect.left) / geo.step)));
  }, [geo, pts.length]);
  const dragging = useRef(false);
  const onDown = (e: React.PointerEvent) => {
    dragging.current = true;
    (e.currentTarget as Element).setPointerCapture?.(e.pointerId);
    setPin(indexAt(e.clientX));
  };
  const onMove = (e: React.PointerEvent) => {
    if (dragging.current || e.pointerType === 'mouse') setPin(indexAt(e.clientX));
  };
  const onUp = () => { dragging.current = false; };
  const onKey = (e: React.KeyboardEvent) => {
    if (!pts.length) return;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      e.preventDefault();
      const cur = pin ?? pts.length - 1;
      setPin(Math.max(0, Math.min(pts.length - 1, cur + (e.key === 'ArrowLeft' ? -1 : 1))));
    } else if (e.key === 'Escape') setPin(null);
  };

  if (!data && !loading) return (
    <section className="market-line__retry" aria-label={`${scopeLabel} market line`}>
      <span role="status">{scopeLabel} · Sales pace unavailable</span>
      <button type="button" onClick={retry}>Retry sales pace</button>
    </section>
  );
  const r = data?.ranges[range];
  const latest = r ? (measure === 'usd' ? r.paceUsdEnd : r.paceNEnd) : null;
  const change = r ? (measure === 'usd' ? r.changeUsd : r.changeN) : null;
  const pinned = pin != null ? pts[pin] : null;
  const pinnedSettling = !!(pinned && data?.settlingFrom && pinned.day >= data.settlingFrom);
  const weekly = range === '5y' || range === 'all';
  const houses = data?.houses.join(', ') ?? '';

  return (
    <section className="market-line" aria-label={`${scopeLabel} market line`}>
      <div className="market-line__head">
        <div className="market-line__face" aria-live="polite">
          {pinned ? <>
            <span className="market-line__value">{pinnedSettling ? `${pinned.n} sold` : paceText(val(pinned), measure)}</span>
            <span className="market-line__sub">
              {dayLabel(pinned.day, true)} · {pinnedSettling ? 'settling: lots ended and not all landed'
                : `${measure === 'usd' ? money(pinned.usd) : pinned.n.toLocaleString('en-US')} ${measure === 'usd' ? 'sold' : 'sales'} ${weekly ? 'that week' : 'that day'}`}
            </span>
          </> : <>
            <span className="market-line__value">{paceText(latest, measure)}</span>
            <span className="market-line__sub">
              {r && !r.enough ? <span className="market-line__few">too few to tell</span>
                : change != null && <span className="market-line__change">{changeText(change)}</span>}
              {r ? ` ${MARKET_RANGES.find((x) => x.key === range)?.label} · ${data!.windowDays}-day average to ${dayLabel(r.end)}` : ''}
            </span>
          </>}
        </div>
        <div className="market-line__controls">
          <div className="market-line__seg" role="group" aria-label="Measure">
            {(['sales', 'usd'] as const).map((m) => (
              <button key={m} type="button" aria-pressed={measure === m} onClick={() => setMeasure(m)}>{m === 'sales' ? 'Sales' : 'Dollars'}</button>
            ))}
          </div>
          <div className="market-line__seg" role="group" aria-label="Range">
            {MARKET_RANGES.map((x) => (
              <button key={x.key} type="button" aria-pressed={range === x.key} onClick={() => onRange(x.key)}>{x.label}</button>
            ))}
          </div>
        </div>
      </div>
      {r && data && <PaceContext r={r} range={range} days={data.windowDays} measure={measure} />}
      <div ref={boxRef} className="market-line__plot" tabIndex={0} role="img"
        aria-label={`${scopeLabel}: ${paceText(latest, measure)}${change != null && r?.enough ? `, ${changeText(change)} over ${range.toUpperCase()}` : ''}. Arrow keys read each day.`}
        onPointerDown={onDown} onPointerMove={onMove} onPointerUp={onUp} onPointerCancel={onUp}
        onPointerLeave={(e) => { if (e.pointerType === 'mouse' && !dragging.current) setPin(null); }} onKeyDown={onKey}>
        {geo ? (
          <svg width={width} height={H_LINE + GAP + H_VOL} viewBox={`0 0 ${width} ${H_LINE + GAP + H_VOL}`} aria-hidden="true">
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
            <path className="market-line__path" d={geo.path} />
            {pts.map((p, i) => {
              const h = (vol(p) / geo.vmax) * H_VOL;
              const bw = Math.max(1, geo.step - (geo.step > 4 ? 1 : 0));
              return h > 0 ? <rect key={p.day} className="market-line__bar" x={geo.x(i) - bw / 2} y={H_LINE + GAP + H_VOL - h} width={bw} height={h} /> : null;
            })}
            {pin != null && pts[pin] && (
              <g>
                <line className="market-line__cross" x1={geo.x(pin)} x2={geo.x(pin)} y1={0} y2={H_LINE + GAP + H_VOL} />
                {val(pts[pin]) != null && <circle className="market-line__dot" cx={geo.x(pin)} cy={geo.y(val(pts[pin])!)} r={4} />}
              </g>
            )}
          </svg>
        ) : <div className="market-line__empty" style={{ height: H_LINE + GAP + H_VOL }}>{loading ? 'reading…' : 'no measured sales in this range'}</div>}
      </div>
      <div className="market-line__foot">
        <span>{pts[0] ? dayLabel(pts[0].day, true) : ''}</span>
        <span>{houses ? `measured at ${houses}` : ''}{data?.settlingFrom ? ` · settling from ${dayLabel(data.settlingFrom)}` : ''}</span>
        <span>{pts.length ? dayLabel(pts[pts.length - 1].day, true) : ''}</span>
      </div>
    </section>
  );
}
