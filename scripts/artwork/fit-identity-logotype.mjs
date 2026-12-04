#!/usr/bin/env node
// Fit the constructed lettering of one mark in a spec to its published capture of the original literature.
// The capture is rectified (cap line and baseline fitted from flat glyph tops and bottoms, stored in the spec)
// and turned into ink coverage; each glyph's parameters are moved by Nelder-Mead until its rendering matches.
// Writes the fitted parameters back into the spec and prints per-glyph edge deviation. Read-only on everything
// else; the photograph the capture was cut from is never needed.
//
//   node scripts/artwork/fit-identity-logotype.mjs spec.json <role> [overlay.png]
//   env: ROUNDS (2), ONLY=B,L (glyph keys), GLOBAL=S,Ot,Ob,Mb,C (shared parameters), REPORT=1 (no fitting)
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from 'sharp';
import { word } from './identity-logotype.mjs';

const emblems = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../nuke_frontend/public/stacks/makes/emblems');
const [specF, role, overlay] = process.argv.slice(2), spec = JSON.parse(fs.readFileSync(specF, 'utf8')), mark = spec.marks[role];
const cfg = { ...mark.fit, capture: path.join(emblems, mark.capture), overlay };
const { T, Bb, windows } = cfg, H = Bb - T;
const top = x => cfg.top[0] + cfg.top[1] * x / 1000 + cfg.top[2] * (x / 1000) ** 2, bot = x => cfg.bottom[0] + cfg.bottom[1] * x;
const flat = o => Object.entries(o).flatMap(([k, v]) => Array.isArray(v) ? v.map((vv, i) => [`${k}.${i}`, vv]) : typeof v === 'number' ? [[k, v]] : []);
const unflat = (base, kv) => { const o = JSON.parse(JSON.stringify(base)); for (const [k, v] of kv) { const [a, i] = k.split('.'); if (i === undefined) o[a] = v; else o[a][+i] = v; } return o; };
  const { data, info } = await sharp(cfg.capture).removeAlpha().raw().toBuffer({ resolveWithObject: true });
  const W = info.width, Hh = info.height, Lum = (x, y) => { const i = (y * W + x) * 3; return cfg.channel === 'min' ? Math.min(data[i], data[i + 1], data[i + 2]) : 0.2126 * data[i] + 0.7152 * data[i + 1] + 0.0722 * data[i + 2]; };
  const ink = cfg.ink, paper = cfg.paper, cov = new Float32Array(W * Hh);
  for (let y = 0; y < Hh; y++) for (let x = 0; x < W; x++) {
    const ys = bot(x) - (Bb - y) * (bot(x) - top(x)) / H, y0 = Math.floor(ys), t = ys - y0;
    const a = y0 >= 0 && y0 < Hh ? Lum(x, y0) : paper, b = y0 + 1 >= 0 && y0 + 1 < Hh ? Lum(x, y0 + 1) : paper;
    cov[y * W + x] = Math.min(1, Math.max(0, (paper - (a * (1 - t) + b * t)) / (paper - ink)));
  }
  const P = mark.params, g = P.g, letters = () => Object.fromEntries(Object.entries(P).filter(([k]) => k !== 'g'));
  const svgOf = (paths, x0, w) => `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${Hh}" viewBox="${x0} 0 ${w} ${Hh}">${Object.values(paths).map(d => `<path fill-rule="evenodd" d="${d}"/>`).join('')}</svg>`;
  async function err(Ls, gc, win) {
    let paths; try { paths = word({ ...gc, T, Bb }, Ls); } catch { return 1e12; }
    if (Object.values(paths).some(d => /NaN|Infinity/.test(d))) return 1e12;
    const [x0, x1] = win, w = x1 - x0;
    const r = await sharp(Buffer.from(svgOf(paths, x0, w))).ensureAlpha().extractChannel(3).raw().toBuffer();
    let e = 0; for (let y = 0; y < Hh; y++) for (let x = 0; x < w; x++) { const d = r[y * w + x] / 255 - cov[y * W + x0 + x]; e += d * d; }
    return e;
  }
  async function nm(fn, x0, steps, iters) {
    const n = x0.length; let s = [x0.slice()]; for (let i = 0; i < n; i++) { const v = x0.slice(); v[i] += steps[i]; s.push(v); }
    let fv = []; for (const v of s) fv.push(await fn(v));
    for (let it = 0; it < iters; it++) {
      const ord = fv.map((v, i) => i).sort((a, b) => fv[a] - fv[b]); s = ord.map(i => s[i]); fv = ord.map(i => fv[i]);
      if (fv[n] - fv[0] < 1e-3 && it > 30) break;
      const c = new Array(n).fill(0); for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) c[j] += s[i][j] / n;
      const pt = k => c.map((v, j) => v + k * (s[n][j] - v));
      const r = pt(-1), fr = await fn(r);
      if (fr < fv[0]) { const e = pt(-2), fe = await fn(e); if (fe < fr) { s[n] = e; fv[n] = fe; } else { s[n] = r; fv[n] = fr; } }
      else if (fr < fv[n - 1]) { s[n] = r; fv[n] = fr; }
      else { const k = pt(0.5), fk = await fn(k); if (fk < fv[n]) { s[n] = k; fv[n] = fk; } else { for (let i = 1; i <= n; i++) { s[i] = s[i].map((v, j) => s[0][j] + 0.5 * (v - s[0][j])); fv[i] = await fn(s[i]); } } }
    }
    return { x: s[0], f: fv[0] };
  }
  if (!process.env.REPORT) {
    const order = (process.env.ONLY || Object.keys(windows).join(',')).split(',');
    for (let round = 0; round < +(process.env.ROUNDS || 2); round++) {
      for (const k of order) {
        const kv = flat(P[k]), keys = kv.map(([kk]) => kk);
        const fn = v => err({ ...letters(), [k]: unflat(P[k], keys.map((kk, i) => [kk, v[i]])) }, g, cfg.fullWindow ? [0, W] : windows[k]);
        let x = kv.map(([, v]) => v), best;
        for (let rs = 0; rs < 3; rs++) { best = await nm(fn, x, keys.map(kk => /m$/.test(kk) ? 0.01 : 3), 1500); x = best.x; }
        P[k] = unflat(P[k], keys.map((kk, i) => [kk, +x[i].toFixed(3)]));
        console.log(round, k, best.f.toFixed(1), JSON.stringify(P[k]));
      }
      if (process.env.GLOBAL) {
        const gk = process.env.GLOBAL.split(',');
        const fn = async v => { const gc = { ...g, ...Object.fromEntries(gk.map((kk, i) => [kk, v[i]])) }; let e = 0; for (const k of Object.keys(windows)) e += await err(letters(), gc, windows[k]); return e; };
        const b = await nm(fn, gk.map(kk => g[kk]), gk.map(() => 1), 600); gk.forEach((kk, i) => g[kk] = +b.x[i].toFixed(3));
        console.log(round, 'g', b.f.toFixed(1), JSON.stringify(g));
      }
      fs.writeFileSync(specF, JSON.stringify(spec, null, 1) + '\n');
    }
  }
  // report: per letter mismatch, mean and max edge deviation (print specks < 12 px off the edge ignored)
  const paths = word({ ...g, T, Bb }, letters());
  const r = await sharp(Buffer.from(svgOf(paths, 0, W))).ensureAlpha().extractChannel(3).raw().toBuffer();
  const mine = i => r[i] >= 128, theirs = i => cov[i] >= 0.5, N = W * Hh;
  const dist = new Float32Array(N).fill(1e9), q = [];
  for (let y = 1; y < Hh - 1; y++) for (let x = 1; x < W - 1; x++) { const i = y * W + x; if (mine(i) !== mine(i + 1) || mine(i) !== mine(i + W)) { dist[i] = 0; q.push(i); } }
  for (let k = 0; k < q.length; k++) { const i = q[k]; for (const j of [i - 1, i + 1, i - W, i + W, i - W - 1, i - W + 1, i + W - 1, i + W + 1]) { if (j < 0 || j >= N) continue; const dd = dist[i] + (Math.abs(j - i) === 1 || Math.abs(j - i) === W ? 1 : 1.414); if (dd < dist[j]) { dist[j] = dd; q.push(j); } } }
  const bad = new Uint8Array(N); for (let i = 0; i < N; i++) bad[i] = mine(i) !== theirs(i) ? 1 : 0;
  const seen = new Uint8Array(N);
  for (let s0 = 0; s0 < N; s0++) { if (!bad[s0] || seen[s0]) continue; const comp = [s0]; seen[s0] = 1; let touch = false;
    for (let k = 0; k < comp.length; k++) { const i = comp[k]; if (dist[i] <= 1.5) touch = true; for (const j of [i - 1, i + 1, i - W, i + W]) if (j >= 0 && j < N && bad[j] && !seen[j]) { seen[j] = 1; comp.push(j); } }
    if (!touch && comp.length < 12) for (const i of comp) bad[i] = 2; }
  const rep = {};
  for (const [k, [x0, x1]] of Object.entries(windows)) {
    let mis = 0, per = 0, mx = 0, at = null;
    for (let y = 1; y < Hh - 1; y++) for (let x = x0; x < x1; x++) { const i = y * W + x; if (dist[i] === 0) per++; if (bad[i] === 1) { mis++; if (dist[i] > mx) { mx = dist[i]; at = [x, y]; } } }
    rep[k] = { mean_px: +(mis / (per / 2)).toFixed(2), max_px: +mx.toFixed(1), max_pct_cap: +(100 * mx / H).toFixed(2), at };
  }
  console.log(JSON.stringify(rep));
  const rgb = Buffer.alloc(N * 3);
  for (let i = 0; i < N; i++) { const v = 255 - cov[i] * 170; rgb[i * 3] = rgb[i * 3 + 1] = rgb[i * 3 + 2] = v;
    if (dist[i] === 0) { rgb[i * 3] = 230; rgb[i * 3 + 1] = 0; rgb[i * 3 + 2] = 0; } else if (bad[i] === 1) { rgb[i * 3] = 0; rgb[i * 3 + 1] = 120; rgb[i * 3 + 2] = 255; } }
  if (cfg.overlay) await sharp(rgb, { raw: { width: W, height: Hh, channels: 3 } }).png().toFile(cfg.overlay);
