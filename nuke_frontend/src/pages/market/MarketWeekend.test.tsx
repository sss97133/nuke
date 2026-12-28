// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import MarketWeekend from './MarketWeekend';
import {
  decodeWeekend, movement, inFilter, intro, isWeek, latestSunday, lotFilters, lotNote, periodLabel, previewBoard,
} from './weekendComparison';
import fixture from './__fixtures__/weekend-contract.json';

const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
const sunday = fixture.bids.sunday;
const bids = () => decodeWeekend(fixture.bids, sunday, 'bids', 'bat');
const sales = () => decodeWeekend(fixture.sales, sunday, 'sales', 'bat');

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
  const outcomes = sales();
  expect(periodLabel(outcomes.periods[0],'sales')).toBe('Dec 22–28, 2023');
  expect(lotFilters(outcomes.totals[2],true).map(f => f.id)).toEqual(['sold','priced','unsold','unknown']);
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
  const raw = structuredClone(fixture.sales);
  raw.lots[1].usd = 5000;
  expect(() => decodeWeekend(raw,sunday,'sales','bat')).toThrow();
  const unresolved = structuredClone(fixture.sales);
  unresolved.totals[2].sellThrough = 33;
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
  for (const story of [bids(), sales()]) client.setQueryData(['market_weekend_read',sunday,'bat',story.view],story);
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
  expect(host.querySelector('h1')?.textContent).toBe('3 Ferraris, then 2. 2 bids both weekends.');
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
  click('USD sales · Dec 22–28 · $10,000');
  expect(params().get('show')).toBe('priced');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Sold · $10,000');
  click('Unknown · 1');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Result unknown');
  expect(host.querySelector('.mw-row')?.textContent).not.toContain('$');
  expect(rpc).not.toHaveBeenCalled();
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
