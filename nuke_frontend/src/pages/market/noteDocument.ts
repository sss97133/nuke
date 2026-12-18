import type { MarketRecord } from './marketRecords';

// A portable note records what the author saw. A link rechecks the measurement
// against the current fold. Neither one promises a permanent auction archive.
export type NoteLine = { label: string; dates: string; n: number; usd: number };
export type NoteEvidence = {
  scope: string; selection: NoteLine; comparison: NoteLine[]; asOf: string;
  viewPath: string; rounded: boolean; change?: string;
};

export const vehicleName = (row: MarketRecord) =>
  [row.year, row.make, row.model].filter(Boolean).join(' ') || 'Vehicle record';
export const noteNumber = (n: number) => n.toLocaleString('en-US');

export function portableNote(title: string) {
  // A self-contained, printable document. No scripts, external media, session
  // state or content taken from the live DOM. User and source text stay text.
  const doc = document.implementation.createHTMLDocument(title);
  const el = (parent: Element, tag: string, words?: string) => {
    const node = doc.createElement(tag);
    if (words !== undefined) node.textContent = words;
    parent.append(node);
    return node;
  };
  const meta = (attrs: Record<string, string>) => {
    const node = el(doc.head, 'meta');
    for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  };
  doc.documentElement.lang = 'en';
  const charset = doc.createElement('meta');
  charset.setAttribute('charset', 'utf-8');
  doc.head.prepend(charset);
  meta({ name: 'viewport', content: 'width=device-width, initial-scale=1' });
  meta({ 'http-equiv': 'Content-Security-Policy', content: "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'" });
  el(doc.head, 'style', `
    :root{color-scheme:light dark;font:100%/1.5 system-ui,sans-serif;font-variant-numeric:tabular-nums}
    body{max-width:45rem;margin:5vh auto;padding:0 4vw;overflow-wrap:anywhere}
    header,footer{font-size:.875rem;line-height:1.55}header{font-weight:650}
    h1{font-size:clamp(1.6rem,6vw,2.4rem);line-height:1.1;letter-spacing:-.03em}
    h2{font-size:1.1rem;margin:2rem 0 .4rem}article{white-space:pre-wrap}
    table{width:100%;border-collapse:collapse;font-size:.925rem}th,td{text-align:right}
    th:first-child{text-align:left}th small{display:block;font-weight:400}
    th,td,footer{border-top:1px solid GrayText;padding:.6rem 0}
    tr,li{break-inside:avoid}li{margin-bottom:.55rem}li small{display:block}
    footer{margin-top:2rem}a{text-underline-offset:.2em}
    @media(max-width:32rem){table{font-size:.8rem}td{padding-left:.4rem}}
    @media print{body{margin:0 auto;padding:0}:root{color-scheme:light}}
  `);
  return { doc, el, html: () => '<!doctype html>\n' + doc.documentElement.outerHTML };
}

export function downloadNote(content: string, filename: string, format: 'html' | 'markdown' = 'html') {
  const url = URL.createObjectURL(new Blob([content], { type: 'text/' + format + ';charset=utf-8' }));
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.append(link);
  try { link.click(); }
  finally {
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
  }
}

export function marketNoteFile(evidence: NoteEvidence, title: string, text: string, examples: MarketRecord[]) {
  const { doc, el, html } = portableNote(title);
  const link = (parent: Element, name: string, path: string) => {
    const url = new URL(path, window.location.origin);
    if (url.origin !== window.location.origin || !['https:', 'http:'].includes(url.protocol)) throw new Error('Invalid public view');
    el(parent, 'a', name).setAttribute('href', url.href);
  };
  const { scope, selection, comparison, asOf, viewPath, rounded } = evidence;
  const body = doc.body;
  el(body, 'header', 'NUKE   /   Market note');
  el(body, 'h1', title);
  if (text) el(body, 'article', text);
  el(body, 'h2', scope);
  if (evidence.change) el(body, 'p', evidence.change);
  const table = el(body, 'table');
  const headings = el(el(table, 'thead'), 'tr');
  for (const heading of ['Period', 'Records', 'USD']) el(headings, 'th', heading).setAttribute('scope', 'col');
  const lines = el(table, 'tbody');
  for (const line of [selection, ...comparison]) {
    const tr = el(lines, 'tr');
    const label = el(tr, 'th', line.label);
    label.setAttribute('scope', 'row');
    el(label, 'small', line.dates);
    el(tr, 'td', noteNumber(line.n));
    el(tr, 'td', '$' + noteNumber(line.usd));
  }
  if (rounded) el(body, 'small', 'The selected total was checked against a rounded chart value.');
  if (examples.length) {
    el(body, 'h2', examples.length === 1 ? 'Selected record' : 'Highest recorded amounts in the selected period');
    const list = el(body, 'ol');
    for (const row of examples) {
      const item = el(list, 'li');
      link(item, vehicleName(row), '/vehicle/' + encodeURIComponent(row.vehicleId));
      el(item, 'small', [row.house, row.day, '$' + noteNumber(row.usd)].join(' · '));
    }
  }
  link(el(body, 'p'), 'Recheck this view on Nuke', viewPath);
  const footer = el(body, 'footer');
  el(footer, 'div', 'Data as of ' + new Date(asOf).toUTCString() + ' · Saved ' + new Date().toUTCString());
  el(footer, 'div', 'One priced result per vehicle record. Resales can replace earlier results. Market coverage is incomplete. Profile links show current evidence. The chart may change or no longer cover these dates.');
  return html();
}
