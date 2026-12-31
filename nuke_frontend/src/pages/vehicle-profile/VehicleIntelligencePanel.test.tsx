// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const fixture = vi.hoisted(() => ({ context: {} as any }));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => fixture.context }));
import VehicleIntelligencePanel from './VehicleIntelligencePanel';

let root: Root, host: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.context = { vehicle: {}, vehicleIntelLoading: false, vehicleIntel: null };
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); });
async function mount(commentIntel?: any) {
  if (commentIntel) fixture.context.vehicleIntel = { comment_intel: commentIntel };
  await act(async () => root.render(<VehicleIntelligencePanel />));
}
it('shows an acceptance milestone as awaiting schedule without an auction date', async () => {
  fixture.context.vehicleIntel = { apparitions: [
    { platform: 'bat', event_type: 'auction', event_date: null, price: null, url: null, schedule_status: 'accepted_awaiting_schedule' },
    { platform: 'owner_import', event_type: 'listing', event_date: null, price: null, url: null },
  ] };
  await mount();
  const heading = [...host.querySelectorAll('button,[role="button"]')].find(element => element.textContent?.includes('Apparition History')) as HTMLElement;
  await act(async () => heading.click());
  expect(host.textContent).toContain('Accepted · awaiting schedule');
  expect(host.textContent).toContain('Date TBD');
});

it('qualifies stored interpretations without certifying experts, excerpts or market performance', async () => {
  await mount({ overall_sentiment: 'positive', comment_count: 73,
    key_quotes: [{ quote: 'Reported wording' }], expert_insights: ['Extracted observation'],
    community_concerns: [{ concern: 'Reported concern' }],
    market_signals: { demand: 'high', rarity: 'rare', price_trend: 'rising' } });
  expect(host.textContent).toContain('Comment summary');
  // The model's sentiment is a sentence under its reading, never a status chip in the head.
  expect(host.textContent).toContain('Model reads the comments as positive.');
  expect(host.textContent).not.toContain('REPORTED:');
  expect(host.textContent).toContain('73 comments');
  expect(host.textContent).toContain('input sample, method and analysis time unavailable');
  expect(host.textContent).toContain('Market performance remains unverified');
  for (const label of ['What commenters wrote', "Model's reading of the comments · not verified", 'Concerns the model read in the comments · not verified',
    'Reported wording', 'Extracted observation', 'Reported concern']) expect(host.textContent).toContain(label);
  // A model's market labels are never rendered as statuses.
  for (const chip of ['DEMAND LABEL', 'RARITY LABEL', 'PRICE TREND LABEL']) expect(host.textContent).not.toContain(chip);
  for (const claim of ['Community Intelligence', 'EXPERT INSIGHTS', 'KEY QUOTES']) expect(host.textContent).not.toContain(claim);
  expect(host.querySelector('[style*="vp-brg"], [style*="vp-danger"]')).toBeNull();
});

it('names the model, date and input count when the summary carries them, and shows no market labels', async () => {
  const insight = 'An extracted observation long enough that the old card would have cut it off before the reader reached the part that matters to a buyer deciding on the car.';
  await mount({ overall_sentiment: 'mixed', comment_count: 84, comments_analyzed: 84, model_used: 'claude-haiku-5-5',
    analyzed_at: '2026-11-12T12:15:24.689+00:00', expert_insights: [insight],
    market_signals: { demand_level: 'high', rarity_assessment: 'unknown', price_trend: 'unknown' } });
  expect(host.textContent).toContain('Stored model interpretation · claude-haiku-5-5 · written Nov 12, 2026.');
  // How much it read is the card's coverage, stated once.
  expect(host.textContent?.match(/84 of 84 comments read/g)?.length).toBe(1);
  expect(host.textContent).not.toContain('analysis time unavailable');
  expect(host.textContent).toContain('Market performance remains unverified');
  expect(host.textContent).toContain(insight);
  expect(host.textContent).not.toContain('DEMAND LABEL');
  expect(host.textContent).not.toContain('RARITY LABEL');
  expect(host.textContent).not.toContain('PRICE TREND LABEL');
});

