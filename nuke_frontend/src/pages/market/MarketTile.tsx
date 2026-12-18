import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { housesPhrase, measuredHouses, moveFill, moveText, moveTextShort, pct, textWidth, tileClass, tileName, GATE_MIN, type Baseline, type Callout, type Move } from './mapScale';
import { venueOf } from './FamilySalesChart';
import './MarketMap.css';

/**
 * A tile of the market map, its card and its legend (map design study, 2026-10-15). The fill and the printed % are the
 * plain change of the tile's measured sales, window against the window before (mapScale); a tile with too few BaT sales is hatched and shows its count, a tile
 * with none is blank; the name is centered, sized to the tile and whole, or left out; hover keeps the fill.
 */
export interface MarketNode {
  name: string;
  count: number;
  usd?: number | null;
  sold_any?: number | null;
  offered?: number | null;
  dated?: number | null;
  sold_12m?: number | null;
  sold_prior_12m?: number | null;
  usd_12m?: number | null;
  usd_prior_12m?: number | null;
  raw_sold_12m?: number | null;
  raw_sold_prior_12m?: number | null;
  coverage_changed?: boolean | null;
  not_settled?: boolean | null;
  familyKey?: string;
  models?: number | null;
}

const num = (n: number) => n.toLocaleString('en-US');
export const money = (n: number) => n >= 1e9 ? `$${(n / 1e9).toFixed(n >= 1e10 ? 0 : 1)}B` : n >= 1e6 ? `$${(n / 1e6).toFixed(n >= 1e8 ? 0 : 1).replace(/\.0$/, '')}M`
  : n >= 1e3 ? `$${Math.round(n / 1e3)}K` : `$${Math.round(n)}`;
const countShort = (n: number) => n >= 10_000 ? `${Math.round(n / 1000)}K` : n >= 1000 ? `${(n / 1000).toFixed(1)}K` : `${n}`;

/** The tile's lines that fit whole: the name, the move (shortened to the percentage when the full form is too wide)
 *  and, on large tiles, the counts that move is computed from (old -> new), so the % can be checked on the tile; a
 *  tile without a move shows the figures its area is drawn from. */
export type MapBasis = 'bat12' | 'ledger';

export function tileLines(node: MarketNode, move: Move, w: number, h: number, basis: MapBasis = 'bat12') {
  const cls = tileClass(w, h);
  const named = tileName(node.name, w, h);
  if (named == null) return { cls, name: '', nameSize: null, moveSize: 0, move: '', stat: '' };
  const nameSize = named.size;
  const room = w - 12;
  const moveSize = Math.max(10, Math.round(nameSize * 0.75));
  const full = moveText(move);
  const short = moveTextShort(move);
  const moveLine = [full, short].find((t) => t && textWidth(t) * moveSize <= room) ?? '';
  // The figures the tile's area is drawn from: BaT's last 12 months, or every venue and year.
  const usd = basis === 'bat12' ? node.usd_12m : node.usd;
  const sold = basis === 'bat12' ? node.sold_12m : node.count;
  let stat = '';
  if ((cls === 'XL' || cls === 'L') && move.kind === 'move') {
    const statSize = cls === 'XL' ? 12 : 11;
    const forms = [`${num(move.prior)} → ${num(move.sold)} sold`, `${num(move.prior)} → ${num(move.sold)}`];
    // Whole counts or none: a rounded 1.8K -> 1.9K cannot be checked against the % above it.
    stat = forms.find((t) => t.length * statSize * 0.6 <= room) ?? '';
  } else if ((cls === 'XL' || cls === 'L') && usd && sold != null) {
    const statSize = cls === 'XL' ? 12 : 11;
    const forms = cls === 'XL' ? [`${money(usd)} · ${num(sold)} sold`, `${money(usd)} · ${countShort(sold)} sold`, money(usd)]
      : [`${countShort(sold)} sold`];
    stat = forms.find((t) => t.length * statSize * 0.6 <= room) ?? '';
  }
  return { cls, name: named.text, nameSize, moveSize, move: moveLine, stat };
}

export function tileFill(move: Move): string {
  return move.kind === 'move' ? moveFill(move.raw) : move.kind === 'few' ? 'var(--map-4)' : 'var(--map-none)';
}

interface TileProps {
  node: MarketNode;
  move: Move;
  basis: MapBasis;
  x: number;
  y: number;
  w: number;
  h: number;
  onClick: (e: React.MouseEvent | React.KeyboardEvent) => void;
  title?: string;
  describedBy?: string;
  ariaLabel?: string;
}

