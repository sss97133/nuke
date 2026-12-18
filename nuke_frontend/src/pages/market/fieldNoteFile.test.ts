// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { askSample, type AskSample } from './askSample';
import { workingBrief, fieldNoteFile, fieldSource, sampleFor, type Choice } from './fieldNoteFile';
import { type Page, pagesFrom, readingList } from './findNotebook';
import { readClassified } from './homeFinds';
import type { AskRow } from './useAskBoard';

vi.mock('../../lib/supabase', () => ({ supabase: {} }));
const id = (n: number) => '00000000-0000-4000-8000-00000000000' + n;
const savedAt = Date.parse('2026-12-15T10:00:00Z');
const iso = (hours: number) => new Date(savedAt + hours * 3600000).toISOString();
const choice = { key: 'ask.' + id(1) + '.' + id(2), savedAt };
const example: Page = {
  ...choice, title: '1984 Ford F-150', note: 'Do not disclose this', source: 'facebook_marketplace',
  url: 'https://www.facebook.com/marketplace/item/123456789/',
  receipt: { text: '$1,750 asking · NE', observed: savedAt - 120000, observation: id(3) },
};
const sample: AskSample = {
  family: 'F-Series', year: 1984, asOf: iso(-6), n: 21, atOrBelow: 2, price: 1750, median: 4500,
  buyNow: false, venues: { Craigslist: 6, 'Facebook Marketplace': 15 },
};
const personal: Page = {
  key: 'note.one', savedAt, title: 'Lead', note: 'Seller may consider selling.', url: 'https://example.test/a?private=yes',
};
function open(page: Page, options: Choice = choice) {
  const item = fieldSource(page, options)!;
  const html = fieldNoteFile('A < B', 'My <img> idea', [item], savedAt);
  return new DOMParser().parseFromString(html, 'text/html');
}

it('keeps only checked items, exact source paths and dates, without disclosing any private writing', () => {
  const doc = open(example);
  expect(doc.title).toBe('A < B');
  expect(doc.querySelector('article')?.textContent).toBe('My <img> idea');
  expect(doc.body.textContent).toContain(iso(0));
  expect(doc.body.textContent).toContain(new Date(example.receipt!.observed).toISOString());
  expect(doc.body.textContent).not.toContain(example.note);
  expect(doc.documentElement.outerHTML).not.toContain(choice.key);
  expect(Array.from(doc.links, a => a.href)).toEqual([
    example.url, 'https://nuke.ag/vehicle/' + id(1) + '#listing-' + id(3),
    'https://nuke.ag/vehicle/' + id(1) + '/observation/' + id(3),
  ]);
  expect(doc.querySelectorAll('script,img,video,iframe,form').length).toBe(0);
  expect(doc.querySelector('[http-equiv]')?.getAttribute('content')).toContain("default-src 'none'");
  expect(Array.from(doc.links).every(a => a.rel.includes('noreferrer'))).toBe(true);
});

it('treats a personal lead as unverified, with no price, link or note inferred from the text', () => {
  const pick = { key: personal.key, savedAt };
  const doc = open(personal, pick);
  expect(doc.body.textContent).toContain('Personal lead');
  expect(doc.links.length).toBe(0);
  expect(doc.body.textContent).not.toMatch(/Seller|Observed|\$|example.test/);
  const words = '</aside><script>1</script>\n& <a>';
  const opted = open({ ...personal, note: words }, { ...pick, writing: true, link: true });
  expect(opted.links[0].href).toBe(personal.url);
  expect(opted.querySelectorAll('script').length).toBe(0);
  expect(opted.querySelector('aside')?.textContent).toContain(words);
  for (const url of ['mailto:test@example.test', 'data:,text', 'https://me:password@example.test']) {
    expect(open({ ...personal, url }, { ...pick, link: true }).links.length).toBe(0);
  }
  expect(fieldSource({ ...example, url: 'https://example.test/listing/1' }, choice)).toBeNull();
});

it('keeps the original project judgment and limits a short ad to its profile and observation', () => {
  const page = { ...example, receipt: { ...example.receipt!, project: true, noListing: true, sample,
    text: '$1,750 asking · NE\nNuke’s take (v1) · Still unclear\nSeller · Parts only' } };
  const doc = open(page, { ...choice, sample: true });
  expect(doc.body.textContent).toContain(page.receipt.text);
  expect(doc.body.textContent).toContain('No independent inspection');
  expect(doc.querySelector('figure')).toBeNull();
  expect(Array.from(doc.links, a => a.href).join(' ')).not.toContain('#listing-');
  expect(doc.links[2].href).toContain('/observation/' + id(3));
});

