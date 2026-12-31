/** The tab icon moves for a moment when something happens on the page, then rests. Browsers that ignore a changing icon keep the still. */
import type { Bid } from './bidPulse';
import { Marble } from '../pages/live/marble';

export function startLiveFavicon(): void {
  if (typeof matchMedia !== 'function' || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const link = document.querySelector<HTMLLinkElement>('link[rel="icon"]'); if (!link) return;
  const big = document.createElement('canvas'), small = document.createElement('canvas'); big.width = big.height = 80; small.width = small.height = 64;
  let m: Marble | null = null, left = 0;
  const step = () => {
    if (!m || document.hidden) { left = 0; return; }
    m.frame(.1); const x = small.getContext('2d')!; x.clearRect(0, 0, 64, 64); x.drawImage(big, 8, 8, 64, 64, 0, 0, 64, 64); link.type = 'image/png'; link.href = small.toDataURL('image/png');
    if (--left > 0) setTimeout(step, 100);
  };
  const move = (much: number, hot: boolean) => { if (document.hidden) return; try { m ??= new Marble(big); } catch { return; } m.pluck(much, hot); const resting = left <= 0; left = 24; if (resting) step(); };
  addEventListener('nuke:pluck', () => move(.6, false)); addEventListener('nuke:bid', e => { const b = (e as CustomEvent<Bid>).detail; move(b.jump, b.hot); });
}
