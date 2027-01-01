/**
 * The Nuke mark: the marble, alive. The light inside it moves with the pointer, the scroll, everything track() logs and every auction bid (lib/bidPulse).
 * A still picture stands in where there is no WebGL or the visitor asked for less motion.
 */
import { useEffect, useRef, useState } from 'react';
import { Marble } from '../../pages/live/marble';
import type { Bid } from '../../lib/bidPulse';

export function MarbleMark({ size, label = 'Nuke' }: { size: number; label?: string }) {
  const cv = useRef<HTMLCanvasElement>(null); const [still, setStill] = useState(() => typeof matchMedia !== 'function' || matchMedia('(prefers-reduced-motion: reduce)').matches);
  useEffect(() => {
    const c = cv.current; if (still || !c) return;
    let m: Marble; try { m = new Marble(c); } catch { setStill(true); return; }
    let id = 0, last = performance.now(), felt = 0, seen = true;
    const go = (t: number) => { id = requestAnimationFrame(go); if (!seen || t - last < 30) return; m.frame(Math.min(.05, (t - last) / 1000)); last = t; };
    const feel = (much: number, every: number) => { const t = performance.now(); if (t - felt < every) return; felt = t; m.pluck(much); };
    const near = (e: PointerEvent) => { const r = c.getBoundingClientRect(), d = Math.hypot(e.clientX - r.left - r.width / 2, e.clientY - r.top - r.height / 2); if (d < size * 2 + 60) feel(.25, 260); };
    const down = () => feel(.5, 120), roll = () => feel(.08, 420), did = () => feel(.35, 200), bid = (e: Event) => { const b = (e as CustomEvent<Bid>).detail; m.pluck(b.jump, b.hot); };
    const io = new IntersectionObserver(es => { seen = es[es.length - 1].isIntersecting; }); io.observe(c);
    const quiet = { passive: true } as const;
    addEventListener('pointermove', near, quiet); addEventListener('pointerdown', down, quiet); addEventListener('scroll', roll, { passive: true, capture: true }); addEventListener('nuke:pluck', did); addEventListener('nuke:bid', bid);
    id = requestAnimationFrame(go);
    return () => { cancelAnimationFrame(id); io.disconnect(); removeEventListener('pointermove', near); removeEventListener('pointerdown', down); removeEventListener('scroll', roll, true); removeEventListener('nuke:pluck', did); removeEventListener('nuke:bid', bid); };
  }, [still, size]);
  // the glass fills 80% of its canvas, so the canvas is drawn larger than the mark and pulled in
  const full = Math.round(size * 1.25), pull = -Math.round((full - size) / 2);
  return still
    ? <img data-mark src="/nuke.png" alt={label} width={size} height={size} />
    : <canvas ref={cv} role="img" aria-label={label} width={full * 3} height={full * 3} style={{ width: full, height: full, margin: pull, display: 'inline-block', verticalAlign: 'middle' }} />;
}
