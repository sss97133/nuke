// Constructed identity lettering: each glyph is drawn from fitted parameters with straight lines, circular and
// elliptical arcs and (where the print shows one) a quadratic curve; nothing is traced. Parameters are fitted
// against a published capture of the original literature by fit-identity-logotype.mjs and kept in a spec file
// beside this module; build-identity-logotype.mjs renders the SVG and PNG from them.
// Globals per word: cap line T, baseline Bb, stem S, top bar Ot, bottom bar Ob,
// mid bar Mb centred at C. Letters with bowls (B, R) carry dv, a vertical offset of their counters and mid bar.
const f = v => +(+v).toFixed(2);
const M = (x, y) => `M${f(x)} ${f(y)}`, L = (x, y) => `L${f(x)} ${f(y)}`;
const A = (rx, ry, x, y, sweep) => `A${f(rx)} ${f(ry)} 0 0 ${sweep} ${f(x)} ${f(y)}`;
const lineX = (p, y) => p.x + p.m * (y - p.y);
const meet = (p, q) => { const y = (q.x - p.x + p.m * p.y - q.m * q.y) / (p.m - q.m); return [lineX(p, y), y]; };
const ex = (c, rx, ry, y) => rx * Math.sqrt(Math.max(0, 1 - ((y - c) / ry) ** 2)); // ellipse half-width at y
function hole(x0, y0, x1, y1, r = 0) { // counter-clockwise rounded slot; r = radius of the right-end corners
  let d = M(x0, y0) + L(x0, y1) + L(x1 - r, y1);
  if (r) d += A(r, r, x1, y1 - r, 0); d += L(x1, y0 + r); if (r) d += A(r, r, x1 - r, y0, 0);
  return d + 'Z';
}
function notch(xr, yb1, rx2, ry2, yt2, rx3, ry3) {
  const cu = yb1 - ry2, cl = yt2 + ry3, xu = y => xr - rx2 + ex(cu, rx2, ry2, y), xl = y => xr - rx3 + ex(cl, rx3, ry3, y);
  let a = Math.max(cu, yt2), b = Math.min(yb1, cl);
  if (!(a < b) || (xu(a) - xl(a)) * (xu(b) - xl(b)) > 0) throw new Error('bowls do not meet');
  for (let k = 0; k < 60; k++) { const m = (a + b) / 2; if ((xu(a) - xl(a)) * (xu(m) - xl(m)) <= 0) b = m; else a = m; }
  const y = (a + b) / 2; return [xu(y), y];
}
const bars = (g, dv = 0) => ({ t: g.T + g.Ot + dv, m0: g.C + dv - g.Mb / 2, m1: g.C + dv + g.Mb / 2, b: g.Bb - g.Ob + dv });
export const glyph = {
  B(g, p) { const { T, Bb, S } = g, k = bars(g, p.dv), x0 = p.x, xr = p.xr;
    const n = notch(xr, p.yb1, p.rx2, p.ry2, p.yt2, p.rx3, p.ry3), cu = (k.m0 - k.t) / 2, cl = (k.b - k.m1) / 2;
    return M(x0, T) + L(xr - p.rx1, T) + A(p.rx1, p.ry1, xr, T + p.ry1, 1) + L(xr, p.yb1 - p.ry2)
      + A(p.rx2, p.ry2, n[0], n[1], 1) + A(p.rx3, p.ry3, xr, p.yt2 + p.ry3, 1) + L(xr, Bb - p.ry4)
      + A(p.rx4, p.ry4, xr - p.rx4, Bb, 1) + L(x0, Bb) + 'Z'
      + hole(x0 + S, k.t, p.cu, k.m0, cu) + hole(x0 + S, k.m1, p.cl, k.b, cl); },
  L(g, p) { const { T, Bb, S } = g; return M(p.x, T) + L(p.x + S, T) + L(p.x + S, Bb - g.Ob) + L(p.xf, Bb - g.Ob) + L(p.xf, Bb) + L(p.x, Bb) + 'Z'; },
  A(g, p) { const { T, Bb } = g, ol = { x: p.olx, y: T, m: p.olm }, or = { x: p.orx, y: T, m: p.orm },
      il = { x: p.ilx, y: Bb, m: p.ilm }, ir = { x: p.irx, y: Bb, m: p.irm }, apex = meet(il, ir);
    return M(p.olx, T) + L(p.orx, T) + L(lineX(or, Bb), Bb) + L(p.irx, Bb) + L(lineX(ir, p.cb), p.cb)
      + L(lineX(il, p.cb), p.cb) + L(p.ilx, Bb) + L(lineX(ol, Bb), Bb) + 'Z'
      + M(apex[0], apex[1]) + L(lineX(il, p.ct), p.ct) + L(lineX(ir, p.ct), p.ct) + 'Z'; },
  Z(g, p) { const { T, Bb } = g, dr = { x: p.drx, y: T, m: p.dm }, dl = { x: p.dlx, y: Bb, m: p.dm };
    return M(p.x, T) + L(p.drx, T) + L(lineX(dr, Bb - g.Ob), Bb - g.Ob) + L(p.xb, Bb - g.Ob) + L(p.xb, Bb)
      + L(p.dlx, Bb) + L(lineX(dl, T + g.Ot), T + g.Ot) + L(p.x, T + g.Ot) + 'Z'; },
  E(g, p) { const { T, Bb, S } = g, k = bars(g), xs = p.x + S;
    return M(p.x, T) + L(p.xt, T) + L(p.xt, k.t) + L(xs, k.t) + L(xs, k.m0) + L(p.xm, k.m0) + L(p.xm, k.m1)
      + L(xs, k.m1) + L(xs, k.b) + L(p.xb, k.b) + L(p.xb, Bb) + L(p.x, Bb) + 'Z'; },
  R(g, p) { const { T, Bb, S } = g, k = bars(g, p.dv), x0 = p.x, xr = p.xr, cu = (k.m0 - k.t) / 2;
    const n = notch(xr, p.yb1, p.rx2, p.ry2, p.yt2, p.rx3, p.ry3);
    const rad = (dx, dy) => (dx * dx + dy * dy) / (2 * dx), ro = rad(p.ko, Bb - p.yko), ri = rad(p.ki, Bb - p.yki);
    return M(x0, T) + L(xr - p.rx1, T) + A(p.rx1, p.ry1, xr, T + p.ry1, 1) + L(xr, p.yb1 - p.ry2)
      + A(p.rx2, p.ry2, n[0], n[1], 1) + A(p.rx3, p.ry3, xr, p.yt2 + p.ry3, 1) + L(xr, p.yko)
      + A(ro, ro, xr + p.ko, Bb, 0) + L(p.xi + p.ki, Bb) + A(ri, ri, p.xi, p.yki, 1) + L(p.xi, k.m1 + p.gr)
      + A(p.gr, p.gr, p.xi - p.gr, k.m1, 0) + L(x0 + S, k.m1) + L(x0 + S, Bb) + L(x0, Bb) + 'Z'
      + hole(x0 + S, k.t, p.cu, k.m0, cu); },
  H(g, p) { const { T, Bb, S } = g, t = T + g.Ot, b = Bb - g.Ob;
    return M(p.x, T) + L(p.x + S, T) + L(p.x + S, t) + L(p.xr, t) + L(p.xr, T) + L(p.xr + S, T) + L(p.xr + S, Bb)
      + L(p.xr, Bb) + L(p.xr, b) + L(p.x + S, b) + L(p.x + S, Bb) + L(p.x, Bb) + 'Z'; },
  V(g, p) { const { T, Bb } = g, ol = { x: p.olx, y: T, m: p.olm }, or = { x: p.orx, y: T, m: p.orm },
      il = { x: p.ilx, y: T, m: p.ilm }, ir = { x: p.irx, y: T, m: p.irm }, apex = meet(il, ir);
    return M(p.olx, T) + L(p.ilx, T) + L(apex[0], apex[1]) + L(p.irx, T) + L(p.orx, T) + L(lineX(or, Bb), Bb)
      + L(lineX(ol, Bb), Bb) + 'Z'; },
  Y(g, p) { const { T, Bb } = g, ol = { x: p.olx, y: T, m: p.olm }, or = { x: p.orx, y: T, m: p.orm },
      il = { x: p.ilx, y: T, m: p.ilm }, ir = { x: p.irx, y: T, m: p.irm }, apex = meet(il, ir);
    const jr = T + (p.sx1 - p.orx) / p.orm, jl = T + (p.sx0 - p.olx) / p.olm;
    return M(p.olx, T) + L(p.ilx, T) + L(apex[0], apex[1]) + L(p.irx, T) + L(p.orx, T) + L(p.sx1, jr)
      + L(p.sx1, Bb) + L(p.sx0, Bb) + L(p.sx0, jl) + 'Z'; },
  // 7: a top bar of width w cut square at its right end, and a straight diagonal stem with parallel edges (slope dm)
  // that leaves the bar's lower right corner and is cut flat at the baseline, its left edge dl right of x there.
  7(g, p) { const { T, Bb } = g, t = T + g.Ot, xr = p.x + p.w, dlx = p.x + p.dl;
    const dr = { x: xr, y: t, m: p.dm }, dl = { x: dlx, y: Bb, m: p.dm };
    return M(p.x, T) + L(xr, T) + L(xr, t) + L(lineX(dr, Bb), Bb) + L(dlx, Bb) + L(lineX(dl, t), t) + L(p.x, t) + 'Z'; },
  // Apostrophe: a square head on the cap line and a straight tail down to the left; an optional notch vertex
  // (xn, yn) under the head.
  apos(g, p) { const { T } = g;
    return M(p.x0, T) + L(p.x1, T) + L(p.x1, p.yr) + (p.qx === undefined ? L(p.xt, p.yt) : `Q${f(p.qx)} ${f(p.qy)} ${f(p.xt)} ${f(p.yt)}`)
      + (p.xn === undefined ? '' : L(p.xn, p.yn)) + L(p.x0, p.yl) + 'Z'; },
  // C: elliptical-cornered outer (overshooting cap and baseline by os), a slot counter with elliptical
  // ends, and a horizontal aperture cut through the right side; one contour.
  C(g, p) { const yt = g.T - p.os, yb = g.Bb + (p.osb ?? p.os), { x0, x1 } = p;
    const xRight = y => y < yt + p.tr[1] ? x1 - p.tr[0] + ex(yt + p.tr[1], p.tr[0], p.tr[1], y)
      : y > yb - p.br[1] ? x1 - p.br[0] + ex(yb - p.br[1], p.br[0], p.br[1], y) : x1;
    const xa0 = xRight(p.a0), xa1 = xRight(p.a1), crx = (p.cx1 - p.cx0) / 2;
    let d = M(xa0, p.a0);
    if (p.a0 > yt + p.tr[1]) d += L(x1, yt + p.tr[1]);
    d += A(p.tr[0], p.tr[1], x1 - p.tr[0], yt, 0) + L(x0 + p.tl[0], yt) + A(p.tl[0], p.tl[1], x0, yt + p.tl[1], 0)
      + L(x0, yb - p.bl[1]) + A(p.bl[0], p.bl[1], x0 + p.bl[0], yb, 0) + L(x1 - p.br[0], yb);
    if (p.a1 < yb - p.br[1]) d += A(p.br[0], p.br[1], x1, yb - p.br[1], 0) + L(x1, p.a1); else d += A(p.br[0], p.br[1], xa1, p.a1, 0);
    d += L(xa1, p.a1) + L(p.cx1, p.a1) + L(p.cx1, p.cy1 - p.cry) + A(crx, p.cry, p.cx0 + crx, p.cy1, 1)
      + A(crx, p.cry, p.cx0, p.cy1 - p.cry, 1) + L(p.cx0, p.cy0 + p.cry) + A(crx, p.cry, p.cx0 + crx, p.cy0, 1)
      + A(crx, p.cry, p.cx1, p.cy0 + p.cry, 1) + L(p.cx1, p.a0) + 'Z';
    return d.replace(/L(-?[\d.]+) (-?[\d.]+)L\1 \2/g, 'L$1 $2'); },
};
// A letter may repeat another's construction: { like: key, x } takes that letter's parameters at a new position
// (parameters other than x are relative to x), so two printings of one glyph stay one glyph.
export function word(g, P) { // P: { key: { glyph, ...params } } in drawing order
  const at = p => p.like ? { ...P[p.like], x: p.x } : p;
  return Object.fromEntries(Object.entries(P).map(([k, p]) => [k, glyph[at(p).glyph || k[0]](g, at(p))
    .replace(/(A[\d. -]+ (-?[\d.]+) (-?[\d.]+))L\2 \3(?=[A-Z])/g, '$1')]));
}

