// @vitest-environment jsdom
import React, { act } from 'react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createRoot, type Root } from 'react-dom/client';
import { beforeEach, afterEach, it, expect, vi } from 'vitest';
import { adAsk, classifiedAsk } from './relistedResult';
import { priceForProfile, priceKindLabel, type PriceFacts } from './hooks/useVehiclePriceFacts';
import type { ProfileRead } from './profileDocument';
const fixture = vi.hoisted(() => ({ vehicle: {} as Record<string, unknown>, pulse: null as Record<string, unknown> | null, read: null as ProfileRead | null,
  auctionRows: [] as any[], eventRows: [] as any[], locationRows: [] as any[], request: vi.fn(), gallery: vi.fn(), mobile: false, publicViewer: false, evidence: {} as Record<string, unknown> }));
vi.mock('../../lib/supabase', () => ({ supabase: { from: (table: string) => {
  let vehicleId: string;
  const query: any = { select: () => query, eq: (_key: string, id: string) => { vehicleId = id; return query; },
    order: () => query, limit: () => fixture.request(table, vehicleId) };
  return query;
}, rpc: (name: string) => Promise.resolve({ data: name === 'vehicle_facet_items' ? fixture.locationRows : null, error: null }) } }));
vi.mock('./VehicleProfileContext', () => ({ useVehicleProfile: () => ({ vehicle: fixture.vehicle, auctionPulse: fixture.pulse, setGalleryFilter: fixture.gallery, galleryFilter: (fixture as any).filter ?? null }) }));
vi.mock('./hooks/useFieldEvidence', () => ({ useFieldEvidence: () => ({ evidence: fixture.evidence }) }));
vi.mock('./profileDocument', async (original) => {
  const real = await original<typeof import('./profileDocument')>();
  // The real document mapping over the fixture read, without a QueryClient: the fetch is the only thing mocked.
  return { ...real, useProfileDocument: (vehicleId: string | undefined, priceOwnedByLiveStack: boolean, listing?: Parameters<typeof real.profileDocumentFrom>[2]) =>
    vehicleId && fixture.read ? real.profileDocumentFrom(fixture.read, priceOwnedByLiveStack, listing) : null };
});
// A header token opens its line items; the item renderer has its own suite (HeaderTokenItems.test.tsx).
vi.mock('./HeaderTokenItems', () => ({ default: ({ dimension, items }: any) => <div data-testid="token-items" data-dimension={dimension} data-items={items ? 'carried' : 'none'}>{dimension} line items</div> }));
vi.mock('../../components/map/ZipOutlineContent', () => ({ ZipOutlineContent: () => <div data-testid="zip-outline-content" /> }));
// This suite owns price provenance; the financial department has its own reader/interaction tests.
vi.mock('./ProfileFinancials', () => ({ default: ({ market, open, onToggle }: any) => <>{market}<button aria-label="Explore vehicle financials" onClick={onToggle}>$$$</button>{open && <div role="dialog" aria-label="Financials" />}</> }));
vi.mock('../../components/auction/ExternalAuctionLiveBanner', () => ({ default: () => null,
  ExternalAuctionSummary: ({ currentBid, noBid, onClick }: any) => <button data-live-bid={currentBid} data-no-bid={noBid} onClick={onClick}>Live episode</button> }));
vi.mock('../../hooks/useIsMobile', () => ({ useIsMobile: () => fixture.mobile }));
// The provenance suites below read the admin (non-public) header; the public copy layer has its own test at the end.
vi.mock('../../lib/publicCopy/useIsPublicViewer', () => ({ useIsPublicViewer: () => fixture.publicViewer }));
vi.mock('../../components/PrefetchLink', () => ({ PrefetchLink: ({ to, children }: any) => <a href={to}>{children}</a> }));
import ProfileHeader, { comparableLotKey, extractInlineLotProvenance } from './ProfileHeader';

if (!('ResizeObserver' in globalThis)) {
  (globalThis as any).ResizeObserver = class { observe() {} unobserve() {} disconnect() {} };
}

// What vehicle_profile_read returns for the fixture: five legacy facets and an odometer with the record's source.
const legacy = (value: string) => ({ value, source: { kind: 'legacy' as const, label: 'vehicle record' }, observed_at: null, trust: 0.3 });
function mustangRead(): ProfileRead {
  return {
    vehicle_id: 'v-1', viewer: 'anon', read_at: '2026-10-13T14:00:00+00:00',
    sections: [
      { kind: 'masthead', identity_source: { year: 1966, make: 'Ford', model: 'Mustang', normalized_model: 'Mustang' }, year: 1966, make: 'Ford', model: 'Mustang',
        price: { value: 24000, unit: 'USD', source: { kind: 'listing', url: 'https://bringatrailer.com/listing/x', label: 'BRING A TRAILER', method: 'sold' }, observed_at: '2026-09-21T00:00:00+00:00', trust: 0.9 },
        priceLabel: 'Last recorded sale' },
      { kind: 'strip', coverage: { n: 1, of: 6, grain: 'facts attributed', as_of: null },
        facets: [
          { dimension: 'body_style', label: 'Coupe', member: legacy('Coupe') },
          { dimension: 'engine', label: '4.7L V8', member: legacy('4.7L V8') },
          { dimension: 'transmission', label: 'Automatic', member: legacy('Automatic') },
          { dimension: 'drivetrain', label: 'RWD', member: legacy('RWD') },
          { dimension: 'location', label: 'Boulder City, NV', member: legacy('Boulder City, NV') },
        ],
        odometer: { value: 10000, unit: 'mi', source: { kind: 'listing', label: 'bring a trailer' }, observed_at: null, trust: 0.6 } },
    ],
  };
}

let root: Root, host: HTMLDivElement, client: QueryClient;
beforeEach(() => {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  fixture.mobile = false;
  fixture.publicViewer = false;
  host = document.createElement('div');
  host.className = 'vehicle-profile-page';
  document.body.appendChild(host);
  root = createRoot(host);
  client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  fixture.vehicle = { id: 'v-1', year: 1966, make: 'Ford', model: 'Mustang', listing_kind: 'vehicle' };
  fixture.pulse = null;
  fixture.gallery.mockReset();
  fixture.read = mustangRead();
  fixture.auctionRows = []; fixture.eventRows = [];
  fixture.locationRows = [{ key: 'location.map', facet: 'current', status: 'reading', value: { zcta: '89005', label: 'Boulder City, NV', bounds: { county_fips: '32003', geojson: 'map-data/geo/v1/county/32003.geojson' } }, sources: [] }];
  fixture.request.mockReset().mockImplementation((table: string) => Promise.resolve({ data: table === 'auction_events_canonical' ? fixture.auctionRows : fixture.eventRows, error: null }));
});
afterEach(async () => { await act(async () => root.unmount()); client.clear(); host.remove(); });
const render = async () => { await act(async () => root.render(<QueryClientProvider client={client}><ProfileHeader priceLotId="lot-1" /></QueryClientProvider>));
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 0)); }); };
const renderLoaded = render;

it('says beside the odometer figure that its listing calls the true mileage unknown', async () => {
  await render();
  expect(host.textContent).toContain('10,000 mi'); expect(host.textContent).not.toContain('unknown');
  fixture.evidence = { mileage: { sources: [{ field_value: '10000', source_type: 'bat' }] },
    mileage_claim: { sources: [{ field_value: 'shown, TMU', source_type: 'bat' }] } };
  try { await render(); expect(host.textContent).toContain('10,000 mi shown, true mileage unknown'); expect(host.textContent).not.toContain('TMU'); }
  finally { fixture.evidence = {}; }
});

it('shows the original listing title and its source when the make or model opens', async () => {
  const title = 'Original-Owner 1966 Ford Mustang';
  const url = 'https://bringatrailer.com/listing/1966-ford-mustang-9';
  fixture.vehicle.listing_title = title;
  fixture.vehicle.listing_url = url;
  fixture.publicViewer = true;
  fixture.mobile = true;
  await render();
  const heading = host.querySelector('h1')!;
  expect(heading.getAttribute('aria-label')).toBe('1966 Ford Mustang');
  expect(heading.textContent).not.toContain('Original-Owner');
  for (const field of ['Ford', 'Mustang']) {
    const button = heading.querySelector(`button[aria-label="Explore ${field} in this profile"]`) as HTMLButtonElement;
    expect(button).not.toBeNull();
    await act(async () => button.click());
    const detail = document.querySelector('[role="dialog"]')!;
    expect(detail.textContent).toContain('Listing title');
    expect(detail.textContent).toContain(title);
    expect(detail.querySelector('a')?.getAttribute('href')).toBe(url);
    expect(detail.querySelector('[data-dimension]')?.getAttribute('data-dimension')).toBe(field === 'Ford' ? 'make' : 'model');
    await act(async () => button.click());
  }
  fixture.vehicle.listing_url = 'https://bringatrailer.com.example.invalid/listing/other';
  await render();
  await act(async () => (heading.querySelector('button[aria-label="Explore Ford in this profile"]') as HTMLButtonElement).click());
  const detail = document.querySelector('[role="dialog"]')!;
  expect(detail.textContent).toContain(title);
  expect(detail.querySelector('a')).toBeNull();
});

const openPrice = () => act(() => (host.querySelector('.k-masthead__result button.k-claim__value') as HTMLButtonElement).click());
it('opens the replica marker on the existing cited trim items', async () => {
  fixture.vehicle = { id: 'v-1', year: 1973, make: 'Pontiac', model: 'Firebird', trim: 'TRANS AM', is_replica: true, listing_kind: 'vehicle' };
  fixture.read = { vehicle_id: 'v-1', viewer: 'anon', read_at: '2026-11-15T13:00:00Z', sections: [{
    kind: 'masthead', year: 1973, make: 'Pontiac', model: 'Firebird',
    identity_source: { year: 1973, make: 'Pontiac', model: 'Firebird', trim: 'TRANS AM', is_replica: true },
    token_items: { trim: [{ key: 'trim.tribute', facet: 'current', value: 'tribute', status: 'claim',
      unit: null, rule: null, equation: null, needed: null,
      sources: [{ kind: 'record', label: 'vehicle record', method: 'vehicles.is_replica' }] }] },
  }] } as ProfileRead;
  await renderLoaded();
  const marker = host.querySelector<HTMLButtonElement>('[aria-label="Explore Trans Am* in this profile"]');
  expect(marker).toBeTruthy();
  await act(async () => marker!.click());
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-dimension')).toBe('trim');
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-items')).toBe('carried');
});
it.each([
  ['GBP', '£1,450'], ['EUR', '€1,450'], ['USD', '$1,450'], ['CHF', 'CHF 1,450'],
  ['NZD', 'NZD 1,450'], ['AUD', 'AUD 1,450'], ['', '1,450'],
])('keeps the original bid amount and the recorded %s unit', async (unit, expected) => {
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a masthead price');
  head.price.value = 1450;
  head.price.unit = unit;
  head.price.source = { kind: 'listing', method: 'bid', label: 'Auction', url: 'https://auction.test/lot/4' };
  head.priceLabel = unit ? 'Current bid' : 'Current bid · currency unrecorded';
  await render();
  expect(host.textContent).toContain(expected);
  if (unit !== 'USD') expect(host.textContent).not.toContain('$1,450');
  head.price = { ...head.price, source: { ...head.price.source, method: 'sold' } };
  head.priceLabel = unit ? 'Last recorded sale' : 'Last recorded sale · currency unrecorded';
  await render();
  expect(host.textContent).toContain(expected);
  if (unit !== 'USD') expect(host.textContent).not.toContain('$1,450');
});

