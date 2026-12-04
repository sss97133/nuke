import { squarify } from '../../lib/squarify';

// The market map as one canvas you pinch and roll, not a stack of maps that snap (Skylar, 2026-12-03: "i wanna pinch
// and see stuff i dont like the snapping"). The web port of the iOS ZoomTreemap (PR #4438, ZoomTreemap.swift):
// - The tree (makes, their families inside) is laid out once per data set and map size. Zoom and pan are one affine
//   map of those rects (screen = reference × scale + offset), so a cell never moves relative to its neighbours.
// - Where you are is derived, never stored: the deepest cells holding the map's centre that are zoomed to at least 80%
//   of the scale that fits them whole.
// - A click goes one step deeper: a make flies to fill the map; a family opens once its make is where you are.
// Pure functions only; BrandFamilyMap owns the DOM and the gestures.

export interface Rect { x: number; y: number; w: number; h: number }
export interface Size { w: number; h: number }
/** screen = reference × scale + (x, y). */
export interface Viewport { scale: number; x: number; y: number }

export const FIT: Viewport = { scale: 1, x: 0, y: 0 };
/** At or below this scale the map shows the whole market: wheel and one-finger drags belong to the page. */
export const AT_FIT = 1.0001;

export function screenRect(v: Viewport, r: Rect): Rect {
  return { x: r.x * v.scale + v.x, y: r.y * v.scale + v.y, w: r.w * v.scale, h: r.h * v.scale };
}

export function toReference(v: Viewport, px: number, py: number): { x: number; y: number } {
  return { x: (px - v.x) / v.scale, y: (py - v.y) / v.scale };
}

export function panned(v: Viewport, dx: number, dy: number): Viewport {
  return { scale: v.scale, x: v.x + dx, y: v.y + dy };
}

/** Zoom by `m`, keeping the reference point under the screen point (px, py) under it. */
export function zoomedAbout(v: Viewport, m: number, px: number, py: number): Viewport {
  return { scale: v.scale * m, x: px - (px - v.x) * m, y: py - (py - v.y) * m };
}

/** Inside the canvas: scale in [1, maxScale], and the canvas always covers the map (centred when smaller). `give` lets
 *  a live gesture pull past an edge with resistance (0 = hard clamp, the resting state). */
export function clamped(v: Viewport, canvas: Size, view: Size, maxScale: number, give = 0): Viewport {
  let scale = v.scale;
  if (give > 0) {
    if (scale < 1) scale = 1 - (1 - scale) * give;
    if (scale > maxScale) scale = maxScale + (scale - maxScale) * give;
  } else {
    scale = Math.min(Math.max(scale, 1), maxScale);
  }
  // A scale pulled back keeps the point it was zooming about where the gesture left it.
  const m = scale / v.scale;
  const cx = view.w / 2, cy = view.h / 2;
  const base = m === 1 ? v : { scale, x: cx - (cx - v.x) * m, y: cy - (cy - v.y) * m };
  const axis = (o: number, content: number, room: number) => {
    if (content <= room) return (room - content) / 2;
    const lo = room - content, hi = 0;
    if (o > hi) return give > 0 ? hi + (o - hi) * give : hi;
    if (o < lo) return give > 0 ? lo + (o - lo) * give : lo;
    return o;
  };
  return { scale, x: axis(base.x, canvas.w * scale, view.w), y: axis(base.y, canvas.h * scale, view.h) };
}

/** The viewport that shows `r` whole and centred, with `margin` screen pixels around it. */
export function fitting(r: Rect, view: Size, margin = 6): Viewport {
  if (!(r.w > 0 && r.h > 0)) return FIT;
  const s = Math.min((view.w - margin * 2) / r.w, (view.h - margin * 2) / r.h);
  return { scale: s, x: view.w / 2 - (r.x + r.w / 2) * s, y: view.h / 2 - (r.y + r.h / 2) * s };
}

/** Between two viewports: the scale on a log scale, the reference point at the map's centre in a straight line, so a
 *  fly reads as one zoom and not a slide plus a zoom. */
export function lerpViewport(a: Viewport, b: Viewport, t: number, view: Size): Viewport {
  const scale = Math.exp(Math.log(a.scale) + (Math.log(b.scale) - Math.log(a.scale)) * t);
  const ca = toReference(a, view.w / 2, view.h / 2), cb = toReference(b, view.w / 2, view.h / 2);
  const cx = ca.x + (cb.x - ca.x) * t, cy = ca.y + (cb.y - ca.y) * t;
  return { scale, x: view.w / 2 - cx * scale, y: view.h / 2 - cy * scale };
}

/** 0 below `lo` on-screen pixels, 1 above `hi`, smooth between. */
export function ramp(x: number, lo: number, hi: number): number {
  const t = Math.min(Math.max((x - lo) / (hi - lo), 0), 1);
  return t * t * (3 - 2 * t);
}

export function sameViewport(a: Viewport, b: Viewport, eps = 1e-6): boolean {
  return Math.abs(a.scale - b.scale) < eps && Math.abs(a.x - b.x) < eps * 100 && Math.abs(a.y - b.y) < eps * 100;
}

