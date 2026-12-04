import { describe, expect, it } from 'vitest';
import {
  FIT, anchorOf, buildZoomModel, clamped, fitting, focusMakeOf, focusOf, restoreAnchor, screenRect, tapAt, tapNode,
  toReference, zoomOutStep, zoomedAbout, type Size, type Viewport, type ZoomGroup,
} from './zoomViewport';

// Ported from the iOS ZoomTreemapTests (PR #4438): zoom never moves the point being pinched, the resting viewport
// covers the map, a fit shows the cell whole, the layout keeps children inside their parent, a click goes one step
// deeper and where you are follows the screen.
const phone: Size = { w: 390, h: 722 };
const desk: Size = { w: 1440, h: 640 };

/** Synthetic groups (fixture names, not market data): makes of falling value, each with falling families. */
function groups(makes = 24, families = 14): ZoomGroup[] {
  return Array.from({ length: makes }, (_, m) => {
    const children = Array.from({ length: families }, (_, f) => ({ id: `f:M${m}|F${f}`, value: (1000 - f * 60) * (makes - m) }));
    return { id: `b:M${m}`, value: children.reduce((s, c) => s + c.value, 0), children };
  });
}

describe('zoomViewport', () => {
  it('keeps the point under the pinch where it is', () => {
    const start: Viewport = { scale: 1.7, x: -120, y: -300 };
    for (const [px, py] of [[10, 20], [195, 361], [380, 700]]) {
      for (const m of [0.4, 1, 2.5, 7]) {
        const before = toReference(start, px, py), after = toReference(zoomedAbout(start, m, px, py), px, py);
        expect(after.x).toBeCloseTo(before.x, 9);
        expect(after.y).toBeCloseTo(before.y, 9);
      }
    }
  });

  it('rests with the map covered, inside [1, max]', () => {
    for (const v of [{ scale: 0.3, x: 400, y: 900 }, { scale: 3, x: 500, y: -9000 }, { scale: 99, x: 0, y: 0 }]) {
      const c = clamped(v, phone, phone, 8);
      expect(c.scale).toBeGreaterThanOrEqual(1);
      expect(c.scale).toBeLessThanOrEqual(8);
      const shown = screenRect(c, { x: 0, y: 0, w: phone.w, h: phone.h });
      expect(shown.x).toBeLessThanOrEqual(0.001);
      expect(shown.x + shown.w).toBeGreaterThanOrEqual(phone.w - 0.001);
      expect(shown.y).toBeLessThanOrEqual(0.001);
      expect(shown.y + shown.h).toBeGreaterThanOrEqual(phone.h - 0.001);
    }
    // While a gesture pulls past the edge it gives, but less than the finger moved.
    const pulled = clamped({ scale: 2, x: 100, y: 0 }, phone, phone, 8, 0.35);
    expect(pulled.x).toBeGreaterThan(0);
    expect(pulled.x).toBeLessThan(100);
  });

  it('fits a cell whole and centred', () => {
    const r = { x: 200, y: 120, w: 90, h: 60 };
    const s = screenRect(fitting(r, phone), r);
    expect(s.x).toBeGreaterThanOrEqual(0);
    expect(s.x + s.w).toBeLessThanOrEqual(phone.w);
    expect(s.y).toBeGreaterThanOrEqual(0);
    expect(s.y + s.h).toBeLessThanOrEqual(phone.h);
    expect(s.x + s.w / 2).toBeCloseTo(phone.w / 2, 1);
  });

  it('lays children inside their parent, below its header', () => {
    for (const size of [phone, desk]) {
      const m = buildZoomModel(groups(), size);
      expect(m.roots.length).toBe(24);
      for (const n of m.nodes) {
        expect(n.rect.w > 0 && n.rect.h > 0 && Number.isFinite(n.rect.x)).toBe(true);
        for (const c of n.children) {
          const r = m.nodes[c].rect;
          expect(r.x).toBeGreaterThanOrEqual(n.rect.x - 0.01);
          expect(r.x + r.w).toBeLessThanOrEqual(n.rect.x + n.rect.w + 0.01);
          expect(r.y).toBeGreaterThanOrEqual(n.rect.y + n.band - 0.01);
          expect(r.y + r.h).toBeLessThanOrEqual(n.rect.y + n.rect.h + 0.01);
        }
      }
      for (const i of m.roots) {
        const r = m.nodes[i].rect;
        expect(r.x >= -0.01 && r.y >= -0.01 && r.x + r.w <= size.w + 0.01 && r.y + r.h <= size.h + 0.01).toBe(true);
      }
      expect(m.maxScale).toBeGreaterThanOrEqual(4);
    }
  });

  it('goes one step deeper on a click: the make first, then the family', () => {
    const m = buildZoomModel(groups(), phone);
    const make = m.roots.find((i) => m.nodes[i].id === 'b:M0')!;
    const family = m.nodes[make].children[0];
    const p = screenRect(FIT, m.nodes[family].rect);
    expect(tapAt(m, p.x + p.w / 2, p.y + p.h / 2, FIT, phone)).toEqual({ kind: 'zoom', node: make });
    expect(tapNode(m, family, false, FIT, phone)).toEqual({ kind: 'zoom', node: make });
    const inMake = fitting(m.nodes[make].rect, phone);
    const q = screenRect(inMake, m.nodes[family].rect);
    expect(focusOf(m, inMake, phone)[0]).toBe(make);
    expect(tapAt(m, q.x + q.w / 2, q.y + q.h / 2, inMake, phone)).toEqual({ kind: 'open', node: family });
    // The make's header, once you are in it, opens the make; before, it zooms to it.
    const h = screenRect(inMake, m.nodes[make].rect);
    expect(tapAt(m, h.x + h.w / 2, h.y + (m.nodes[make].band * inMake.scale) / 2, inMake, phone)).toEqual({ kind: 'open', node: make });
    expect(tapNode(m, make, true, FIT, phone)).toEqual({ kind: 'zoom', node: make });
    // Escape steps back out: from the make you are fitted to, to the whole market; from deep inside it, to the make.
    expect(zoomOutStep(m, inMake, phone)).toEqual(FIT);
    const deep = zoomedAbout(inMake, 3, q.x + q.w / 2, q.y + q.h / 2);
    const back = zoomOutStep(m, deep, phone);
    expect(back.scale).toBeLessThan(deep.scale);
    expect(back.scale).toBeGreaterThan(1);
    expect(zoomOutStep(m, zoomOutStep(m, back, phone), phone)).toEqual(FIT);
  });

  it('makes a wide or tall make where you are once it is fitted, so a family click opens instead of re-fitting', () => {
    for (const size of [phone, { w: 738, h: 302 }, desk]) {
      const m = buildZoomModel(groups(9, 6), size);
      // Without the click's memory, a make that rests whole on screen is still found (no neighbour holds it out).
      let found = 0;
      for (const make of m.roots) {
        const v = clamped(fitting(m.nodes[make].rect, size), m.canvas, size, m.maxScale);
        if (focusOf(m, v, size)[0] === make) found += 1;
      }
      expect(found).toBeGreaterThanOrEqual(Math.ceil(m.roots.length / 2));
      for (const make of m.roots) {
        const v = clamped(fitting(m.nodes[make].rect, size), m.canvas, size, m.maxScale);
        // Flown there by a click: the make is the place even when a same-width neighbour holds the centre.
        expect(focusOf(m, v, size, make)[0]).toBe(make);
        const fam = m.nodes[make].children[0];
        const r = screenRect(v, m.nodes[fam].rect);
        if (Math.min(r.w, r.h) < 36) continue;
        expect(tapNode(m, fam, false, v, size, make)).toEqual({ kind: 'open', node: fam });
      }
    }
  });

  it('follows the screen: the whole market names no make; a fitted make is where you are', () => {
    const m = buildZoomModel(groups(), phone);
    expect(focusOf(m, FIT, phone)).toEqual([]);
    expect(focusMakeOf(m, FIT, phone)).toBeNull();
    const make = m.roots[0];
    const v = fitting(m.nodes[make].rect, phone);
    expect(focusOf(m, v, phone)).toEqual([make]);
    expect(focusMakeOf(m, v, phone)).toBe(make);
    // Half way out the make is no longer the place.
    expect(focusMakeOf(m, zoomedAbout(v, 0.5, phone.w / 2, phone.h / 2), phone)).toBeNull();
  });

  it('keeps your place across a relayout to a new map size', () => {
    const a = buildZoomModel(groups(), desk);
    const make = a.roots[3];
    const v = fitting(a.nodes[make].rect, desk);
    const taller: Size = { w: desk.w, h: desk.h + 60 };
    const b = buildZoomModel(groups(), taller);
    const w = restoreAnchor(b, anchorOf(a, v, desk), taller);
    expect(focusMakeOf(b, w, taller)).toBe(b.byId.get(a.nodes[make].id));
    expect(restoreAnchor(b, anchorOf(a, FIT, desk), taller)).toEqual(FIT);
  });
});

