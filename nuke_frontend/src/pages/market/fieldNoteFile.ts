import { CANONICAL_APP_ORIGIN } from '../../hooks/usePageTitle';
import { archivePath, matchesArchive, noteUrl, type Page, type Reference } from './findNotebook';
import edition from 'virtual:discovery-archive';
import { money, sourcePaths } from './homeFinds';
import { sourceLink, sourceName } from './useCapturedListings';
import { usableSample, type AskSample } from './askSample';
import { fullAskCount } from './listingLabels';
import { portableNote } from './noteDocument';

export type Choice = Reference & { writing?: boolean; link?: boolean; sample?: boolean };
type BidPlot = { label: string; heights: number[] };
export const bidCaption = 'One bar per bid, in order, on a shared USD scale. Winning bids do not establish completed purchases.';

// Never decorate an old citation with a new study or trust series from browser storage.
function bidPlots(p: Page): BidPlot[] | undefined {
  const story = edition.stories.find(s => s.lot.id === p.receipt?.archive?.id);
  if (!story || !matchesArchive(p, story, edition.readAt)) return;
  const { lot, earlier } = story;
  const lots = earlier ? [earlier, lot] : [lot];
  const max = Math.max(...lots.map(l => l.bids[l.bids.length - 1]));
  return lots.map(l => ({
    label: new Date(l.end).toLocaleDateString('en-US', { dateStyle: 'medium', timeZone: 'UTC' }) +
      ' · ' + l.bids.length + ' bids · ' + money(l.bids[0]) + ' to ' + money(l.bids[l.bids.length - 1]),
    heights: l.bids.map(bid => 100 * bid / max),
  }));
}

export type FieldSource = {
  publicSource?: boolean;
  plots?: BidPlot[];
  title: string; label: string; saved: string; observed?: string; evidence?: string; writing?: string;
  links: { label: string; href: string }[]; sample?: AskSample; assessment?: boolean;
};

const utc = (n: number) => new Date(n).toISOString();
export const sampleTitle = (s: AskSample) =>
  (s.n - s.atOrBelow).toLocaleString('en-US') + ' of ' + s.n.toLocaleString('en-US') + ' other ads asked more';
export function sampleDetail(s: AskSample) {
  const full = fullAskCount(s.n, s.venues);
  const date = utc(Date.parse(s.asOf)).slice(0, 16).replace('T', ' ');
  const difference = full === s.n + 1
    ? 'The comparison leaves this ad out. Median and sources cover all ' + full.toLocaleString('en-US') + ' ads. '
    : '';
  const scope = s.context === 'model_year'
    ? 'Model-year context only. These ads do not establish the value of this vehicle or its parts. '
    : '';
  return scope + difference + [s.year + ' ' + s.family, '$' + s.median.toLocaleString('en-US') + ' median',
    '365 days through ' + date + ' UTC', ...Object.entries(s.venues).map(([name, n]) => name + ' ' + n)].join(' · ');
}
export const sampleLimit = 'Asking prices only. Condition, options and included parts can differ.';
export const fieldLimit = 'Saved evidence can be incomplete. Listings, links and availability can change.';

export function sampleFor(p: Page) {
  const { receipt } = p;
  if (!receipt?.sample || !p.source || !p.key.startsWith('ask.')) return;
  if (receipt.project ? receipt.sample.context !== 'model_year' : receipt.sample.context != null) return;
  if (receipt.noListing || !sourcePaths(p.key, receipt.observation).record) return;
  if (usableSample(receipt.sample, receipt.text, p.savedAt)) return receipt.sample;
}