it('displays the dated population only with explicit selection and complete source counts', () => {
  const page = { ...example, receipt: { ...example.receipt!, sample } };
  expect(open(page).querySelector('figure')).toBeNull();
  const doc = open(page, { ...choice, sample: true });
  const chart = doc.querySelector('figure')!;
  expect(chart.textContent).toContain('19 of 21 other ads asked more');
  expect(chart.textContent).toContain('1984 F-Series · $4,500 median');
  expect(chart.textContent).toContain('Craigslist 6 · Facebook Marketplace 15');
  expect(chart.querySelectorAll('i')).toHaveLength(21);
  expect(chart.querySelectorAll('i.on')).toHaveLength(19);
  expect(sampleFor(example)).toBeUndefined();
  for (const patch of [{ price: 2 }, { n: 0 }, { venues: {} }, { venues: { A: -2, B: 23 } },
    { venues: { Craigslist: 23 } }, { venues: { KSL: 20 } }, { atOrBelow: 25 }, { atOrBelow: 1.1 }, { asOf: iso(2) }, { median: null }, { buyNow: true }]) {
    const bad = { ...page, receipt: { ...page.receipt, sample: { ...sample, ...patch } } };
    expect(sampleFor(bad as Page)).toBeUndefined();
  }
});

it('keeps the full source population and median separate from the rank among other ads', () => {
  const full = { ...sample, venues: { Craigslist: 6, 'Facebook Marketplace': 16 } };
  const page = { ...example, receipt: { ...example.receipt!, sample: full } };
  const chart = open(page, { ...choice, sample: true }).querySelector('figure')!;
  expect(chart.textContent).toContain('19 of 21 other ads asked more');
  expect(chart.textContent).toContain('Median and sources cover all 22 ads.');
  expect(chart.textContent).toContain('Craigslist 6 · Facebook Marketplace 16');
  expect(chart.querySelectorAll('i')).toHaveLength(21);
  expect(chart.querySelectorAll('i.on')).toHaveLength(19);
});

it('limits a saved comparison to an eligible ad with the same model year and a current sample', () => {
  const population = { year_from: 1984, year_to: 1984, n: 21, at_or_below: 2, p25: 3500, p50: 4500, p75: 7000,
    as_of: iso(-6), by_source: { ...sample.venues }, thin: false };
  const row = { year: 1984, make: 'Ford', model: 'F-150', vehicle_id: id(1), event_id: id(2), asking_price: 1750,
    source: example.source, url: example.url, first_seen_at: iso(-4), witnessed_at: iso(-2),
    live_until: iso(42), low_ask_until: iso(35),
    image: 'https://example.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + id(1) + '/images/a.jpg',
    position: { family: 'F-Series', family_id: id(9), basis: 'asked', asked: population, sold: population } } as AskRow;
  const item = readClassified(row, savedAt)!;
  expect(askSample(item, savedAt)).toEqual(sample);
  const larger = { ...sample.venues, Craigslist: 7 };
  const previous = readClassified({ ...row, position: { ...row.position!, asked: { ...population, by_source: larger } } }, savedAt)!;
  expect(askSample(previous, savedAt)).toEqual({ ...sample, venues: larger });
  expect(askSample(item, savedAt + 36 * 3600000)).toBeUndefined();
  for (const patch of [{ year_to: 1985 }, { as_of: iso(-49) }, { thin: true }, { n: 9 }]) {
    const changed = { ...item, row: { ...row, position: { ...row.position!, asked: { ...population, ...patch } } } };
    expect(askSample(changed, savedAt)).toBeUndefined();
  }
});

it('cites both auction links and the replay without interpreting a winning bid as a sale', () => {
  const key = 'lot.' + id(1) + '.1984-ford-2';
  const page = { ...example, key, source: 'bat', url: 'https://bringatrailer.com/listing/1984-ford-2',
    receipt: { text: '$9,000 winning bid', observed: savedAt,
      archive: { id: id(4), earlier: 'https://bringatrailer.com/listing/1984-ford' } } };
  const doc = open(page, { key, savedAt });
  expect(Array.from(doc.links, l => l.href)).toEqual([page.receipt.archive.earlier, page.url,
    'https://nuke.ag/?tab=archive&lot=' + id(4), 'https://nuke.ag/vehicle/' + id(1)]);
  expect(doc.body.textContent).toContain('$9,000 winning bid');
  expect(doc.body.textContent).not.toContain('sold');
});

it('keeps writing independent of missing or changed sources and disallows nested notes', () => {
  const field = { ...personal, url: '', references: [choice] };
  expect(pagesFrom(JSON.stringify([field, example]))).toEqual([field, example]);
  expect(fieldSource({ ...example, savedAt: savedAt + 1 }, choice)).toBeNull();
  expect(fieldSource(field, { key: field.key, savedAt })).toBeNull();
  expect(pagesFrom(JSON.stringify([{ ...field, references: [choice, choice] }]))).toEqual([]);
  expect(pagesFrom(JSON.stringify([{ ...field, references: [{ key: field.key, savedAt }] }]))).toEqual([]);
  expect(readingList([field, example])).toContain('1. ' + example.title);
  expect(readingList([field])).toContain('Source changed or removed');
});