function priceSource(vehicleId: string, url: string | null) {
  fixture.vehicle = { id: vehicleId, year: 1966, make: 'Ford', model: 'Mustang', listing_kind: 'vehicle' };
  const read = mustangRead(); read.vehicle_id = vehicleId;
  const masthead = read.sections[0];
  if (masthead.kind === 'masthead' && masthead.price) { masthead.price.source.url = url; masthead.price.observed_at = null; }
  fixture.read = read;
}
function classifiedFixture(removed: boolean) {
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88111';
  const url = 'https://www.craigslist.org/view/d/example-car/AaBb123';
  const first = { id: 'a0b14222-7d82-4a46-9eb3-4629c8b88112', observed_at: '2026-09-11T13:15:00Z', amount: 4000 };
  const old = { id: 'a0b14222-7d82-4a46-9eb3-4629c8b88113', observed_at: '2026-09-03T19:00:00Z', amount: 6500 };
  const checked_at = '2026-09-12T19:00:00Z';
  priceSource(car, url);
  fixture.vehicle.listing_url = url.replace('www.', '');
  fixture.publicViewer = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead') throw Error('missing fixture');
  head.priceLabel = (removed ? 'Last ask' : 'Asking') + ' · currency unrecorded';
  head.price = { value: first.amount, unit: '', observed_at: first.observed_at, trust: 0.5,
    source: { kind: 'listing', method: 'ask', url, id: first.id, label: 'CRAIGSLIST' },
    qualification: removed ? { role: 'Last observed ask', limitation: 'The ad was removed. Sale outcome unknown.' } : null };
  const form = { kind: 'classified_ask', method: 'craigslist_ask_v1', vehicle_id: car, url, post_id: '9123456789',
    event_id: 'a0b14222-7d82-4a46-9eb3-4629c8b88114', checked_at, status: removed ? 'removed' : 'seen',
    http_status: removed ? 410 : null, reports: [first, old] };
  head.header_form = form;
  return { car, head, form };
}

it.each([true, false])('opens the dated Craigslist reports and keeps the amount separate from the page check (removed %s)', async removed => {
  const { car, form } = classifiedFixture(removed);
  const fact = { vehicle_id: car, price_kind: 'ask', price_amount: 4000, source_url: fixture.vehicle.listing_url,
    platform: 'craigslist', outcome: 'for_sale', price_as_of: '2026-09-01T04:00:00Z' } as PriceFacts;
  const qualified = priceForProfile(fact, fixture.read);
  if (removed) expect(qualified).toBeNull();
  else expect(qualified?.price_as_of).toBe(form.reports[0].observed_at);
  expect(priceForProfile({ ...fact, price_amount: 6500 }, fixture.read)).toBeNull();
  expect(priceForProfile({ ...fact, price_kind: 'sold' }, fixture.read)?.price_kind).toBe('sold');
  await render();
  const button = host.querySelector<HTMLButtonElement>('.vp-profile-activity')!;
  expect(button.textContent).toContain(removed ? 'Ad gone by' : 'Price history · 2');
  await act(async () => button.click());
  const history = document.body.querySelector('.vp-ask-history')!;
  expect(history.querySelector('a')?.href).toBe(form.url);
  expect(history.querySelector('p time')?.getAttribute('dateTime')).toBe(form.checked_at);
  expect(history.textContent?.includes('Sale outcome unknown')).toBe(removed);
  expect(Array.from(history.querySelectorAll('li strong')).map(el => el.textContent)).toEqual(['4,000', '6,500']);
  expect(history.querySelector('li time')?.getAttribute('dateTime')).toBe(form.reports[0].observed_at);
  await act(async () => button.click());
  await openPrice();
  expect(document.body.querySelector('.vp-ask-history')?.textContent).toContain('6,500');
  expect(document.body.textContent).not.toContain('$4,000');
});

it.each([true, false])('shows USD only for a dated ask with its own unit receipt (removed %s)', async removed => {
  const { car, head, form } = classifiedFixture(removed);
  const proof = 'a0b14222-7d82-4a46-9eb3-4629c8b88121';
  head.price!.unit = 'USD';
  head.priceLabel = removed ? 'Last ask' : 'Asking';
  Object.assign(form.reports[0], { unit: 'USD', unit_observation_id: proof });
  const result = classifiedAsk(fixture.read, { id: car, listing_url: form.url });
  expect(result?.reports.map(r => r.unit)).toEqual(['USD', null]);
  expect(result?.removed).toBe(removed);
  await render();
  expect(host.querySelector('.vp-header-sticky')?.textContent).toContain('$4,000');
  await openPrice();
  const panel = document.body.querySelector('.vp-ask-history')!;
  expect(Array.from(panel.querySelectorAll('li strong')).map(el => el.textContent)).toEqual(['$4,000', '6,500']);
  expect(panel.textContent?.includes('Sale outcome unknown')).toBe(removed);
  expect(panel.textContent).toContain('USD');
});

it('requires a separate currency receipt on each dollar amount, including in the headline', () => {
  const { car, head, form } = classifiedFixture(false);
  const subject = { id: car, listing_url: form.url };
  const proof = 'a0b14222-7d82-4a46-9eb3-4629c8b88121';
  const unit = { unit: 'USD', unit_observation_id: proof };
  const [first, earlier] = form.reports;
  head.header_form = { ...form, reports: [first, { ...earlier, ...unit }] };
  expect(classifiedAsk(fixture.read, subject)?.reports.map(r => r.unit)).toEqual([null, 'USD']);
  head.price!.unit = 'USD';
  head.priceLabel = 'Asking';
  expect(classifiedAsk(fixture.read, subject)).toBeNull();
  for (const change of [{ unit: 'USD' }, { unit_observation_id: proof }, { ...unit, unit: 'CAD' },
    { ...unit, unit_observation_id: earlier.id }, { ...unit, unit_observation_id: first.id }]) {
    head.header_form = { ...form, reports: [{ ...first, ...change }, earlier] };
    expect(classifiedAsk(fixture.read, subject)).toBeNull();
  }
  head.header_form = { ...form, reports: [{ ...first, ...unit }, { ...earlier, ...unit }] };
  expect(classifiedAsk(fixture.read, subject)).toBeNull();
  head.header_form = { ...form, reports: [{ ...first, ...unit }, earlier] };
  head.priceLabel = 'Asking · currency unrecorded';
  expect(classifiedAsk(fixture.read, subject)).toBeNull();
});

it.each([['USD', '$4,000'], ['CAD', 'CAD 4,000']])('shows an ask in the %s its own ad states, and no older price in it', async (unit, shown) => {
  const { car, head, form } = classifiedFixture(false);
  const subject = { id: car, listing_url: form.url };
  const [first, earlier] = form.reports;
  const stated = { unit, unit_event_id: form.event_id };
  head.price!.unit = unit;
  head.priceLabel = 'Asking';
  head.header_form = { ...form, reports: [{ ...first, ...stated }, earlier] };
  expect(classifiedAsk(fixture.read, subject)?.reports.map(r => r.unit)).toEqual([unit, null]);
  await render();
  expect(host.querySelector('.vp-header-sticky')?.textContent).toContain('Asking' + shown);
  expect(host.querySelector('.vp-header-sticky')?.textContent).not.toContain('unrecorded');
  await openPrice();
  const panel = document.body.querySelector('.vp-ask-history')!;
  expect(Array.from(panel.querySelectorAll('li strong')).map(el => el.textContent)).toEqual([shown, '6,500']);
  expect(panel.textContent).toContain(`${unit} where marked. Other amounts have no recorded currency.`);
  // Another ad, no ad, two proofs, two quotes in the name of one ad, or a headline in another unit.
  for (const reports of [[{ ...first, ...stated, unit_event_id: car }, earlier], [{ ...first, unit }, earlier],
    [{ ...first, ...stated, unit: 'US$' }, earlier], [{ ...first, ...stated, unit_observation_id: car }, earlier],
    [{ ...first, ...stated }, { ...earlier, ...stated }], [first, { ...earlier, ...stated }]]) {
    head.header_form = { ...form, reports };
    expect(classifiedAsk(fixture.read, subject)).toBeNull();
  }
  head.header_form = { ...form, reports: [{ ...first, ...stated }, earlier] };
  head.price!.unit = 'GBP';
  expect(classifiedAsk(fixture.read, subject)).toBeNull();
});

it('rejects a different subject, stale price, borrowed date, wrong report or ambiguous removal', () => {
  const { car, head, form } = classifiedFixture(true);
  const subject = { id: car, listing_url: form.url.replace('www.', '') };
  for (const change of [{ vehicle_id: 'other' }, { post_id: 'text' }, { url: form.url.toLowerCase() },
    { http_status: 503 }, { status: 'seen' }, { checked_at: 'invalid' }, { checked_at: '2028-01-02T18:00:00Z' },
    { checked_at: form.reports[0].observed_at }, { reports: [form.reports[0], form.reports[0]] },
    { reports: [{ ...form.reports[0], amount: 3999 }] }, { reports: [form.reports[1]] }]) {
    head.header_form = { ...form, ...change };
    expect(classifiedAsk(fixture.read, subject)).toBeNull();
  }
  head.header_form = form;
  expect(classifiedAsk(fixture.read, { ...subject, listing_url: form.url.toLowerCase() })).toBeNull();
  expect(classifiedAsk(fixture.read, subject)?.removed).toBe(true);
});

