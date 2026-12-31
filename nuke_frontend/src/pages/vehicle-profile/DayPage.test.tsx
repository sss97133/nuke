// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

// Offline reader contracts only; these fixtures never enter production.
const fixture = vi.hoisted(() => ({
  route: { vehicleId: 'offline-vehicle', date: '2026-04-03' },
  read: vi.fn(), calls: [] as any[],
}));
vi.mock('react-router-dom', async original => ({
  ...await original<typeof import('react-router-dom')>(), useParams: () => fixture.route,
}));
vi.mock('../../lib/supabase', () => {
  function query(table: string, params?: unknown) {
    const call = { table, params, filters: [] as any[], limit: undefined as number | undefined, signal: undefined as AbortSignal | undefined };
    const q: any = {
      select: () => q,
      eq: (field: string, value: unknown) => { call.filters.push(['eq', field, value]); return q; },
      gte: (field: string, value: unknown) => { call.filters.push(['gte', field, value]); return q; },
      lt: (field: string, value: unknown) => { call.filters.push(['lt', field, value]); return q; },
      ...Object.fromEntries(['is', 'or', 'in', 'not'].map(method => [method, (...args: unknown[]) => {
        call.filters.push([method, ...args]); return q;
      }])),
      order: () => q, maybeSingle: () => q,
      limit: (limit: number) => { call.limit = limit; return q; },
      abortSignal: (signal: AbortSignal) => { call.signal = signal; return q; },
      then: (resolve: any, reject: any) => {
        fixture.calls.push(call); return Promise.resolve().then(() => fixture.read(call)).then(resolve, reject);
      },
    }; return q;
  }
  return { supabase: { from: query, rpc: query } };
});
vi.mock('./DayCard', () => ({ default: ({ detail, session }: any) => <div data-testid="day-detail" data-photos={session.image_count}>{detail.vehicle.id}:{detail.receipt_date}</div> }));
import DayPage from './DayPage';

const PARENT = 'offline-vehicle', DATE = '2026-04-03';
function parent(call: any) { return { data: { id: call.filters.find((f: any) => f[1] === 'id')?.[2], year: 1965, make: 'Offline', model: 'Example' }, error: null }; }
function observation(extra = {}) { return { id: 'offline-observation', vehicle_id: PARENT, kind: 'condition', observed_at: DATE + 'T12:00:00Z', ingested_at: DATE + 'T13:00:00Z', confidence_score: null, structured_data: { mileage: 731 }, ...extra }; }
function receipt(extra = {}) { return { vehicle: { id: PARENT }, receipt_date: DATE, photo_count: 2, parts_count: 3, photos: [], component_events: [], line_items: [], summary: {}, ...extra }; }
let root: Root, host: HTMLDivElement;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.route = { vehicleId: PARENT, date: DATE }; fixture.calls = []; fixture.read.mockReset();
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: call.table === 'get_daily_work_receipt' ? receipt() : [observation()], error: null });
  host = document.createElement('div'); document.body.append(host); root = createRoot(host);
});
afterEach(async () => { await act(async () => root.unmount()); host.remove(); vi.useRealTimers(); });
async function mount() { await act(async () => root.render(<MemoryRouter><DayPage /></MemoryRouter>)); }

it('gates both day readers on the visible parent and asks for every hour the day can hold anywhere', async () => {
  await mount();
  expect(fixture.calls.map(c => c.table)).toEqual(['vehicles', 'get_daily_work_receipt', 'vehicle_observations', 'vehicle_place_states']);
  expect(fixture.calls[1].params).toEqual({ p_vehicle_id: PARENT, p_date: DATE });
  expect(fixture.calls[2].filters).toContainEqual(['eq', 'vehicle_id', PARENT]);
  expect(fixture.calls[2].filters).toContainEqual(['gte', 'observed_at', '2026-04-02T12:00:00.000Z']);
  expect(fixture.calls[2].filters).toContainEqual(['lt', 'observed_at', '2026-04-04T12:00:00.000Z']);
  expect(fixture.calls[2].limit).toBe(1000);
  expect(fixture.calls.every(c => c.signal instanceof AbortSignal)).toBe(true);
  expect(host.textContent).toContain('2 PHOTOS · 3 PART ITEMS');
});