it('offers a model-year sample only on first save of a matching, current reviewed offer', () => {
  const population = { year_from: 1984, year_to: 1984, n: 21, at_or_below: 2, p25: 3500, p50: 4500, p75: 7000,
    as_of: iso(-6), by_source: { ...sample.venues }, thin: false };
  const row = { year: 1984, make: 'Ford', model: 'F-150', vehicle_id: id(1), event_id: id(2), asking_price: 1750,
    source: example.source, url: example.url, first_seen_at: iso(-4), witnessed_at: iso(-2),
    live_until: iso(42), low_ask_until: iso(35), observation_id: id(3), region: 'NE',
    image: 'https://example.supabase.co/storage/v1/object/public/vehicle-data/vehicles/' + id(1) + '/images/a.jpg',
    position: { family: 'F-Series', family_id: id(9), basis: 'asked', asked: population, sold: population } } as AskRow;
  const project = { call: 'project', seller: null, whole: false, matched_by: 'item', method: 'fb_direct_input',
    facts: ['gearbox'] as ['gearbox'], by_price: false, by_share: false, by_board: true, priority: 1,
    recorded_at: iso(-2), ingested_at: iso(-1) } as const;
  const priced = { ...row, reviewedAt: savedAt - 1000, project };
  const item = readClassified(priced, savedAt)!;
  expect(item.review).toEqual(project);
  for (const patch of [{ reviewedAt: savedAt + 1 }, { reviewedAt: savedAt - 20 * 60000 },
    { observation_id: null }, { low_ask_until: iso(0) }, { project: { ...project, recorded_at: iso(-3) } }]) {
    expect(readClassified({ ...priced, ...patch }, savedAt)).toBeNull();
  }
  expect(askSample(item, savedAt + 20 * 60000)).toBeUndefined();
  const context = askSample(item, savedAt);
  expect(context).toEqual({ ...sample, context: 'model_year' });
  const page = { ...example, receipt: { ...example.receipt!, project: true, sample: context } };
  expect(open(page).querySelector('figure')).toBeNull();
  const use = { ...choice, sample: true };
  const chart = open(page, use).querySelector('figure');
  expect(chart?.textContent).toContain('Model-year context only');
  expect(chart?.textContent).toContain('19 of 21');
  for (const patch of [{ sample }, { project: false }, { noListing: true }, { observation: undefined }]) {
    expect(open({ ...page, receipt: { ...page.receipt, ...patch } }, use).querySelector('figure')).toBeNull();
  }
});

it('plots only the saved edition, original pair, title and vehicle on a shared dollar scale', async () => {
  const { default: edition } = await import('virtual:discovery-archive');
  const { lot, earlier } = edition.stories[0];
  const key = 'lot.' + lot.vehicleId + '.' + new URL(lot.sourceUrl).pathname.split('/')[2];
  const archive = { id: lot.id, earlier: earlier!.sourceUrl };
  const receipt = { text: 'Archived winning bids', archive, observed: Date.parse(edition.readAt) };
  const page = { key, source: 'bat', url: lot.sourceUrl, title: lot.title, note: 'private', savedAt, receipt };
  const doc = open(page, { key, savedAt });
  const series = doc.querySelectorAll('.bids');
  expect(series).toHaveLength(2);
  const max = earlier!.bids[earlier!.bids.length - 1];
  for (const [i, l] of [earlier!, lot].entries()) {
    expect(series[i].childElementCount).toBe(l.bids.length);
    l.bids.forEach((amount, j) => expect(parseFloat((series[i].children[j] as HTMLElement).style.height))
      .toBeCloseTo(amount / max * 100, 3));
  }
  expect(doc.body.textContent).not.toContain('private');
  for (const patch of [{ key: key.replace(lot.vehicleId, id(2)) }, { title: 'other' },
    { url: earlier!.sourceUrl }, { receipt: { ...receipt, observed: receipt.observed - 1 } },
    { receipt: { ...receipt, archive: { ...archive, earlier: lot.sourceUrl } } }]) {
    const changed = { ...page, ...patch };
    expect(fieldSource(changed, { key: changed.key, savedAt })?.plots).toBeUndefined();
  }
});

it('keeps build plans limited to public citations and refuses private or oversized material', () => {
  const cited = fieldSource(example, choice)!;
  const draft = workingBrief('My build', 'Budget $2,000. [other](https://other.invalid)', [cited])!;
  expect(draft).toContain('# My build\n\nBudget $2,000. \\[other\\]');
  expect(draft).toContain(example.url);
  expect(draft).not.toContain(example.note);
  expect(workingBrief('Build', '', [fieldSource(personal, {...personal, link:true})!])).toBeNull();
  expect(workingBrief('Build', '', [fieldSource(example, {...choice, writing:true})!])).toBeNull();
  expect(workingBrief('Build', 'é'.repeat(32768), [cited])).toBeNull();
  expect(workingBrief('Build', '', [{...cited,links:[{label:'Bad',href:'javascript:void(0)'}]}])).toBeNull();
});