it.each(['seen', 'unseen', 'ended'] as const)('says what became of the ad behind the asking price (%s)', async status => {
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88111', url = 'https://www.facebook.com/marketplace/item/1235567922480417';
  const past = status !== 'seen', checked_at = '2026-09-12T19:00:00.123456+00:00';
  priceSource(car, url);
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead') throw Error('missing fixture');
  head.priceLabel = past ? 'Last ask' : 'Asking';
  head.price = { value: 4900, unit: 'USD', observed_at: status === 'ended' ? null : checked_at, trust: 0.5,
    source: { kind: 'listing', method: 'ask', url, label: 'FACEBOOK MARKETPLACE' },
    qualification: past ? { role: 'Last observed ask', limitation: 'The ad has not been seen since. Sale outcome unknown.' } : null };
  const form = { kind: 'classified_ask', method: 'ad_ask_v1', vehicle_id: car, event_id: 'a0b14222-7d82-4a46-9eb3-4629c8b88114',
    site: 'facebook_marketplace', url, checked_at, status };
  head.header_form = form;
  expect(adAsk(fixture.read, { id: car })).toEqual({ state: status, site: 'facebook_marketplace', url, checked: checked_at, amount: 4900, sold: null });
  expect(classifiedAsk(fixture.read, { id: car, listing_url: url })).toBeNull();

  await render();
  expect(host.querySelector('.vp-header-sticky')?.textContent).toContain((past ? 'Last ask' : 'Asking') + '$4,900');
  const button = host.querySelector<HTMLButtonElement>('.vp-profile-activity')!;
  expect(button.textContent).toContain(status === 'ended' ? 'Ad gone by Sep 12' : 'Ad seen · Sep 12');
  await act(async () => button.click());
  const ad = document.body.querySelector('.vp-ask-history')!;
  expect(ad.querySelector('strong')?.textContent).toBe('Facebook Marketplace');
  expect(ad.querySelector('a')?.href).toBe(url);
  expect(ad.querySelector('time')?.getAttribute('dateTime')).toBe(checked_at);
  expect(ad.textContent?.includes('Sale outcome unknown')).toBe(past);
  await act(async () => button.click());
  await openPrice();
  expect(document.body.textContent?.includes('The ad has not been seen since.')).toBe(past);

  // The rest of the page calls it the same: a last ask is no current price.
  const fact = { vehicle_id: car, price_kind: 'ask', price_amount: 4900, platform: 'facebook_marketplace' } as PriceFacts;
  expect(priceKindLabel(priceForProfile(fact, fixture.read))).toBe(past ? 'Last ask' : 'Asking');
  expect(priceForProfile({ ...fact, price_amount: 5000 }, fixture.read)?.ask_past).toBeUndefined();
  expect(priceForProfile({ ...fact, price_kind: 'sold' }, fixture.read)?.ask_past).toBeUndefined();
  // The header's word holds without an ad to name, and for its own car only.
  head.header_form = null;
  expect(priceKindLabel(priceForProfile(fact, fixture.read))).toBe(past ? 'Last ask' : 'Asking');
  expect(priceForProfile({ ...fact, vehicle_id: 'a0b14222-7d82-4a46-9eb3-4629c8b88199' }, fixture.read)?.ask_past).toBeUndefined();

  // Another car, another rule, a state we do not know or that the label contradicts, a day still ahead, two headers: nothing is said.
  expect(adAsk(fixture.read, { id: 'a0b14222-7d82-4a46-9eb3-4629c8b88199' })).toBeNull();
  for (const change of [{ vehicle_id: 'other' }, { method: 'other' }, { event_id: 'x' }, { status: 'sold' }, { status: past ? 'seen' : 'ended' },
    { checked_at: 'invalid' }, { checked_at: '2028-01-02T18:00:00Z' }, { site: null }]) {
    head.header_form = { ...form, ...change };
    expect(adAsk(fixture.read, { id: car })).toBeNull();
  }
  head.header_form = { ...form, url: 'javascript:alert(1)' };
  expect(adAsk(fixture.read, { id: car })?.url).toBeNull();
  head.header_form = form;
  fixture.read!.sections.push(head);
  expect(adAsk(fixture.read, { id: car })).toBeNull();
});

it('says how fast an ad was marked sold, once, and states no price for the sale', async () => {
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88111', url = 'https://www.facebook.com/marketplace/item/1235567922480417';
  const listed_at = '2026-09-10T21:20:00+00:00', by = '2026-09-12T19:00:00.123456+00:00';
  priceSource(car, url);
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead') throw Error('missing fixture');
  head.priceLabel = 'Last ask · marked sold';
  const limitation = 'The seller marked it sold within 46 hours of listing it. What it sold for is not stated.';
  head.price = { value: 4900, unit: 'USD', observed_at: listed_at, trust: 0.5, source: { kind: 'listing', method: 'ask', url, label: 'FACEBOOK MARKETPLACE' },
    qualification: { role: 'Last observed ask', limitation } };
  const form = { kind: 'classified_ask', method: 'ad_ask_v1', vehicle_id: car, event_id: 'a0b14222-7d82-4a46-9eb3-4629c8b88114',
    site: 'facebook_marketplace', url, checked_at: by, status: 'ended', sold: { by, listed_at, within: '46 hours' } };
  head.header_form = form;
  expect(adAsk(fixture.read, { id: car })?.sold).toEqual({ by, listed: listed_at, within: '46 hours' });

  await render();
  expect(host.querySelector('.vp-header-sticky')?.textContent).toContain('Last ask · marked sold$4,900');
  const button = host.querySelector<HTMLButtonElement>('.vp-profile-activity')!;
  expect(button.textContent).toBe('● Ad gone within 46 hours of listing');
  expect(host.textContent?.match(/marked sold/gi)).toHaveLength(1);
  await act(async () => button.click());
  const ad = document.body.querySelector('.vp-ask-history')!;
  expect(ad.textContent).toMatch(/^Facebook MarketplaceThe seller marked it sold within 46 hours of listing it\. Listed Sep 10, 2026.* Seen as sold Sep 12, 2026.*What it sold for is not stated\./);
  expect([...ad.querySelectorAll('time')].map(time => time.getAttribute('dateTime'))).toEqual([listed_at, by]);
  await act(async () => button.click());
  await openPrice();
  expect(document.body.textContent).toContain(limitation);
  expect(document.body.textContent).not.toContain('Sale outcome unknown');

  // Without the time it was listed the day has to do, and an answer that is not the reader's says nothing of a sale.
  const said = (sold: unknown, status = 'ended') => { head.header_form = { ...form, status, sold }; return adAsk(fixture.read, { id: car })?.sold ?? null; };
  expect(said({ by })).toEqual({ by, listed: null, within: null });
  expect(said({ by, listed_at: by, within: 'a while' })).toEqual({ by, listed: null, within: null });
  for (const sold of [null, true, {}, { by: 'yesterday' }, { by: '2028-01-02T18:00:00Z' }]) expect(said(sold)).toBeNull();
  expect(said(form.sold, 'unseen')).toBeNull();
  said({ by });
  await render();
  expect(host.querySelector('.vp-profile-activity')!.textContent).toBe(`● Ad gone by Sep 12${new Date().getFullYear() === 2026 ? '' : ', 2026'}`);
});

const auction = (source_url = 'https://bringatrailer.com/listing/x', extra = {}) => ({ vehicle_id: 'v-1', source_url,
  lot_number: 'EXACT-LOT', auction_end_date: '2025-02-03T04:05:06Z', broadcast_video_url: 'https://www.youtube.com/watch?v=exact_video',
  broadcast_timestamp_start: 125, broadcast_timestamp_end: 180, ...extra });

