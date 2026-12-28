// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import MarketWeekend from './MarketWeekend';
import {
  bidDelay, dateLabel, decodeWeekend, movement, inFilter, intro, isWeek, latestSunday, lotFilters, lotNote, periodLabel, previewBoard,
} from './weekendComparison';
import fixture from './__fixtures__/weekend-contract.json';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
const sunday = fixture.bids.sunday;
const bids = () => decodeWeekend(fixture.bids, sunday, 'bids', 'bat');
const salePair = (against: 'year' | 'prior') => {
  const selected = (row: { key: string }) => row.key === 'current' || row.key === against;
  const { periods, lots, totals } = fixture.sales;
  return structuredClone({ ...fixture.sales, periods: periods.filter(selected), lots: lots.filter(selected), totals: totals.filter(selected) });
};
const sales = (against: 'year' | 'prior') => decodeWeekend(salePair(against), sunday, 'sales', 'bat', against);

it('reads only the selected closing weeks and rejects a different pair or an extra period', () => {
  expect(sales('prior').periods.map(p => p.key)).toEqual(['prior','current']);
  expect(sales('year').periods.map(p => p.key)).toEqual(['year','current']);
  expect(() => decodeWeekend(salePair('prior'),sunday,'sales','bat','year')).toThrow();
  expect(() => decodeWeekend(fixture.sales,sunday,'sales','bat','prior')).toThrow();
  const mixed = salePair('year');
  mixed.lots.push(fixture.sales.lots.find(row => row.key === 'prior')!);
  expect(() => decodeWeekend(mixed,sunday,'sales','bat','year')).toThrow();
});

it('keeps a date-only close on its recorded day and requires a matching date in the selected week', () => {
  const day = sales('year').lots.find(l => l.key === 'year')!.closeDay;
  expect(dateLabel(day!,true)).toBe('Dec 24, 2023');
  for (const [closeDay,ends] of [['2023-12-23',1703376000], ['2023-12-24',1703376001], ['2023-12-29',1703808000]]) {
    const pair = salePair('year');
    Object.assign(pair.lots.find(l => l.key === 'year')!, { closeDay, ends });
    expect(() => decodeWeekend(pair,sunday,'sales','bat','year')).toThrow();
  }
});

it('distinguishes a bid seconds after the cutoff from one on the following day', () => {
  expect([3,101,2820,3600,85982].map(bidDelay)).toEqual(['less than a minute','1 minute','47 minutes','1 hour','23h 53m']);
});

it('observes both Pacific clock changes and rejects incomplete calendar dates', () => {
  expect(latestSunday(new Date('2024-03-10T17:14:59Z'))).toBe('2024-03-03');
  expect(latestSunday(new Date('2024-03-10T17:15:00Z'))).toBe('2024-03-10');
  expect(latestSunday(new Date('2024-11-03T18:14:59Z'))).toBe('2024-10-27');
  expect(latestSunday(new Date('2024-11-03T18:15:00Z'))).toBe('2024-11-03');
  expect(isWeek('2024-11-31')).toBe(false);
  expect(isWeek('2024-12-28')).toBe(false);
  expect(isWeek(sunday)).toBe(true);
  expect(movement(null)).toBeNull();
  expect(movement(-0.001)).toBe('0%');
  expect(movement(1.2567,true)).toBe('+1.3 pts');
});

it('keeps quiet auctions distinct from absent logs, and a missing snapshot distinct from zero', () => {
  const story = bids();
  expect(previewBoard({...fixture.bids,view:'board'}, sunday,'bat')[1].lots).toBeNull();
  expect(story.lots.filter(l => inFilter(l,'quiet')).map(lotNote)).toEqual(['No bids recorded in 48h']);
  expect(story.lots.filter(l => inFilter(l,'missing')).map(lotNote)).toEqual(['Bid log unavailable']);
  const before = story.totals.find(t => t.key === 'prior' && !t.make)!;
  const after = story.totals.find(t => t.key === 'current' && !t.make)!;
  expect(lotFilters(before,true)).toContainEqual({id:'missing',label:'No log',count:1});
  expect(lotFilters(after,false)).toEqual([]);
  expect(intro(story,before,after)[0]).toBe('Open lots fell 50% in two weeks.');
  expect(intro({...story,totals:[]} as typeof story,undefined,undefined)[0]).toBe('Bidding coverage is incomplete.');
  const outcomes = sales('year');
  expect(periodLabel(outcomes.periods[0],'sales')).toBe('Dec 22–28, 2023');
  expect(lotFilters(outcomes.totals[1],true).map(f => f.id)).toEqual(['sold','priced','unsold','unknown']);
});