it('opens a quote into its comment in place, with the listing link as the source line', async () => {
  await mount({ overall_sentiment: 'mixed', comment_count: 2, key_quotes: [
    { quote: 'Sold my last one too early', author: 'gearhead77', posted_at: '2026-11-11T12:00:00+00:00',
      url: 'https://bringatrailer.com/listing/example/#comment-123', comment_id: 'c1',
      comment_text: 'Sold my last one too early and have regretted it since.' },
    { quote: 'Older text-only quote' }] });
  const details = host.querySelector('details')!;
  expect(details.querySelector('summary')?.textContent).toBe('Sold my last one too early');
  expect(details.textContent).toContain('@gearhead77');
  expect(details.textContent).toContain('Sold my last one too early and have regretted it since.');
  const link = details.querySelector('a[href="https://bringatrailer.com/listing/example/#comment-123"]');
  expect(link?.textContent).toContain('Source: comment on the listing');
  expect(host.textContent).toContain('Older text-only quote');
  expect(host.querySelectorAll('details').length).toBe(1);
});

it.each([0, null, undefined])('keeps reported count %s distinct from absent count', async count => {
  await mount({ overall_sentiment: 'unknown', comment_count: count, key_quotes: [{ quote: 'Reported wording' }] });
  expect(host.textContent?.includes('0 comments')).toBe(count === 0);
  expect(host.textContent).not.toContain('null comments');
  expect(host.textContent).not.toContain('undefined comments');
});

it('keeps the qualification inside the keyboard-accessible summary', async () => {
  await mount({ overall_sentiment: 'negative', key_quotes: [{ quote: 'Reported wording' }] });
  const header = host.querySelector('[role="button"]')!;
  expect(header.getAttribute('tabindex')).toBe('0');
  await act(async () => { header.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true })); });
  expect(host.textContent).not.toContain('Stored interpretation');
  expect(host.textContent).toContain('Comment summary');
  await act(async () => { header.dispatchEvent(new KeyboardEvent('keydown', { key: ' ', bubbles: true })); });
  expect(host.textContent).toContain('Stored interpretation');
});

it.each([null, { comment_intel: null }, { comment_intel: {} }, { comment_intel: { overall_sentiment: 'positive' } }])('leaves absent summary %j empty', async intel => {
  fixture.context.vehicleIntel = intel; await mount(); expect(host.textContent).toBe('');
});

it('does not render stale analysis while the existing reader loads', async () => {
  fixture.context.vehicleIntelLoading = true;
  await mount({ overall_sentiment: 'positive' }); expect(host.textContent).toBe('');
});

it('preserves the independent description section when no comment analysis exists', async () => {
  fixture.context.vehicleIntel = { description_intel: { condition_note: 'Attributed description' } };
  await mount();
  expect(host.textContent).toContain('Description extraction');
  expect(host.textContent).toContain('Attributed description');
  expect(host.textContent).not.toContain('Comment summary');
});

it('retains reported mileage uncertainty when the vehicle has a clean title', async () => {
  fixture.context.vehicle = { title_status: 'clean' };
  fixture.context.vehicleIntel = { description_intel: {
    condition_note: 'Odometer shows approximately 12,000 TMU.',
    red_flags: [{ f: 'True mileage unknown', sev: 'medium' }], title_status: 'clean',
  } };
  await mount();
  expect(host.textContent).toContain('Odometer shows approximately 12,000 TMU.');
  expect(host.textContent).toContain('True mileage unknown');
  expect(host.textContent).toContain('REPORTED FLAGS');
  expect(host.textContent).toContain('RECORDED TITLE: clean');
  expect(host.textContent).not.toContain('EXTRACTED TITLE: clean');
  expect(host.textContent).toContain('source sample, method and analysis time unavailable');
});