it.each([true, false])('keeps a C&B result separate from the other dated prices (sold %s)', async sold => {
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  const url = 'https://carsandbids.com/auctions/3BCdEFgH/1966-example';
  const prior = 'https://carsandbids.com/auctions/2xCdEFgH/1966-example';
  const current = 'https://www.ebay.com/itm/999999999997';
  const first = 'https://www.ebay.com/itm/999999999996';
  const at = '2026-09-22T01:14:00+00:00';
  priceSource(car, url);
  fixture.vehicle.listing_url = sold ? prior : first.replace('www.', '');
  fixture.publicViewer = true;
  fixture.mobile = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a price');
  const reported = sold ? 'sold' : 'reserve_not_met';
  const state = { key: 'auction_state', origin: 'carsandbids_snapshot', status: 'source_reported',
    value: { reported, result_kind: reported, at, on: '2026-09-21', amount: 24000, currency: 'USD' },
    action: { kind: 'source_listing', url } };
  const entry = (link: string, amount: number, on: string, appearance_id: string) => ({
    key: sold ? 'earlier_bid' : 'observed_ask', origin: sold ? 'cars_and_bids' : 'ebay_motors', status: 'source_reported',
    appearance_id, action: { kind: 'source_listing', url: link },
    value: { reported: sold ? 'reserve_not_met' : 'buy_it_now', at: on + 'T20:00:00Z', on, amount, currency: 'USD' },
  });
  const a = entry(sold ? prior : first, sold ? 16500 : 38000, '2026-07-14', '12341234-0000-4000-8000-000000000001');
  const b = entry(current, 34000, '2026-10-12', '12341234-0000-4000-8000-000000000002');
  const form = {
    version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only',
    appearance_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88112',
    evidence: { source_url: url, source_listing_id: '3BCdEFgH', vehicle_id: car,
      observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88113', auction_event_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88114',
      source_checked_at: '2026-10-12T23:11:03.234Z' },
    items: sold ? [state, a] : [state, b, a],
  };
  head.header_form = form;
  head.priceLabel = sold ? 'Last recorded sale' : 'High bid';
  head.price.source = { kind: 'listing', method: sold ? 'sold' : 'bid', url, label: 'Cars & Bids' };
  head.price.observed_at = at;
  await render();
  expect(host.querySelector('.vp-header-result a')?.getAttribute('href')).toBe(url);
  expect(host.textContent).toContain((sold ? 'Sold' : 'Reserve not met') + ' · Sep 21, 2026');
  const trigger = host.querySelector<HTMLButtonElement>('.vp-header-result button')!;
  expect(trigger.textContent).toBe(sold ? 'Earlier bid' : '2 eBay asks');
  await act(async () => trigger.click());
  const links = Array.from(document.body.querySelectorAll('.vp-header-history'));
  expect(links.map(l => l.getAttribute('href'))).toEqual(sold ? [prior] : [current, first]);
  expect(links[0].textContent).toContain(sold ? 'High bid $16,500' : 'Asked $34,000');
  expect(links[0].textContent).toContain(sold ? 'Jul 14, 2026' : 'Oct 12, 2026');
  await act(async () => trigger.click());
  await openPrice();
  expect(document.body.textContent).toContain('Cars & Bids · ' + (sold ? 'Sold' : 'Reserve not met') + ' · USD');
  expect(document.body.textContent).not.toContain('Watch sale moment');
  await openPrice();
  if (!sold) {
    head.header_form = { ...form, items: [state, a] };
    await render();
    expect(host.querySelector('.vp-header-result button')?.textContent).toBe('1 eBay ask');
  }
  for (const change of [
    { ...form, evidence: { ...form.evidence, source_checked_at: '2031-02-04T11:19:00Z' } },
    { ...form, evidence: { ...form.evidence, vehicle_id: form.appearance_id } },
    { ...form, items: [state, a, a] }, { ...form, items: [state, a, b] },
    { ...form, items: [state, { ...a, action: { ...a.action, url: 'https://example.test/other' } }] },
    { ...form, items: [state, { ...a, value: { ...a.value, on: '2025-01-03' } }] },
    { ...form, items: [state, { ...a, value: { ...a.value, amount: -3200 } }] },
    { ...form, items: [{ ...state, value: { ...state.value, amount: 23 } }, a] },
    { ...form, items: [{ ...state, value: { ...state.value, on: '2026-09-22' } }, a] },
  ]) {
    head.header_form = change;
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
  head.header_form = form;
  fixture.pulse = { platform: 'bat', listing_url: 'https://bringatrailer.com/listing/other', listing_status: 'active', event_type: 'auction', current_bid: 19000 };
  await render();
  expect(host.querySelector('.vp-header-result')).toBeNull();
  expect(host.querySelector('[data-live-bid]')?.getAttribute('data-live-bid')).toBe('19000');
});

it('shows the high bid and later acceptance on the same BaT listing as one sale', async () => {
  const url = 'https://bringatrailer.com/listing/1966-example-77';
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  const at = '2026-09-22T01:14:02+00:00';
  priceSource(car, url);
  fixture.vehicle.listing_url = url;
  fixture.publicViewer = true;
  fixture.mobile = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a price');
  const evidence = { binding: 'bat_after_reserve_v1', vehicle_id: car, source_url: url, source_listing_id: '112230',
    observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88113', auction_event_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88114',
    comment_id: '771111', ended_at: '2026-09-21T19:14:00+00:00', source_checked_at: '2026-09-22T08:10:00.500Z',
    page_observation_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88117', page_observed_at: '2026-09-22T08:10:03Z' };
  const miss = { amount: 23000, currency: 'USD', reported: 'reserve_not_met', at: '2026-09-21T19:14:02+00:00',
    observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88116', comment_id: '770000',
    source_checked_at: '2026-09-21T19:14:04Z' };
  const form = {
    version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only', reserve_result: miss,
    appearance_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88112', evidence,
    items: [{ key: 'auction_state', origin: 'bat_public_live_v1', status: 'source_reported',
      value: { reported: 'sold', result_kind: 'reported_sale', on: '2026-09-21', at, amount: 24000, currency: 'USD' },
      action: { kind: 'source_listing', url } }],
  };
  head.priceLabel = 'Last recorded sale';
  head.price.source = { kind: 'listing', method: 'sold', url, label: 'Bring a Trailer' };
  head.price.observed_at = at;
  head.price.unit = 'USD';
  head.header_form = form;
  await render();
  expect(host.querySelector('.vp-header-result a')?.getAttribute('href')).toBe(url);
  expect(host.textContent).toContain('BaT · Sep 21, 2026');
  const button = host.querySelector<HTMLButtonElement>('.vp-header-result button')!;
  expect(button.textContent).toBe('Sold after auction');
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.getAttribute('aria-label')).toContain('Sold $24,000');
  await act(async () => button.click());
  const links = Array.from(document.body.querySelectorAll('.vp-header-history'));
  expect(links.map(a => a.getAttribute('href'))).toEqual([url + '/#comment-770000',url + '/#comment-771111']);
  expect(links[0].textContent).toContain('Reserve not met');
  expect(links[0].textContent).toContain('$23,000');
  expect(links[1].textContent).toContain('Sale reported');
  expect(links[1].textContent).toContain('$24,000');
  expect(document.body.textContent).toContain('Pacific time');
  expect(document.body.textContent).toContain('12:14:02 PM');
  expect(document.body.textContent).toContain('6:14:02 PM');
  await act(async () => button.click());
  for (const change of [{ comment_id: '1#other' }, { comment_id: evidence.comment_id }, { currency: 'EUR' },
    { reported: 'sold' }, { amount: 24000 }, { amount: -1 }, { at }, { observation_id: evidence.observation_id },
    { observation_id: evidence.page_observation_id }, { source_checked_at: at }]) {
    head.header_form = { ...form, reserve_result: { ...miss, ...change } };
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
  for (const change of [{ comment_id: '123/other' }, { binding: 'bat_direct_terminal_v1' }, { tracker_id: car },
    { page_observation_id: evidence.observation_id }, { page_observed_at: at }, { ended_at: at },
    { page_observed_at: '2037-01-03T19:14:00Z' }]) {
    head.header_form = { ...form, evidence: { ...evidence, ...change } };
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
});

it.each([
  ['reserve_not_met', 'EUR', '€24,000', 'Reserve not met'],
  ['sold', 'GBP', '£24,000', 'Sold'],
  ['reserve_not_met', 'USD', '$24,000', 'Reserve not met'],
])('shows the direct close and the cited %s amount in %s even with stale live state', async (reported, currency, text, state) => {
  const url = 'https://bringatrailer.com/listing/1966-example-77';
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  const at = '2026-09-22T01:14:02+00:00';
  priceSource(car, url);
  fixture.vehicle.listing_url = url;
  fixture.publicViewer = true;
  fixture.mobile = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a price');
  const sold = reported === 'sold';
  const native = { reported, result_kind: sold ? 'reported_sale' : 'reported_unsuccessful',
    on: '2026-09-21', at, amount: 24000, currency };
  const evidence = { binding: 'bat_direct_terminal_v1', vehicle_id: car, source_url: url, source_listing_id: '112230',
    observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88113', auction_event_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88114',
    source_checked_at: '2026-09-22T01:14:03.234Z', ended_at: '2026-09-22T01:14:00+00:00' };
  const form = {
    version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only',
    appearance_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88112', evidence,
    items: [{ key: 'auction_state', origin: 'bat_public_live_v1', status: 'source_reported',
      value: native, action: { kind: 'source_listing', url } }],
  };
  head.header_form = form;
  head.priceLabel = sold ? 'Last recorded sale' : 'High bid';
  head.price.source = { kind: 'listing', method: sold ? 'sold' : 'bid', url, label: 'Bring a Trailer' };
  head.price.observed_at = at;
  head.price.unit = currency;
  fixture.pulse = { platform: 'bat', listing_url: url + '/', listing_status: 'active', event_type: 'auction', current_bid: 23900 };
  await render();
  expect(host.querySelector('[data-live-bid]')).toBeNull();
  expect(host.querySelectorAll('.vp-header-result a')).toHaveLength(1);
  expect(host.querySelector('.vp-header-result a')?.getAttribute('href')).toBe(url);
  expect(host.textContent).toContain(state + ' · Sep 21, 2026');
  expect(host.textContent).toContain(text);
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.getAttribute('aria-label')).toContain(text);
  await openPrice();
  expect(document.body.textContent).toContain(state + ' · ' + currency);
  expect(document.body.querySelector('a.k-claim__link')?.getAttribute('href')).toBe(url);
  await openPrice();
  for (const invalid of [{ binding: 'other' }, { tracker_id: car }, { vehicle_id: 'other' },
    { ended_at: at.replace('01:14', '01:15') }, { ended_at: at.replace('01:14', '01:12') },
    { source_url: url + '-9' }]) {
    head.header_form = { ...form, evidence: { ...evidence, ...invalid } };
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
  head.header_form = form;
  native.currency = 'CAD';
  await render();
  expect(host.querySelector('.vp-header-result')).toBeNull();
});

it.each([
  ['EUR', '€24,000', true, false, false], ['GBP', '£24,000', false, false, false],
  ['USD', '$24,000', true, true, true], ['USD', '$24,000', false, true, false],
  ['EUR', '€24,000', true, true, false],
] as const)('shows the relisted result in %s with the original close announcement', async (currency, text, isTracker, timed, sale) => {
  const url = 'https://bringatrailer.com/listing/1966-example-77';
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  const tracker = 'b0b14222-7d82-4a46-9eb3-4629c8b88111';
  const at = '2026-09-22T01:14:00+00:00';
  priceSource(isTracker ? tracker : car, url);
  fixture.vehicle.listing_url = isTracker ? url : url + '-earlier';
  fixture.publicViewer = true;
  fixture.mobile = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a price');
  const outcome = sale ? 'sold' : 'reserve_not_met';
  const native = { reported: outcome, result_kind: outcome, on: '2026-09-21', at, amount: 24000, currency };
  const evidence = { binding: timed ? 'bat_relisted_comment_v1' : 'bat_relisted_native_bid_v1',
    ended_at: timed ? '2026-09-22T01:13:59Z' : undefined, comment_id: '989994', source_url: url, source_listing_id: '112230',
    vehicle_id: car, tracker_id: tracker, observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88113',
    auction_event_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88114', source_checked_at: '2026-09-22T01:14:03.234Z' };
  const form = {
    version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only', evidence,
    appearance_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88112',
    items: [{ key: 'auction_state', origin: 'bat_public_live_v1', status: 'source_reported',
      value: native, action: { kind: 'source_listing', url } }],
  };
  head.priceLabel = sale ? 'Last recorded sale' : 'High bid';
  head.price.source = { kind: 'listing', method: sale ? 'sold' : 'bid', url, label: 'Bring a Trailer' };
  head.price.observed_at = at;
  head.price.unit = currency;
  head.header_form = form;
  fixture.pulse = { platform: 'bat', listing_url: url + '/', listing_status: 'active', event_type: 'auction', current_bid: 23900 };
  await render();
  expect(host.querySelector('[data-live-bid]')).toBeNull();
  const state = sale ? 'Sold' : 'Reserve not met';
  expect(host.textContent).toContain(state + ' · Sep 21, 2026');
  if (currency !== 'USD') expect(host.textContent).not.toContain('$24,000');
  expect(host.textContent?.includes('Vehicle history')).toBe(isTracker);
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.getAttribute('aria-label')).toContain((sale ? 'Sold ' : 'High bid ') + text);
  await openPrice();
  expect(document.body.textContent).toContain(state + ' · ' + currency);
  if (timed) {
    expect(document.body.textContent).toContain('Final deadline · 6:13:59 PM PT');
    expect(document.body.textContent).toContain('Result posted · 6:14:00 PM PT');
  }
  const links = Array.from(document.body.querySelectorAll('a.k-claim__link'), a => a.getAttribute('href'));
  expect(links).toEqual([url, url + '/#comment-989994']);
  await openPrice();
  for (const patch of [{ binding: undefined }, { tracker_id: undefined }, { tracker_id: car }, { comment_id: undefined },
    { comment_id: '9?other' }, { comment_id: '9'.repeat(20) }, { binding: 'bat_direct_terminal_v1' }]) {
    head.header_form = { ...form, evidence: { ...evidence, ...patch } };
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
  if (timed) {
    for (const ended_at of [undefined, 'not-a-date', '2026-09-22T01:14:01Z',
      '2026-09-22T01:13:00Z', '2026-09-22T01:13:59.5Z', '2026-09-22T01:13:59.0001Z']) {
      head.header_form = { ...form, evidence: { ...evidence, ended_at } };
      await render();
      expect(host.querySelector('.vp-header-result')).toBeNull();
    }
  }
  head.header_form = form;
  for (const other of timed ? ['CAD'] : ['USD', 'CAD']) {
    head.header_form = { ...form, items: [{ ...form.items[0], value: { ...native, currency: other } }] };
    head.price.unit = other;
    await render();
    expect(host.querySelector('.vp-header-result')).toBeNull();
  }
  head.price.unit = currency === 'USD' ? 'EUR' : currency;
  if (currency === 'USD') native.currency = 'EUR';
  native.reported = native.result_kind = 'sold';
  head.header_form = form;
  head.price.source.method = 'sold';
  head.priceLabel = 'Last recorded sale';
  await render();
  expect(host.querySelector('.vp-header-result')).toBeNull();
});

it('shows only the cited closing price on the tracker, keeps an unrelated live lot and rejects a conflicting result', async () => {
  const url = 'https://bringatrailer.com/listing/1966-example-77';
  const car = 'a0b14222-7d82-4a46-9eb3-4629c8b88110';
  const tracker = 'b0b14222-7d82-4a46-9eb3-4629c8b88111';
  const at = '2026-09-22T01:14:00+00:00';
  priceSource(tracker, url);
  fixture.vehicle.listing_url = url;
  fixture.publicViewer = true;
  fixture.mobile = true;
  const head = fixture.read!.sections[0];
  if (head.kind !== 'masthead' || !head.price) throw new Error('test needs a price');
  const native = { reported: 'reserve_not_met', result_kind: 'reserve_not_met', on: '2026-09-21', at, amount: 24000, currency: 'USD' };
  const action = { kind: 'source_listing', url };
  const form = {
    version: 'auction_header_v1', form: 'auction_result_context', price_scope: 'appearance_only',
    appearance_id: 'c0b14222-7d82-4a46-9eb3-4629c8b88112',
    evidence: { source_url: url, source_listing_id: '112230', vehicle_id: car, tracker_id: tracker,
      observation_id: 'e0b14222-7d82-4a46-9eb3-4629c8b88113', auction_event_id: 'd0b14222-7d82-4a46-9eb3-4629c8b88114',
      source_checked_at: '2026-09-22T01:14:03.234Z' },
    items: [{ key: 'auction_state', origin: 'bat_public_live_v1', status: 'source_reported', value: native, action }],
  };
  head.header_form = form;
  head.priceLabel = 'High bid';
  head.price.source = { kind: 'listing', method: 'bid', url, label: 'Bring a Trailer' };
  head.price.observed_at = at;
  fixture.pulse = { platform: 'bat', listing_url: url + '/', listing_status: 'active', event_type: 'auction', current_bid: 23900 };
  const time = vi.spyOn(Date, 'now').mockReturnValue(Date.parse('2026-09-22T02:14:00Z'));
  try { await render(); } finally { time.mockRestore(); }
  expect(host.querySelector('[data-live-bid]')).toBeNull();
  expect(host.querySelector('.vp-header-result a')?.getAttribute('href')).toBe(url);
  expect(host.querySelector('.vp-header-result a:last-child')?.getAttribute('href')).toBe('/vehicle/' + car);
  expect(host.textContent).toContain('Reserve not met · Sep 21, 2026');
  const activity = host.querySelector<HTMLButtonElement>('.vp-profile-activity')!;
  expect(activity.textContent).toContain('Closed');
  await act(async () => activity.click());
  expect(document.body.textContent).toContain('Reserve not met · Bring a Trailer');
  expect(document.body.querySelector('.vp-financial-panel time')?.textContent).toBe('2026-09-21');
  expect(document.body.querySelector('.vp-financial-panel a')?.getAttribute('href')).toBe(url);
  await act(async () => activity.click());
  expect(host.textContent).toContain('$24,000');
  await openPrice();
  expect(document.body.textContent).toContain('Bid date');
  expect(document.body.textContent).toContain('Reserve not met · USD');
  expect(document.body.querySelector('a.k-claim__link')?.getAttribute('href')).toBe(url);
  await openPrice();

  native.reported = native.result_kind = 'sold';
  head.price.source.method = 'sold';
  head.priceLabel = 'Last recorded sale';
  await render();
  expect(host.textContent).toContain('Sold · Sep 21, 2026');
  expect(host.textContent).not.toContain('Reserve not met');
  const baseline = structuredClone(fixture.read!);
  const fallback = async () => {
    await render();
    expect(host.querySelector('[data-live-bid]')?.getAttribute('data-live-bid')).toBe('23900');
    expect(host.querySelector('.vp-profile-activity')?.textContent).not.toContain('Closed');
    expect(host.querySelector('.vp-header-result')).toBeNull();
    expect(host.textContent).not.toContain('$24,000');
  };
  fixture.pulse.listing_url = url + '-88';
  await fallback();
  fixture.pulse.listing_url = url;
  fixture.vehicle.listing_url = url + '?later=1';
  await fallback();
  fixture.vehicle.listing_url = url;
  for (const change of [
    { ...form, items: [...form.items, ...form.items] },
    { ...form, price_scope: 'withheld' },
    { ...form, evidence: { ...form.evidence, tracker_id: car } },
    { ...form, evidence: { ...form.evidence, source_checked_at: '2035-09-11T00:00:00Z' } },
    { ...form, evidence: { ...form.evidence, source_url: url + '-2' } },
    { ...form, prior_sale: { value: 10000 } },
    ...[{ amount: 23999 }, { currency: 'CAD' }, { on: '2026-09-22' }, { result_kind: 'bid' }].map(patch =>
      ({ ...form, items: [{ ...form.items[0], value: { ...native, ...patch } }] })),
    { ...form, items: [{ ...form.items[0], action: { ...action, url: 'https://example.test/other' } }] },
  ]) {
    head.header_form = change;
    await fallback();
  }
  fixture.read = { ...baseline, sections: [baseline.sections[0], ...baseline.sections] };
  await fallback();
  fixture.read = { ...baseline, vehicle_id: car };
  await fallback();
  fixture.vehicle.id = car;
  fixture.pulse = null;
  await render();
  expect(host.querySelector('.vp-header-result a')?.getAttribute('href')).toBe(url);
  expect(host.textContent).not.toContain('Vehicle history');
});

it('says a private sale in words alone, and only when there is no price', async () => {
  const set = async (label: string | null, keep = false) => {
    const read = mustangRead();
    const masthead = read.sections[0];
    if (masthead.kind !== 'masthead') throw new Error('test needs a masthead');
    if (!keep) masthead.price = null;
    masthead.priceLabel = label;
    fixture.read = read;
    await render();
  };
  fixture.publicViewer = true;
  await set('Sold privately');
  expect(host.querySelector('.vp-header-listing')?.textContent).toBe('Sold privately');
  expect(host.querySelector('.k-masthead__result button.k-claim__value')).toBeNull();
  await set(null);
  expect(host.querySelector('.vp-header-listing')).toBeNull();
  await set('Last recorded sale', true);
  expect(host.textContent).not.toContain('Sold privately');
});

it('links a canceled appearance without inferring an amount or using a second header', async () => {
  const url = 'https://carsandbids.com/auctions/3xYp1AxQ/1966-example-coupe';
  const evidence = { source_url: url, source_listing_id: '3xYp1AxQ', source_checked_at: '2026-03-01T04:12:07Z',
    observation_id: '12341234-0000-4000-8000-000000000001' };
  const state = { key: 'auction_state', origin: 'vehicle_events.event_status', status: 'source_reported',
    value: { reported: 'cancelled', result_kind: 'cancelled' }, action: { kind: 'source_listing', url } };
  const form = { version: 'auction_header_v1', form: 'auction_result_context',
    appearance_id: '12341234-0000-4000-8000-000000000002', price_scope: 'withheld', evidence, items: [state] };
  const set = async (item: unknown, withPrice = false) => {
    const read = mustangRead();
    const masthead = read.sections[0];
    if (masthead.kind !== 'masthead') throw new Error('test needs a masthead');
    if (!withPrice) { masthead.price = null; masthead.priceLabel = null; }
    masthead.header_form = item;
    fixture.read = read;
    await render();
  };
  fixture.vehicle.listing_url = url;
  fixture.publicViewer = true;
  fixture.mobile = true;
  await set(form);
  expect(host.querySelectorAll('h1')).toHaveLength(1);
  expect(host.querySelector<HTMLAnchorElement>('.vp-header-listing a')?.href).toBe(url);
  expect(host.textContent).toContain('Auction canceled');
  expect(host.querySelector('.k-masthead__result button.k-claim__value')).toBeNull();

  for (const change of [null, {}, { ...form, form: 'appearance_selection' }, { ...form, items: [state, state] },
    { ...form, items: [{ ...state, value: { reported: 'ended', result_kind: 'cancelled' } }] },
    { ...form, items: [{ ...state, action: { kind: 'source_listing', url: url + '2' } }] },
    { ...form, evidence: { ...evidence, source_listing_id: 'OTHER' } },
    { ...form, evidence: { ...evidence, source_checked_at: 'malformed' } }]) {
    await set(change);
    expect(host.textContent).not.toContain('Auction canceled');
  }
  await set(form, true);
  expect(host.textContent).not.toContain('Auction canceled');
  fixture.vehicle.listing_url = url + '2';
  await set(form);
  expect(host.textContent).not.toContain('Auction canceled');
});

it('says where the car is listed and what the listing waits on, only when the read carries it', async () => {
  await renderLoaded();
  expect(host.querySelector('.vp-header-listing')).toBeNull();
  const read = mustangRead();
  const masthead = read.sections[0];
  if (masthead.kind === 'masthead') masthead.listing = { platform: 'bat', status: 'submitted', stage: 'draft_pending_approval', stage_since: '2026-11-03T21:44:33+00:00',
    submitted_at: '2026-10-29T15:00:03+00:00', url: 'https://bringatrailer.com/listing/1973-pontiac-firebird-26/', visibility: 'tied' };
  fixture.read = read;
  await renderLoaded();
  const line = host.querySelector('.vp-header-listing');
  expect(line?.getAttribute('aria-label')).toBe("Bring a Trailer: draft pending the seller's approval since Nov 3, 2026");
  expect(line?.textContent?.trim()).toBe('Pending');
  expect(line?.querySelector('img')?.getAttribute('src')).toBe('/source-logos/bat.png');
  expect(line?.querySelector('a')).toBeNull();
  await act(async () => (line?.querySelector('button') as HTMLButtonElement).click());
  const panel = document.body.querySelector('[aria-label="Listing"][role="group"]');
  expect(panel?.textContent).toContain("Seller's approval of the draft");
  expect(panel?.textContent).toContain('Nov 3, 2026');
  expect(document.body.querySelector('a[href="https://bringatrailer.com/listing/1973-pontiac-firebird-26/"]')?.textContent).toContain('Open on Bring a Trailer');
  if (masthead.kind === 'masthead') masthead.listing = { platform: 'bat', status: 'active', activated_at: '2026-11-10T16:00:00+00:00', url: 'https://bringatrailer.com/listing/x', visibility: 'public' };
  fixture.read = { ...read };
  await renderLoaded();
  expect(host.querySelector('.vp-header-listing')?.getAttribute('aria-label')).toBe('Live on Bring a Trailer since Nov 10, 2026');
  expect(host.querySelector('.vp-header-listing')?.textContent?.trim()).toBe('Live');
});

it.each([
  { unit: 'USD', value: 3499.99, shown: '$3,499.99' },
  { unit: 'USD', value: 3499.5, shown: '$3,499.50' },
  { unit: 'USD', value: 3500, shown: '$3,500' },
  { unit: '', value: 3499.99, shown: '3,499.99' },
])('carries a listing ask through to the profile as $shown', async ({ unit, value, shown }) => {
  const header = fixture.read!.sections[0];
  if (header.kind !== 'masthead' || !header.price) throw new Error('Missing fixture price');
  const url = 'https://www.ebay.com/itm/123456789012';
  header.price = { ...header.price, value, unit, source: { kind: 'listing', label: 'EBAY', url, method: 'ask' } };
  header.priceLabel = unit ? 'Asking' : 'Asking · currency unrecorded';
  fixture.publicViewer = true;
  await renderLoaded();
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.textContent).toBe(shown);
  openPrice();
  expect(document.body.querySelector('a.k-claim__link')?.getAttribute('href')).toBe(url);
  expect(document.body.querySelector('.k-claim__play-btn')).toBeNull();
});

it('retains exact lot enrichment without changing the price owner or its source observation clock', async () => {
  fixture.auctionRows = [auction()];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('Lot EXACT-LOT');
  expect(document.body.textContent).toContain('Sep 21, 2026');
  expect(document.body.querySelector('a.k-claim__link')?.getAttribute('href')).toBe('https://bringatrailer.com/listing/x');
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.textContent).toBe('$24,000');
});

it.each(['vehicle', 'lot'])('withholds prior lot provenance while a changed %s read is pending or fails', async transition => {
  fixture.auctionRows = [auction()]; await renderLoaded();
  priceSource(transition === 'vehicle' ? 'v-2' : 'v-1', 'https://bringatrailer.com/listing/new-lot');
  let resolve!: (value: any) => void;
  const pending = new Promise(done => { resolve = done; }); fixture.request.mockReturnValue(pending);
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).not.toContain('Feb 3, 2025');
  expect(document.body.textContent).toContain('unknown date');
  await act(async () => resolve({ data: null, error: { message: 'PRIVATE ENRICHMENT ERROR' } }));
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).not.toContain('PRIVATE ENRICHMENT ERROR');
});