describe('header bands', () => {
  it('reserves a band only where the name fits at fit, and lays a header over a small make once zoom gives it room', async () => {
    const { buildZoomModel, headBand, screenRect } = await import('./zoomViewport');
    const groups = [
      { id: 'b:Big', value: 900, headW: 60, children: [{ id: 'f:Big|a', value: 600 }, { id: 'f:Big|b', value: 300 }] },
      { id: 'b:Tiny', value: 30, headW: 200, children: [{ id: 'f:Tiny|a', value: 30 }] },
    ];
    const m = buildZoomModel(groups, { w: 400, h: 300 });
    const big = m.nodes[m.byId.get('b:Big')!], tiny = m.nodes[m.byId.get('b:Tiny')!];
    expect(big.band).toBeGreaterThanOrEqual(10);
    expect(tiny.band).toBe(0);
    // Its family fills the whole cell (inside the 1 px gutter).
    const fam = m.nodes[tiny.children[0]];
    expect(fam.rect.y - tiny.rect.y).toBeLessThanOrEqual(1.01);
    // At fit the tiny make's header does not draw; zoomed until its cell is wide and tall enough, it does.
    const at = (scale: number) => headBand(tiny, screenRect({ scale, x: -tiny.rect.x * scale, y: -tiny.rect.y * scale }, tiny.rect), scale);
    expect(at(1).alpha).toBe(0);
    const s = Math.max(200 / tiny.rect.w, 13 / 0.3 / tiny.rect.h) * 1.01;
    expect(at(s).alpha).toBe(1);
    expect(headBand(big, screenRect({ scale: 1, x: 0, y: 0 }, big.rect), 1)).toEqual({ px: big.band, alpha: 1 });
  });
});