it('shows what happened to a place that day with its photographs, and does not print those readings again below', async () => {
  const day = (value: string, ids: string[]) => ({ day: value, photos: ids.length, sample: ids.map(id => ({ image_id: id, image_url: `https://x/${id}.jpg` })), observation_ids: ids.map(id => `reading-${id}`) });
  const places = (vehicle_id: string) => ({ version: 1, vehicle_id, places: [{ place_key: 'exterior.rocker', place: 'Rocker Panel', side: 'passenger', system_key: 'body', replaced_on: DATE, states: [
    { state_key: 'exterior.metal.perforation', state: 'Rust-Through/Perforation', fitted: false, first_day: '2026-04-01', last_day: DATE, photos: 2, days: [day('2026-04-01', ['p1']), day(DATE, ['p2'])] },
    { state_key: 'exterior.body.panel_replaced', state: 'Body Panel Replaced', fitted: true, first_day: '2026-04-05', last_day: '2026-04-05', photos: 1, days: [day('2026-04-05', ['p3'])] }] }] });
  let answer: any = places(PARENT);
  fixture.read.mockImplementation(call => call.table === 'vehicles' ? parent(call) : { data: call.table === 'get_daily_work_receipt' ? receipt()
    : call.table === 'vehicle_place_states' ? answer : [observation({ id: 'reading-p2' }), observation({ id: 'another' })], error: null });
  await mount();
  const seen = host.querySelector('[aria-label="Seen on the car this day"]')!;
  expect(seen.textContent).toBe('Rocker panel, passenger side: rust-through 1 photo');
  expect([...seen.querySelectorAll('a')].map(a => a.getAttribute('href'))).toEqual([`/vehicle/${PARENT}?photo=p2`]);
  expect(host.textContent).toContain('Other observations on this day · 1 returned');
  expect(host.textContent).toContain('2 OBSERVATIONS RETURNED');
  // another car's answer, or none, changes nothing
  for (const other of [places('offline-other'), null]) {
    await act(async () => root.unmount()); root = createRoot(host); answer = other; await mount();
    expect(host.querySelector('[aria-label="Seen on the car this day"]')).toBeNull();
    expect(host.textContent).toContain('Observations on this day · 2 returned');
  }
});

it.each([{ data: null, error: null }, { data: null, error: { message: 'offline sensitive SQL' } }, { data: { id: 'offline-other' }, error: null }])(
  'stops denied, failed and contradictory parent responses before either child read: %j', async response => {
    fixture.read.mockResolvedValue(response); await mount();
    expect(fixture.calls.map(c => c.table)).toEqual(['vehicles']);
    expect(host.querySelector('[role=alert]')).not.toBeNull();
    expect(host.textContent).not.toContain('0 PHOTOS');
    expect(host.textContent).not.toContain('sensitive');
    expect(host.querySelector('[data-testid=day-detail]')).toBeNull();
  },
);

it.each(['2026-02-30', '2026-13-03', 'not-a-date', '2026-4-3'])(
  'rejects impossible or malformed calendar dates without any read: %s', async date => {
    fixture.route.date = date; await mount();
    expect(fixture.calls).toEqual([]); expect(host.textContent).toContain('Invalid calendar date.');
  },
);

it.each([DATE + 'T00:00:00.000001Z', DATE + 'T23:59:59.999999Z'])(
  'retains valid source events at both sub-millisecond day boundaries: %s', async observed_at => {
    fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? null : [observation({ observed_at })], error: null });
    await mount(); expect(host.textContent).toContain('1 OBSERVATIONS RETURNED');
    expect(host.textContent).not.toContain('Observations unavailable');
  },
);

it('keeps the observations of the day where the car was, and a date stored as midnight UTC on that date', async () => {
  const times = ['2026-04-03T00:00:00Z', '2026-04-03T06:59:59Z', '2026-04-03T07:00:00Z', '2026-04-04T00:00:00Z', '2026-04-04T02:15:00Z', '2026-04-04T07:00:00Z'];
  const rows = times.map(observed_at => observation({ id: observed_at, observed_at }));
  const day = { day_start: '2026-04-03T07:00:00+00:00', day_end: '2026-04-04T07:00:00+00:00' };
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? receipt(day) : rows, error: null });
  await mount(); expect(host.textContent).toContain('3 OBSERVATIONS RETURNED');
  expect([...host.querySelectorAll('button')].map(button => /\d{2}:\d{2}/.exec(button.textContent ?? '')?.[0]).filter(Boolean)).toEqual(['00:00', '07:00', '02:15']);
});