it('refuses different scopes, repeated episodes, missing totals, wrong clocks and invalid money', () => {
  const check = (edit: (value: typeof fixture.bids) => void) => {
    const raw = structuredClone(fixture.bids);
    edit(raw);
    expect(() => decodeWeekend(raw,sunday,'bids','bat')).toThrow();
  };
  check(r => { r.sunday = '2024-12-22'; });
  check(r => { r.lots.push(r.lots[0]); });
  check(r => { r.totals.splice(1,1); });
  check(r => { r.totals[2].active = 2; });
  check(r => { r.lots[0].ticks[0] = r.periods[1].cut - 172800; });
  check(r => { r.lots[0].url = 'https://carsandbids.com/auctions/1/wrong'; });
  check(r => { Object.assign(r.lots[1], {image:'https://carsandbids.com/other.jpg'}); });
  check(r => { r.totals[0].perLot = 1.5; });
  expect(() => decodeWeekend(fixture.bids,sunday,'bids','cars_and_bids')).toThrow();
  expect(() => previewBoard({...fixture.bids,view:'board'},'2024-12-22','bat')).toThrow();
  const raw = salePair('prior');
  raw.lots[1].usd = 5000;
  expect(() => decodeWeekend(raw,sunday,'sales','bat')).toThrow();
  const unresolved = salePair('prior');
  unresolved.totals[1].sellThrough = 33;
  expect(() => decodeWeekend(unresolved,sunday,'sales','bat')).toThrow();
});

let host: HTMLDivElement;
let root: ReturnType<typeof createRoot>;
let client: QueryClient;
function Address() { return <output>{useLocation().search}</output>; }
function open(suffix = '') {
  return act(() => root.render(<MemoryRouter initialEntries={['/?tab=market&view=weekend&week=' + sunday + suffix]}>
    <QueryClientProvider client={client}><MarketWeekend /><Address /></QueryClientProvider>
  </MemoryRouter>));
}
function click(label: string) {
  const button = Array.from(host.querySelectorAll('button')).find(b => b.textContent === label || b.getAttribute('aria-label') === label);
  expect(button, label).toBeDefined();
  return act(() => button!.click());
}
const params = () => new URLSearchParams(host.querySelector('output')!.textContent ?? '');

