// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import ProfileActivity, { auctionActivity, selectProfileActivity, elapsedActivity } from './ProfileActivity';
import type { AuctionPulse } from './types';

const now = Date.parse('2026-10-30T20:00:00Z');
const pulse = (extra = {}) => ({ platform: 'bat', listing_status: 'active', listing_url: 'https://bringatrailer.com/listing/synthetic',
  end_date: '2026-10-30T21:00:00Z', source_observed_at: '2026-10-30T19:59:00Z', ...extra }) as AuctionPulse;
it('uses occurrence dates, excludes other vehicles, superseded records, plans and future dates', () => {
  const result = selectProfileActivity('v', [
    { id: 'old', vehicle_id: 'v', event_type: 'work_session', event_date: '2024-01-01', created_at: '2026-10-30' } as any,
    { id: 'other', vehicle_id: 'other', event_type: 'work_session', event_date: '2026-10-30' },
    { id: 'future', event_type: 'work_session', event_date: '2027-01-01' },
    { id: 'plan', event_type: 'work_session', event_date: '2026-10-29', metadata: { status: 'planned' } },
    { id: 'withdrawn', event_type: 'sale', event_date: '2026-10-29', is_superseded: true },
    { id: 'processing', event_type: 'analysis_failed', event_date: '2026-10-30' },
  ], null, now);
  expect(result.latest?.id).toBe('old'); expect(result.live).toBe(false);
});
it('counts the timeline bar\'s contribution days as activity: photos filed, work and paper, never plain events', () => {
  const days = [
    { day: '2025-10-06', kind: 'photo', n: 4 }, { day: '2026-10-28', kind: 'photo', n: 391 }, { day: '2026-10-30', kind: 'event', n: 1 },
    { day: '2026-10-29', kind: 'document', n: 2 }, { day: '2026-10-27', kind: 'work', n: 0 }, { day: '2027-01-01', kind: 'photo', n: 1 }];
  const result = selectProfileActivity('v', [{ id: 'old', vehicle_id: 'v', event_type: 'work_session', event_date: '2025-10-07' }], null, now, days);
  expect(result.latest?.event_date).toBe('2026-10-29');
  expect(result.latest?.title).toBe('Documents');
  expect(selectProfileActivity('v', [], null, now, [{ day: '2026-10-28', kind: 'photo', n: 391 }]).latest?.title).toBe('Photographs');
  expect(selectProfileActivity('v', [], null, now, [{ day: '2026-10-30', kind: 'event', n: 3 }]).latest).toBeUndefined();
});
it('shows live only for an active auction with a fresh source-feed clock and future close', () => {
  expect(selectProfileActivity('v', [], pulse(), now).live).toBe(true);
  for (const invalid of [pulse({ end_date: '2026-10-30T19:00:00Z' }), pulse({ listing_status: 'sold' }),
    pulse({ source_observed_at: null, updated_at: '2026-10-30T19:59:00Z' }), pulse({ source_observed_at: '2026-10-30T19:00:00Z' }),
    pulse({ source_observed_at: '2026-10-30T21:00:00Z' }), pulse({ platform: 'craigslist' })]) {
    expect(selectProfileActivity('v', [], invalid, now).live).toBe(false);
  }
});
const lotUrl = 'https://collectingcars.com/for-sale/synthetic-lot';
const price = (precision: 'day' | 'unrecorded' | null, extra = {}) => ({ value: 22500, unit: 'USD', trust: 1, observed_at: '2026-10-28T00:00:00Z',
  priceEvent: { kind: 'sold', on: '2026-10-28' }, source: { kind: 'listing', method: 'sold', url: lotUrl, label: 'Collecting Cars',
    eventDate: precision && { on: '2026-10-28', precision } }, ...extra }) as any;