it('does not classify a conversion name as a resolved positive build finding', async () => {
  fixture.context.vehicleIntel = { description_intel: { red_flags: [{ f: '4x4 conversion reported', sev: 'medium' }] } };
  await mount();
  expect(host.textContent).toContain('4x4 conversion reported');
  expect(host.textContent).toContain('REPORTED FLAGS');
});

it('preserves contradictory title labels without silently resolving the extracted claim', async () => {
  fixture.context.vehicle = { title_status: 'clean' };
  fixture.context.vehicleIntel = { description_intel: { title_status: 'salvage', matching_numbers: false } };
  await mount();
  expect(host.textContent).toContain('RECORDED TITLE: clean');
  expect(host.textContent).toContain('EXTRACTED TITLE: salvage');
  expect(host.textContent).toContain('Title values differ · resolution unverified');
  expect(host.textContent).toContain('REPORTED NON-MATCHING');
  expect(host.querySelector('[style*="vp-danger"], [style*="vp-brg"]')).toBeNull();
});

it.each([0, [{ previous_owner: 'offline owner record' }], { notes: 'offline title extraction' }])(
  'does not convert polymorphic extraction %j into an owner count or title fact', async value => {
    fixture.context.vehicleIntel = { description_intel: { condition_note: 'Reported description', owner_count: value, title_status: value } };
    await mount();
    expect(host.textContent?.includes('0 OWNERS REPORTED')).toBe(value === 0);
    expect(host.textContent).not.toContain('[object Object]');
    expect(host.textContent).not.toContain('EXTRACTED TITLE');
  },
);

const said = [
  { claim_id: 'a', who: 'Past owner', years: '2015–2024', words: 'I owned it from 2015 to 2024.', author: 'person1', said_at: '2026-12-21T18:00:00+00:00',
    url: 'https://example.org/lot/1', comment_text: 'Hello all. I owned it from 2015 to 2024.' },
  { claim_id: 'b', who: "Commenter's family", years: null, words: 'It came to us with the estate.', author: null, said_at: null, url: 'javascript:alert(1)', comment_text: 'It came to us with the estate.' },
];
it('leads the comment summary with what the people who had the car say, each with its comment', async () => {
  fixture.context.vehicleIntel = { comment_intel: { overall_sentiment: 'positive', key_quotes: ['Reported wording'], comment_count: 9 }, owner_words: said };
  await mount();
  const text = host.textContent ?? '';
  expect(host.querySelector('[role="group"]')?.getAttribute('aria-label')).toBe('People who had this car, in their words');
  expect(text.indexOf('People who had this car')).toBeLessThan(text.indexOf('What commenters wrote'));
  const lines = [...host.querySelectorAll('details summary')].map(line => line.textContent);
  expect(lines).toEqual(['Past owner, 2015–2024 I owned it from 2015 to 2024.', "Commenter's family It came to us with the estate."]);
  expect(text).toContain('@person1 · Dec 21, 2026');
  // the sentence gives way to the whole comment when that says more, and stays when it is all there is; only a page's address becomes a link
  expect([...host.querySelectorAll('.k-cut')].map(cut => cut.textContent)).toEqual(['I owned it from 2015 to 2024.']);
  expect(text.match(/It came to us with the estate\./g)).toHaveLength(1);
  expect([...host.querySelectorAll('a')].map(link => link.getAttribute('href'))).toEqual(['https://example.org/lot/1']);
});

it('shows their words on a car whose comments nobody summarised, and nothing without them', async () => {
  fixture.context.vehicleIntel = { comment_intel: null, owner_words: said };
  await mount();
  expect(host.textContent).toContain('Comment summary');
  expect(host.textContent).not.toContain('Stored interpretation');
  await act(async () => root.unmount()); root = createRoot(host);
  fixture.context.vehicleIntel = { comment_intel: null, owner_words: [] };
  await mount();
  expect(host.textContent).toBe('');
});