export function MarketTile({ node, move, basis, x, y, w, h, onClick, title, describedBy, ariaLabel }: TileProps) {
  const t = tileLines(node, move, w, h, basis);
  const style = { left: x, top: y, width: w, height: h, backgroundColor: tileFill(move),
    '--name-size': `${t.nameSize ?? 0}px`, '--move-size': `${t.moveSize}px` } as React.CSSProperties;
  return (
    <button type="button" className={`market-tile market-tile--${move.kind}`} style={style} aria-label={ariaLabel ?? node.name} title={title}
      aria-describedby={describedBy}
      onClick={(e) => { e.stopPropagation(); onClick(e); }}>
      {t.nameSize != null && <span className="market-tile__name">{t.name}</span>}
      {t.move && <span className="market-tile__move">{t.move}</span>}
      {t.stat && <span className={`market-tile__stat${t.cls === 'L' ? ' market-tile__stat--small' : ''}`}>{t.stat}</span>}
    </button>
  );
}

function CardBody({ node, move, base, windowLabel, gateMin = GATE_MIN }: { node: MarketNode; move: Move; base: Baseline | null; windowLabel?: string; gateMin?: number }) {
  const aggregate = node.familyKey === 'more' || node.familyKey === 'other';
  const houses = move.kind === 'none' ? undefined : move.houses;
  const dollars = !(aggregate && windowLabel) && node.usd_12m != null && node.usd_prior_12m != null && node.usd_prior_12m > 0
    ? `${money(node.usd_12m)} vs ${money(node.usd_prior_12m)} (${pct(node.usd_12m / node.usd_prior_12m - 1)})` : null;
  return (
    <>
      <div className="market-card__head">{node.name}</div>
      <div className="market-card__window">{windowLabel ?? 'last 12 months against the 12 before'} · {measuredText(houses)}</div>
      {move.kind === 'move' && (
        <div className="market-card__move">
          <span className="market-card__big">sales {pct(move.raw)} ({num(move.prior)} → {num(move.sold)})</span>
          {base && <span>vs market {pct(move.rel)} · the market {pct(base.move)} ({num(base.prior)} → {num(base.sold)})</span>}
        </div>
      )}
      {move.kind === 'few' && (
        <div className="market-card__move">
          <span className="market-card__big">{move.why === 'coverage' ? 'coverage changed' : move.why === 'settling' ? 'not settled' : 'too few to say'}</span>
          <span>{move.why === 'settling'
            ? `${num(move.rawPrior ?? move.prior)} → ${num(move.rawSold ?? move.sold)} sales, but a sale that closed in the last 30 days is still landing its lots and results: ${num(move.prior)} → ${num(move.sold)} in the sales held in both years`
            : move.why === 'coverage'
            ? `${num(move.rawPrior ?? move.prior)} → ${num(move.rawSold ?? move.sold)} sales, but over a quarter of a window sits in sales we held under 80% of in one year: ${num(move.prior)} → ${num(move.sold)} in the sales held in both`
            : move.why === 'count'
            ? `${num(move.prior)} → ${num(move.sold)} measured sales; the color needs ${gateMin} in each window`
            : `mostly sold at houses we cannot yet measure a year apart: ${node.dated != null ? `${num(node.dated)} of its ${num(node.count)}` : `under half of its ${num(node.count)}`} confirmed sales are at ${housesPhrase(measuredHouses(houses))}`}</span>
        </div>
      )}
      {move.kind === 'none' && <div className="market-card__move"><span className="market-card__big">{aggregate ? 'no single-family comparison' : 'no measured sales'}</span></div>}
      <dl className="market-card__rows">
        {dollars && <><dt>measured dollars</dt><dd>{dollars}</dd></>}
        {node.offered && node.offered >= 20 && node.sold_any != null
          ? <><dt>sell-through</dt><dd>{Math.round((100 * node.sold_any) / node.offered)}% of {num(node.offered)} offered · all venues, all years</dd></> : null}
        {node.usd ? <><dt>ledger</dt><dd>{num(node.count)} confirmed sales · {money(node.usd)} · all venues and years</dd></> : null}
        {node.models ? <><dt>names</dt><dd>{num(node.models)} model names sold</dd></> : null}
      </dl>
      {node.familyKey === 'other' && <div className="market-card__note">names not yet keyed to a model family, and families with under 3 sales</div>}
    </>
  );
}