it.each([{ vehicle_id: 'offline-other' }, { observed_at: '2026-04-04T12:00:00Z' }, { observed_at: null }])(
  'refuses a collection whose response contradicts its vehicle or the hours asked for: %j', async extra => {
    fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? receipt() : [observation(extra)], error: null });
    await mount(); expect(host.textContent).toContain('Observations unavailable');
    expect(host.textContent).not.toContain('OBSERVATIONS RETURNED');
    expect(host.querySelector('[data-testid=day-detail]')).not.toBeNull();
  },
);

it.each([{ vehicle: { id: 'offline-other' } }, { receipt_date: '2026-04-04' }, { error: 'offline private details' }])(
  'keeps a contradictory or error-shaped receipt unavailable while preserving qualified observations: %j', async extra => {
    fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? receipt(extra) : [observation()], error: null });
    await mount(); expect(host.textContent).toContain('Build-log details unavailable');
    expect(host.textContent).toContain('1 OBSERVATIONS RETURNED');
    expect(host.querySelector('[data-testid=day-detail]')).toBeNull();
    expect(host.textContent).not.toContain('private');
  },
);

it.each(['get_daily_work_receipt', 'vehicle_observations'])('isolates a rejected %s transport without manufacturing zeros for it', async table => {
  fixture.read.mockImplementation(c => c.table === table ? Promise.reject(new Error('offline private transport')) : c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? receipt() : [observation()], error: null });
  await mount(); expect(host.textContent).not.toContain('private transport');
  expect(host.textContent).toContain(table === 'get_daily_work_receipt' ? 'Build-log details unavailable' : 'Observations unavailable');
  if (table === 'get_daily_work_receipt') {
    expect(host.textContent).not.toContain('0 PHOTOS'); expect(host.textContent).toContain('1 OBSERVATIONS RETURNED');
  } else expect(host.querySelector('[data-testid=day-detail]')).not.toBeNull();
});

it('distinguishes a completed empty observation read from a failed or missing receipt', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? null : [], error: null });
  await mount(); expect(host.textContent).toContain('0 OBSERVATIONS RETURNED');
  expect(host.textContent).toContain('No build-log details returned');
  expect(host.textContent).not.toContain('0 PHOTOS');
});

it('labels a full read-limit response without claiming complete evidence coverage', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? null : Array.from({ length: 1000 }, (_, i) => observation({ id: `offline-${i}` })), error: null });
  await mount(); expect(host.textContent).toContain('READ LIMIT 1000; MORE MAY EXIST');
});

it('uses UTC row times and keeps the keyboard drill on the bound parent', async () => {
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? null : [observation({ observed_at: DATE + 'T23:00:00Z' })], error: null });
  await mount(); const button = host.querySelector('button')!;
  expect(button.textContent).toContain('23:00'); expect(button.getAttribute('aria-expanded')).toBe('false');
  await act(async () => button.click()); expect(button.getAttribute('aria-expanded')).toBe('true');
  expect(host.querySelector('a[href$="/observation/offline-observation"]')?.getAttribute('href')).toBe(`/vehicle/${PARENT}/observation/offline-observation`);
});

it('hides previous-day evidence immediately and ignores a late cancelled response', async () => {
  const oldResolvers: Array<() => void> = [];
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : new Promise(resolve => {
    oldResolvers.push(() => resolve({ data: c.table === 'get_daily_work_receipt' ? receipt() : [observation()], error: null }));
  }));
  await mount(); const oldCalls = [...fixture.calls];
  fixture.route = { vehicleId: 'offline-second', date: '2026-04-04' };
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt' ? null : [], error: null });
  await mount(); await act(async () => oldResolvers.forEach(resolve => resolve()));
  expect(oldCalls.every(c => c.signal.aborted)).toBe(true);
  expect(host.querySelector('[data-testid=day-detail]')).toBeNull();
  expect(host.textContent).not.toContain('2 PHOTOS');
  expect(host.textContent).toContain('0 OBSERVATIONS RETURNED');
});