it('does not link an unaddressed row or arbitrary first event to an unrecorded headline source', async () => {
  priceSource('v-1', null); fixture.auctionRows = [auction('https://bringatrailer.com/listing/other')];
  await renderLoaded(); openPrice();
  expect(document.body.querySelector('a.k-claim__link')).toBeNull();
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).toContain('unknown date');
});

it('does not use source-less rows as a fallback for a different recorded lot', async () => {
  priceSource('v-1', 'https://bringatrailer.com/listing/x');
  fixture.auctionRows = [auction(undefined, { source_url: null, lot_number: 'UNADDRESSED-LOT' })];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('UNADDRESSED-LOT');
  expect(document.body.textContent).toContain('unknown date');
});

it('does not borrow vehicle, pulse or inline provenance from another headline episode', async () => {
  priceSource('v-1', 'https://bringatrailer.com/listing/x');
  fixture.vehicle = { ...fixture.vehicle, listing_url: 'https://mecum.com/lots/123', lot_number: 'VEHICLE-OTHER-LOT', sale_date: '2024-01-01',
    provenance_metadata: { mec_lot_number: 'INLINE-OTHER-LOT', mec_auction_name: 'Unrelated auction' } };
  fixture.pulse = { listing_url: 'https://mecum.com/lots/456', lot_number: 'PULSE-OTHER-LOT', listing_status: 'sold', event_type: 'auction', platform: 'mecum' };
  await renderLoaded(); openPrice();
  for (const unsupported of ['VEHICLE-OTHER-LOT', 'INLINE-OTHER-LOT', 'PULSE-OTHER-LOT', 'Unrelated auction', 'Jan 1, 2024']) expect(document.body.textContent).not.toContain(unsupported);
  expect(document.body.textContent).toContain('unknown date');
});