/** The hover/focus card, positioned using its rendered height rather than an assumed text length. */
export function MarketCard({ node, move, base, x, y, windowLabel, gateMin, id }: { node: MarketNode; move: Move; base: Baseline | null; x: number; y: number; windowLabel?: string; gateMin?: number; id?: string }) {
  const card = useRef<HTMLDivElement>(null);
  const [height, setHeight] = useState(240);
  useLayoutEffect(() => {
    const element = card.current;
    if (!element) return;
    const measure = () => setHeight(element.getBoundingClientRect().height);
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(measure);
    observer.observe(element);
    return () => observer.disconnect();
  }, []);
  const left = typeof window === 'undefined' ? x + 14 : Math.max(8, Math.min(x + 14, window.innerWidth - 308));
  const top = typeof window !== 'undefined' && y + 14 + height > window.innerHeight - 8 ? Math.max(8, y - height - 14) : y + 14;
  return (
    <div ref={card} id={id} className="market-card" style={{ left, top }} role="tooltip">
      <CardBody node={node} move={move} base={base} windowLabel={windowLabel} gateMin={gateMin} />
      <div className="market-card__foot">Enter or click to open</div>
    </div>
  );
}

/** One row of family_sale_capture(): a tile's sales at one house's sale event (a Mecum auction; a Bring a Trailer month)
 *  in each window, with what share of that event's sales the ledger holds and whether the event counts in the color. */
export interface SaleCaptureRow {
  house: string; sale_event_key: string | null; sale_event: string; ends_on: string | null;
  sold_12m: number; sold_prior_12m: number; expected: number | null; captured: number | null; capture: number | null;
  coverage_status: string | null; like_for_like: boolean | null;
}
const STATUS_WORDS: Record<string, string> = {
  held: 'counted', under_floor: 'not counted: held under 80% in a window', unpaired: 'not counted: no edition in the other window',
  capture_unknown: 'not counted: results not read', not_settled: 'not counted yet: closed in the last 30 days, lots still landing', unplaced: 'not counted: not on the house roster', unmeasured: 'not counted: house not measured',
};
const capturePct = (c: number | null) => (c == null ? 'unknown' : `${Math.round(c * 100)}% held`);

