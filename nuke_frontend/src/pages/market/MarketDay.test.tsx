// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import type { FinishEstimate, FinishTrack } from './useFinishEstimates';
import type { LiveAuction } from './useMarketPulse';

const live = vi.hoisted(() => ({ day: undefined as unknown, auctions: [] as unknown[], finish: new Map<string, unknown>(), track: undefined as unknown }));
vi.mock('./useMarketDay', async (importOriginal) => ({ ...await importOriginal<typeof import('./useMarketDay')>(), useMarketDay: () => ({ data: live.day }) }));
vi.mock('./useMarketPulse', async (importOriginal) => ({
  ...await importOriginal<typeof import('./useMarketPulse')>(), useMarketPulse: () => ({ data: { auctions: live.auctions, syncedAt: Date.now() } }),
}));
vi.mock('./useFinishEstimates', async (importOriginal) => ({
  ...await importOriginal<typeof import('./useFinishEstimates')>(),
  useFinishEstimates: () => ({ data: { fresh: true, writerAt: null, byId: live.finish } }), useFinishTrackRecord: () => ({ data: live.track }),
}));

import MarketDay from './MarketDay';
import { decodeMarketDay } from './useMarketDay';

const HOUR = 3_600_000;
const now = Date.parse('2026-12-31T14:00:00Z');
let root: Root, container: HTMLDivElement;

const lot = (over: Partial<LiveAuction> = {}): LiveAuction => ({
  id: 'gt2', make: 'PORSCHE', currentBid: 477_000, endsAt: now + 3 * HOUR, year: 2008, model: '911 GT2', updatedAt: now, listedAt: now - 24 * HOUR,
  imageUrl: null, noReserve: false, listingUrl: 'https://bringatrailer.com/listing/fixture/', title: '2008 Porsche 911 GT2',
  // The middle of similar sales, under the bid already placed: what the row used to call "expected".
  band: { p10: 180_000, p50: 285_000, p90: 420_000, tier: 'model', comps: 9 }, house: 'bringatrailer', currency: 'USD', ...over,
} as LiveAuction);
const estimate: FinishEstimate = { vehicleId: 'gt2', estimate: 520_000, low: 455_000, high: 610_000, grade: 'B', coverage: 0.8, sentence: null,
  estimatedAt: now, bidAtEstimate: 477_000, compsThrough: '2026-12-30', model: 32 };
const track: FinishTrack[] = [
  { model: 32, fromHours: 0, toHours: 1, lots: 500, inside: 400, medianMissPct: 14.3, firstClose: Date.parse('2026-10-15T20:00:00Z'), lastClose: Date.parse('2026-12-30T20:00:00Z') },
  { model: 32, fromHours: 1, toHours: 6, lots: 1_000, inside: 811, medianMissPct: 15.1, firstClose: Date.parse('2026-10-15T20:00:00Z'), lastClose: Date.parse('2026-12-30T20:00:00Z') },
];

async function render() {
  await act(async () => root.render(<MemoryRouter><MarketDay /></MemoryRouter>));
  return container.querySelector('[aria-label="Closing next"]')!;
}

beforeEach(() => {
  vi.useFakeTimers(); vi.setSystemTime(now);
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  live.day = decodeMarketDay({
    v: 1, as_of: '2026-12-31T14:00:00Z', day: '2026-12-31', weekday: 'Thursday', met: 0, unmet: 0, no_reserve_sold: 0, upcoming: 2, upcoming_no_reserve: 0,
    awaiting: 0, usual_share: 0.59, state: 'early', houses: [{ source: 'bat', label: 'Bring a Trailer', met: 0, unmet: 0, no_reserve_sold: 0, open: 2, awaiting: 0 }],
    lots: [['2026-12-31T17:00:00Z', 'o'], ['2026-12-31T18:00:00Z', 'o']], days: [],
  });
  live.auctions = [lot()]; live.finish = new Map([['gt2', estimate]]); live.track = track;
  container = document.createElement('div'); document.body.appendChild(container); root = createRoot(container);
});
afterEach(async () => { await act(async () => root.unmount()); container.remove(); vi.useRealTimers(); });

it('gives a closing lot the graded finish range, never the middle of similar sales', async () => {
  const next = await render();
  expect(next.textContent).toContain('bid $477,000 · likely $477K–$610K');
  expect(next.textContent).not.toMatch(/expected|285/);
});

it('never says a lot is likely to finish under the bid it already has', async () => {
  live.auctions = [lot({ currentBid: 300_000 })];
  expect((await render()).textContent).toContain('bid $300,000 · likely $455K–$610K');
  live.auctions = [lot({ currentBid: 640_000 })];
  expect((await render()).textContent).toContain('bid $640,000 · past its likely $610K');
  live.auctions = [lot({ currentBid: null })];
  expect((await render()).textContent).toContain('no bid yet · likely $455K–$610K');
});

it('says under the list how often a range made that far from the close has held', async () => {
  const next = await render();
  expect(next.querySelector('.market-day__record')?.textContent)
    .toBe('So far, estimated 1–6 hours out: 811 of 1,000 finished inside the range, half within 15% (lots closed Oct 15–Dec 30).');
});

it('shows the bid alone when a lot has no estimate or is bid in another currency', async () => {
  live.auctions = [lot({ id: 'none' })];
  let next = await render();
  expect(next.textContent).toContain('bid $477,000');
  expect(next.textContent).not.toContain('likely');
  expect(next.querySelector('.market-day__record')).toBeNull();
  live.auctions = [lot({ currency: 'GBP', band: null })];
  next = await render();
  expect(next.textContent).toContain('bid £477,000');
  expect(next.textContent).not.toContain('likely');
});