beforeEach(() => {
  rpc.mockReset();
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  vi.stubGlobal('ResizeObserver', class { observe() {} disconnect() {} });
  vi.useFakeTimers({toFake:['Date']});
  vi.setSystemTime(new Date('2025-01-01T10:00:00Z'));
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  client = new QueryClient();
  client.setQueryData(['market_weekend_read',sunday,'bat','bids'],bids());
  for (const ref of ['prior','year'] as const) client.setQueryData(['market_weekend_read',sunday,'bat','sales_' + ref],sales(ref));
});
afterEach(() => {
  act(() => root.unmount());
  client.clear();
  host.remove();
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

it('drills to a specific Nuke vehicle and source auction, then changes the date and measure', () => {
  open();
  click('Ferrari');
  expect(host.querySelector('h1')?.textContent).toBe('Ferrari drew 2 bids each weekend.');
  expect(host.textContent).toContain('Listings fell from 3 to 2.');
  click('Bids · Dec 29 · 2');
  expect(params().get('show')).toBe('active');
  expect(host.querySelector('.mw-explanation')?.textContent).toContain('Nuke uses the time each bid was posted.');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(1);
  click('No bids recorded · 1');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(1);
  click('1970 Ferrari Test 2, No bids recorded in 48h');
  const car = fixture.bids.lots[1];
  expect(params().get('lot')).toBe(car.event);
  expect(params().get('show')).toBe('quiet');
  const links = Array.from(host.querySelectorAll<HTMLAnchorElement>('.mw-detail a'), a => a.getAttribute('href'));
  expect(links).toEqual(['/vehicle/' + car.vehicle, car.url]);
  expect(host.textContent).toContain('47 minutes after the cutoff');
  click('Dec 22');
  expect(params().get('side')).toBe('prior');
  expect(params().has('lot') || params().has('show')).toBe(false);
  expect(host.textContent).toContain('2 of 3 vehicles drew recorded bids');
  click('Sales');
  expect(params().get('brand')).toBe('Ferrari');
  expect(params().has('side')).toBe(false);
  click('Year earlier');
  expect(host.textContent).toContain('Dec 22–28, 2023');
  expect(host.textContent).toContain('50.0%');
  expect(host.textContent).toContain('1 of 2 sold, compared with 1 of 1 a year earlier.');
  expect(host.textContent).toContain('Excludes 1 unknown result from Dec 22–28.');
  click('USD sales · Dec 22–28 · $10,000');
  expect(params().get('show')).toBe('priced');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Sold · $10,000');
  click('Unknown · 1');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Result unknown');
  expect(host.querySelector('.mw-row')?.textContent).not.toContain('$');
  expect(rpc).not.toHaveBeenCalled();
});

it('asks for the selected pair and cancels a slow year comparison without relabeling the cached week', () => {
  client.removeQueries({queryKey:['market_weekend_read',sunday,'bat','sales_year']});
  const abortSignal = vi.fn((signal: AbortSignal) => new Promise<never>((_,reject) => {
    signal.addEventListener('abort', () => reject(signal.reason), {once:true});
  }));
  rpc.mockReturnValue({abortSignal});
  open('&measure=sales');
  expect(host.textContent).toContain('1 of 1 the week before.');
  click('Year earlier');
  expect(rpc).toHaveBeenCalledExactlyOnceWith('market_weekend_read',{p_source:'bat',p_sunday:sunday,p_view:'sales_year'});
  expect(host.textContent).toContain('Reading the two weeks');
  expect(host.querySelector('h1')).toBeNull();
  click('Prior week');
  expect(abortSignal.mock.calls[0][0].aborted).toBe(true);
  expect(host.textContent).toContain('1 of 1 the week before.');
  expect(host.textContent).not.toContain('a year earlier.');
});

it('answers the seasonal question with year-ago outcomes without carrying over the bid filters', () => {
  open('&side=prior&show=missing');
  expect(host.textContent).toContain('Two weekends can’t establish a seasonal pattern.');
  click('Compare sales a year apart');
  expect(params().get('measure')).toBe('sales');
  expect(params().get('compare')).toBe('year');
  expect(params().has('side') || params().has('show')).toBe(false);
  expect(host.textContent).toContain('Dec 22–28, 2023');
  expect(host.textContent).toContain('$10,000 across 1 sale with confirmed USD amounts.');
  click('Bidding');
  expect(params().has('compare')).toBe(false);
  expect(rpc).not.toHaveBeenCalled();
});

it('does not silently replace an invalid date with this week or run a request', () => {
  act(() => root.render(<MemoryRouter initialEntries={['/?week=2024-12-28']}>
    <QueryClientProvider client={client}><MarketWeekend /></QueryClientProvider>
  </MemoryRouter>));
  expect(host.textContent).toContain('Choose a completed Sunday.');
  expect(rpc).not.toHaveBeenCalled();
});

it('copies a dated Nuke selection without unrelated page parameters', async () => {
  const writeText = vi.fn().mockResolvedValue(undefined);
  vi.stubGlobal('navigator',{...navigator,clipboard:{writeText}});
  open('&brand=Ferrari&utm_source=test&unrelated=old');
  click('No bids recorded · 1');
  click('1970 Ferrari Test 2, No bids recorded in 48h');
  await act(async () => { await click('Copy link'); });
  const url = new URL(writeText.mock.calls[0][0]);
  expect(url.pathname).toBe('/');
  expect(Object.fromEntries(url.searchParams)).toEqual({
    tab:'market',view:'weekend',week:sunday,measure:'bids',brand:'Ferrari',lot:fixture.bids.lots[1].event,show:'quiet',
  });
  expect(host.textContent).toContain('Copied');
});

it('offers the measured story or the selected auction on a phone and respects a dismissed share sheet', async () => {
  const writeText = vi.fn();
  const share = vi.fn().mockResolvedValueOnce(undefined).mockRejectedValueOnce(new DOMException('Dismissed','AbortError'));
  vi.stubGlobal('navigator',{...navigator,share,clipboard:{writeText}});
  vi.stubGlobal('matchMedia', (q: string) => ({ matches:q === '(pointer: coarse)' }));
  open('&brand=Ferrari&utm_source=test&lot=other&show=other&inspect=other');
  await act(async () => { await click('Share'); });
  const first = share.mock.calls[0][0];
  expect(first.title).toBe('Ferrari · Bring a Trailer · Dec 29, 2024 · Nuke');
  expect(first.text).toContain('Ferrari drew 2 bids each weekend. Listings fell from 3 to 2.');
  expect(first.text).not.toContain('Ferrari · Ferrari');
  expect(first.url).not.toContain('other');
  expect(first.url).not.toContain('utm_source');
  click('No bids recorded · 1');
  click('1970 Ferrari Test 2, No bids recorded in 48h');
  await act(async () => { await click('Share'); });
  const picked = share.mock.calls[1][0];
  expect(picked.text).toBe('1970 Ferrari Test 2 · Dec 29 · No bids recorded in 48h');
  expect(new URL(picked.url).searchParams.get('lot')).toBe(fixture.bids.lots[1].event);
  expect(writeText).not.toHaveBeenCalled();
  expect(host.textContent).not.toContain('Copied');
});

it('leaves a selectable comparison URL if both native sharing and copying are unavailable', async () => {
  vi.stubGlobal('navigator',{...navigator,share:vi.fn().mockRejectedValue(new Error('Unavailable'))});
  vi.stubGlobal('matchMedia', () => ({ matches:true }));
  open('&measure=sales&compare=year&side=year&ref=ignored');
  await act(async () => { await click('Share'); });
  const field = host.querySelector<HTMLInputElement>('input[aria-label="Comparison link"]')!;
  expect(field.readOnly).toBe(true);
  expect(Object.fromEntries(new URL(field.value).searchParams)).toEqual({
    tab:'market',view:'weekend',week:sunday,measure:'sales',compare:'year',side:'year',
  });
});
