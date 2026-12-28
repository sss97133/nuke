// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import MarketWeekend from './MarketWeekend';
import { MarketWeekendPace } from './MarketWeekendPace';
import {
  bidDelay, comparisonGap, dateLabel, decodeWeekend, movement, inFilter, rangeLabel, shareReading, throughHour, isWeek, latestSunday, lotFilters, lotNote, periodLabel, previewBoard,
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
  expect(movement(story.board[2].change)).toBe('-50%');
  expect(comparisonGap(story,before,after)).toBeNull();
  expect(comparisonGap(story)).toContain('eligible auctions');
  expect(shareReading(story,before,after)).toContain('Dec 27–29 · 1.00 bids per vehicle (2 bids on 2 vehicles)');
  expect(rangeLabel(story.periods[0],'bids')).toBe('Dec 20–22');
  const outcomes = sales('year');
  expect(periodLabel(outcomes.periods[0],'sales')).toBe('Dec 22–28, 2023');
  expect(lotFilters(outcomes.totals[1],true).map(f => f.id)).toEqual(['known','sold','priced','unsold','unknown']);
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
function paced() {
  const raw = structuredClone(fixture.bids);
  return {...raw,totals:raw.totals.map(row => ({...row,capture:'recorded',
    hours:Array.from({length:49},(_,h) => {
      const n = h === 48 ? 2 : h === 0 || row.key === 'prior' ? 0 : 1;
      return [n,Number((n / row.lots).toFixed(6))];
    }),
  }))};
}
function loadPace() {
  client.setQueryData(['market_weekend_read',sunday,'bat','bids'],decodeWeekend(paced(),sunday,'bids','bat'));
}
function select(label: string, value: string) {
  const field = host.querySelector<HTMLSelectElement>('select[aria-label="' + label + '"]')!;
  expect(field,label).not.toBeNull();
  return act(() => {
    field.value = value;
    field.dispatchEvent(new Event('change',{bubbles:true}));
  });
}
function open(suffix = '', week = sunday) {
  return act(() => root.render(<MemoryRouter initialEntries={['/?tab=market&view=weekend&week=' + week + suffix]}>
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
  select('Choose make','Ferrari');
  expect(host.querySelector('h1')?.textContent).toBe('Bids per vehicle');
  expect(host.querySelector('.mw-feature .k-figure')?.textContent).toBe('1.00');
  expect(host.querySelector('.mw-counts summary')?.textContent).toContain('2 bids (0%) on 2 vehicles (-33%)');
  click('Bids · Dec 27–29 · 2');
  expect(params().get('show')).toBe('active');
  expect(host.querySelector('.mw-explanation')?.textContent).toContain('Nuke uses the time each bid was posted.');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(1);
  select('Filter auctions','quiet');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(1);
  click('1970 Ferrari Test 2, No bids recorded in 48h');
  const car = fixture.bids.lots[1];
  expect(params().get('lot')).toBe(car.event);
  expect(params().get('show')).toBe('quiet');
  const links = Array.from(host.querySelectorAll<HTMLAnchorElement>('.mw-detail a'), a => a.getAttribute('href'));
  expect(links).toEqual(['/vehicle/' + car.vehicle, car.url]);
  expect(host.textContent).toContain('47 minutes after the cutoff');
  click('Dec 20–22');
  expect(params().get('side')).toBe('prior');
  expect(params().has('lot') || params().has('show')).toBe(false);
  expect(host.textContent).toContain('2 of 3 vehicles drew recorded bids');
  click('Sales');
  expect(params().get('brand')).toBe('Ferrari');
  expect(params().has('side')).toBe(false);
  select('Compare sales with','year');
  expect(host.textContent).toContain('Dec 22–28, 2023');
  expect(host.textContent).toContain('50.0%');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('1 of 2');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('1 of 1');
  expect(host.textContent).toContain('Excludes 1 unknown result from Dec 22–28.');
  click('USD sales · Dec 22–28 · $10,000');
  expect(params().get('show')).toBe('priced');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Sold · $10,000');
  select('Filter auctions','unknown');
  expect(host.querySelector('.mw-row')?.textContent).toContain('Result unknown');
  expect(host.querySelector('.mw-row')?.textContent).not.toContain('$');
  expect(rpc).not.toHaveBeenCalled();
});

function timedOutHistory(recover: boolean) {
  vi.useFakeTimers();
  vi.setSystemTime(new Date('2025-01-01T10:00:00Z'));
  client.removeQueries({queryKey:['market_weekend_read',sunday,'bat','bids']});
  client.setQueryData(['market_weekend_read',sunday,'bat','board'],fixture.bids.board);
  const timeout = {code:'57014',message:'canceling statement due to statement timeout'};
  const abortSignal = vi.fn().mockResolvedValueOnce({data:null,error:timeout})
    .mockResolvedValue(recover ? {data:fixture.bids,error:null} : {data:null,error:timeout});
  rpc.mockReturnValue({abortSignal});
  open();
}
const advance = (ms: number) => act(async () => { await vi.advanceTimersByTimeAsync(ms); });

it('keeps the board visible while one timed-out comparison is retried and then shows the result', async () => {
  timedOutHistory(true);
  await advance(50);
  expect(host.querySelector('[role=status]')?.textContent).toContain('The request timed out. Trying once more');
  expect(host.querySelector('.mw-board')).not.toBeNull();
  expect(host.querySelector('h1')).toBeNull();
  await advance(1500);
  expect(host.querySelector('h1')).not.toBeNull();
  expect(host.textContent).not.toContain('Trying once more');
  expect(rpc).toHaveBeenCalledTimes(2);
  expect(rpc.mock.calls[0]).toEqual(rpc.mock.calls[1]);
});

it('stops after the second timeout without turning missing data into a result', async () => {
  timedOutHistory(false);
  await advance(5000);
  expect(rpc).toHaveBeenCalledTimes(2);
  expect(host.querySelector('[role=alert]')?.textContent).toContain('The weekend records didn’t load in time.');
  expect(host.querySelector('.mw-board')).not.toBeNull();
  expect(host.querySelector('h1')).toBeNull();
  expect(host.textContent).toContain('Try again');
});

it('does not retry the old request after a switch to sales', async () => {
  timedOutHistory(false);
  await advance(50);
  click('Sales');
  await advance(5000);
  expect(rpc).toHaveBeenCalledTimes(1);
  expect(host.querySelector('.mw-feature')?.textContent).toContain('Dec 15–21');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('1 of 1');
  expect(host.textContent).not.toContain('Trying once more');
});

it('asks for the selected pair and cancels a slow year comparison without relabeling the cached week', () => {
  client.removeQueries({queryKey:['market_weekend_read',sunday,'bat','sales_year']});
  const abortSignal = vi.fn((signal: AbortSignal) => new Promise<never>((_,reject) => {
    signal.addEventListener('abort', () => reject(signal.reason), {once:true});
  }));
  rpc.mockReturnValue({abortSignal});
  open('&measure=sales');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('Dec 15–21');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('1 of 1');
  select('Compare sales with','year');
  expect(rpc).toHaveBeenCalledExactlyOnceWith('market_weekend_read',{p_source:'bat',p_sunday:sunday,p_view:'sales_year'});
  expect(host.textContent).toContain('Reading the two weeks');
  expect(host.querySelector('h1')).toBeNull();
  select('Compare sales with','prior');
  expect(abortSignal.mock.calls[0][0].aborted).toBe(true);
  expect(host.querySelector('.mw-feature')?.textContent).toContain('Dec 15–21');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('1 of 1');
  expect(host.querySelector('.mw-feature')?.textContent).not.toContain('2023');
});

it('answers the seasonal question with year-ago outcomes without carrying over the bid filters', () => {
  open('&side=prior&show=missing');
  click('Sales');
  select('Compare sales with','year');
  expect(params().get('measure')).toBe('sales');
  expect(params().get('compare')).toBe('year');
  expect(params().has('side') || params().has('show')).toBe(false);
  expect(host.textContent).toContain('Dec 22–28, 2023');
  expect(host.querySelector('.mw-counts summary')?.textContent).toBe('$10K · USD confirmed for 1 of 1 sale');
  const pair = sales('year');
  const earlier = pair.totals.find(t => t.key === 'year' && !t.make)!;
  const current = pair.totals.find(t => t.key === 'current' && !t.make)!;
  const reading = shareReading(pair,earlier,current);
  expect(reading).toContain('1 of 2 known results)');
  expect(reading).toContain('1 of 1 known result)');
  click('Bidding');
  expect(params().has('compare')).toBe(false);
  expect(rpc).not.toHaveBeenCalled();
});

it.each(['2026-12-2','2024-12-28','2024-13-40','2026-12-27',''])('repairs the date %s, names the replacement and keeps working navigation', week => {
  open('&measure=sales&compare=year&brand=Ferrari',week);
  expect(host.querySelector('[role=status]')?.textContent).toContain('Showing Dec 29, 2024');
  expect(params().get('week')).toBe(sunday);
  expect(params().get('brand')).toBe('Ferrari');
  expect(host.querySelector('h1')?.textContent).toBe('Share sold');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('Dec 22–28, 2023');
  expect(host.textContent).not.toContain('Unknown weekend');
  expect(host.querySelector<HTMLButtonElement>('[aria-label="Previous weekend"]')?.disabled).toBe(false);
  expect(host.querySelector<HTMLButtonElement>('[aria-label="Next weekend"]')?.disabled).toBe(true);
  expect(rpc).not.toHaveBeenCalled();
});

it('puts a measured pair ahead of controls and evidence, with no prose heading or promoted auctions', () => {
  loadPace();
  open();
  const elements = [...host.querySelectorAll('h1,.mw-pace,.mw-navigation,.mw-counts,.mw-inventory,.mw-auctions')];
  expect(elements.map(el => el.className)).toEqual(['k-measure','mw-pace','mw-navigation','mw-counts','mw-inventory','mw-auctions']);
  expect(host.querySelectorAll('.mw-reading .k-figure')).toHaveLength(1);
  expect(host.querySelector('.mw-pace .k-figure')?.textContent).toBe('1.00');
  expect(host.querySelector('.mw-delta')?.textContent).toBe('+50%');
  expect(host.querySelectorAll('.mw-plot polyline')).toHaveLength(2);
  expect(host.querySelector('.mw-reading img,.mw-tile')).toBeNull();
  expect(host.querySelector('.mw-inventory summary')?.textContent).toContain('8 → 4-50%');
  expect(host.querySelector('details.mw-counts[open]')).toBeNull();
  click('Sales');
  expect(host.querySelector('h1')?.textContent).toBe('Share sold');
  expect(host.querySelector('.mw-feature .k-figure')?.textContent).toBe('50.0%');
  expect(host.querySelector('.mw-delta')?.textContent).toBe('-50.0 pts');
  expect(host.querySelector('.mw-feature .mw-track rect')?.getAttribute('width')).toBe('50');
  expect(host.querySelector('.mw-feature')?.textContent).toContain('Excludes 1 unknown result');
  expect(host.querySelector('.mw-inventory,.mw-pace')).toBeNull();
  expect(host.querySelector('.mw-counts')?.textContent).toContain('Dec 15–21 · USD confirmed for 0 of 1 sale.');
  click('Share sold · Dec 22–28 · 50.0%');
  expect(params().get('show')).toBe('known');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(2);
  expect(host.querySelector('.mw-auctions')?.textContent).not.toContain('Result unknown');
});

it('retains repeated slider steps while the route catches up, then follows history', () => {
  const story = decodeWeekend(paced(),sunday,'bids','bat');
  if (story.view !== 'bids') throw new Error('Expected bids');
  const current = story.totals.find(t => t.key === 'current' && !t.make)!;
  const prior = story.totals.find(t => t.key === 'prior' && !t.make)!;
  const pin = vi.fn();
  const render = (hour: number) => act(() => root.render(<MarketWeekendPace
    current={current.hours!} reference={prior.hours!} currentLots={current.lots} referenceLots={prior.lots}
    currentDate={story.periods[1]} referenceDate={story.periods[0]} hour={hour} pin={pin} open={vi.fn()} />));
  render(0);
  const slider = host.querySelector<HTMLInputElement>('.mw-plot input')!;
  const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value')!.set!;
  for (let i=1; i<=24; i++) {
    act(() => {
      set.call(slider,String(slider.valueAsNumber + 1));
      slider.dispatchEvent(new Event('input',{bubbles:true}));
    });
  }
  expect(slider.value).toBe('24');
  expect(pin).toHaveBeenLastCalledWith(24);
  render(24);
  render(48);
  expect(slider.value).toBe('48');
});

it('shows only contributing posts at an elapsed hour and returns to the full 48h', () => {
  loadPace();
  open('&hour=24&show=missing');
  const range = () => host.querySelector<HTMLInputElement>('.mw-plot input')!;
  expect(range().getAttribute('aria-valuetext')).toContain('24 hours.');
  expect(host.querySelector('.mw-pace .k-figure')?.textContent).toBe('0.50');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(1);
  expect(host.querySelectorAll('.mw-row .mw-line rect')).toHaveLength(1);
  expect(host.querySelector('.mw-counts,.mw-delta')).toBeNull();
  act(() => host.querySelector<HTMLButtonElement>('.mw-row button')!.click());
  expect(host.querySelector('.mw-detail')?.textContent).not.toContain('bidder account');
  expect(host.querySelector('.mw-detail')?.textContent).not.toContain('Last bid');
  expect(params().get('hour')).toBe('24');
  act(() => host.querySelector<HTMLButtonElement>('.mw-sample:last-child')!.click());
  expect(params().get('side')).toBe('prior');
  expect(params().has('lot')).toBe(false);
  expect(host.textContent).toContain('No recorded bids by this hour.');
  click('Full weekend');
  expect(params().has('hour')).toBe(false);
  expect(host.querySelectorAll('.mw-row')).toHaveLength(3);
  expect(range().value).toBe('48');
  expect([null,'0','24','47','-1','1.2','x','99',''].map(throughHour)).toEqual([48,0,24,47,48,48,48,48,48]);
});

it('holds back a claim when the counts are all late, including a cached response with no capture status', () => {
  const raw = structuredClone(fixture.bids);
  for (const t of raw.totals) if (t.key === 'current') t.late = 2;
  raw.lots[0].late = 2;
  client.setQueryData(['market_weekend_read',sunday,'bat','bids'],decodeWeekend(raw,sunday,'bids','bat'));
  open('&hour=24&brand=Ferrari');
  expect(host.querySelector('.mw-gap')?.textContent).toContain('every recorded bid arrived after the cutoff');
  expect(host.querySelector('.mw-feature,.mw-pace,.mw-delta')).toBeNull();
  expect(host.querySelector('.mw-counts summary')?.textContent).toContain('Recorded counts');
  expect(host.querySelectorAll('.mw-row')).toHaveLength(2);
  expect(host.querySelector('.mw-metric button[aria-label^="Bids ·"]')?.parentElement?.lastElementChild?.textContent).toBe('—');
});

it('rejects a wrong hourly point even when the totals and rates still reconcile', () => {
  const raw = paced();
  raw.totals[0].hours[1] = [0,0];
  expect(() => decodeWeekend(raw,sunday,'bids','bat')).toThrow();
  raw.totals[0].hours = raw.totals[0].hours.slice(1);
  expect(() => decodeWeekend(raw,sunday,'bids','bat')).toThrow();
});

it('copies a dated Nuke selection without unrelated page parameters', async () => {
  const writeText = vi.fn().mockResolvedValue(undefined);
  vi.stubGlobal('navigator',{...navigator,clipboard:{writeText}});
  open('&brand=Ferrari&utm_source=test&unrelated=old');
  select('Filter auctions','quiet');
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
  expect(first.text).toContain('Ferrari · Dec 27–29 · 1.00 bids per vehicle (2 bids on 2 vehicles)');
  expect(first.text).not.toContain('Ferrari · Ferrari');
  expect(first.url).not.toContain('other');
  expect(first.url).not.toContain('utm_source');
  select('Filter auctions','quiet');
  click('1970 Ferrari Test 2, No bids recorded in 48h');
  await act(async () => { await click('Share'); });
  const picked = share.mock.calls[1][0];
  expect(picked.text).toBe('1970 Ferrari Test 2 · Dec 27–29 · No bids recorded in 48h');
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