const closed = (listing_status: string, extra = {}) => pulse({ platform: 'mecum', listing_status, listing_url: 'https://www.mecum.com/lots/1/', end_date: '2026-10-27T18:00:00Z', ...extra });
it.each([
  ['a sale on a known day', price('day'), closed('sold'), 'Sold', '2026-10-28'],
  ['a sale whose day is not confirmed', price('unrecorded'), closed('sold'), 'Sale', '2026-10-28'],
  ['a sale record that disagrees with the car about the day', price('day', { priceEvent: { kind: 'sold', on: '2020-01-01' } }), closed('sold'), 'Closed', '2026-10-27T18:00:00Z'],
  ['a high bid', price(null, { priceEvent: { kind: 'bid', on: '2026-10-26' } }), closed('ended'), 'Bid', '2026-10-26'],
  ['a lot that went unsold', null, closed('bid-goes-on'), 'Closed', '2026-10-27T18:00:00Z'],
  ['a lot past its deadline without a result', null, closed('active'), undefined, undefined],
  ['a classified ad', null, closed('ended', { platform: 'craigslist', listing_url: 'https://craigslist.org/1' }), undefined, undefined],
])('dates the header with %s', (_name, claim, lot, word, on) => {
  const { latest } = selectProfileActivity('v', [], lot, now, [], claim);
  expect(latest?.word).toBe(word);
  expect(latest?.event_date).toBe(on);
});
it('lets a later event of the car outrank its last sale', () => {
  expect(selectProfileActivity('v', [{ id: 'later', event_type: 'work_session', event_date: '2026-10-29' }], null, now, [], price('day')).latest?.id).toBe('later');
  expect(auctionActivity(undefined, null)).toBeNull();
});
it('opens the listing that states the sale, not an empty day', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); vi.setSystemTime(now);
  const host = document.createElement('div'); document.body.appendChild(host); const root = createRoot(host);
  try {
    await act(async () => root.render(<ProfileActivity vehicleId="v" events={[]} pulse={null} price={price('day')}
      open onToggle={() => {}} onClose={() => {}} boundaryRef={{ current: host }} />));
    expect(host.querySelector('button')?.textContent).toContain('Sold 2d ago');
    expect(document.body.querySelector('h3')?.textContent).toBe('Sold · Collecting Cars');
    expect(document.body.querySelector('time')?.textContent).toBe('2026-10-28');
    expect([...document.body.querySelectorAll('a')].map(link => link.getAttribute('href'))).toEqual([lotUrl]);
  } finally { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); }
});
it('formats elapsed activity without a database refresh', () => {
  expect(elapsedActivity('2026-10-30T19:59:59Z', now)).toBe('just now');
  expect(elapsedActivity('2026-10-28T20:00:00Z', now)).toBe('2d ago');
  expect(elapsedActivity('2026-10-30', now)).toBe('today');
});
it('expires the displayed live indicator at the recorded close without fetching or scrolling', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); vi.setSystemTime(now);
  const host = document.createElement('div'); document.body.appendChild(host); const root = createRoot(host);
  try {
    await act(async () => root.render(<ProfileActivity vehicleId="v" events={[]} pulse={pulse({ end_date: '2026-10-30T20:00:02Z' })}
      open={false} onToggle={() => {}} onClose={() => {}} boundaryRef={{ current: host }} />));
    expect(host.querySelector('button')?.textContent).toContain('Live');
    await act(async () => vi.advanceTimersByTime(2001));
    expect(host.querySelector('button')?.textContent).not.toContain('Live');
  } finally { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); }
});

it('says an open lot is open for bids when no activity carries a date, and when it closes', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); vi.setSystemTime(now);
  const host = document.createElement('div'); document.body.appendChild(host); const root = createRoot(host);
  const lot = pulse({ platform: 'ebay-motors', listing_url: 'https://ebay.com/itm/1', source_observed_at: '2026-10-30T04:00:00Z', end_date: '2026-10-30T21:00:00Z', open_lot: {} as any });
  const show = (over: object, events: any[] = []) => act(async () => root.render(<ProfileActivity vehicleId="v" events={events} pulse={{ ...lot, ...over }}
    open onToggle={() => {}} onClose={() => {}} boundaryRef={{ current: host }} />));
  try {
    await show({});
    expect(host.querySelector('button')?.textContent).toContain('Open for bids');
    expect(document.body.querySelector('h3')?.textContent).toBe('Open for bids · eBay Motors');
    expect(document.body.querySelector('time')?.getAttribute('datetime')).toBe('2026-10-30T21:00:00Z');
    await show({}, [{ vehicle_id: 'v', event_date: '2026-10-29T20:00:00Z', event_type: 'photo' }]);
    expect(host.querySelector('button')?.textContent).toContain('Active 1d ago');
    await show({ end_date: '2026-10-30T19:00:00Z' });
    expect(host.querySelector('button')?.textContent).toContain('Activity undated');
  } finally { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); }
});