it('withholds already rendered evidence while a new subject parent read is pending', async () => {
  await mount(); expect(host.textContent).toContain('2 PHOTOS');
  fixture.route = { vehicleId: 'offline-second', date: '2026-04-04' };
  fixture.read.mockImplementation(() => new Promise(() => {}));
  await mount(); expect(host.textContent).not.toContain('2 PHOTOS');
  expect(host.textContent).not.toContain('1 OBSERVATIONS RETURNED');
  expect(host.querySelector('[data-testid=day-detail]')).toBeNull();
  expect(host.textContent).toContain('Loading day');
});

it.each(['vehicles', 'get_daily_work_receipt'])('bounds a stalled %s read with cancellation and a deliberate unavailable state', async table => {
  vi.useFakeTimers();
  fixture.read.mockImplementation(c => c.table === table ? new Promise(resolve => c.signal.addEventListener('abort', () => resolve({ data: null, error: { message: 'offline abort' } }))) : c.table === 'vehicles' ? parent(c) : { data: [], error: null });
  await mount(); await act(async () => vi.advanceTimersByTimeAsync(10_000));
  expect(host.querySelector('[role=status]')).toBeNull();
  expect(host.querySelector('[role=alert]')).not.toBeNull();
  expect(host.textContent).not.toContain('offline abort');
});

const lot = 'https://carsandbids.com/auctions/3xYp1AxQ/1972-example-coupe';
const bat = 'https://bringatrailer.com/listing/1974-example';
const post = (extra = {}) => ({ id: 'one', vehicle_id: PARENT, vehicles: { id: PARENT, listing_url: lot }, platform: 'cars_and_bids',
  source_url: lot, auction_event_id: 'episode', canonical: { id: 'episode', vehicle_id: PARENT, source_url: lot + '/' },
  posted_at: DATE + 'T23:59:59.999999Z', comment_type: 'seller_response', comment_text: 'Paint was redone.',
  is_flagged: false, ...extra });
function publicDay(posts: unknown[], vehicle = {}, failure = false) {
  fixture.read.mockImplementation(c => {
    if (c.table === 'vehicles') return { data: { ...parent(c).data, listing_url: lot, is_public: true,
      merged_into_vehicle_id: null, deleted_at: null, listing_kind: 'vehicle', ...vehicle } };
    if (c.table === 'auction_comments') return failure ? { error: { message: 'private SQL' } } : { data: posts };
    return { data: c.table === 'get_daily_work_receipt' ? receipt() : [observation()] };
  });
}
async function fromActivity(url: string) {
  await act(async () => root.render(<MemoryRouter initialEntries={['/?auction=' + encodeURIComponent(url)]}><DayPage /></MemoryRouter>));
}

it.each([[5, 27, '5'], [0, 27, '0'], [5, undefined, '5']])('counts the %s photos the day lists, not the %s of its longest session', async (listed, session, shown) => {
  fixture.read.mockImplementation(c => c.table === 'vehicles' ? parent(c) : { data: c.table === 'get_daily_work_receipt'
    ? receipt({ photo_count: listed, work_session: { title: 'Harness', image_count: session } }) : [] });
  await act(async () => root.render(<MemoryRouter><DayPage /></MemoryRouter>));
  expect(host.querySelector('[data-testid=day-detail]')?.getAttribute('data-photos')).toBe(shown);
});

it('reads the day of the selected lot without counting auction activity as build-log evidence', async () => {
  publicDay([post(), post({ id: 'b', auction_event_id: null, canonical: null,
    posted_at: DATE + 'T00:00:00Z', comment_type: 'bid', comment_text: 'Bid $19,400', bid_amount: 19400 })]);
  await fromActivity(lot);
  const read = fixture.calls.find(c => c.table === 'auction_comments');
  expect(read.filters).toEqual(expect.arrayContaining([
    ['eq', 'vehicle_id', PARENT], ['eq', 'vehicles.is_public', true], ['is', 'vehicles.deleted_at', null],
    ['is', 'vehicles.merged_into_vehicle_id', null], ['in', 'source_url', [lot, lot + '/']],
    ['not', 'is_flagged', 'is', true], ['gte', 'posted_at', DATE + 'T00:00:00Z'],
    ['lt', 'posted_at', '2026-04-04T00:00:00.000Z'], ['or', 'auction_event_id.is.null,canonical.not.is.null'],
  ]));
  expect(read.limit).toBe(101);
  expect(host.querySelector('.day-auction header a')?.getAttribute('href')).toBe(lot);
  expect(host.querySelector('.day-auction')?.textContent).toContain('SellerPaint was redone.');
  expect(host.querySelector('.day-auction')?.textContent).toContain('Bid$19,400');
  expect(host.textContent).toContain('1 OBSERVATIONS RETURNED');
  expect(host.querySelector('[data-testid=day-detail]')).not.toBeNull();
});

