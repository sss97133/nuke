import React, { useLayoutEffect, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { Text } from '../../kit';
import { houseName, recordedUsdBid, usdBid, type LiveAuction } from './useMarketPulse';
import { sourceLogoInk } from './sourceLogoInk';

// Each house's share of the board over time, and each house's own week-over-week comparison. Both read one series:
// live_board_snapshots (migration 20261022073000), recorded every 15 minutes from its first day. Nothing is backfilled:
// the chart says where its history starts, and a house has a week-ago comparison only once its own series is a week old.

// bidUsd is the dollar-denominated bids only; bidUsdConverted adds bids in other currencies at the rate of the reading's
// date (null on readings before converted recording began, 2026-11-08; nothing is backfilled).
export interface SharePoint { at: number; house: string; bidUsd: number; lots: number; lotsWithBid: number; bidUsdConverted: number | null; lotsUnconverted?: number | null }
export interface HouseWeekAgo { at: number; bidUsd: number; lots: number; lotsWithBid: number; bidUsdConverted: number | null; lotsUnconverted?: number | null }
export interface HouseShareData {
  firstAt: number | null;
  /** The first reading with converted dollars, or null before any. */
  convertedFirstAt: number | null;
  firstAtByHouse: Record<string, number>;
  points: SharePoint[];
  weekAgo: Record<string, HouseWeekAgo>;
}

export async function fetchHouseShare(): Promise<HouseShareData> {
  const { data, error } = await supabase.rpc('live_board_share', { p_hours: 168 });
  if (error) throw error;
  const rows = (Array.isArray(data?.points) ? data.points : []) as [string, string, number | string, number, number, (number | string | null)?, (number | null)?][];
  const week = (data?.week_ago ?? {}) as Record<string, { at: string; bid_usd: number | string; lots: number; lots_with_bid: number; bid_usd_converted?: number | string | null; lots_unconverted?: number | null }>;
  const num = (v: unknown) => (v == null ? null : Number(v));
  const missed = (n: unknown, lots: number) => typeof n === 'number' && Number.isInteger(n) && n >= 0 && n <= lots ? n : null;
  const hasCoverage = data?.columns?.[6] === 'lots_unconverted';
  const firsts = (data?.first_at_by_house ?? {}) as Record<string, string>;
  return {
    firstAt: data?.first_at ? Date.parse(data.first_at) : null,
    convertedFirstAt: data?.converted_first_at ? Date.parse(data.converted_first_at) : null,
    firstAtByHouse: Object.fromEntries(Object.entries(firsts).map(([h, t]) => [h, Date.parse(t)])),
    points: rows.map(r => ({ at: Date.parse(r[0]), house: r[1], bidUsd: Number(r[2]), lots: Number(r[3]), lotsWithBid: Number(r[4]), bidUsdConverted: num(r[5]),
      lotsUnconverted: hasCoverage ? missed(r[6], r[4]) : null }))
      .filter(p => Number.isFinite(p.at)),
    weekAgo: Object.fromEntries(Object.entries(week).map(([h, w]) => [h, {
      at: Date.parse(w.at), bidUsd: Number(w.bid_usd), lots: Number(w.lots), lotsWithBid: Number(w.lots_with_bid), bidUsdConverted: num(w.bid_usd_converted),
      lotsUnconverted: missed(w.lots_unconverted, w.lots_with_bid) }])),
  };
}

const WEEK_MS = 7 * 86_400_000;

/** The dollar basis the history and week on week use: converted dollars once their own readings are a week old, so a week
 *  ago exists in the same unit; until then dollar-denominated bids only, the unit every older reading keeps. */
export function convertedBasis(data: HouseShareData | undefined, now: number): boolean {
  return data?.convertedFirstAt != null && now - data.convertedFirstAt >= WEEK_MS;
}

/** The share data in converted dollars: readings without them are left out, never mixed with dollar-only ones. */
export function onConvertedBasis(data: HouseShareData): HouseShareData {
  return {
    ...data,
    points: data.points.filter(p => p.bidUsdConverted != null).map(p => ({ ...p, bidUsd: p.bidUsdConverted as number })),
    weekAgo: Object.fromEntries(Object.entries(data.weekAgo).filter(([, w]) => w.bidUsdConverted != null)
      .map(([h, w]) => [h, { ...w, bidUsd: w.bidUsdConverted as number }])),
  };
}

/** The share data and a lot's dollar value on the basis now in force. Lot counts keep every reading. */
export function shareOnBasis(data: HouseShareData | undefined, now: number, measure: ShareMeasure = 'bids') {
  const converted = measure === 'bids' && convertedBasis(data, now);
  return {
    converted,
    data: converted && data ? onConvertedBasis(data) : data,
    bidOf: (a: LiveAuction) => (converted ? usdBid(a) : recordedUsdBid(a)) ?? 0,
  };
}

export function useHouseShare() {
  return useQuery({ queryKey: ['live-board-share'], queryFn: fetchHouseShare, staleTime: 5 * 60_000, refetchInterval: 5 * 60_000, retry: 1 });
}

/** The file name of a house's mark in public/source-logos. */
export function houseLogoSlug(house: string): string {
  return house === 'bringatrailer' ? 'bat' : house;
}

/** A house's own logo, or its name when it has none hosted. The name is always the accessible label. */
export function HouseMark({ house, short = true, height = 18 }: { house: string; short?: boolean; height?: number }) {
  const [missing, setMissing] = useState(false);
  const name = houseName(house, short);
  const src = `/source-logos/${houseLogoSlug(house)}.png`;
  if (missing) return <Text role="label" className="market-house-mark market-house-mark--name">{name}</Text>;
  return <img className={`market-house-mark market-house-mark--${sourceLogoInk(src) ?? 'color'}`} src={src} alt={name} title={name}
    height={height} loading="lazy" onError={() => setMissing(true)} />;
}

export type ShareMeasure = 'bids' | 'lots';

/** One reading per timestamp across every house: the board's total, as a price chart reads it. */
interface ChartReading { t: number; v: number; omitted?: number }

export function totalSeries(points: SharePoint[], measure: ShareMeasure): ChartReading[] {
  const byTime = new Map<number, ChartReading>();
  for (const p of points) {
    const row: ChartReading = byTime.get(p.at) ?? { t: p.at, v: 0 };
    row.v += measure === 'bids' ? p.bidUsd : p.lots;
    if (measure === 'bids' && p.lotsUnconverted) row.omitted = (row.omitted ?? 0) + p.lotsUnconverted;
    byTime.set(p.at, row);
  }
  return [...byTime.values()].sort((a, b) => a.t - b.t);
}

/** One house's readings. */
export function houseSeries(points: SharePoint[], house: string, measure: ShareMeasure): ChartReading[] {
  return totalSeries(points.filter(p => p.house === house), measure);
}

/** The house's change against its own reading a week ago, or null while its own series is younger than a week. */
export function houseWeekChange(house: string, now: number, measure: ShareMeasure, data: HouseShareData | undefined): number | null {
  const w = data?.weekAgo[house];
  if (!w || !now || (measure === 'bids' && w.lotsUnconverted)) return null;
  const before = measure === 'bids' ? w.bidUsd : w.lots;
  return before > 0 ? ((now - before) / before) * 100 : null;
}

export const RANGES = [
  { id: '6h', label: '6H', ms: 6 * 3_600_000 },
  { id: '1d', label: '1D', ms: 24 * 3_600_000 },
  { id: '1w', label: '1W', ms: 7 * 24 * 3_600_000 },
  { id: 'all', label: 'ALL', ms: Infinity },
] as const;
export type RangeId = typeof RANGES[number]['id'];

/** The readings inside a range, ending at the newest reading. */
export function inRange<T extends { t: number }>(series: T[], range: RangeId): T[] {
  if (series.length === 0) return series;
  const ms = RANGES.find(r => r.id === range)!.ms;
  const end = series[series.length - 1].t;
  return series.filter(x => x.t >= end - ms);
}

/** First-to-last change over the readings given, or null with fewer than two or a zero start. */
export function change(series: { v: number; omitted?: number }[]): { abs: number; pct: number } | null {
  if (series.length < 2 || !(series[0].v > 0) || series[0].omitted || series[series.length - 1].omitted) return null;
  const abs = series[series.length - 1].v - series[0].v;
  return { abs, pct: (abs / series[0].v) * 100 };
}

function stamp(ms: number): string {
  return new Date(ms).toLocaleString('en-US', { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}
function clock(ms: number): string {
  return new Date(ms).toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit' });
}
function span(ms: number): string {
  const d = ms / 86_400_000;
  return d >= 2 ? `${Math.floor(d)} days` : ms >= 3_600_000 * 2 ? `${Math.round(ms / 3_600_000)} h` : `${Math.max(1, Math.round(ms / 60_000))} min`;
}
function dollars(n: number, places = 1): string {
  return n >= 1_000_000 ? `$${(n / 1_000_000).toFixed(places)}M` : n >= 1_000 ? `$${(n / 1_000).toFixed(places > 0 ? 1 : 0)}K` : `$${Math.round(n)}`;
}
function valueText(n: number, measure: ShareMeasure, places = 2): string {
  return measure === 'bids' ? dollars(n, places) : Math.round(n).toLocaleString('en-US');
}
function signedPct(p: number): string { return `${p >= 0 ? '+' : ''}${p.toFixed(2)}%`; }

/** What unit the dollar history is in, and from which day converted readings exist. */
export function basisNote(converted: boolean, convertedFirstAt: number | null): string {
  const day = convertedFirstAt != null ? new Date(convertedFirstAt).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : null;
  if (converted && day) return `Dollars include bids in other currencies at the published rate of each reading's date; converted readings start ${day}, and earlier readings are not shown in this unit.`;
  return `Bids recorded in dollars only, the unit these readings keep; the headline also adds bids in other currencies at published rates.${day ? ` Converted readings start ${day}; the history switches to them once they hold a week.` : ''}`;
}

const H = 260, PAD_R = 70, PAD_B = 22, PAD_T = 10;

/** Decimals for an axis in millions or thousands so neighbouring ticks never read the same. */
function axisPlaces(step: number, top: number, measure: ShareMeasure): number {
  if (measure !== 'bids' || !(step > 0)) return 0;
  const unit = top >= 1_000_000 ? 1_000_000 : 1_000;
  return Math.min(3, Math.max(1, Math.ceil(-Math.log10(step / unit)) + 0));
}

/** A price chart of one series: a line and soft area in green when the range is up and red when down, a dashed last-price
 *  line with its tag on the right axis, a price grid and a time axis, and a crosshair that reads the value under the pointer. */
export function PriceChart({ series, measure, up }: { series: ChartReading[]; measure: ShareMeasure; up: boolean | null }) {
  const [hover, setHover] = useState<number | null>(null);
  // Drawn at its real pixel width so the labels keep their size on any screen.
  const ref = useRef<SVGSVGElement>(null);
  const [width, setWidth] = useState(760);
  useLayoutEffect(() => {
    const node = ref.current;
    if (!node || typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(entries => { const w = Math.round(entries[0]?.contentRect.width ?? 0); if (w > 0) setWidth(w); });
    ro.observe(node);
    return () => ro.disconnect();
  }, []);
  const W = Math.max(320, width);
  const lo0 = Math.min(...series.map(x => x.v)), hi0 = Math.max(...series.map(x => x.v));
  const pad = (hi0 - lo0) * 0.12 || hi0 * 0.02 || 1;
  const lo = lo0 - pad, hi = hi0 + pad;
  const t0 = series[0].t, t1 = series[series.length - 1].t;
  const px = (t: number) => ((t - t0) / Math.max(1, t1 - t0)) * (W - PAD_R);
  const py = (v: number) => PAD_T + (1 - (v - lo) / (hi - lo)) * (H - PAD_T - PAD_B);
  const pts = series.map(x => `${px(x.t).toFixed(1)},${py(x.v).toFixed(1)}`);
  const last = series[series.length - 1];
  const color = up == null ? 'currentColor' : up ? 'var(--success)' : 'var(--error)';
  const ticks = [0, 1, 2, 3].map(i => lo + ((hi - lo) * (i + 0.5)) / 4);
  const places = axisPlaces((hi - lo) / 4, hi, measure);
  const h = hover != null ? series[hover] : null;
  const onMove = (e: React.PointerEvent<SVGSVGElement>) => {
    const box = e.currentTarget.getBoundingClientRect();
    const x = ((e.clientX - box.left) / box.width) * W;
    let best = 0, bd = Infinity;
    series.forEach((s, i) => { const d = Math.abs(px(s.t) - x); if (d < bd) { bd = d; best = i; } });
    setHover(best);
  };
  return (
    <svg ref={ref} className="market-stock__chart" viewBox={`0 0 ${W} ${H}`} width="100%" height={H} role="img" onPointerMove={onMove} onPointerLeave={() => setHover(null)}
      aria-label={`${valueText(last.v, measure)} at ${stamp(last.t)}, ${stamp(t0)} to ${stamp(t1)}`}>
      {ticks.map((v, i) => <g key={i}><line className="market-stock__grid" x1="0" x2={W - PAD_R} y1={py(v)} y2={py(v)} />
        <text className="market-stock__tick" x={W - PAD_R + 6} y={py(v) + 3}>{valueText(v, measure, places)}</text></g>)}
      <polygon className="market-stock__area" style={{ fill: color }} points={`0,${H - PAD_B} ${pts.join(' ')} ${px(t1).toFixed(1)},${H - PAD_B}`} />
      <polyline className="market-stock__line" style={{ stroke: color }} points={pts.join(' ')} />
      <line className="market-stock__last" style={{ stroke: color }} x1="0" x2={W - PAD_R} y1={py(last.v)} y2={py(last.v)} />
      <rect x={W - PAD_R + 2} y={py(last.v) - 9} width={PAD_R - 2} height="18" style={{ fill: color }} />
      <text className="market-stock__tag" x={W - PAD_R + 6} y={py(last.v) + 4}>{valueText(last.v, measure, Math.max(2, places))}</text>
      <text className="market-stock__tick" x="0" y={H - 6}>{series.length > 1 && t1 - t0 < 86_400_000 * 1.5 ? clock(t0) : stamp(t0)}</text>
      <text className="market-stock__tick" x={W - PAD_R} y={H - 6} textAnchor="end">{series.length > 1 && t1 - t0 < 86_400_000 * 1.5 ? clock(t1) : stamp(t1)}</text>
      {series.filter(s => s.omitted).map(s =>
        <circle key={s.t} cx={px(s.t)} cy={py(s.v)} r="3" stroke="currentColor" fill="var(--surface)">
          <title>{stamp(s.t)} · {s.omitted} high {s.omitted === 1 ? 'bid' : 'bids'} left out</title>
        </circle>)}
      {h && <g>
        <line className="market-stock__cross" x1={px(h.t)} x2={px(h.t)} y1={PAD_T} y2={H - PAD_B} />
        <circle cx={px(h.t)} cy={py(h.v)} r="4" style={{ fill: color }} />
        <g transform={`translate(${Math.min(Math.max(px(h.t) - 70, 0), W - PAD_R - 140)},${PAD_T})`}>
          <rect className="market-stock__tip" width="140" height={h.omitted ? 48 : 34} />
          <text className="market-stock__tipv" x="8" y="15">{valueText(h.v, measure, 2)}</text>
          <text className="market-stock__tipt" x="8" y="28">{stamp(h.t)}</text>
          {h.omitted ? <text className="market-stock__tipt" x="8" y="41">{h.omitted} {h.omitted === 1 ? 'bid' : 'bids'} left out</text> : null}
        </g>
      </g>}
    </svg>
  );
}

/** A trend line without axes. `base` draws the comparison level as a dotted line (a stock app's previous close); `up` null
 *  draws it in the text colour, for a line with no comparison behind it. The caller sizes it with `className`. */
export function Spark({ series, up, base, className, label }: {
  series: { t: number; v: number }[]; up: boolean | null; base?: number | null; className?: string; label?: string;
}) {
  const cls = `market-stock__spark${className ? ` ${className}` : ''}`;
  if (series.length < 2) return <span className={`${cls} market-stock__spark--none`} aria-hidden="true">—</span>;
  const values = [...series.map(x => x.v), ...(base != null ? [base] : [])];
  const lo = Math.min(...values), hi = Math.max(...values);
  const t0 = series[0].t, t1 = series[series.length - 1].t;
  const y = (v: number) => (22 - ((v - lo) / Math.max(1e-9, hi - lo)) * 20).toFixed(2);
  const pts = series.map(x => `${(((x.t - t0) / Math.max(1, t1 - t0)) * 80).toFixed(2)},${y(x.v)}`).join(' ');
  const stroke = up == null ? 'var(--text)' : up ? 'var(--success)' : 'var(--error)';
  return <svg className={cls} viewBox="0 0 80 24" preserveAspectRatio="none" role={label ? 'img' : undefined} aria-label={label} aria-hidden={label ? undefined : true}>
    {label && <title>{label}</title>}
    {base != null && <line className="market-stock__spark-base" x1="0" x2="80" y1={y(base)} y2={y(base)} />}
    <polyline points={pts} style={{ stroke }} />
  </svg>;
}

/** What the clicked figure opens into, laid out like a market screen: the board's total as a price chart with range
 *  tabs, and under it a watchlist of the houses (mark, value, share, change, trend). The history starts the day it began
 *  recording and says so; a house with fewer than two readings in the range shows no change. */
export function HouseMarket({ measure, live, data: read, isError, now }: {
  measure: ShareMeasure; live: LiveAuction[]; data: HouseShareData | undefined; isError: boolean; now: number;
}) {
  const [range, setRange] = useState<RangeId>('1d');
  const { converted, data, bidOf } = shareOnBasis(read, now, measure);
  const valueOf = (a: LiveAuction) => (measure === 'bids' ? bidOf(a) : 1);
  const nowBy = new Map<string, number>();
  for (const a of live) nowBy.set(a.house, (nowBy.get(a.house) ?? 0) + valueOf(a));
  const total = [...nowBy.values()].reduce((a, b) => a + b, 0);
  const rows = [...nowBy.entries()].sort((a, b) => b[1] - a[1]);
  const all = totalSeries(data?.points ?? [], measure);
  const series = inRange(all, range);
  const ch = change(series);
  const partial = series.filter(r => r.omitted).length;
  const lastGap = series[series.length - 1]?.omitted;
  const incomplete = new Set(measure === 'bids' && converted ? live
    .filter(a => a.currentBid != null && a.currentBid > 0 && usdBid(a) == null)
    .map(a => a.house) : []);
  const up = (ch?.abs ?? 0) >= 0;
  const unit = measure === 'bids' ? 'Dollars bid' : 'Open lots';
  return (
    <section className="market-stock" aria-label={`${unit}, every house`}>
      <div className="market-stock__top">
        <div>
          <Text role="label">{unit} · every house</Text>
          {lastGap ? <Text role="caption"> · {lastGap} high {lastGap === 1 ? 'bid' : 'bids'} left out</Text> : null}
          <div className="market-stock__price">
            <Text role="figure">{valueText(series.length ? series[series.length - 1].v : total, measure, 2)}</Text>
            {ch ? <span className={`market-stock__chg ${up ? 'is-up' : 'is-down'}`}>{up ? '▲' : '▼'} {measure === 'bids' ? dollars(Math.abs(ch.abs), 2) : Math.round(Math.abs(ch.abs)).toLocaleString('en-US')} ({signedPct(ch.pct)})</span> : null}
          </div>
        </div>
        <div className="market-stock__ranges" role="group" aria-label="Time range">
          {RANGES.map(r => <button key={r.id} type="button" className="market-control" aria-pressed={range === r.id} onClick={() => setRange(r.id)}><Text role="label">{r.label}</Text></button>)}
        </div>
      </div>
      {series.length >= 2 ? <PriceChart series={series} measure={measure} up={ch ? up : null} /> : (
        <div className="market-stock__empty" role="status">
          <Text role="body">{isError ? 'The history could not be read.' : series.length === 1 ? 'One reading so far; the line draws from the next one (every 15 minutes).' : 'Recording starts now; the chart fills in as readings accumulate.'}</Text>
        </div>
      )}
      <Text role="caption" as="div" className="market-stock__note">
        {partial > 0 && series.length >= 2 && <>Circles mark {partial} {partial === 1 ? 'reading' : 'readings'} with high bids missing from the dollar total. </>}
        {data?.firstAt ? `Recorded every 15 minutes since ${stamp(data.firstAt)} (${span(now - data.firstAt)} of history). Nothing before that is estimated.` : ''}
        {measure === 'bids' ? ` ${basisNote(converted, read?.convertedFirstAt ?? null)}` : ''}
        {series.length >= 2 ? ` Showing ${span(series[series.length - 1].t - series[0].t)}.` : ''}
      </Text>
      <table className="market-stock__watch" aria-label="Houses">
        <thead><tr><th scope="col">House</th><th scope="col">{unit}</th><th scope="col">Share</th><th scope="col">Change</th><th scope="col">Week</th><th scope="col" aria-label="Trend" /></tr></thead>
        <tbody>
          {rows.map(([h, v]) => {
            const hs = inRange(houseSeries(data?.points ?? [], h, measure), range);
            const hc = change(hs);
            const hup = hc == null ? null : hc.abs >= 0;
            // Week on week: the house now against its own reading seven days ago, in the unit that reading keeps.
            const partialWeek = incomplete.has(h) || (measure === 'bids' && !!data?.weekAgo[h]?.lotsUnconverted);
            const wk = partialWeek ? null : houseWeekChange(h, v, measure, data);
            const since = read?.firstAtByHouse[h];
            return (
              <tr key={h}>
                <th scope="row"><HouseMark house={h} /></th>
                <td><Text role="measure" dense>{valueText(v, measure, 2)}</Text></td>
                <td><Text role="measure" dense>{total > 0 ? `${((v / total) * 100).toFixed(1)}%` : '—'}</Text></td>
                <td className={hc ? (hup ? 'is-up' : 'is-down') : ''}><Text role="measure" dense>{hc ? `${hup ? '▲' : '▼'} ${signedPct(hc.pct)}` : '—'}</Text></td>
                <td className={wk == null ? '' : wk >= 0 ? 'is-up' : 'is-down'}
                  title={partialWeek ? 'A high bid is missing from one of the dollar totals.' : wk != null ? `Now against its own reading at ${stamp(data!.weekAgo[h].at)}` : `No week of readings yet${since ? ` (recorded since ${stamp(since)})` : ''}`}>
                  <Text role="measure" dense>{wk == null ? '—' : signedPct(wk)}</Text>
                </td>
                <td><Spark series={hs} up={hup} /></td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </section>
  );
}