// ─── The laid-out tree ───

/** `headW`: the reference width the make's name needs in its header (0 when unknown). */
export interface ZoomGroup { id: string; value: number; children: { id: string; value: number }[]; headW?: number }
export interface ZoomNode {
  id: string;
  /** The cell, in reference pixels (the map at fit). */
  rect: Rect;
  /** Header band height in reference pixels: reserved only when the name fits it at fit, else 0 (see headBand). */
  band: number;
  /** Width the make's name needs in its header, in screen pixels. */
  headW: number;
  depth: number;
  parent: number | null;
  children: number[];
  /** The scale at which this cell's own cells fill the map. */
  readAt: number;
}
export interface ZoomModel { nodes: ZoomNode[]; roots: number[]; canvas: Size; maxScale: number; byId: Map<string, number> }

export const HEAD = 16;
/** The smallest header band that holds a name. */
export const HEAD_MIN = 10;

/** A make's header on screen at viewport scale `scale`, its cell at `s` (screen): its height and how visible it is.
 *  A make whose name fit its band at fit keeps that band. One too small at fit reserves none, so its families take
 *  the whole cell; once zoom makes the cell big enough for its name, the header lays over the top of its families.
 *  A band never draws without the room for its name, so no empty header shows at rest or mid-zoom. */
export function headBand(n: ZoomNode, s: Rect, scale: number): { px: number; alpha: number } {
  if (n.depth !== 0 || !n.children.length) return { px: 0, alpha: 0 };
  if (n.band > 0) return { px: n.band * scale, alpha: 1 };
  const px = Math.min(HEAD, s.h * 0.3);
  return { px, alpha: n.headW <= s.w ? ramp(px, HEAD_MIN, HEAD_MIN + 3) : 0 };
}

/** Lay the makes out at fit, each with its families inside below a header band; built once per data set and size. */
export function buildZoomModel(groups: readonly ZoomGroup[], canvas: Size, view: Size = canvas): ZoomModel {
  const nodes: ZoomNode[] = [];
  const roots: number[] = [];
  const byId = new Map<string, number>();
  const frames = squarify(groups.filter((g) => g.value > 0).map((g) => ({ node: g, area: g.value })), 0, 0, canvas.w, canvas.h);
  for (const f of frames) {
    const g = f.node;
    const kids = g.children.filter((c) => c.value > 0);
    const fit = Math.min(HEAD, f.h * 0.3);
    const headW = g.headW ?? 0;
    const band = kids.length && fit >= HEAD_MIN && headW <= f.w ? fit : 0;
    const inner: Rect = { x: f.x + 1, y: f.y + band + 1, w: Math.max(0, f.w - 2), h: Math.max(0, f.h - band - 2) };
    const readAt = Math.max(1, inner.w > 0 && inner.h > 0 ? Math.min(view.w / inner.w, view.h / inner.h) : 1);
    const idx = nodes.length;
    nodes.push({ id: g.id, rect: { x: f.x, y: f.y, w: f.w, h: f.h }, band, headW, depth: 0, parent: null, children: [], readAt });
    byId.set(g.id, idx);
    roots.push(idx);
    for (const t of squarify(kids.map((c) => ({ node: c, area: c.value })), inner.x, inner.y, inner.w, inner.h)) {
      if (!(t.w > 0 && t.h > 0)) continue;
      const c = nodes.length;
      nodes.push({ id: t.node.id, rect: { x: t.x, y: t.y, w: t.w, h: t.h }, band: 0, headW: 0, depth: 1, parent: idx, children: [], readAt });
      byId.set(t.node.id, c);
      nodes[idx].children.push(c);
    }
  }
  // Deep enough that the smallest make fills the map, with room to look closer.
  const maxScale = Math.min(400, Math.max(4, ...nodes.map((n) => n.readAt * 1.6)));
  return { nodes, roots, canvas, maxScale, byId };
}

const inside = (r: Rect, x: number, y: number) => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h;

/** The cells under a reference point, outermost first. */
export function chainAt(m: ZoomModel, x: number, y: number): number[] {
  const out: number[] = [];
  let level = m.roots;
  for (;;) {
    const i = level.find((n) => inside(m.nodes[n].rect, x, y));
    if (i === undefined) return out;
    out.push(i);
    level = m.nodes[i].children;
  }
}

export function ancestry(m: ZoomModel, i: number): number[] {
  const out: number[] = [];
  for (let n: number | null = i; n !== null; n = m.nodes[n].parent) out.unshift(n);
  return out;
}

/** Where you are: the deepest cells that hold the map's centre and are zoomed to at least 80% of the scale that fits
 *  them. Judged by each cell's own fit, not by screen share: a wide make fitted by its width covers a third of a tall
 *  map and is still the place you are in. */