it('keeps a matching event ingest clock and opaque listing identity out of the price claim', async () => {
  priceSource('v-1', 'https://bringatrailer.com/listing/x');
  fixture.eventRows = [{ vehicle_id: 'v-1', source_url: 'https://bringatrailer.com/listing/x', source_listing_id: 'bat:listing:opaque-key',
    extracted_at: '2025-02-03T04:05:06Z', metadata: { auction_name: 'Exact event context' } }];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('bat:listing:opaque-key');
  expect(document.body.textContent).not.toContain('Feb 3, 2025');
  expect(document.body.textContent).toContain('Exact event context');
  expect(document.body.textContent).toContain('unknown date');
});

it('does not use another vehicle URL when the price owner has no source URL', async () => {
  priceSource('v-1', null); fixture.vehicle.listing_url = 'https://bringatrailer.com/listing/other';
  fixture.auctionRows = [auction('https://bringatrailer.com/listing/other')];
  await renderLoaded(); openPrice();
  expect(document.body.querySelector('a.k-claim__link')).toBeNull();
  expect(document.body.textContent).not.toContain('EXACT-LOT'); expect(fixture.request).not.toHaveBeenCalled();
  expect(document.body.textContent).toContain('additional lot provenance unlinked');
});

it('keeps an errored response stale payload out and names the unavailable enrichment', async () => {
  fixture.request.mockResolvedValue({ data: [auction()], error: { message: 'PRIVATE PROVIDER ERROR' } });
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).toContain('Additional lot provenance unavailable.');
  expect(document.body.textContent).not.toContain('PRIVATE PROVIDER ERROR');
});

it('preserves an exact positive result when the other additive reader fails', async () => {
  fixture.request.mockImplementation((table: string) => table === 'auction_events_canonical'
    ? Promise.resolve({ data: [auction()], error: null }) : Promise.reject(new Error('PRIVATE REJECTED READ')));
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('Lot EXACT-LOT');
  expect(document.body.textContent).toContain('Additional lot provenance unavailable.');
  expect(document.body.textContent).not.toContain('PRIVATE REJECTED READ');
});

it('withdraws old enrichment on a new profile receipt and does not resurrect it from an empty read', async () => {
  fixture.auctionRows = [auction()]; await renderLoaded();
  fixture.read = { ...mustangRead(), read_at: '2026-10-13T14:01:00Z' };
  let resolve!: (value: any) => void;
  const pending = new Promise(done => { resolve = done; }); fixture.request.mockReturnValue(pending);
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).toContain('Additional lot provenance pending.');
  await act(async () => resolve({ data: [], error: null }));
  expect(document.body.textContent).not.toContain('EXACT-LOT');
  expect(document.body.textContent).toContain('No additional matching lot provenance in this read.');
});

it('ignores a late previous-subject response after exact new-subject provenance arrives', async () => {
  let resolveOld!: (value: any) => void;
  const old = new Promise(done => { resolveOld = done; }); fixture.request.mockReturnValue(old);
  await renderLoaded();
  priceSource('v-2', 'https://bringatrailer.com/listing/new-lot');
  fixture.request.mockResolvedValue({ data: [auction('https://bringatrailer.com/listing/new-lot', { vehicle_id: 'v-2', lot_number: 'CURRENT-LOT' })], error: null });
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('CURRENT-LOT');
  await act(async () => resolveOld({ data: [auction()], error: null }));
  expect(document.body.textContent).toContain('CURRENT-LOT'); expect(document.body.textContent).not.toContain('EXACT-LOT');
});

it.each(['https://unrelated.test/mecum.com/lots/123', 'https://mecum.com.evil.test/lots/123', 'https://unrelated.test/?next=https://mecum.com/lots/123'])(
  'does not mistake an untrusted URL fragment for the canonical Mecum source (%s)', async sourceUrl => {
    priceSource('v-1', 'https://mecum.com/lots/123/example'); fixture.auctionRows = [auction(sourceUrl, { lot_number: 'FOREIGN-LOT' })];
    await renderLoaded(); openPrice();
    expect(document.body.textContent).not.toContain('FOREIGN-LOT');
  });

it.each([null, '999', undefined])('does not bind inline metadata without the exact native Mecum web ID (%j)', async mec_web_id => {
  priceSource('v-1', 'https://mecum.com/lots/123/example');
  fixture.vehicle.provenance_metadata = { mec_web_id, mec_lot_number: 'UNBOUND-INLINE', mec_auction_name: 'Unbound auction' };
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('UNBOUND-INLINE'); expect(document.body.textContent).not.toContain('Unbound auction');
});

it('does not bind Mecum inline metadata to a false-host source with a matching native ID in its path', async () => {
  priceSource('v-1', 'https://unrelated.test/mecum.com/lots/123');
  fixture.vehicle.provenance_metadata = { mec_web_id: '123', mec_lot_number: 'UNBOUND-INLINE', mec_auction_name: 'Unbound auction' };
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('UNBOUND-INLINE'); expect(document.body.textContent).not.toContain('Unbound auction');
});

it('does not treat a decorated metadata key as a numeric Mecum native ID', async () => {
  priceSource('v-1', 'https://mecum.com/lots/123/example?episode=A');
  fixture.vehicle.provenance_metadata = { mec_web_id: '123?episode=A', mec_lot_number: 'UNBOUND-INLINE' };
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('UNBOUND-INLINE');
});

it('does not collapse distinct generic source pages whose native identity is in the query', async () => {
  priceSource('v-1', 'https://source.test/listing?id=current');
  fixture.auctionRows = [auction('https://source.test/listing?id=other', { lot_number: 'FOREIGN-QUERY-LOT' })];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('FOREIGN-QUERY-LOT');
});

it.each([false, true])('withholds contradictory normalized-lot contexts independently of row order (reverse=%s)', async reverse => {
  priceSource('v-1', 'https://mecum.com/lots/1234/example');
  const rows = [auction('https://www.mecum.com/lots/FL23-1234/old-title', { lot_number: 'DISPUTED-A', broadcast_video_url: 'https://youtu.be/AAAAAAAAAAA' }),
    auction('https://mecum.com/lots/1234/new-title', { lot_number: 'DISPUTED-B', broadcast_video_url: 'https://youtu.be/BBBBBBBBBBB', broadcast_timestamp_start: 250 })];
  fixture.auctionRows = reverse ? rows.reverse() : rows;
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('DISPUTED-A'); expect(document.body.textContent).not.toContain('DISPUTED-B');
  expect(document.body.textContent).not.toContain('(2:05)'); expect(document.body.textContent).not.toContain('(4:10)');
  expect(document.body.textContent).toContain('Additional lot provenance conflicts; disputed context withheld.');
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.textContent).toBe('$24,000');
});

it('does not join one exact row lot to a different exact row event name', async () => {
  fixture.auctionRows = [auction(undefined, { lot_number: 'AUCTION-A' })];
  fixture.eventRows = [{ source_url: 'https://bringatrailer.com/listing/x', metadata: { lot_number: 'EVENT-B', auction_name: 'EVENT-B-NAME' } }];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('EVENT-B-NAME'); expect(document.body.textContent).not.toContain('AUCTION-A');
  expect(document.body.textContent).toContain('Additional lot provenance conflicts; disputed context withheld.');
});