// Both preview and file use this projection. No notebook key, unselected
// private link, note body or other page can reach the document builder.
export function fieldSource(p: Page, choice: Choice): FieldSource | null {
  if (p.key !== choice.key || p.savedAt !== choice.savedAt || p.references) return null;
  const entry: FieldSource = { title: p.title, label: p.source ? sourceName(p.source) : 'Personal lead',
    saved: utc(p.savedAt), links: [] };
  if (choice.writing && p.note.trim()) entry.writing = p.note;
  if (!p.source) {
    const link = choice.link && noteUrl(p.url);
    if (link) entry.links.push({ label: link, href: link });
    return entry;
  }
  const { profile, listing, record } = sourcePaths(p.key, p.receipt?.observation);
  const original = sourceLink(p.source, p.url);
  if (!profile || !original?.startsWith('https:')) return null;
  entry.publicSource = true;
  const archive = p.receipt?.archive;
  const earlier = archive?.earlier && sourceLink('bat', archive.earlier);
  if (earlier && !earlier.startsWith('https:')) return null;
  if (earlier) entry.links.push({ label: 'Earlier auction', href: earlier });
  entry.links.push({ label: earlier ? 'Later auction' : 'Original listing', href: original });
  if (p.receipt) {
    entry.observed = utc(p.receipt.observed);
    entry.evidence = p.receipt.text;
    entry.assessment = !!p.receipt.project;
    if (choice.sample) entry.sample = sampleFor(p);
  }
  if (archive) entry.plots = bidPlots(p);
  if (archive) entry.links.push({ label: 'Replay bids', href: CANONICAL_APP_ORIGIN + archivePath(archive.id) });
  entry.links.push(listing && !p.receipt?.noListing
    ? { label: 'Preserved listing', href: CANONICAL_APP_ORIGIN + listing }
    : { label: 'Vehicle history', href: CANONICAL_APP_ORIGIN + profile });
  if (record) entry.links.push({ label: 'Observation', href: CANONICAL_APP_ORIGIN + record });
  return entry;
}

export function fieldNoteFile(title: string, text: string, items: FieldSource[], writtenAt: number) {
  if (!title.trim() || !items.length) throw Error('A title and evidence are required');
  const { doc, el, html } = portableNote(title);
  el(doc.head, 'style', `
    body{max-width:42rem;margin:4vh auto 8vh}
    header{display:flex;justify-content:space-between;border-top:3px solid;padding-top:.7rem;gap:1rem}
    header b,section>small:first-child{font-size:.77rem;letter-spacing:.08em;text-transform:uppercase}
    h1{font-size:clamp(2rem,7vw,3.35rem);margin:1em 0 .45em;line-height:1.04;letter-spacing:-.043em;text-wrap:balance}
    article{font:1.26rem/1.53 Georgia,serif;margin:1.1rem 0 2rem}
    section{margin-top:1.5rem;padding-top:1rem;border-top:1px solid GrayText;break-inside:avoid}
    h2{margin:.35rem 0;font-size:1.5rem;line-height:1.15;letter-spacing:-.025em}
    small,time,footer{font-size:.855rem;color:CanvasText;color:color-mix(in srgb,CanvasText 75%,Canvas)}
    section>small{display:block}
    p{margin:.55rem 0;white-space:pre-wrap}
    aside{border-inline-start:2px solid;padding-inline-start:.85rem;margin:.9rem 0;white-space:pre-wrap}
    nav{display:flex;flex-wrap:wrap;gap:.45rem 1.15rem;font-size:.925rem;margin:.6rem 0}
    a{color:LinkText}
    figure div.bids{height:5rem;max-width:none;flex-wrap:nowrap;gap:2px;align-items:end}
    .bids span{flex:1;background:LinkText;print-color-adjust:exact}
    figure{margin:1.2rem 0}figure strong{font-size:1.25rem}
    figure div{display:flex;gap:.27rem;flex-wrap:wrap;margin:.65rem 0;max-width:28.4rem}
    figure i{width:.68rem;height:.68rem;border-radius:100%;box-sizing:border-box;border:1px solid}
    figure i.on{color:LinkText;background:currentColor;border-width:.34rem;print-color-adjust:exact}
    figcaption{font-size:.93rem}figure small{display:block;margin-top:.35rem}
    @media print{body{margin:0 auto;max-width:none;line-height:1.35}h1{font-size:1.8rem;margin:.5em 0}
      article{font-size:1.06rem;line-height:1.36;margin:.65rem 0}header,h1{break-after:avoid}
      section{margin-top:.8rem;padding-top:.65rem}h2{font-size:1.2rem}p,nav{margin:.35rem 0}a{color:inherit}
      footer{margin-top:1rem}small,time,footer,section>small:first-child{color:inherit;font-size:.8rem}}
  `);
  const body = doc.body;
  const head = el(body, 'header');
  el(head, 'b', 'Nuke / Field note');
  el(head, 'time', utc(writtenAt).slice(0, 10));
  el(body, 'h1', title);
  if (text) el(body, 'article', text);
  for (const [i, p] of items.entries()) {
    const block = el(body, 'section');
    el(block, 'small', String(i + 1).padStart(2, '0') + ' / ' + p.label);
    el(block, 'h2', p.title);
    if (p.evidence) el(block, 'p', p.evidence);
    if (p.assessment) el(block, 'small', 'Nuke interpreted the ad. No independent inspection.');
    if (p.writing) el(block, 'aside', 'My note\n' + p.writing);
    if (p.plots) {
      const fig = el(block, 'figure');
      for (const plot of p.plots) {
        el(fig, 'strong', plot.label);
        const bars = el(fig, 'div');
        bars.className = 'bids';
        bars.setAttribute('aria-hidden', 'true');
        for (const height of plot.heights) el(bars, 'span').style.height = height + '%';
      }
      el(fig, 'figcaption', bidCaption);
    }
    const s = p.sample;
    if (s) {
      const fig = el(block, 'figure');
      el(fig, 'strong', sampleTitle(s));
      if (s.n <= 120) {
        const marks = el(fig, 'div');
        marks.setAttribute('aria-hidden', 'true');
        for (let k = 0; k < s.n; ++k) el(marks, 'i').className = k < s.n - s.atOrBelow ? 'on' : '';
        el(fig, 'figcaption', 'One circle per ad. Filled circles asked more. Open circles asked the same or less.');
      }
      el(fig, 'small', sampleDetail(s));
      el(fig, 'small', sampleLimit);
    }
    const nav = el(block, 'nav');
    for (const { href, label } of p.links) {
      const url = new URL(href);
      if (url.protocol !== 'https:' || url.username || url.password) throw Error('Invalid link');
      const a = el(nav, 'a', label);
      a.setAttribute('href', url.href);
      a.setAttribute('rel', 'noreferrer noopener');
    }
    el(block, 'small', [p.observed && 'Observed ' + p.observed, 'Saved ' + p.saved].filter(Boolean).join(' · '));
  }
  el(body, 'footer', fieldLimit);
  return html();
}