it('names the newest thing on file: the ad\'s last sighting or what was recorded after it', async () => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); vi.setSystemTime(now);
  const host = document.createElement('div'); document.body.appendChild(host); const root = createRoot(host);
  const ad = { state: 'unseen' as const, site: 'ebay_motors', url: 'https://www.ebay.com/itm/1', checked: '2026-10-12T18:00:00Z', amount: 4900, sold: null };
  const show = (over: object, day?: string) => act(async () => root.render(<ProfileActivity vehicleId="v" ad={{ ...ad, ...over }} pulse={null}
    events={day ? [{ vehicle_id: 'v', event_date: day, event_type: 'photo' }] : []} open onToggle={() => {}} onClose={() => {}} boundaryRef={{ current: host }} />));
  const slot = () => host.querySelector('button')!;
  try {
    await show({});
    expect(slot().textContent).toContain('Ad seen · Oct 12');
    expect(slot().textContent).not.toContain('2026');
    expect(slot().dataset.tone).toBe('recorded');
    expect(document.body.querySelector('.vp-ask-history')?.textContent).toContain('eBay MotorsAd last seen on Oct 12, 2026');
    expect(document.body.textContent).not.toContain('No dated activity');
    await show({ state: 'ended', checked: '2025-11-18T18:00:00Z' });
    expect(slot().textContent).toContain('Ad gone by Nov 18, 2025');
    expect(slot().dataset.tone).toBe('older');
    // marked sold by its seller: how fast, until something later is on file about the car
    const gone = { state: 'ended', sold: { by: ad.checked, listed: '2026-10-10T20:20:00Z', within: '46 hours' } };
    await show(gone);
    expect(slot().textContent).toBe('● Ad gone within 46 hours of listing');
    await show(gone, '2026-10-28');
    expect(slot().textContent).toContain('Active 2d ago');
    expect(document.body.querySelector('.vp-ask-history')?.textContent).toContain('marked it sold within 46 hours of listing it');
    // the same day as the sighting is not later than it
    await show({}, '2026-10-12');
    expect(slot().textContent).toContain('Ad seen · Oct 12');
    await show({}, '2026-10-28');
    expect(slot().textContent).toContain('Active 2d ago');
    expect(document.body.querySelector('.vp-ask-history a')?.getAttribute('href')).toBe(ad.url);
  } finally { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); }
});

it.each([
  ['last_comment_at', 'Auction post', 'Recorded auction post'],
  ['last_bid_at', 'Bid', 'Recorded auction bid'],
])('opens the actual UTC day and exact lot for %s on a closed listing', async (field, label, title) => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers(); vi.setSystemTime(now);
  const host = document.createElement('div'); document.body.appendChild(host); const root = createRoot(host);
  const url = 'https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe';
  try {
    await act(async () => root.render(<ProfileActivity vehicleId="v" events={[]}
      pulse={pulse({ listing_status: 'ended', listing_url: url + '/', [field]: '2026-10-29T22:17:09-04:00' })}
      open onToggle={() => {}} onClose={() => {}} boundaryRef={{ current: host }} />));
    expect(host.querySelector('button')?.textContent).toContain(label + ' 17h ago');
    expect(host.querySelector('button')?.textContent).not.toContain('Active');
    expect(document.body.textContent).toContain(title);
    expect(document.body.querySelector('time')?.textContent).toBe('2026-10-30 · 02:17:09 UTC');
    expect(document.body.querySelector('a')?.getAttribute('href')).toBe('/vehicle/v/day/2026-10-30?auction=' + encodeURIComponent(url));
  } finally { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); }
});
