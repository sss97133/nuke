/** What the glass sits on: paints the piece of the page inside a rectangle, so the marble bends the real words and pictures under it. */
const clear = (c: string) => !c || c === 'transparent' || /,\s*0\)$/.test(c);
/** A picture from another site that did not allow reading would lock the canvas for good, so it is painted as a plain tone. */
const readable = (i: HTMLImageElement) => { try { return i.crossOrigin !== null || new URL(i.currentSrc || i.src, location.href).origin === location.origin || /^(data|blob):/.test(i.currentSrc); } catch { return false; } };

export function paintPage(x: CanvasRenderingContext2D, N: number, at: DOMRect, skip: Element): void {
  const found = new Set<Element>([document.body]);
  for (let i = 0; i < 5; i++) for (let j = 0; j < 5; j++) for (const e of document.elementsFromPoint(at.left + at.width * (i + .5) / 5, at.top + at.height * (j + .5) / 5)) if (!skip.contains(e) && e !== document.documentElement) found.add(e);
  const k = N / at.width, all = [...found].sort((a, b) => a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1);
  const root = getComputedStyle(document.documentElement).backgroundColor;
  x.setTransform(1, 0, 0, 1, 0, 0); x.fillStyle = clear(root) ? '#fff' : root; x.fillRect(0, 0, N, N); x.setTransform(k, 0, 0, k, -at.left * k, -at.top * k); x.textBaseline = 'middle';
  const inside = (r: DOMRect) => r.width > 0 && r.right > at.left && r.left < at.right && r.bottom > at.top && r.top < at.bottom;
  let words = 0;
  for (const e of all) {
    const s = getComputedStyle(e), r = e.getBoundingClientRect(); if (s.visibility === 'hidden' || s.opacity === '0') continue;
    if (!clear(s.backgroundColor)) { x.fillStyle = s.backgroundColor; if (e === document.body) x.fillRect(at.left, at.top, at.width, at.height); else x.fillRect(r.left, r.top, r.width, r.height); }
    if (e instanceof HTMLImageElement) {
      if (!e.complete || !e.naturalWidth) continue;
      if (!readable(e)) { x.fillStyle = '#5c6270'; x.fillRect(r.left, r.top, r.width, r.height); continue; }
      const fit = s.objectFit === 'contain' ? Math.min : Math.max, z = fit(r.width / e.naturalWidth, r.height / e.naturalHeight), w = e.naturalWidth * z, h = e.naturalHeight * z;
      x.save(); x.beginPath(); x.rect(r.left, r.top, r.width, r.height); x.clip(); x.drawImage(e, r.left + (r.width - w) / 2, r.top + (r.height - h) / 2, w, h); x.restore(); continue;
    }
    if (e instanceof SVGGeometryElement) { // a chart's squares and bars by their box, its lines by their stroke
      const bar = e instanceof SVGRectElement || e instanceof SVGCircleElement, m = e.getScreenCTM(); x.save();
      if (bar && s.fill !== 'none') { x.fillStyle = s.fill; x.globalAlpha = Number(s.fillOpacity) * Number(s.opacity) || 1; x.beginPath(); if (e instanceof SVGCircleElement) x.ellipse(r.left + r.width / 2, r.top + r.height / 2, r.width / 2, r.height / 2, 0, 0, 7); else x.rect(r.left, r.top, r.width, r.height); x.fill(); }
      else if (!bar && m && e instanceof SVGPathElement) { x.transform(m.a, m.b, m.c, m.d, m.e, m.f); const d = new Path2D(e.getAttribute('d') ?? ''); if (s.fill !== 'none') { x.fillStyle = s.fill; x.fill(d); } if (s.stroke !== 'none') { x.strokeStyle = s.stroke; x.lineWidth = parseFloat(s.strokeWidth) || 1; x.stroke(d); } }
      x.restore(); continue;
    }
    x.fillStyle = s.color; x.font = `${s.fontWeight} ${s.fontSize} ${s.fontFamily}`;
    const line = parseFloat(s.borderBottomWidth); if (line > 0) { x.save(); x.fillStyle = s.borderBottomColor; x.fillRect(r.left, r.bottom - line, r.width, line); x.restore(); }
    for (const n of e.childNodes) {
      if (n.nodeType !== Node.TEXT_NODE || !n.textContent?.trim()) continue;
      const g = document.createRange(); g.selectNodeContents(n); if (!inside(g.getBoundingClientRect())) continue;
      for (const m of n.textContent.matchAll(/\S+/g)) {
        if (++words > 240) return; g.setStart(n, m.index); g.setEnd(n, m.index + m[0].length); const b = g.getBoundingClientRect();
        if (inside(b)) x.fillText(s.textTransform === 'uppercase' ? m[0].toUpperCase() : m[0], b.left, b.top + b.height / 2);
      }
    }
  }
}
