import { useCallback, useEffect, useId, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { supabase } from '../../lib/supabase';
import { squarify } from '../../lib/squarify';
import { Text } from '../../kit';
import { MakeIdentity } from '../../components/common/MakeIdentity';
import { moveTextShort, relativeMove, textWidth, pct as signedPct, GATE_MIN, type Baseline, type Move } from './mapScale';
import { MarketCard, MarketSheet, MarketTile, money as moneyShort, tileFill, type MapBasis, type MarketNode } from './MarketTile';
import type { HorizonMoveCounts } from './FamilyMovers';
import { consolidateBrandPickupFamilies, isGmTruckBrand } from '../familyFacetsAndEmblems';
import {
  AT_FIT, FIT, HEAD, anchorOf, headBand, buildZoomModel, clamped, fitting, focusMakeOf, lerpViewport, panned, ramp, restoreAnchor,
  sameViewport, screenRect, tapNode, zoomOutStep, zoomedAbout, type Rect, type Size, type Viewport, type ZoomModel,
} from './zoomViewport';
import './BrandFamilyMap.css';

// The brand map with each brand's families inside it, the way finviz maps a market: every brand a frame sized by its
// confirmed-sale dollars, every family a tile inside it sized by its own, colored by its Bring a Trailer 12-month move,
// so what each brand trades and which way each family went read in one look (treemap_brand_family_map,
// 20261015223000). Since 2026-12-03 it is one zoomable canvas (zoomViewport.ts): a click goes one step deeper.
export type MapRow = {
  brand: string; brand_usd: number; brand_rank: number; family_key: string; family: string | null;
  usd: number | null; sold: number | null; sold_any: number | null; offered: number | null; dated: number | null;
  sold_12m: number | null; sold_prior_12m: number | null; usd_12m: number | null; usd_prior_12m: number | null; families: number;
  /** The gate's verdict per tile (treemap_brand_family_map, 20261210153100 / 20261210203300): ungated counts, whether the
   *  like-for-like move is left out, and whether that is only a sale still landing. */
  raw_sold_12m?: number | null; raw_sold_prior_12m?: number | null; coverage_changed?: boolean | null; not_settled?: boolean | null;
};

let mapRead: Promise<MapRow[] | null> | null = null;
export function readBrandFamilyMap(): Promise<MapRow[] | null> {
  if (typeof (supabase as { rpc?: unknown })?.rpc !== 'function') return Promise.resolve(null);
  if (!mapRead) {
    mapRead = Promise.resolve(supabase.rpc('treemap_brand_family_map', { p_brands: 60, p_families: 12 })).then(
      async ({ data, error }) => {
        if (error || !Array.isArray(data)) { mapRead = null; return null; }
        const rows = data as MapRow[];
        // Read every GM family before grouping: the top-12 map puts smaller truck lines in "more".
        const gm = [...new Set(rows.map((r) => r.brand).filter(isGmTruckBrand))];
        const full = await Promise.all(gm.map(async (brand) => {
          const { data: families, error: failure } = await supabase.rpc('treemap_brand_families', { p_brand: brand });
          if (failure || !Array.isArray(families) || !families.length) throw new Error('GM families unavailable');
          const frame = rows.find((r) => r.brand === brand)!;
          return families.map((f) => ({ ...frame, ...f, brand, families: families.length })) as MapRow[];
        }));
        return [...rows.filter((r) => !isGmTruckBrand(r.brand)), ...full.flat()];
      },
      () => { mapRead = null; return null; },
    ).catch(() => { mapRead = null; return null; });
  }
  return mapRead;
}

// The gate's verdict is for the 12-month windows (mv_family_market); another window's counts carry none of their own.
const UNGATED_ROW = { raw_sold_12m: null, raw_sold_prior_12m: null, coverage_changed: null, not_settled: null } as const;

export function groupGmMapFamilies(rows: MapRow[]): MapRow[] {
  const groups = new Map<string, MapRow[]>();
  for (const r of rows) groups.set(r.brand, [...(groups.get(r.brand) ?? []), r]);
  return [...groups.values()].flatMap((brandRows) => {
    const brand = brandRows[0].brand;
    if (!isGmTruckBrand(brand)) return brandRows;
    const nodes = brandRows.map((r) => ({ ...toNode(r), value: r.usd ?? 0, models: 1 }));
    const grouped = consolidateBrandPickupFamilies(brand, nodes, true)!;
    return grouped.map((n) => ({
      ...brandRows.find((r) => r.family_key === n.familyKey)!,
      family: n.name, family_key: n.familyKey!, sold: n.count, usd: n.usd ?? null,
      sold_any: n.sold_any ?? null, offered: n.offered ?? null, dated: n.dated ?? null,
      sold_12m: n.sold_12m ?? null, sold_prior_12m: n.sold_prior_12m ?? null,
      usd_12m: n.usd_12m ?? null, usd_prior_12m: n.usd_prior_12m ?? null, families: grouped.length,
      raw_sold_12m: n.raw_sold_12m ?? null, raw_sold_prior_12m: n.raw_sold_prior_12m ?? null,
      coverage_changed: n.coverage_changed ?? null, not_settled: n.not_settled ?? null,
    }));
  });
}

// The move a tile is colored by: BaT sales, last 12 months against the 12 before, when BaT holds at least half the
// tile's sales and sold 10 a year earlier; otherwise none (gray), as on the brand map.
export function familyMove(r: Pick<MapRow, 'sold' | 'dated' | 'sold_12m' | 'sold_prior_12m'>): number | null {
  if (r.sold_12m == null || !r.sold_prior_12m || r.sold_prior_12m < 10) return null;
  if (!r.dated || !r.sold || r.dated < 0.5 * r.sold) return null;
  return r.sold_12m / r.sold_prior_12m - 1;
}
export function moveTint(m: number | null): string {
  if (m === null) return 'var(--heat-0)';
  if (m >= 0.2) return 'color-mix(in srgb, var(--success) 42%, var(--surface))';
  if (m >= 0.05) return 'color-mix(in srgb, var(--success) 20%, var(--surface))';
  if (m > -0.05) return 'var(--surface)';
  if (m > -0.2) return 'color-mix(in srgb, var(--error) 20%, var(--surface))';
  return 'color-mix(in srgb, var(--error) 42%, var(--surface))';
}
const money = (v: number) => v >= 1e9 ? `$${(v / 1e9).toFixed(1)}B` : v >= 1e6 ? `$${(v / 1e6).toFixed(v >= 1e8 ? 0 : 1)}M` : `$${Math.round(v / 1000)}K`;
const pct = (m: number) => `${m >= 0 ? '▲' : '▼'}${Math.abs(Math.round(m * 100))}%`;
const label = (r: MapRow) => r.family_key === 'more' ? 'more families' : r.family_key === 'other' ? 'other models' : r.family ?? '';

/** A family row as a market tile's node: its name, its sales and dollars both ways, and its BaT counts. */
function toNode(r: MapRow): MarketNode {
  return { name: label(r), count: r.sold ?? 0, usd: r.usd, sold_any: r.sold_any, offered: r.offered, dated: r.dated,
    sold_12m: r.sold_12m, sold_prior_12m: r.sold_prior_12m, usd_12m: r.usd_12m, usd_prior_12m: r.usd_prior_12m, familyKey: r.family_key,
    raw_sold_12m: r.raw_sold_12m ?? null, raw_sold_prior_12m: r.raw_sold_prior_12m ?? null,
    coverage_changed: r.coverage_changed ?? null, not_settled: r.not_settled ?? null };
}

/** The brand frame's header: the name and its dollars when both fit whole, the name alone when only it fits, else
 *  nothing (a header used to cut "$124M" to "$1", 2026-10-15). */
export function headerText(brand: string, dollars: string, width: number, size = 11): string {
  const room = width - 12;
  if (textWidth(`${brand} ${dollars}`) * size <= room) return `${brand} ${dollars}`;
  return textWidth(brand) * size <= room ? brand : '';
}

/** A rect on whole pixels, the same in a React render and in a gesture frame, so edges never shimmer. */
function box(r: Rect): Rect {
  const x = Math.round(r.x), y = Math.round(r.y);
  return { x, y, w: Math.max(0, Math.round(r.x + r.w) - x), h: Math.max(0, Math.round(r.y + r.h) - y) };
}
const clock = () => (typeof performance !== 'undefined' ? performance.now() : Date.now());
const frameAfter = (cb: (t: number) => void): number => typeof requestAnimationFrame === 'function'
  ? requestAnimationFrame(cb) : (setTimeout(() => cb(clock()), 16) as unknown as number);
const cancelFrame = (id: number) => { if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(id); else clearTimeout(id); };
/** Close to the house curve, cubic-bezier(0.16, 1, 0.3, 1). */
const ease = (t: number) => 1 - Math.pow(1 - t, 4);
const reducedMotion = () => typeof window !== 'undefined' && typeof window.matchMedia === 'function'
  && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
/** The header's wordmark and dollars grow with its band, to 1.75× at most. */
const headScale = (bandPx: number) => Math.min(1.75, Math.max(1, bandPx / HEAD));
type How = 'click' | 'gesture' | 'program';
type Sample = { t: number; x: number; y: number };
function track(samples: Sample[], x: number, y: number) {
  const t = clock();
  samples.push({ t, x, y });
  while (samples.length > 2 && t - samples[0].t > 100) samples.shift();
}

// One canvas you pinch, scroll-zoom and pan (Skylar, 2026-12-03: "i wanna pinch and see stuff i dont like the
// snapping"). The makes and their families are laid out once per data set and size (zoomViewport); a gesture moves
// one affine viewport kept in a ref and written to the tiles in requestAnimationFrame, never through a React render.
// At rest the tiles are rendered once more so names refit to their on-screen size. A click is one step deeper: a make
// flies to fill the map; a family opens once its make fills it. The make that fills the map is reported up, so the
// page's URL (?make=) follows the camera and Back, Forward and deep links fly the camera.
/** What a make's header prints in its width: the name, then its move (the make's own, as the flat map and the callouts
 *  print it), then its dollars, each only whole. */
export function headerParts(brand: string, dollars: string, move: string, width: number, size = 11): { name: boolean; move: boolean; dollars: boolean } {
  const room = width - 12, fits = (t: string) => textWidth(t) * size <= room;
  if (move && fits(`${brand} ${move} ${dollars}`)) return { name: true, move: true, dollars: true };
  if (move && fits(`${brand} ${move}`)) return { name: true, move: true, dollars: false };
  if (!move && fits(`${brand} ${dollars}`)) return { name: true, move: false, dollars: true };
  return { name: fits(brand), move: false, dollars: false };
}

export default function BrandFamilyMap({ width, height, onPickBrand, onPickFamily, focusMake = null, onFocusChange, makeMoves, baseline = null, basis = 'ledger', familyMoves, gateMin = GATE_MIN, horizonShortLabel = '12 mo', windowLabel, houses, plain = false }: {
  width: number; height: number;
  /** Opens a make whole (its full family list), from its header once you are in it or from its "more families". */
  onPickBrand: (brand: string, focusAfterPick?: boolean) => void;
  onPickFamily: (brand: string, familyKey: string, family: string, focusAfterPick?: boolean) => void;
  /** The make the page is scoped to; the camera flies to it when it changes from outside (Back, a crumb, a link). */
  focusMake?: string | null;
  /** The make that fills the map once the camera rests, or null at the whole market. */
  onFocusChange?: (brand: string | null, how: 'click' | 'gesture') => void;
  /** Each make's own move, the one the flat Makes map colours its tile by and the callouts name (keyed by make). */
  makeMoves?: Record<string, Move>;
  /** A range under a year: plain figures, no move and no color (owner, 2026-12-10). */
  plain?: boolean;
  baseline?: Baseline | null; basis?: MapBasis; familyMoves?: Record<string, HorizonMoveCounts>; gateMin?: number; horizonShortLabel?: string; windowLabel?: string;
  /** The measured houses from the refresh receipt; each tile's card names them. */
  houses?: readonly string[];
}) {
  const [rows, setRows] = useState<MapRow[] | null | undefined>(undefined);
  const [tooltip, setTooltip] = useState<{ row: MapRow; x: number; y: number } | null>(null);
  const [focusedTile, setFocusedTile] = useState<string | null>(null);
  const [sheet, setSheet] = useState<MapRow | null>(null);
  const [coarse] = useState(() => typeof window !== 'undefined' && typeof window.matchMedia === 'function' && window.matchMedia('(hover: none)').matches);
  const tooltipId = useId();
  const pick = (r: MapRow, focus: boolean) => r.family_key === 'more' || r.family_key === 'other'
    ? onPickBrand(r.brand, focus) : onPickFamily(r.brand, r.family_key, r.family ?? '', focus);
  const moveFor = useCallback((r: MapRow): Move => plain || r.family_key === 'more' || r.family_key === 'other'
    ? { kind: 'none' } : relativeMove(toNode(r), baseline, basis === 'ledger', gateMin, houses), [baseline, basis, gateMin, houses, plain]);
  const inspected = (r: MapRow) => ({ ...toNode(r), name: `${r.brand} ${label(r)}` });
  useEffect(() => { setTooltip(null); setSheet(null); }, [basis, familyMoves, gateMin, windowLabel, horizonShortLabel]);
  useEffect(() => { let live = true; readBrandFamilyMap().then((r) => { if (live) setRows(r); }); return () => { live = false; }; }, []);
  const effectiveRows = useMemo(() => {
    if (!rows) return rows;
    const moved = !familyMoves ? rows : rows.map((r) => {
      if (r.family_key === 'more' || r.family_key === 'other') return r;
      const ov = familyMoves[`${r.brand}|${r.family_key}`];
      return ov
        ? { ...r, sold_12m: ov.sold_12m, sold_prior_12m: ov.sold_prior_12m, usd_12m: ov.usd_12m, usd_prior_12m: ov.usd_prior_12m, ...UNGATED_ROW }
        : { ...r, sold_12m: 0, sold_prior_12m: 0, usd_12m: 0, usd_prior_12m: 0, ...UNGATED_ROW };
    });
    return groupGmMapFamilies(moved);
  }, [rows, familyMoves]);
  const view = useMemo<Size>(() => ({ w: width, h: height }), [width, height]);
  const built = useMemo(() => {
    if (!effectiveRows?.length || width < 100 || height < 100) return null;
    // Sized as the brand map is: Bring a Trailer's 12 months by default, every venue and year in the ledger view.
    const area = (r: MapRow) => (basis === 'bat12' ? r.usd_12m ?? 0 : r.usd ?? 0);
    const brands = new Map<string, { brand: string; usd: number; rows: MapRow[] }>();
    for (const r of effectiveRows) {
      const b = brands.get(r.brand) ?? { brand: r.brand, usd: 0, rows: [] };
      if (area(r) > 0) { b.rows.push(r); b.usd += area(r); }
      brands.set(r.brand, b);
    }
    const brandOf = new Map<string, { brand: string; usd: number }>();
    const rowOf = new Map<string, MapRow>();
    const groups = [...brands.values()].filter((b) => b.usd > 0).map((b) => {
      brandOf.set(`b:${b.brand}`, b);
      // The name's width in the header (headerParts' test at 11 px, plus the 4 px move edge).
      return { id: `b:${b.brand}`, value: b.usd, headW: textWidth(b.brand.toUpperCase()) * 11 + 16, children: b.rows.map((r) => {
        rowOf.set(`f:${b.brand}|${r.family_key}`, r);
        return { id: `f:${b.brand}|${r.family_key}`, value: area(r) };
      }) };
    });
    return { model: buildZoomModel(groups, { w: width, h: height }), brandOf, rowOf };
  }, [effectiveRows, width, height, basis]);

  // ─── The camera ───
  const [rest, setRest] = useState<Viewport>(FIT);
  const vp = useRef<Viewport>(FIT);
  const restRef = useRef<Viewport>(FIT);
  const rootEl = useRef<HTMLDivElement>(null);
  const els = useRef<(HTMLElement | null)[]>([]);
  const anim = useRef<number | null>(null);
  const frame = useRef<number | null>(null);
  /** The cell a click or a link sent the camera to: where you are when two cells fit the same. */
  const prefer = useRef<number | null>(null);
  /** The make last reported up (or taken from the page): undefined until the map is placed. */
  const reported = useRef<string | null | undefined>(undefined);
  const placed = useRef<{ model: ZoomModel; view: Size } | null>(null);
  const moving = useRef(false);
  const dragged = useRef(false);
  const tipOpen = useRef(false);
  tipOpen.current = !!tooltip;
  const builtRef = useRef(built);
  builtRef.current = built;
  const viewRef = useRef(view);
  viewRef.current = view;
  const cbs = useRef({ onFocusChange, onPickBrand, pick, coarse });
  cbs.current = { onFocusChange, onPickBrand, pick, coarse };

  const findMake = (b: NonNullable<typeof built>, make: string | null) => {
    if (!make) return null;
    const key = make.toLowerCase();
    for (const i of b.model.roots) if (b.brandOf.get(b.model.nodes[i].id)!.brand.toLowerCase() === key) return i;
    return null;
  };

  const paint = useCallback(() => {
    frame.current = null;
    const b = builtRef.current;
    if (!b) return;
    const v = vp.current, w = viewRef.current, r0 = restRef.current;
    rootEl.current?.classList.toggle('is-zoomed', v.scale > AT_FIT);
    const { nodes } = b.model;
    for (let i = 0; i < nodes.length; i++) {
      const el = els.current[i];
      if (!el) continue;
      const n = nodes[i];
      const s = screenRect(v, n.rect);
      // The focused cell is never culled: focus would fall to the page and the keys (+, -, Escape) with it.
      const shown = (s.x < w.w && s.y < w.h && s.x + s.w > 0 && s.y + s.h > 0 && Math.min(s.w, s.h) >= 0.75)
        || (typeof document !== 'undefined' && el === document.activeElement);
      if (!shown) { if (el.style.display !== 'none') el.style.display = 'none'; continue; }
      if (el.style.display === 'none') el.style.display = '';
      const head = headBand(n, s, v.scale);
      const bandPx = head.px;
      const r = box(n.depth === 0 ? { x: s.x, y: s.y, w: s.w, h: bandPx } : s);
      el.style.left = `${r.x}px`; el.style.top = `${r.y}px`; el.style.width = `${r.w}px`; el.style.height = `${r.h}px`;
      // Names were fitted at rest; a cell shrinking under that size fades them, the next rest refits them.
      el.style.setProperty('--label-a', String(ramp(s.w / Math.max(0.001, n.rect.w * r0.scale), 0.55, 0.85)));
      if (n.depth === 0) {
        el.style.setProperty('--head-k', String(headScale(bandPx)));
        // The name rides the map's leading edge while its make runs off it, as a map keeps a street name in view.
        el.style.setProperty('--head-shift', `${Math.round(Math.min(Math.max(0, -s.x), Math.max(0, s.w - 160)))}px`);
        const a = head.alpha * ramp(bandPx, 4, 10);
        el.style.opacity = String(a);
        // A hidden header takes no clicks: the families under an unshown header answer them.
        el.style.visibility = a > 0 ? '' : 'hidden';
      } else {
        el.style.opacity = String(ramp(Math.min(s.w, s.h), 0.75, 6));
      }
    }
  }, []);
  const draw = useCallback(() => { if (frame.current === null) frame.current = frameAfter(paint); }, [paint]);
  const stop = useCallback(() => { if (anim.current !== null) { cancelFrame(anim.current); anim.current = null; } }, []);

  /** The camera came to rest: refit the names, and report the make that fills the map if it changed. */
  const settle = useCallback((how: How) => {
    const b = builtRef.current;
    moving.current = false;
    if (!b) return;
    restRef.current = vp.current;
    setRest(vp.current);
    const i = focusMakeOf(b.model, vp.current, viewRef.current, prefer.current);
    const brand = i === null ? null : b.brandOf.get(b.model.nodes[i].id)!.brand;
    if (brand === reported.current) return;
    reported.current = brand;
    if (how !== 'program') cbs.current.onFocusChange?.(brand, how);
  }, []);

  const fly = useCallback((target: Viewport, how: How, ms = 420) => {
    const b = builtRef.current;
    if (!b) return;
    const w = viewRef.current;
    const goal = clamped(target, b.model.canvas, w, b.model.maxScale);
    stop();
    const from = vp.current;
    if (ms <= 0 || reducedMotion() || sameViewport(from, goal)) { vp.current = goal; paint(); settle(how); return; }
    moving.current = true;
    const t0 = clock();
    const step = (t: number) => {
      const k = Math.min(1, Math.max(0, (t - t0) / ms));
      vp.current = k >= 1 ? goal : lerpViewport(from, goal, ease(k), w);
      paint();
      if (k < 1) { anim.current = frameAfter(step); return; }
      anim.current = null;
      settle(how);
    };
    anim.current = frameAfter(step);
  }, [paint, settle, stop]);

  // A new layout (data, basis or map size): keep your place by the cell at the centre, not by raw pixels.
  useLayoutEffect(() => {
    if (!built) { placed.current = null; return; }
    const prev = placed.current;
    placed.current = { model: built.model, view };
    stop();
    let v: Viewport;
    if (!prev) {
      const want = findMake(built, focusMake);
      prefer.current = want;
      reported.current = want === null ? null : built.brandOf.get(built.model.nodes[want].id)!.brand;
      v = want === null ? FIT : fitting(built.model.nodes[want].rect, view);
    } else {
      v = restoreAnchor(built.model, anchorOf(prev.model, vp.current, prev.view), view);
      const was = prefer.current === null ? undefined : prev.model.nodes[prefer.current]?.id;
      prefer.current = was === undefined ? null : built.model.byId.get(was) ?? null;
    }
    v = clamped(v, built.model.canvas, view, built.model.maxScale);
    vp.current = v; restRef.current = v; setRest(v);
    paint();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [built]);

  // The page's scope moved from outside the map (Back, a crumb, a callout, a link): fly there.
  useEffect(() => {
    if (!built || !placed.current) return;
    const want = findMake(built, focusMake);
    if (focusMake && want === null) return;
    const brand = want === null ? null : built.brandOf.get(built.model.nodes[want].id)!.brand;
    if (brand === reported.current) return;
    reported.current = brand;
    prefer.current = want;
    fly(want === null ? FIT : fitting(built.model.nodes[want].rect, view), 'program');
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [focusMake, built]);

  useEffect(() => () => { stop(); if (frame.current !== null) cancelFrame(frame.current); }, [stop]);

  // ─── Gestures (native listeners: React's wheel and touchmove are passive and cannot keep the page still) ───
  const hasMap = !!built;
  useEffect(() => {
    const el = rootEl.current;
    if (!el || !hasMap) return;
    const local = (cx: number, cy: number) => { const r = el.getBoundingClientRect(); return { x: cx - r.left, y: cy - r.top }; };
    const lim = (v: Viewport, give = 0) => {
      const m = builtRef.current!.model;
      return clamped(v, m.canvas, viewRef.current, m.maxScale, give);
    };
    const begin = () => { stop(); prefer.current = null; moving.current = true; setTooltip(null); };
    let restTimer: ReturnType<typeof setTimeout> | null = null;
    const restSoon = () => { if (restTimer) clearTimeout(restTimer); restTimer = setTimeout(() => { restTimer = null; settle('gesture'); }, 180); };
    /** Release: carry on the way the pointer was heading, then ease inside the edges. Nothing snaps to a level. */
    const fling = (samples: Sample[]) => {
      const a = samples[0], z = samples[samples.length - 1];
      const dt = a && z ? z.t - a.t : 0;
      const live = a && z && dt > 0 && clock() - z.t < 80;
      const carry = live ? { x: ((z.x - a.x) / dt) * 220, y: ((z.y - a.y) / dt) * 220 } : { x: 0, y: 0 };
      fly(panned(vp.current, carry.x, carry.y), 'gesture', live ? 520 : 260);
    };

    const onWheel = (e: WheelEvent) => {
      if (!builtRef.current) return;
      const unit = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? viewRef.current.h : 1;
      const dx = e.deltaX * unit, dy = e.deltaY * unit;
      if (e.ctrlKey || e.metaKey) {
        // A trackpad pinch arrives as a ctrl-wheel; ctrl or cmd with a mouse wheel zooms the same way.
        e.preventDefault();
        begin();
        const p = local(e.clientX, e.clientY);
        vp.current = lim(zoomedAbout(vp.current, Math.exp(-Math.max(-60, Math.min(60, dy)) * 0.01), p.x, p.y));
        draw(); restSoon();
        return;
      }
      // At the whole market the wheel scrolls the page; zoomed in it pans the map until its edge, then the page.
      if (vp.current.scale <= AT_FIT) return;
      const next = lim(panned(vp.current, -dx, -dy));
      if (Math.abs(next.x - vp.current.x) < 0.01 && Math.abs(next.y - vp.current.y) < 0.01) return;
      e.preventDefault();
      begin();
      vp.current = next;
      draw(); restSoon();
    };

    let drag: { id: number; x0: number; y0: number; base: Viewport; moved: boolean; samples: Sample[] } | null = null;
    const onPointerDown = (e: PointerEvent) => {
      if (e.pointerType === 'touch' || e.button !== 0) return;
      dragged.current = false;
      if (vp.current.scale <= AT_FIT) return;
      drag = { id: e.pointerId, x0: e.clientX, y0: e.clientY, base: vp.current, moved: false, samples: [] };
    };
    const onPointerMove = (e: PointerEvent) => {
      if (!drag || e.pointerId !== drag.id) return;
      if (!drag.moved) {
        if (Math.hypot(e.clientX - drag.x0, e.clientY - drag.y0) < 5) return;
        drag.moved = true; dragged.current = true;
        begin();
        drag.base = vp.current; drag.x0 = e.clientX; drag.y0 = e.clientY;
        try { el.setPointerCapture(e.pointerId); } catch { /* the pointer already left */ }
        el.classList.add('is-dragging');
      }
      track(drag.samples, e.clientX, e.clientY);
      vp.current = lim(panned(drag.base, e.clientX - drag.x0, e.clientY - drag.y0), 0.35);
      draw();
    };
    const onPointerUp = (e: PointerEvent) => {
      if (!drag || e.pointerId !== drag.id) return;
      const d = drag;
      drag = null;
      el.classList.remove('is-dragging');
      if (d.moved) fling(d.samples);
    };

    type Touch = { mode: 'pending' | 'pan' | 'page' | 'pinch'; base: Viewport; x0: number; y0: number; d0: number; samples: Sample[] };
    let touch: Touch | null = null;
    const points = (e: TouchEvent) => Array.from(e.touches, (t) => local(t.clientX, t.clientY));
    const pinchFrom = (p: { x: number; y: number }[]): Touch => ({ mode: 'pinch', base: vp.current, x0: (p[0].x + p[1].x) / 2,
      y0: (p[0].y + p[1].y) / 2, d0: Math.max(1, Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y)), samples: [] });
    const onTouchStart = (e: TouchEvent) => {
      if (!builtRef.current) return;
      const p = points(e);
      if (p.length === 1) { dragged.current = false; touch = { mode: 'pending', base: vp.current, x0: p[0].x, y0: p[0].y, d0: 1, samples: [] }; }
      else if (p.length >= 2 && touch?.mode !== 'page') { begin(); dragged.current = true; touch = pinchFrom(p); }
    };
    const onTouchMove = (e: TouchEvent) => {
      if (!touch) return;
      const p = points(e);
      // A second finger that landed outside the map never sent its touchstart here: the pinch starts now.
      if (p.length >= 2 && touch.mode !== 'pinch' && touch.mode !== 'page') { begin(); dragged.current = true; touch = pinchFrom(p); return; }
      if (touch.mode === 'pinch') {
        // Once the browser is scrolling the page this move cannot be held; leave it to the page.
        if (p.length < 2 || !e.cancelable) return;
        e.preventDefault();
        const mx = (p[0].x + p[1].x) / 2, my = (p[0].y + p[1].y) / 2, d = Math.hypot(p[0].x - p[1].x, p[0].y - p[1].y);
        vp.current = lim(zoomedAbout(panned(touch.base, mx - touch.x0, my - touch.y0), d / touch.d0, mx, my), 0.35);
        draw();
        return;
      }
      if (p.length !== 1 || touch.mode === 'page') return;
      const dx = p[0].x - touch.x0, dy = p[0].y - touch.y0;
      if (touch.mode === 'pending') {
        if (Math.hypot(dx, dy) < 6) return;
        // At the whole market, or pushing past the map's top or bottom edge, a one-finger drag scrolls the page.
        const v = vp.current;
        const vertical = Math.abs(dy) > Math.abs(dx);
        const stuck = v.scale <= AT_FIT || (vertical && Math.abs(lim(panned(v, 0, dy)).y - v.y) < 0.5);
        if (stuck || !e.cancelable) { touch.mode = 'page'; return; }
        e.preventDefault();
        begin(); dragged.current = true;
        touch = { ...touch, mode: 'pan', base: vp.current, x0: p[0].x, y0: p[0].y };
        return;
      }
      e.preventDefault();
      track(touch.samples, p[0].x, p[0].y);
      vp.current = lim(panned(touch.base, dx, dy), 0.35);
      draw();
    };
    const onTouchEnd = (e: TouchEvent) => {
      if (!touch) return;
      const p = points(e);
      if (touch.mode === 'pinch') {
        if (p.length >= 2) { touch = pinchFrom(p); return; }
        if (p.length === 1) { touch = { mode: 'pan', base: vp.current, x0: p[0].x, y0: p[0].y, d0: 1, samples: [] }; return; }
        touch = null;
        fly(vp.current, 'gesture', 260);
        return;
      }
      if (p.length) return;
      const t = touch;
      touch = null;
      if (t.mode === 'pan') fling(t.samples);
    };

    // Safari on a Mac sends a trackpad pinch as gesture events, not a ctrl-wheel.
    type GestureEvt = Event & { scale: number; clientX: number; clientY: number };
    let gesture: { base: Viewport; x: number; y: number } | null = null;
    const onGestureStart = (e: Event) => {
      e.preventDefault();
      if (touch) return;
      const g = e as GestureEvt;
      begin();
      const p = local(g.clientX, g.clientY);
      gesture = { base: vp.current, x: p.x, y: p.y };
    };
    const onGestureChange = (e: Event) => {
      e.preventDefault();
      if (!gesture) return;
      vp.current = lim(zoomedAbout(gesture.base, (e as GestureEvt).scale, gesture.x, gesture.y));
      draw();
    };
    const onGestureEnd = (e: Event) => { e.preventDefault(); if (!gesture) return; gesture = null; settle('gesture'); };
    // A drag ends over a tile: that is not a click on it.
    const onClickCapture = (e: MouseEvent) => {
      if (!dragged.current) return;
      dragged.current = false;
      e.stopPropagation(); e.preventDefault();
    };

    const held = { passive: false } as AddEventListenerOptions;
    el.addEventListener('wheel', onWheel, held);
    el.addEventListener('pointerdown', onPointerDown);
    el.addEventListener('pointermove', onPointerMove);
    el.addEventListener('pointerup', onPointerUp);
    el.addEventListener('pointercancel', onPointerUp);
    el.addEventListener('touchstart', onTouchStart, { passive: true });
    el.addEventListener('touchmove', onTouchMove, held);
    // A finger that started outside the map lifts outside it too: hear every lift while a touch is live.
    document.addEventListener('touchend', onTouchEnd);
    document.addEventListener('touchcancel', onTouchEnd);
    el.addEventListener('gesturestart', onGestureStart, held);
    el.addEventListener('gesturechange', onGestureChange, held);
    el.addEventListener('gestureend', onGestureEnd, held);
    el.addEventListener('click', onClickCapture, true);
    return () => {
      if (restTimer) clearTimeout(restTimer);
      el.removeEventListener('wheel', onWheel, held);
      el.removeEventListener('pointerdown', onPointerDown);
      el.removeEventListener('pointermove', onPointerMove);
      el.removeEventListener('pointerup', onPointerUp);
      el.removeEventListener('pointercancel', onPointerUp);
      el.removeEventListener('touchstart', onTouchStart);
      el.removeEventListener('touchmove', onTouchMove, held);
      document.removeEventListener('touchend', onTouchEnd);
      document.removeEventListener('touchcancel', onTouchEnd);
      el.removeEventListener('gesturestart', onGestureStart, held);
      el.removeEventListener('gesturechange', onGestureChange, held);
      el.removeEventListener('gestureend', onGestureEnd, held);
      el.removeEventListener('click', onClickCapture, true);
    };
  }, [hasMap, draw, fly, settle, stop]);

  /** A click (or Enter) on a cell: one step deeper from where you are. */
  const tap = useCallback((i: number, inHeader: boolean, e: React.MouseEvent | React.KeyboardEvent) => {
    const b = builtRef.current;
    if (!b) return;
    setTooltip(null);
    const res = tapNode(b.model, i, inHeader, vp.current, viewRef.current, prefer.current);
    if (res.kind === 'zoom') { prefer.current = res.node; fly(fitting(b.model.nodes[res.node].rect, viewRef.current), 'click'); return; }
    if (res.kind !== 'open') return;
    const focus = 'detail' in e && e.detail === 0;
    const id = b.model.nodes[res.node].id;
    if (b.model.nodes[res.node].depth === 0) { cbs.current.onPickBrand(b.brandOf.get(id)!.brand, focus); return; }
    const r = b.rowOf.get(id)!;
    if (cbs.current.coarse) setSheet(r); else cbs.current.pick(r, focus);
  }, [fly]);

  const onKeyDown = (e: React.KeyboardEvent) => {
    const b = builtRef.current;
    if (!b || e.altKey || e.ctrlKey || e.metaKey) return;
    const w = viewRef.current;
    if (e.key === '+' || e.key === '=' || e.key === '-' || e.key === '_') {
      e.preventDefault();
      prefer.current = null;
      fly(zoomedAbout(vp.current, e.key === '+' || e.key === '=' ? 1.6 : 1 / 1.6, w.w / 2, w.h / 2), 'gesture', 200);
    } else if (e.key === 'Escape' && vp.current.scale > AT_FIT) {
      e.preventDefault();
      const out = zoomOutStep(b.model, vp.current, w, prefer.current);
      prefer.current = null;
      fly(out, 'click');
    }
  };

  // The cells, rendered for the resting camera only: a gesture moves them without this running again.
  const cells = useMemo(() => {
    if (!built) return null;
    const { model } = built;
    return model.roots.map((ri) => {
      const n = model.nodes[ri];
      const b = built.brandOf.get(n.id)!;
      const s = screenRect(rest, n.rect);
      const head = headBand(n, s, rest.scale);
      const hb = box({ x: s.x, y: s.y, w: s.w, h: head.px });
      const mm = makeMoves?.[b.brand];
      const mv = mm ? moveTextShort(mm) : '';
      const show = headerParts(b.brand.toUpperCase(), moneyShort(b.usd), mv, hb.w / headScale(hb.h));
      return <div key={b.brand}>
        <button ref={(el) => { els.current[ri] = el; }} type="button" className="brand-family-map__brand" onClick={(e) => tap(ri, true, e)}
          aria-label={`${b.brand}: ${money(b.usd)}`}
          style={{ left: hb.x, top: hb.y, width: hb.w, height: hb.h, opacity: head.alpha * ramp(head.px, 4, 10),
            visibility: head.alpha * ramp(head.px, 4, 10) > 0 ? undefined : 'hidden', borderLeftColor: mm ? tileFill(mm) : undefined }} title={`${b.brand}: ${money(b.usd)}${mm?.kind === 'move' ? ` · ${horizonShortLabel}: sales ${signedPct(mm.raw)} (${mm.prior.toLocaleString('en-US')} → ${mm.sold.toLocaleString('en-US')})` : ''}`}>
          {/* The name always: a header only shows where its name fits (headBand), at rest or mid-zoom. */}
          {<span className="brand-family-map__head">
            <MakeIdentity make={b.brand} inverse compact />
            {show.move && mm && <span className={`brand-family-map__move brand-family-map__move--${mm.kind}`} style={{ backgroundColor: tileFill(mm) }}>{mv}</span>}
            {show.dollars && <span className="brand-family-map__dollars">{moneyShort(b.usd)}</span>}
          </span>}
        </button>
        {n.children.map((ci) => {
          const c = model.nodes[ci];
          const r = built.rowOf.get(c.id)!;
          const t = box(screenRect(rest, c.rect));
          // "more families" and "other models" are not a family: never colored.
          const move = moveFor(r);
          return <div key={c.id} className={r.family_key === 'more' || r.family_key === 'other' ? 'brand-family-map__rest' : undefined}
            ref={(el) => { els.current[ci] = (el?.firstElementChild as HTMLElement | null) ?? null; }}
            onFocus={(e) => { const bounds = e.target.getBoundingClientRect(); setFocusedTile(c.id); setTooltip({ row: r, x: bounds.left, y: bounds.bottom }); }}
            onBlur={() => { setFocusedTile(null); setTooltip(null); }}
            onMouseLeave={() => setTooltip(null)}
            onKeyDown={(e) => { if (e.key === 'Escape' && tipOpen.current) { e.stopPropagation(); setTooltip(null); } }}
            onMouseMove={(e) => { if (!cbs.current.coarse && !moving.current) setTooltip({ row: r, x: e.clientX, y: e.clientY }); }}>
            <MarketTile node={toNode(r)} move={move} basis={basis} x={t.x} y={t.y} w={t.w} h={t.h}
              ariaLabel={`${r.brand} ${label(r)}`} describedBy={focusedTile === c.id ? tooltipId : undefined}
              onClick={(e) => tap(ci, false, e)}
              title={`${r.brand} ${label(r)}: ${money(r.usd ?? 0)} · ${(r.sold ?? 0).toLocaleString('en-US')} sold${move.kind === 'move' ? ` · ${horizonShortLabel}: sales ${signedPct(move.raw)} (${move.prior.toLocaleString('en-US')} → ${move.sold.toLocaleString('en-US')}), ${signedPct(move.rel)} vs market` : ''}`} />
          </div>;
        })}
      </div>;
    });
  }, [built, rest, basis, moveFor, horizonShortLabel, focusedTile, tooltipId, tap, makeMoves]);

  if (rows === undefined) return <div className="brand-family-map__empty"><Text role="caption">Reading the map…</Text></div>;
  if (!built) return <div className="brand-family-map__empty"><Text role="caption">The map with families inside could not be read.</Text></div>;
  // The card and the sheet sit outside the gesture root, so its touch, wheel, click and key handling never reach them.
  return <>
    <div ref={rootEl} className="brand-family-map" onMouseLeave={() => setTooltip(null)} onKeyDown={onKeyDown}>
      {cells}
    </div>
    {tooltip && createPortal(<MarketCard id={tooltipId} node={inspected(tooltip.row)} move={moveFor(tooltip.row)} base={baseline}
      x={tooltip.x} y={tooltip.y} windowLabel={windowLabel} gateMin={gateMin} />, document.body)}
    {sheet && <MarketSheet node={inspected(sheet)} move={moveFor(sheet)} base={baseline} windowLabel={windowLabel} gateMin={gateMin}
      onClose={() => setSheet(null)} onOpen={() => { const r = sheet; setSheet(null); pick(r, true); }} />}
  </>;
}

// A two-way view switch for the map's header.
export function MapViewSwitch<V extends string>({ value, options, onChange, label }: {
  value: V; options: { value: V; label: string }[]; onChange: (v: V) => void; label: string;
}) {
  return <div className="map-view-switch" role="group" aria-label={label}>
    {options.map((o) => <button key={o.value} type="button" className="map-view-switch__option" aria-pressed={value === o.value} onClick={() => onChange(o.value)}>
      <Text role="label">{o.label}</Text>
    </button>)}
  </div>;
}