it('preserves an agreed lot and name while withholding conflicting recording bundles', async () => {
  fixture.auctionRows = [auction(undefined, { broadcast_video_url: 'https://youtu.be/AAAAAAAAAAA' }),
    auction(undefined, { broadcast_video_url: 'https://youtu.be/BBBBBBBBBBB', broadcast_timestamp_start: 250 })];
  fixture.eventRows = [{ source_url: 'https://bringatrailer.com/listing/x', metadata: { lot_number: 'EXACT-LOT', auction_name: 'AGREED-NAME' } }];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('Lot EXACT-LOT'); expect(document.body.textContent).toContain('AGREED-NAME');
  expect(document.body.textContent).not.toContain('(2:05)'); expect(document.body.textContent).not.toContain('(4:10)');
  expect(document.body.textContent).toContain('Additional lot provenance conflicts; disputed context withheld.');
});

it('merges compatible duplicate source contexts and preserves an explicitly recorded zero offset', async () => {
  fixture.auctionRows = [auction(undefined, { broadcast_timestamp_start: 0 }), auction(undefined, { broadcast_timestamp_start: null })];
  fixture.eventRows = [{ source_url: 'https://bringatrailer.com/listing/x', metadata: { lot_number: 'EXACT-LOT', auction_name: 'AGREED-NAME' } }];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('Lot EXACT-LOT'); expect(document.body.textContent).toContain('AGREED-NAME');
  expect(document.body.textContent).toContain('Watch sale moment (0:00)'); expect(document.body.textContent).not.toContain('provenance conflicts');
});

it('keeps canonical lot and event fields when optional exact-source rows contradict them', async () => {
  const masthead = fixture.read!.sections[0];
  if (masthead.kind === 'masthead' && masthead.price) masthead.price.source = { ...masthead.price.source, lotNumber: 'CANONICAL-LOT', auctionName: 'CANONICAL-NAME' };
  fixture.auctionRows = [auction(undefined, { lot_number: 'OPTIONAL-OTHER-LOT' })];
  fixture.eventRows = [{ source_url: 'https://bringatrailer.com/listing/x', metadata: { lot_number: 'OPTIONAL-OTHER-LOT', auction_name: 'OPTIONAL-NAME' } }];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).toContain('Lot CANONICAL-LOT'); expect(document.body.textContent).toContain('CANONICAL-NAME');
  expect(document.body.textContent).not.toContain('OPTIONAL-OTHER-LOT'); expect(document.body.textContent).not.toContain('OPTIONAL-NAME');
  expect(document.body.textContent).not.toContain('(2:05)'); expect(document.body.textContent).toContain('Sep 21, 2026');
});

it.each([
  ['https://mecum.com/lots/CaseSensitive/example', 'https://mecum.com/lots/casesensitive/example'],
  ['https://mecum.com/lots/123/example?episode=A', 'https://mecum.com/lots/123/example?episode=B'],
  ['https://mecum.com/lots/123/example#/listing/A', 'https://mecum.com/lots/123/example#/listing/B'],
  ['https://source.test/#/listing/A', 'https://source.test/#/listing/B'],
])('preserves unknown case-sensitive or fragment episode identity (%s)', async (target, returned) => {
  priceSource('v-1', target); fixture.auctionRows = [auction(returned, { lot_number: 'FOREIGN-IDENTITY' })];
  await renderLoaded(); openPrice();
  expect(document.body.textContent).not.toContain('FOREIGN-IDENTITY');
});

it('keeps one identity, price and contextual controls in the masthead without a coverage strip', async () => {
  await render();
  expect(host.querySelector('h1.k-entity')?.textContent).toContain('Mustang');
  const price = host.querySelector('.k-masthead__result button.k-claim__value') as HTMLButtonElement;
  expect(price.textContent).toBe('$24,000');
  expect(host.textContent).toContain('Last recorded sale');
  expect(host.textContent).toContain('10,000 mi');
  expect(host.querySelectorAll('button.k-facet').length).toBe(4);
  expect(host.querySelector('.vp-header-facets')?.textContent).not.toContain('Coupe');
  expect(host.querySelector('.vp-header-facets')?.textContent).not.toContain('Boulder City');
  expect(host.querySelector('[aria-label="Explore ZIP 89005 area"]')?.textContent).toBe('ZIP 89005');
  expect(host.textContent).not.toContain('facts attributed');
  expect(host.querySelector('.vp-strip')).toBeNull();
  expect(host.querySelectorAll('.vehicle-identity')).toHaveLength(1);
  expect(host.querySelector('[style]')).toBeNull();
  expect(host.style.getPropertyValue('--vp-h-masthead')).toMatch(/px$/);
});

it('opens the supported ZIP outline directly from the header', async () => {
  await render();
  const trigger = host.querySelector('[aria-label="Explore ZIP 89005 area"]') as HTMLButtonElement;
  trigger.focus();
  await act(async () => trigger.click());
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).not.toBeNull();
  expect(document.querySelector('dialog[aria-modal="true"]')).toBeNull();
  expect(host.querySelector('[data-testid="token-items"]')).toBeNull();
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).toBeNull();
  expect(document.activeElement).toBe(trigger);
});

it('uses the shared mobile header sheet for ZIP without a second modal', async () => {
  fixture.mobile = true;
  await render();
  const trigger = host.querySelector('[aria-label="Explore ZIP 89005 area"]') as HTMLButtonElement;
  trigger.focus();
  await act(async () => trigger.click());
  expect(document.body.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).not.toBeNull();
  expect(document.querySelector('dialog[aria-modal="true"]')).toBeNull();
  await act(async () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })));
  expect(document.body.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).toBeNull();
  expect(document.activeElement).toBe(trigger);
});

it('closes ZIP before opening another header facet or financials', async () => {
  await render();
  const zip = host.querySelector('[aria-label="Explore ZIP 89005 area"]') as HTMLButtonElement;
  const engine = host.querySelector('[aria-label="Explore 4.7L V8 in this profile"]') as HTMLButtonElement;
  await act(async () => zip.click());
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).not.toBeNull();
  await act(async () => engine.click());
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).toBeNull();
  expect(host.querySelector('[role="dialog"][aria-label="4.7L V8"]')).not.toBeNull();
  await act(async () => zip.click());
  await act(async () => (host.querySelector('[aria-label="Explore vehicle financials"]') as HTMLButtonElement).click());
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).toBeNull();
  expect(host.querySelector('[role="dialog"][aria-label="Financials"]')).not.toBeNull();
});

it('opens ZIP instead of leaving the live auction popup beside it', async () => {
  fixture.pulse = { platform: 'bat', listing_url: 'https://bringatrailer.com/listing/x', listing_status: 'active', event_type: 'auction', current_bid: 12345, end_date: '2099-01-01T00:00:00Z' };
  await render();
  await act(async () => (host.querySelector('[data-live-bid]') as HTMLButtonElement).click());
  expect(host.querySelector('[role="dialog"][aria-label="Live auction"]')).not.toBeNull();
  (host.querySelector('.vp-header-configuration') as HTMLDetailsElement).open = true;
  await act(async () => (host.querySelector('[aria-label="Explore ZIP 89005 area"]') as HTMLButtonElement).click());
  expect(host.querySelector('[role="dialog"][aria-label="Live auction"]')).toBeNull();
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).not.toBeNull();
  await act(async () => (host.querySelector('[data-live-bid]') as HTMLButtonElement).click());
  expect(host.querySelector('[role="dialog"][aria-label="ZIP 89005 area"]')).toBeNull();
  expect(host.querySelector('[role="dialog"][aria-label="Live auction"]')).not.toBeNull();
});

it('does not turn a city or an unverified ZIP into a header location chip', async () => {
  fixture.locationRows = [{ key: 'location.map', facet: 'current', status: 'reading', value: { label: 'Boulder City, NV', zcta: '89005', bounds: { county_fips: '32003', geojson: 'map-data/geo/v1/county/other.geojson' } }, sources: [] }];
  await render();
  expect(host.querySelector('[aria-label="Explore ZIP 89005 area"]')).toBeNull();
  expect(host.querySelector('.vp-header-facets')?.textContent).not.toContain('Boulder City');
});

it('opens the price source with its platform, clock and the stack link', async () => {
  await render();
  act(() => (host.querySelector('.k-masthead__result button.k-claim__value') as HTMLButtonElement).click());
  expect(document.body.textContent).toContain('BRING A TRAILER');
  expect(document.body.textContent).toContain('Sep 21, 2026');
  expect(document.body.querySelector('a[href="/stacks/order-book/v-1?lot=lot-1"]')).not.toBeNull();
});

it('a facet opens its line items and coordinates the photo topic without navigation', async () => {
  await render();
  await act(async () => (host.querySelectorAll('button.k-facet')[0] as HTMLButtonElement).click());
  expect(document.body.textContent).toContain('engine line items');
  expect(fixture.gallery).toHaveBeenLastCalledWith({ field: 'engine_type', label: '4.7L V8' });
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-dimension')).toBe('engine');
  expect(host.textContent).not.toContain('Auction performance unavailable');
});

it('closing a facet popup takes back the photo filter that opening it set', async () => {
  (fixture as any).filter = null;
  fixture.gallery.mockImplementation((f: unknown) => { (fixture as any).filter = f; });
  await render();
  const engine = host.querySelectorAll('button.k-facet')[0] as HTMLButtonElement;
  await act(async () => engine.click());
  expect(fixture.gallery).toHaveBeenLastCalledWith({ field: 'engine_type', label: '4.7L V8' });
  expect((fixture as any).filter).not.toBeNull();
  await act(async () => engine.click());
  expect(fixture.gallery).toHaveBeenLastCalledWith(null);
  expect((fixture as any).filter).toBeNull();
});

it('a token the read holds no value for is a muted gap that opens its line items without filtering the photos', async () => {
  const strip = fixture.read!.sections[1];
  if (strip.kind === 'strip') {
    strip.facets = strip.facets.filter(f => f.dimension !== 'drivetrain');
    strip.gaps = [{ dimension: 'trim', label: 'Trim' }, { dimension: 'drivetrain', label: 'Drivetrain' }];
  }
  await render();
  expect(host.querySelectorAll('button.k-facet')).toHaveLength(5);
  const gaps = [...host.querySelectorAll('button.k-facet--gap')] as HTMLButtonElement[];
  expect(gaps.map(g => g.textContent)).toEqual(['Trim \u2014', 'Drivetrain \u2014']);
  expect(gaps[1].getAttribute('aria-label')).toBe('Drivetrain: not established. Show what would establish it');
  await act(async () => gaps[1].click());
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-dimension')).toBe('drivetrain');
  expect(gaps[1].getAttribute('aria-expanded')).toBe('true');
  expect(fixture.gallery).toHaveBeenLastCalledWith(null);
});