it('does not present a different vehicle, day, hidden post, disowned event or lookalike URL', async () => {
  const unrelated = { id: 'episode', vehicle_id: PARENT, source_url: lot };
  publicDay([{ vehicle_id: 'other' }, { vehicles: { id: 'other' } }, { is_flagged: true }, { canonical: null },
    { auction_event_id: null, canonical: null, vehicles: { id: PARENT, listing_url: bat } },
    { canonical: { ...unrelated, id: 'wrong' } }, { canonical: { ...unrelated, vehicle_id: 'other' } },
    { canonical: { ...unrelated, source_url: bat } }, { source_url: lot.toLowerCase() }, { platform: 'bat' },
    { posted_at: '2026-04-04T00:00:00Z' }, { posted_at: '2026-04-03T00:03:00+02:00' },
    { posted_at: 'invalid' }].map(post));
  await fromActivity(lot);
  expect(host.querySelector('.day-auction')).toBeNull();
  expect(host.textContent).toContain('No public posts matched');
  expect(host.textContent).not.toContain('Paint was redone');
});

it('retains the cited historical lot only when a canonical auction on the car backs it', async () => {
  const original = { source_url: bat, platform: 'bat', comment_text: '', has_media: true, bat_comment_id: 123,
    canonical: { id: 'episode', vehicle_id: PARENT, source_url: bat } };
  publicDay([post(original), post({ ...original, auction_event_id: null, canonical: null, comment_text: 'Not bound' })]);
  await fromActivity(bat);
  expect(host.querySelector('.day-auction li a')?.getAttribute('href')).toBe(bat + '#comment-123');
  expect(host.textContent).toContain('Media post');
  expect(host.textContent).not.toContain('Not bound');
});

it.each([{ is_public: false }, { deleted_at: DATE }, { merged_into_vehicle_id: 'retired' },
  { listing_kind: 'non_vehicle_item' }])('does not request a private or retired discussion for %j', async change => {
  publicDay([post()], change);
  await fromActivity(lot);
  expect(fixture.calls.some(c => c.table === 'auction_comments')).toBe(false);
});

it.each([lot + '?ref=something', lot.replace('.com', '.com.invalid'), 'javascript:alert(1)', 'https://bringatrailer.com@other.com/listing/x'])(
  'refuses a non-native lot without substituting the current listing for %s', async url => {
    publicDay([post()]);
    await fromActivity(url);
    expect(fixture.calls.some(c => c.table === 'auction_comments')).toBe(false);
  });

it('keeps build-log and observation evidence available through an auction discussion failure', async () => {
  publicDay([], {}, true);
  await mount();
  expect(host.textContent).toContain('Auction activity couldn’t be read');
  expect(host.textContent).not.toContain('private SQL');
  expect(host.textContent).toContain('1 OBSERVATIONS RETURNED');
  expect(host.querySelector('[data-testid=day-detail]')).not.toBeNull();
});

it('presents a bounded discussion, expands it and withdraws it immediately on subject change', async () => {
  publicDay(Array.from({ length: 101 }, (_, i) => post({ id: String(i), comment_text: 'Message ' + i })));
  await mount();
  expect(host.textContent).toContain('Only the latest 100 checked');
  expect(host.querySelectorAll('.day-auction li')).toHaveLength(4);
  await act(async () => host.querySelector<HTMLButtonElement>('.day-auction button')!.click());
  expect(host.querySelectorAll('.day-auction li')).toHaveLength(14);
  fixture.route = { vehicleId: 'offline-second', date: DATE };
  fixture.read.mockImplementation(() => new Promise(() => {}));
  await mount();
  expect(host.textContent).not.toContain('Message');
  expect(host.querySelector('.day-auction')).toBeNull();
});