// Shift absolute path coordinates (M, L, A endpoints, Q points) by (dx, dy).
export function shift(d, dx, dy) {
  return d.replace(/([MLAQ])([^MLAQZ]*)/g, (m, c, args) => {
    const n = args.trim().split(/[ ,]+/).map(Number), xy = c === 'A' ? [5] : c === 'Q' ? [0, 2] : [0];
    for (const i of xy) { n[i] = +(n[i] - dx).toFixed(2); n[i + 1] = +(n[i + 1] - dy).toFixed(2); }
    return c + n.join(' ');
  });
}
// Bounds of the path end and control points (corner arcs end on their extremes).
export function bbox(ds) {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const d of ds) for (const [, c, a] of d.matchAll(/([MLAQ])([^MLAQZ]*)/g)) {
    const n = a.trim().split(/[ ,]+/).map(Number);
    const pts = c === 'A' ? [[n[5], n[6]]] : c === 'Q' ? [[n[0], n[1]], [n[2], n[3]]] : [[n[0], n[1]]];
    for (const [x, y] of pts) { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); }
  }
  return [x0, y0, x1, y1];
}
// One mark of a spec -> SVG text (black paths, one per glyph, viewBox at the ink bounds in capture pixels).
export function markSvg(mark) {
  const { T, Bb } = mark.fit, { g, ...glyphs } = mark.params;
  const paths = word({ ...g, T, Bb }, glyphs), [x0, y0, x1, y1] = bbox(Object.values(paths));
  const w = Math.ceil(x1 - x0), h = Math.ceil(y1 - y0);
  return { w, h, svg: `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}">\n`
    + Object.values(paths).map(d => `<path fill-rule="evenodd" d="${shift(d, x0, y0)}"/>`).join('\n') + '\n</svg>\n' };
}