it('a gap whose token holds a valued item shows that lead with its status and opens the items', async () => {
  const strip = fixture.read!.sections[1];
  if (strip.kind === 'strip') {
    strip.facets = strip.facets.filter(f => f.dimension !== 'drivetrain');
    strip.gaps = [{ dimension: 'drivetrain', label: 'Drivetrain', lead: { key: 'drivetrain.current.layout', value: 'Fixture layout', status: 'reading' } }];
  }
  await render();
  expect(host.querySelectorAll('button.k-facet--gap')).toHaveLength(0);
  const lead = host.querySelector('[aria-label="Drivetrain: Fixture layout, reading. Show its items"]') as HTMLButtonElement;
  expect(lead).not.toBeNull();
  expect(lead.textContent).toBe('Fixture layoutreading');
  expect(lead.querySelector('.k-status')?.getAttribute('data-status')).toBe('reading');
  await act(async () => lead.click());
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-dimension')).toBe('drivetrain');
  expect(fixture.gallery).toHaveBeenLastCalledWith(null);
});

it('on a phone pins identity and price; the specs row scrolls with the page', async () => {
  fixture.mobile = true;
  await render();
  const pinned = host.querySelector('.vp-header-sticky')!;
  expect(pinned.querySelector('h1.k-entity')).not.toBeNull();
  expect(pinned.querySelector('.k-masthead__result')).not.toBeNull();
  expect(pinned.querySelector('.vp-header-facets')).toBeNull();
  expect(host.querySelector('.vp-header-specs .vp-header-facets')).not.toBeNull();
});

it('retains the specific transmission model and opens the transmission line items', async () => {
  const masthead = fixture.read!.sections[0];
  if (masthead.kind === 'masthead') masthead.identity_source.transmission_model = '6L90';
  await render();
  const control = host.querySelector('[aria-label="Explore 6L90 in this profile"]') as HTMLButtonElement;
  expect(control).not.toBeNull();
  expect(host.querySelector('[aria-label="Explore Automatic in this profile"]')).toBeNull();
  await act(async () => control.click());
  expect(host.querySelector('[data-testid="token-items"]')?.getAttribute('data-dimension')).toBe('transmission');
  expect(fixture.gallery).toHaveBeenLastCalledWith({ field: 'transmission', label: '6L90' });
});

it('gives the live episode priority over the historical price and puts configuration behind its disclosure', async () => {
  fixture.pulse = { platform: 'bat', listing_url: 'https://bringatrailer.com/listing/x', listing_status: 'active', event_type: 'auction', current_bid: 12345, end_date: '2099-01-01T00:00:00Z' };
  await render();
  expect(host.querySelector('[data-live-bid]')?.getAttribute('data-live-bid')).toBe('12345');
  expect(host.querySelector('.k-masthead__result')?.textContent).not.toContain('$24,000');
  expect(host.querySelector('.vp-header-configuration')?.tagName).toBe('DETAILS');
  expect((host.querySelector('.vp-header-configuration') as HTMLDetailsElement).open).toBe(false);
  expect(host.querySelector('h1.k-entity')?.textContent).toContain('Mustang');
});

it('shows no odometer when the read carries none', async () => {
  const read = mustangRead();
  const strip = read.sections[1];
  if (strip.kind === 'strip') { strip.odometer = null; strip.coverage = { ...strip.coverage, n: 0, of: 5 }; }
  fixture.read = read;
  await render();
  expect(host.textContent).not.toContain(' mi');
  expect(host.textContent).not.toContain('facts attributed');
});

it('keeps the name up until the read answers, and nothing the row alone cannot say', async () => {
  fixture.read = null;
  await render();
  expect(host.querySelector('.vp-header-sticky')?.textContent).toBe('1966 Ford Mustang');
  fixture.read = mustangRead();
  await render();
  expect(host.querySelectorAll('h1')).toHaveLength(1);
  expect(host.textContent).toContain('$24,000');
});

it('gives the header line the words of an open lot nobody has bid on', async () => {
  const listing_url = 'https://ebay.com/itm/1', ends_at = new Date(Date.now() + 3_600_000).toISOString();
  fixture.pulse = { platform: 'ebay-motors', listing_url, listing_status: 'active', end_date: ends_at, current_bid: null,
    open_lot: { house: 'ebay-motors', label: 'eBay Motors', listing_url, ends_at, currency: 'USD', current_bid: null, bid_count: 0, opening_price: 5000, no_reserve: false, read_at: null } };
  await render();
  expect(host.querySelector('[data-no-bid]')?.getAttribute('data-no-bid')).toBe('No bids yet · opens at $5,000');
  expect(host.textContent).not.toContain('$24,000');
});

it('normalizes Mecum lot URLs and extracts inline lot provenance from description or provenance_metadata', () => {
  expect(comparableLotKey('https://www.mecum.com/lots/FL23-539536/1970-plymouth-road-runner/')).toBe('mecum:539536');
  expect(comparableLotKey('https://mecum.com/lots/539536/1970-plymouth-road-runner')).toBe('mecum:539536');
  expect(comparableLotKey('https://mecum.com/lots/371524/1971-plymouth-road-runner-rapid-transit')).toBe('mecum:371524');

  expect(extractInlineLotProvenance({
    description: '1970 Plymouth Road Runner Highlights: Matching Numbers 383 CI V-8. Offered at Mecum Kissimmee 2023 (Lot F142.1).',
  })).toEqual({
    lotNumber: 'F142.1',
    auctionName: 'Kissimmee 2023',
  });

  expect(extractInlineLotProvenance({
    provenance_metadata: { mec_lot_number: 'F130', mec_auction_name: 'Indy 2019', mec_web_id: '371524' },
  })).toEqual({
    lotNumber: 'F130',
    auctionName: 'Indy 2019',
  });
});

it('enriches price claim popover with source-bound inline Mecum lot provenance when event rows are absent', async () => {
  const read = mustangRead();
  const masthead = read.sections[0];
  if (masthead.kind === 'masthead' && masthead.price) {
    masthead.price = {
      ...masthead.price,
      value: 236500,
      source: { kind: 'listing', url: 'https://mecum.com/lots/371524/1971-plymouth-road-runner-rapid-transit', label: 'Mecum', method: 'sold' },
      observed_at: '2019-05-17T00:00:00+00:00',
    };
  }
  fixture.read = read;
  fixture.vehicle = {
    id: 'v-rr',
    year: 1971,
    make: 'Plymouth',
    model: 'Road Runner',
    listing_kind: 'vehicle',
    provenance_metadata: { mec_lot_number: 'F130', mec_auction_name: 'Indy 2019', mec_web_id: '371524' },
  };
  await render();
  act(() => (host.querySelector('.k-masthead__result button.k-claim__value') as HTMLButtonElement).click());
  expect(document.body.textContent).toContain('Lot F130');
  expect(document.body.textContent).toContain('Indy 2019');
  expect(document.querySelector('.k-claim__play-btn')).toBeNull();
  const search = document.querySelector<HTMLAnchorElement>('.k-claim__search');
  expect(search?.textContent).toContain('Search YouTube');
  expect(new URL(search!.href).searchParams.get('search_query')).toContain('Indy 2019 Lot F130');
});

it('measures the masthead from the name on and keeps the sticky stack current', async () => {
  const height = vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect').mockReturnValue({ height: 112.625 } as DOMRect);
  const originalObserver = globalThis.ResizeObserver;
  let resize: (() => void) | undefined;
  const disconnect = vi.fn();
  globalThis.ResizeObserver = class {
    constructor(callback: () => void) { resize = callback; }
    observe() {}
    unobserve() {}
    disconnect = disconnect;
  } as unknown as typeof ResizeObserver;
  try {
    fixture.read = null;
    await render();
    expect(host.style.getPropertyValue('--vp-h-masthead')).toBe('112.625px');
    fixture.read = mustangRead();
    await render();
    height.mockReturnValue({ height: 176.25 } as DOMRect);
    act(() => resize?.());
    expect(host.style.getPropertyValue('--vp-h-masthead')).toBe('176.25px');
    disconnect.mockClear();
    fixture.vehicle = null as any;
    await render();
    expect(disconnect).toHaveBeenCalledOnce();
    expect(host.style.getPropertyValue('--vp-h-masthead')).toBe('');
  } finally {
    height.mockRestore();
    globalThis.ResizeObserver = originalObserver;
  }
});

it('public viewers read one identity string and no lot-matching notes', async () => {
  fixture.publicViewer = true;
  fixture.vehicle = { id: 'v-1', year: 1966, make: 'FORD', model: 'Mustang', listing_kind: 'vehicle' };
  priceSource('v-1', null);
  await renderLoaded(); openPrice();
  expect(host.querySelector('h1')?.getAttribute('aria-label')).toBe('1966 Ford Mustang');
  expect(document.body.textContent).not.toContain('additional lot provenance unlinked');
  expect(document.body.textContent).not.toMatch(/provenance|reader|extractor|queue/i);
});

function closedCabLot() {
  const url = 'https://carsandbids.com/auctions/AbCd0123/1966-ford-mustang';
  priceSource('v-1', url);
  fixture.publicViewer = true;
  fixture.vehicle.is_public = true;
  const masthead = fixture.read!.sections[0];
  if (masthead.kind !== 'masthead' || !masthead.price) throw new Error('test needs a price');
  masthead.priceLabel = 'High bid';
  masthead.price.source = { kind: 'listing', url, method: 'bid', label: 'CARS AND BIDS' };
  masthead.price.observed_at = '2025-02-03T00:00:00+00:00';
  return { url, price: masthead.price };
}

it('opens a separately attributed agreement from the shared price without changing the bid date', async () => {
  const { url, price } = closedCabLot();
  price.reported_agreement = {
    value: 26000, unit: 'USD', trust: price.trust, occurred_at: null, observed_at: '2025-02-06T15:00:00Z',
    source: { kind: 'listing', method: 'post_auction_sale', label: 'Cars & Bids', url, lotNumber: 'AbCd0123' },
    qualification: { role: 'reported_agreement' },
  };
  await renderLoaded();
  expect(host.querySelector('.k-masthead__result button.k-claim__value')?.textContent).toBe('$24,000');
  const note = host.querySelector('.vp-header-lead')!;
  expect(note.querySelector('a')?.href).toBe(url);
  expect(note.textContent).toContain('post-auction agreement for $26,000. Date unknown.');
  expect(host.textContent?.match(/\$26,000/g)).toHaveLength(1);
  expect(note.textContent).not.toContain('2025');
  await act(async () => note.querySelector('button')!.click());
  const source = document.body.querySelector('.k-claim__source');
  expect(source?.textContent).toContain('Observed');
  expect(source?.textContent).toContain('AbCd0123');
  expect(source?.textContent).not.toMatch(/Bid date|Sale date|Watch sale moment|post_auction_sale/);
  priceSource('v-2', url);
  await renderLoaded();
  expect(host.textContent).not.toContain('$26,000');
});

it('does not infer an agreement from supplemental provenance when the profile reader withholds it', async () => {
  const { url } = closedCabLot();
  fixture.eventRows = [{ source_url: url, metadata: { post_auction_sale: { kind: 'post_auction_sale', price: 26000, occurred_at: null } } }];
  fixture.auctionRows = [auction(url, { agreement_price: 26000, agreement_kind: 'post_auction_sale' })];
  await renderLoaded();
  expect(host.textContent).not.toContain('$26,000');
  expect(host.textContent).not.toContain('post-auction agreement');
  expect(host.textContent).toContain('$24,000');
});