/** The rows behind a tile's move: its sales by house x sale event, each with that event's capture. */
export function SaleCaptureSplit({ brand, familyKey }: { brand: string; familyKey: string | null }) {
  const [rows, setRows] = useState<SaleCaptureRow[] | null | 'failed'>(null);
  useEffect(() => {
    let live = true;
    setRows(null);
    Promise.resolve(supabase.rpc('family_sale_capture', { p_brand: brand, p_family_key: familyKey }))
      .then(({ data, error }) => { if (live) setRows(error || !Array.isArray(data) ? 'failed' : (data as SaleCaptureRow[])); },
        () => { if (live) setRows('failed'); });
    return () => { live = false; };
  }, [brand, familyKey]);
  if (rows === null) return <div className="market-card__note">Reading the sales behind this tile…</div>;
  if (rows === 'failed') return <div className="market-card__note">The sales behind this tile could not be read.</div>;
  if (!rows.length) return null;
  // Bring a Trailer runs every day: its months fold into one row per window status; Mecum and Bonhams list each sale.
  const shown: SaleCaptureRow[] = [];
  const bat = rows.filter((r) => r.house === 'Bring a Trailer');
  if (bat.length) {
    const expected = bat.reduce((a, r) => a + Number(r.expected ?? 0), 0);
    const captured = bat.reduce((a, r) => a + Number(r.captured ?? 0), 0);
    shown.push({ house: 'Bring a Trailer', sale_event_key: null, sale_event: `Bring a Trailer, ${bat.length} months`, ends_on: null,
      sold_12m: bat.reduce((a, r) => a + Number(r.sold_12m), 0), sold_prior_12m: bat.reduce((a, r) => a + Number(r.sold_prior_12m), 0),
      expected, captured, capture: expected > 0 ? captured / expected : null, coverage_status: bat.every((r) => r.like_for_like) ? 'held' : bat[0].coverage_status, like_for_like: bat.every((r) => r.like_for_like) });
  }
  shown.push(...rows.filter((r) => r.house !== 'Bring a Trailer'));
  return (
    <table className="sale-capture" aria-label="Sales by house and auction">
      <thead><tr><th>House · sale</th><th>12 mo before</th><th>last 12 mo</th><th>held</th><th>in the color</th></tr></thead>
      <tbody>
        {shown.map((r) => (
          <tr key={`${r.house}|${r.sale_event_key ?? r.sale_event}`} className={r.like_for_like ? undefined : 'sale-capture__out'}>
            <td>{r.sale_event}</td>
            <td>{num(Number(r.sold_prior_12m))}</td>
            <td>{num(Number(r.sold_12m))}</td>
            <td>{capturePct(r.capture)}</td>
            <td>{STATUS_WORDS[r.coverage_status ?? ''] ?? (r.like_for_like ? 'counted' : 'not counted')}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}

/** On a phone a tap opens the card; Open drills, the close button or a tap outside dismisses it. */
export function MarketSheet({ node, move, base, onOpen, onClose, windowLabel, gateMin, capture }: { node: MarketNode; move: Move; base: Baseline | null; onOpen: () => void; onClose: () => void; windowLabel?: string; gateMin?: number; capture?: { brand: string; familyKey: string | null } }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const closeButton = useRef<HTMLButtonElement>(null);
  useLayoutEffect(() => {
    const element = dialog.current;
    if (!element) return;
    element.showModal();
    closeButton.current?.focus();
    return () => element.close();
  }, []);
  return (
    <dialog ref={dialog} className="market-sheet__scrim" aria-label={node.name}
      onCancel={(e) => { e.preventDefault(); onClose(); }}
      onClick={(e) => { if (e.target === e.currentTarget) onClose(); }}>
      <div className="market-sheet">
        <CardBody node={node} move={move} base={base} windowLabel={windowLabel} gateMin={gateMin} />
        {capture && <SaleCaptureSplit brand={capture.brand} familyKey={capture.familyKey} />}
        <div className="market-sheet__actions">
          <button type="button" className="market-sheet__open" onClick={onOpen}>Open {node.name} →</button>
          <button ref={closeButton} type="button" className="market-sheet__close" onClick={onClose}>Close</button>
        </div>
      </div>
    </dialog>
  );
}

const SWATCHES = ['−50%', '−33%', '−17%', '0', '+17%', '+33%', '+50%'];

/** Keep the measurement key visible; disclose the scale and methodology on demand. */
export function MapLegend({ base, clock, basis, windowLabel, houses }: { base: Baseline | null; clock: string; basis: MapBasis; windowLabel?: string; houses?: readonly string[] | null }) {
  const winPhrase = windowLabel ? ` (${windowLabel})` : ' than a year ago';
  const measured = housesPhrase(measuredHouses(houses));
  return (
    <div className="map-legend">
      <span className="map-legend__key">Color: change in measured sales{windowLabel ? ` (${windowLabel})` : ', last 12 months against the 12 before'} · Area: {basis === 'bat12' ? 'measured sale dollars, last 12 months' : 'recorded sale dollars, all years'}{clock}</span>
      <details className="map-legend__method">
      <summary>How measured</summary>
      <div className="map-legend__scale" aria-label="color scale">
        {SWATCHES.map((label, i) => (
          <span key={label} className="map-legend__stop">
            <span className={`map-legend__swatch map-legend__swatch--${i + 1}`} />
            <span className="map-legend__value">{label}</span>
          </span>
        ))}
        <span className="map-legend__stop"><span className="map-legend__swatch map-legend__swatch--few" /><span className="map-legend__value">{basis === 'ledger' ? 'too few measured sales, or mostly sold at houses not yet measured' : 'too few measured sales'}</span></span>
        <span className="map-legend__stop"><span className="map-legend__swatch map-legend__swatch--few" /><span className="map-legend__value">coverage changed: over a quarter of a window's sales are in auctions we held under 80% of</span></span>
        <span className="map-legend__stop"><span className="map-legend__swatch map-legend__swatch--few" /><span className="map-legend__value">not settled: a sale closed in the last 30 days is still landing its lots</span></span>
        <span className="map-legend__stop"><span className="map-legend__swatch map-legend__swatch--none" /><span className="map-legend__value">no measured sales</span></span>
      </div>
      <div className="map-legend__receipt">
        Color and the % on a tile: is each tile selling more or less{winPhrase}, the plain change of its own counts (old → new, printed on the
        larger tiles and on every card). The card also gives the move against the market
        {base ? ` (the market ${pct(base.move)}, ${num(base.prior)} → ${num(base.sold)})` : ''}. A move is measured only at auction houses we hold in full in both years: today
        {' '}{measured}; others join as their records fill in. Size: {basis === 'bat12' ? 'measured dollars, last 12 months' : 'dollars of confirmed sales at every auction house, all years; striped where the measured houses hold under half the sales'}. Prices not adjusted for inflation{clock}.
      </div>
      </details>
    </div>
  );
}

/** Where a 12-month move is measured: the auction houses held in full in both years (v_market_house_coverage, carried
 *  on the refresh receipt as treemap_populations().measured_houses). */
export function measuredText(houses?: readonly string[] | null): string {
  return `measured at ${housesPhrase(measuredHouses(houses))}, the houses held in full both years`;
}
export const MEASURED = measuredText();
const CALLOUT_LABEL: Record<Callout['kind'], string> = { gain: 'Biggest gain', loss: 'Biggest drop', largest: 'Most dollars' };
/** The map's counted callouts, one line above it: the largest gain, the largest drop and the tile with the most window
 *  dollars, each by the % its tile prints, led by the window they count and the sales floor they were picked under
 *  (`floor`, e.g. "among makes with 100+ sales in both windows"), and the clock of the reader the counts came from. */
export function MapCallouts({ items, onPick, windowLabel, floor, clock = '', invite = false }: { items: Callout[]; onPick: (name: string) => void; windowLabel?: string; floor?: string; clock?: string; invite?: boolean }) {
  if (!items.length) return null;
  const order = invite ? (['largest', 'gain', 'loss'] as const) : null;
  const shown = order ? order.flatMap((kind) => items.filter((item) => item.kind === kind)) : items;
  return (
    <div className={`map-callouts${invite ? ' map-callouts--invite' : ''}`} aria-label="What moved most">
      <span className="map-callouts__window">{invite ? 'Open one. The map is that market. ' : ''}{windowLabel ?? 'last 12 months against the 12 before'}{floor ? ` · ${floor}` : ''}{clock}</span>
      {shown.map((c) => (
        <button key={c.kind} type="button" className={`map-callouts__item map-callouts__item--${c.kind}`} onClick={() => onPick(c.name)}>
          <span className="map-callouts__label">{CALLOUT_LABEL[c.kind]}</span>
          <span className="map-callouts__name">{c.name}</span>
          <span className="map-callouts__move">{pct(c.change)}</span>
          <span className="map-callouts__n">{c.prior.toLocaleString('en-US')} → {c.sold.toLocaleString('en-US')} sold</span>
        </button>
      ))}
    </div>
  );
}

export type HouseRow = { house: string | null; sales: number; amount: number };
/** Each house's share of the map's confirmed sales (treemap_populations().by_house, written at each refresh): a
 *  100% bar in the venue colors, the larger houses named with their share, the rest grouped. Absent until the refresh
 *  writes it. The owner, 2026-10-15: the site "is supposed to be all the markets not just one". */
export function VenueMix({ rows, clock }: { rows: HouseRow[] | null | undefined; clock: string }) {
  const clean = (rows ?? []).filter((r) => r && typeof r.sales === 'number' && r.sales > 0);
  const total = clean.reduce((a, r) => a + r.sales, 0);
  if (!clean.length || total <= 0) return null;
  const named = clean.filter((r) => r.house && r.sales / total >= 0.01);
  const restSales = total - named.reduce((a, r) => a + r.sales, 0);
  const share = (n: number) => { const p = (100 * n) / total; return p >= 1 ? `${Math.round(p)}%` : '<1%'; };
  const parts = [...named.map((r) => ({ key: r.house as string, label: r.house as string, sales: r.sales, color: venueOf(r.house).color })),
    ...(restSales > 0 ? [{ key: 'rest', label: 'other houses and venue unrecorded', sales: restSales, color: 'var(--text-disabled)' }] : [])];
  return (
    <details className="venue-mix">
      <summary className="venue-mix__summary">
        <span className="venue-mix__chevron" aria-hidden="true">▸</span>
        <span className="venue-mix__label">Sales by house</span>
        <span className="venue-mix__bar" aria-hidden="true" title={parts.map((p) => `${p.label}: ${p.sales.toLocaleString('en-US')} (${share(p.sales)})`).join(' · ')}>
          {parts.map((p) => <span key={p.key} className="venue-mix__seg" style={{ flexGrow: p.sales, background: p.color }} />)}
        </span>
        <span className="venue-mix__hint">All time</span>
      </summary>
      <span className="venue-mix__names">
        {parts.map((p) => <span key={p.key}>{p.key === 'rest' ? 'rest' : p.label} {share(p.sales)}</span>)}
        <span className="venue-mix__n">{total.toLocaleString('en-US')} confirmed sales with an amount{clock}</span>
      </span>
    </details>
  );
}
