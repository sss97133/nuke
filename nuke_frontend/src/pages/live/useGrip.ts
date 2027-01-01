/** Holding the marble: drag it, throw it, squeeze it with two fingers (or a trackpad pinch), tip the phone. A tap opens it. */
import { useCallback, useEffect, useRef, useState, type PointerEvent } from 'react';
import type { Bid } from '../../lib/bidPulse';
import { Body } from './body';
import { Marble } from './marble';

type Opts = { size: number; keep: string; start: () => { x: number; y: number }; under: (m: Marble, at: DOMRect, grip: HTMLElement) => void; onTap: () => void; onAct: (act: 'moved' | 'thrown' | 'squeezed') => void; off?: boolean };
type P = PointerEvent<HTMLButtonElement>;

export function useGrip(opts: Opts) {
  const grip = useRef<HTMLButtonElement>(null), cv = useRef<HTMLCanvasElement>(null), marble = useRef<Marble | null>(null), o = useRef(opts), body = useRef<Body | null>(null);
  const hold = useRef<{ id: number; dx: number; dy: number; x0: number; y0: number; t: number; moved: boolean; second: { id: number; from: number } | null; at: { x: number; y: number } } | null>(null), tapped = useRef(true), dirty = useRef(true);
  const [flat, setFlat] = useState(false); o.current = opts;
  const off = !!opts.off, size = opts.size;
  /** The page or picture under the glass changed. */
  const look = useCallback(() => { dirty.current = true; }, []);

  useEffect(() => {
    const g = grip.current, c = cv.current; if (off || !g || !c) return;
    const b = body.current = new Body(size), quiet = typeof matchMedia !== 'function' || matchMedia('(prefers-reduced-motion: reduce)').matches;
    let at = { ...o.current.start() }; try { const k = JSON.parse(localStorage.getItem(o.current.keep) ?? 'null'); if (k && isFinite(k.x) && isFinite(k.y)) at = { x: k.x * innerWidth, y: k.y * innerHeight }; } catch { /* first visit */ }
    b.put(Math.max(8, Math.min(innerWidth - size - 8, at.x)), Math.max(8, Math.min(innerHeight - size - 8, at.y))); g.style.transform = b.transform();
    let m: Marble; try { m = marble.current = new Marble(c); } catch { setFlat(true); return; }
    let id = 0, last = performance.now(), looked = 0, went = b.moving, floor = innerHeight;
    const go = (t: number) => {
      id = requestAnimationFrame(go); const dt = Math.min(.05, Math.max(0, (t - last) / 1000)); last = t;
      // an open panel is the floor: the marble lies on its edge and never on the words
      const ground = document.querySelector('.lf-panel')?.getBoundingClientRect().top ?? innerHeight; floor = ground > floor ? ground : floor + (ground - floor) * (quiet ? 1 : 1 - Math.exp(-dt * 12)); if (b.y + size > floor - 8 && !hold.current) went = true;
      const hit = b.step(dt, innerWidth, floor, !!hold.current?.second); if (hit) m.pluck(hit);
      if (quiet) { b.stretch = 0; b.vx = b.vy = 0; }
      if (b.moving || went) { g.style.transform = b.transform(); dirty.current = true; if (!b.moving) try { localStorage.setItem(o.current.keep, JSON.stringify({ x: b.x / innerWidth, y: b.y / innerHeight })); } catch { /* not kept */ } }
      went = b.moving;
      // the page is read again while it moves, and once a second for what changed by itself
      if ((dirty.current && t - looked > 60) || t - looked > 1000) { dirty.current = false; looked = t; o.current.under(m, new DOMRect(b.x, b.y, size, size), g); }
      m.lean = quiet ? { x: 0, y: 0 } : b.lean; m.frame(quiet ? 0 : dt);
    };
    id = requestAnimationFrame(go);
    const roll = () => { dirty.current = true; }, fit = () => { dirty.current = true; b.vx += .01; went = true; };
    const bid = (e: Event) => { const d = (e as CustomEvent<Bid>).detail; m.pluck(d.jump, d.hot); }, felt = () => m.pluck(.3);
    const tip = (e: DeviceOrientationEvent) => { if (e.gamma !== null && e.beta !== null) b.tilt(e.gamma / 40, (e.beta - 40) / 45); };
    // a trackpad pinch arrives as a wheel with ctrl held
    let calm = 0; const wheel = (e: WheelEvent) => { if (!e.ctrlKey) return; e.preventDefault(); b.pinch(Math.exp(b.stretch / .6 - e.deltaY * .012), 0); m.pluck(.05); clearTimeout(calm); calm = window.setTimeout(() => o.current.onAct('squeezed'), 400); };
    addEventListener('scroll', roll, { passive: true, capture: true }); addEventListener('resize', fit); addEventListener('nuke:bid', bid); addEventListener('nuke:pluck', felt); addEventListener('deviceorientation', tip); g.addEventListener('wheel', wheel, { passive: false });
    return () => { cancelAnimationFrame(id); clearTimeout(calm); marble.current = null; removeEventListener('scroll', roll, true); removeEventListener('resize', fit); removeEventListener('nuke:bid', bid); removeEventListener('nuke:pluck', felt); removeEventListener('deviceorientation', tip); g.removeEventListener('wheel', wheel); };
  }, [off, size]);

  // while one finger holds the marble, a second finger anywhere squeezes it: the marble is too small for two
  const second = useRef<(() => void) | null>(null);
  const letGo = () => { second.current?.(); second.current = null; };
  useEffect(() => letGo, []);
  const down = (e: P) => {
    const b = body.current; if (!b || hold.current) return; e.currentTarget.setPointerCapture(e.pointerId); b.held = true; b.vx = b.vy = 0; tapped.current = true;
    hold.current = { id: e.pointerId, dx: e.clientX - b.x, dy: e.clientY - b.y, x0: e.clientX, y0: e.clientY, t: performance.now(), moved: false, second: null, at: { x: e.clientX, y: e.clientY } };
    const span = (q: globalThis.PointerEvent) => Math.max(20, Math.hypot(q.clientX - hold.current!.at.x, q.clientY - hold.current!.at.y));
    const on = (q: globalThis.PointerEvent) => { const h = hold.current; if (!h || q.pointerId === h.id || h.second) return; q.preventDefault(); h.second = { id: q.pointerId, from: span(q) }; tapped.current = false; };
    const mv = (q: globalThis.PointerEvent) => { const h = hold.current; if (h?.second?.id !== q.pointerId) return; b.pinch(span(q) / h.second.from, Math.atan2(q.clientY - h.at.y, q.clientX - h.at.x)); };
    const end = (q: globalThis.PointerEvent) => { const h = hold.current; if (h?.second?.id !== q.pointerId) return; h.second = null; marble.current?.pluck(.5); o.current.onAct('squeezed'); };
    const still = (q: TouchEvent) => { if (hold.current?.second && q.cancelable) q.preventDefault(); };
    addEventListener('pointerdown', on, true); addEventListener('pointermove', mv, true); addEventListener('pointerup', end, true); addEventListener('pointercancel', end, true); addEventListener('touchmove', still, { passive: false });
    second.current = () => { removeEventListener('pointerdown', on, true); removeEventListener('pointermove', mv, true); removeEventListener('pointerup', end, true); removeEventListener('pointercancel', end, true); removeEventListener('touchmove', still); };
  };
  const move = (e: P) => {
    const h = hold.current, b = body.current; if (!h || !b || e.pointerId !== h.id) return; h.at = { x: e.clientX, y: e.clientY };
    if (!h.moved && Math.hypot(e.clientX - h.x0, e.clientY - h.y0) > 6) { h.moved = true; tapped.current = false; } if (!h.moved) return;
    const t = performance.now(); b.carry(Math.max(-size / 3, Math.min(innerWidth - size * .67, e.clientX - h.dx)), Math.max(-size / 3, Math.min(innerHeight - size * .67, e.clientY - h.dy)), (t - h.t) / 1000); h.t = t;
  };
  const up = (e: P) => {
    const h = hold.current, b = body.current; if (!h || !b || e.pointerId !== h.id) return; letGo(); hold.current = null; b.held = false;
    if (performance.now() - h.t > 90) b.vx = b.vy = 0;
    const cap = 3200, v = Math.hypot(b.vx, b.vy); if (v > cap) { b.vx *= cap / v; b.vy *= cap / v; }
    if (h.moved) o.current.onAct(v > 500 ? 'thrown' : 'moved');
  };
  const click = () => { const was = tapped.current; tapped.current = true; if (was) o.current.onTap(); };
  return { grip, cv, marble, flat, look, handlers: { onPointerDown: down, onPointerMove: move, onPointerUp: up, onPointerCancel: up, onClick: click } };
}