// A working brief can be imported on a different vehicle. These are references,
// never a claim that the author owns a cited vehicle. Use plain text for
// notebook content and generate Markdown links only for the public sources.
export function workingBrief(title: string, text: string, items: FieldSource[]): string | null {
  if (!title.trim() || /[\r\n\0]/.test(title) || !items.length) return null;
  // Leave ordinary prices, dates and prose readable in the text editor.
  const plain = (value: string) => value.replace(/[\\`*_\[\]<>~&]/g, '\\$&')
    .replace(/^([#=+\-]|\d{1,9}[.)])/gm, marker => marker.slice(0, -1) + '\\' + marker.slice(-1))
    // Preserve indentation as text. Literal tabs or four spaces start Markdown code.
    .replace(/^[ \t]+/gm, spaces => spaces.replace(/\t/g, '    ').replace(/ /g, '&#160;'));
  const sections = ['# ' + plain(title), plain(text), '## Sources'];
  for (const item of items) {
    if (!item.publicSource || item.writing || !item.links.length) return null;
    sections.push('### ' + plain(item.title), plain(item.label));
    if (item.evidence) sections.push(plain(item.evidence));
    if (item.assessment) sections.push('Nuke interpreted the ad. No independent inspection.');
    if (item.plots) sections.push(...item.plots.map(plot => plain(plot.label)), 'Winning bids do not establish completed purchases.');
    if (item.sample) sections.push(plain(sampleTitle(item.sample)), plain(sampleDetail(item.sample)), sampleLimit);
    const links = [];
    for (const { href, label } of item.links) {
      let url;
      try { url = new URL(href); } catch { return null; }
      if (url.protocol !== 'https:' || url.username || url.password) return null;
      links.push('[' + plain(label) + '](<' + url.href.replaceAll('&', '&amp;') + '>)');
    }
    sections.push(links.join(' · '), [item.observed && 'Observed ' + item.observed, 'Saved ' + item.saved].filter(Boolean).join(' · '));
  }
  const body = [...sections, fieldLimit].filter(Boolean).join('\n\n');
  return !body.includes('\0') && new TextEncoder().encode(body).length <= 65536 ? body : null;
}