export function focusOf(m: ZoomModel, v: Viewport, view: Size, prefer: number | null = null): number[] {
  const c = toReference(v, view.w / 2, view.h / 2);
  // Two stacked cells of one width fit at the same scale: the one the camera was sent to (a click) is the place.
  const preferred = new Set(prefer === null || !m.nodes[prefer] ? [] : ancestry(m, prefer));
  const out: number[] = [];
  let level = m.roots;
  for (;;) {
    // A make at the canvas edge rests clamped, not centred, so the centre can sit beside it. One that is zoomed to
    // its fit and all on screen is still where you are; the one holding the centre wins a tie.
    let pick: number | undefined, best = -1;
    for (const i of level) {
      const r = m.nodes[i].rect;
      if (v.scale < fitting(r, view).scale * 0.8) continue;
      const s = screenRect(v, r);
      const vis = Math.max(0, Math.min(s.x + s.w, view.w) - Math.max(s.x, 0)) * Math.max(0, Math.min(s.y + s.h, view.h) - Math.max(s.y, 0));
      const holds = inside(r, c.x, c.y);
      const whole = vis >= 0.85 * s.w * s.h;
      if (!holds && !whole) continue;
      const score = (preferred.has(i) && whole ? 1e13 : 0) + (holds ? 1e12 : 0) + vis;
      if (score > best) { best = score; pick = i; }
    }
    if (pick === undefined) return out;
    out.push(pick);
    level = m.nodes[pick].children;
  }
}

/** The make the URL names: the make you are in, none at the whole market. */
export function focusMakeOf(m: ZoomModel, v: Viewport, view: Size, prefer: number | null = null): number | null {
  if (v.scale <= AT_FIT) return null;
  return focusOf(m, v, view, prefer)[0] ?? null;
}

export type TapResult = { kind: 'zoom'; node: number } | { kind: 'open'; node: number } | { kind: 'none' };

/** One step deeper from where you are, for a click on cell `i` (or on its header band). A make's header zooms it to
 *  fill the map, and opens it once you are in it. A family zooms to its make first; inside its make it opens once it
 *  is readable (36 px), and zooms until then. */
export function tapNode(m: ZoomModel, i: number, inHeader: boolean, v: Viewport, view: Size, prefer: number | null = null): TapResult {
  const here = new Set(focusOf(m, v, view, prefer));
  const n = m.nodes[i];
  if (n.children.length) {
    if (inHeader) return here.has(i) ? { kind: 'open', node: i } : { kind: 'zoom', node: i };
    return here.has(i) ? { kind: 'none' } : { kind: 'zoom', node: i };
  }
  const first = ancestry(m, i).find((a) => !here.has(a));
  if (first === undefined) return { kind: 'open', node: i };
  if (first !== i) return { kind: 'zoom', node: first };
  const r = screenRect(v, n.rect);
  return Math.min(r.w, r.h) >= 36 ? { kind: 'open', node: i } : { kind: 'zoom', node: i };
}

/** The same step for a point on the map (screen pixels). */
export function tapAt(m: ZoomModel, px: number, py: number, v: Viewport, view: Size, prefer: number | null = null): TapResult {
  const p = toReference(v, px, py);
  const chain = chainAt(m, p.x, p.y);
  if (!chain.length) return { kind: 'none' };
  const i = chain[chain.length - 1];
  const n = m.nodes[i];
  return tapNode(m, i, n.children.length > 0 && p.y < n.rect.y + n.band, v, view, prefer);
}

/** One step out: the deepest place you are in whose whole is wider than what you see now (so a family that fills
 *  its make, or the make you are already fitted to, never holds you), else the whole market. */
export function zoomOutStep(m: ZoomModel, v: Viewport, view: Size, prefer: number | null = null): Viewport {
  const f = focusOf(m, v, view, prefer);
  for (let k = f.length - 1; k >= 0; k -= 1) {
    const fit = clamped(fitting(m.nodes[f[k]].rect, view), m.canvas, view, m.maxScale);
    if (fit.scale < v.scale / 1.1) return fit;
  }
  return FIT;
}

// ─── Keeping your place across a relayout (new data or a new map size) ───

export interface Anchor { id: string; u: number; v: number; px: number }

/** The deepest cell at the map's centre, where the centre sits inside it, and how wide it is on screen. */
export function anchorOf(m: ZoomModel, v: Viewport, view: Size): Anchor | null {
  if (v.scale <= AT_FIT) return null;
  const c = toReference(v, view.w / 2, view.h / 2);
  const chain = chainAt(m, c.x, c.y);
  const i = chain[chain.length - 1];
  if (i === undefined) return null;
  const r = m.nodes[i].rect;
  return { id: m.nodes[i].id, u: (c.x - r.x) / r.w, v: (c.y - r.y) / r.h, px: r.w * v.scale };
}

/** The viewport that puts the anchored cell back under the centre at the same on-screen width. */
export function restoreAnchor(m: ZoomModel, a: Anchor | null, view: Size): Viewport {
  const i = a ? m.byId.get(a.id) : undefined;
  if (!a || i === undefined) return FIT;
  const r = m.nodes[i].rect;
  const scale = a.px / r.w;
  const v = { scale, x: view.w / 2 - (r.x + a.u * r.w) * scale, y: view.h / 2 - (r.y + a.v * r.h) * scale };
  return clamped(v, m.canvas, view, m.maxScale);
}
