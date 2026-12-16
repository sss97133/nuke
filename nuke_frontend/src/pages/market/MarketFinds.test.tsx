// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { it, expect, vi } from 'vitest';
import { listingTerms } from './ListingSummary';
import { listingPrice } from './listingLabels';
import { currentLead, rankFinds, remember } from './finds';
import { readAskBoard, type AskRow } from './useAskBoard';
import { sourceLink } from './useCapturedListings';
import { useFindsHistory, useNoteLook } from './useFinds';
import MarketFinds from './MarketFinds';

const viewer = vi.hoisted(() => ({ id: 'one', loading: false }));
const rpc = vi.hoisted(() => vi.fn());
vi.mock('../../lib/supabase', () => ({ supabase: { rpc } }));
vi.mock('../../hooks/useAuth', () => ({ useAuth: () => ({ user: viewer.id ? viewer : null, loading: viewer.loading }) }));

const now = Date.now();
const iso = (hours: number) => new Date(now + hours * 3600000).toISOString();
function ad(id: string, make: string, model: string, year = 1970, source = 'craigslist'): AskRow {
  const sample = { n: 20, thin: false, p25: 18000, p50: 24000, p75: 29000, at_or_below: 0,
    as_of: iso(-3), year_from: year, year_to: year, by_source: {} };
  return { event_id: 'e' + id, vehicle_id: id, source, make, model, year,
    image: 'https://example.test/' + id, witnessed_at: iso(-2), live_until: iso(2), low_ask_until: iso(1),
    url: 'https://www.craigslist.org/view/d/charger/abcd1234', asking_price: 10000,
    position: { family: model, family_id: model, basis: 'asked', asked: sample, sold: { ...sample } } } as AskRow;
}
const charger = ad('4', 'Dodge', 'Charger');
const rows = [ad('1','Ford','F-100'),ad('2','GMC','Jimmy'),ad('3','Chevrolet','K10'),charger];

it('preserves the seller’s exact fixed price on compact and expanded listings', () => {
  const price = { asking_price: 3499.99, price_kind: 'buy_it_now' };
  expect(listingPrice(price)).toBe('$3,499.99 Buy It Now');
  expect(listingPrice(price, true)).toBe(listingPrice(price));
  expect(listingPrice({ asking_price: 5700 })).toBe('$5,700 asking');
  expect(listingPrice({ asking_price: null })).toBe('Unpriced');
});

it('does not rank inventory from which the reader withheld a price comparison', () => {
  const parts = { ...charger, condition: 'for parts only', position: null, low_ask_until: null };
  const whole = { ...rows[2], condition: 'parts truck' };
  expect(currentLead(parts, now)).toBe(false);
  expect(rankFinds([parts, whole], [], now).map(c => c.row)).toEqual([whole]);
});

it('requires a current fixed price and two adequate ordered comparisons', () => {
  expect(currentLead(charger, now)).toBe(true);
  for (const bad of [{ low_ask_until:null }, { low_ask_until:iso(0) }, { live_until: iso(0) },{ witnessed_at: iso(-73) },{ witnessed_at: iso(1) },
    { price_kind: 'bid' },{ source: 'ebay_motors' },{ asking_price: 1234 },{ asking_price: 18000 },{ image: null }]) {
    expect(currentLead({ ...charger, ...bad }, now)).toBe(false);
  }
  for (const field of ['asked','sold'] as const) {
    for (const bad of [{ year_from: 1968 }, { thin: true }, { n: 4 }, { p50: null }, { p75: 2 }, { as_of: iso(-169) }]) {
      const position = { ...charger.position!, [field]: { ...charger.position![field], ...bad } };
      expect(currentLead({ ...charger, position }, now)).toBe(false);
    }
  }
  expect(currentLead({ ...charger, position: { ...charger.position!, asked: { ...charger.position!.asked!, at_or_below: 3 } } }, now)).toBe(false);
});

it('learns from an open, deduplicates the car and forgets old examples', () => {
  const interest = { id: 'auction', make: 'DODGE', model: ' charger ' };
  const history = remember(remember([], interest, now), interest, now);
  expect(history).toHaveLength(1);
  expect(rankFinds(rows, [], now, 3).map(p => p.row)).not.toContain(charger);
  expect(rankFinds(rows, history, now)[0].row).toBe(charger);
  expect(rankFinds([...rows, charger], history, now)).toHaveLength(4);
  expect(rankFinds(rows, remember(history,{ ...interest, id:'4' },now),now)).toHaveLength(3);
  expect(rankFinds(rows,[{ ...history[0], at:now-7*86400000 }],now)[0].row).toBe(rows[0]);
  expect(rankFinds(rows,history,now+2*3600000)).toEqual([]);
});

it('recognizes the era of the opened car while keeping condition warnings and exploration', () => {
  const corvette = (year: number) => ad(String(year), 'Chevrolet', 'Corvette', year);
  const project: AskRow = { ...corvette(1972), odometer: 'rolled_over' };
  const newer = corvette(1999), modern = corvette(2024);
  const pool = [newer, modern, project, charger];
  const open = (year: number) => remember([], { id: 'lot', make: 'Chevrolet', model: 'Corvette', year }, now);
  const first = (year: number) => rankFinds(pool, open(year), now, 3)[0].row;
  expect(first(1967)).toBe(project);
  expect(first(2001)).toBe(newer);
  expect(first(2023)).toBe(modern);
  expect(rankFinds(pool, [], now, 3)[0].row).toBe(newer);
  const mixed = remember(open(1967), { id: 'another', make: 'Toyota', year: 2024 }, now);
  expect(rankFinds(pool, mixed, now, 3)[0].row).toBe(project);
  expect(rankFinds(pool, open(1967), now, 3).map(p => p.row)).toContain(charger);
  expect(first(1967).odometer).toBe('rolled_over');
  expect(listingTerms(first(1967))).toContain('odometer rolled over');
});

it('does not turn a classic Charger open into a preference for a late Dodge van', () => {
  const interest = remember([], { id:'opened', make:'Dodge', model:'Charger', year:1970 }, now);
  const van = ad('van','Dodge','RAM 3500',1996);
  const modern = ad('new','Dodge','Charger',2020);
  const project = ad('dart','Dodge','Dart',1972);
  const other = ad('gto','Pontiac','GTO',1969);
  const pool = [van, modern, other, project];
  const picks = rankFinds(pool, interest, now);
  expect(picks[0].row).toBe(project);
  expect(picks.find(p => p.row === van)?.reason).toBeNull();
  expect(picks.find(p => p.row === modern)?.reason).toBeNull();
  expect(rankFinds([van, modern, other], interest, now)[0].row).toBe(other);
  const mixed = remember(interest, { id:'also', make:'Dodge', model:'Charger', year:2022 }, now);
  expect(rankFinds(pool, mixed, now)[0].row).toBe(modern);
  expect(rankFinds([van, charger, other], mixed, now).find(p => p.row === charger)?.reason).toBe('More Charger');
});

it('uses a nearby year when the family is missing and rewards a linked ad on ties', () => {
  const interest = remember([], { id:'opened', make:'Dodge', model:'Charger', year:1970 }, now);
  const sparse = ad('sparse','Chevrolet','Camaro',1969);
  const detailed = { ...ad('detail','Pontiac','GTO',1968), observation_id:'claim' };
  const remote = { ...ad('later','MINI','Cooper',2011,'ebay_motors'),
    seller_type:'private seller', price_kind:'buy_it_now' } as AskRow;
  const pool = [remote, sparse, detailed];
  expect(rankFinds(pool, [], now)[0].row).toBe(remote);
  const picks = rankFinds(pool, interest, now);
  expect(picks[0].row).toBe(detailed);
  expect(picks[0].reason).toBe('Within five model years');
  expect(picks.map(p => p.row)).toContain(sparse);
});

it('keeps a different source in view even after a strong run of interest', () => {
  const pool = [charger,ad('5','Dodge','Dart'),ad('6','Dodge','Coronet'),ad('7','Ford','Bronco',1968,'facebook_marketplace')];
  expect(rankFinds(pool,remember([],{ id:'make', make:'Dodge' },now),now,3).map(x=>x.row.model)).toEqual(['Charger','Dart','Bronco']);
});

it('only admits eBay item links and fails closed if the private selection contains an unknown or a dealer', async () => {
  const item = 'https://www.ebay.com/itm/123456789012';
  expect(sourceLink('ebay_motors',item)).toBe(item);
  for (const bad of [item+'?next=fake',item.replace('www.','login.'),item.replace('itm','usr'),item.replace('https','http')]) {
    expect(sourceLink('ebay_motors',bad)).toBeNull();
  }
  const query = { privateEbay:true, hours:72, sort:'newest' as const, band:false, point:null, radius:null, tier:null };
  const row = { ...charger, source:'ebay_motors', url:item, observation_id:'claim', seller_type:'private seller' };
  for (const change of [{ seller_type:'dealer' }, { seller_type:null }, { observation_id:null }, { source:'craigslist' }]) {
    rpc.mockReturnValueOnce({ abortSignal: async () => ({ data: { rows: [row,{ ...row, ...change }] } }) });
    await expect(readAskBoard(query)).rejects.toThrow('Private seller');
  }
  expect(rpc).toHaveBeenLastCalledWith('classified_ask_finds',expect.objectContaining({ p_low_ask:false,p_ebay_private:true,p_limit:60 }));
});

it('personalizes in place without another request and isolates history and seller preference per viewer', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  const client = new QueryClient();
  const host = document.createElement('div'), root = createRoot(host);
  const board = { rows, matching:4, population:{ asks:2023 } };
  for (const id of ['one','two']) {
    const key = 'nuke:finds:1:' + id;
    client.setQueryData(['live-ask-finds',key,false], board);
    client.setQueryData(['live-ask-finds',key,true], { ...board, rows: [], matching:0 });
  }
  rpc.mockClear();
  function Controls() {
    const note = useNoteLook(), history = useFindsHistory();
    return <><button onClick={() => note({ id:'sale', make:'Dodge', model:'Charger' })}>Open auction</button>
      <button onClick={() => history.setPrivateEbay(true)}>Private</button><MarketFinds /></>;
  }
  const draw = () => act(() => root.render(<MemoryRouter><QueryClientProvider client={client}><Controls /></QueryClientProvider></MemoryRouter>));
  const click = (selector: string) => act(() => host.querySelector<HTMLButtonElement>(selector)!.click());
  try {
    await draw();
    expect(host.textContent).not.toContain('Reset picks');
    await click('button');
    expect(host.querySelector('article button')?.ariaLabel).toContain('Charger');
    await click('article button');
    expect(host.textContent).toContain('20 recorded sales');
    expect(host.querySelector('article button')?.textContent).toContain('No ad details');
    expect(host.textContent).toContain('Check Craigslist for damage');
    client.setQueryData(['live-ask-finds','nuke:finds:1:one',false], {
      ...board, rows: rows.map(r => ({ ...r, observation_id:'detail' })),
    });
    await draw();
    expect(host.textContent).toContain('20 recorded sales');
    expect(host.textContent).not.toContain('No ad details');
    expect(host.querySelector('article button')?.getAttribute('aria-expanded')).toBe('true');
    viewer.id='two';
    await draw();
    expect(host.textContent).not.toContain('Reset picks');
    expect(host.textContent).not.toContain('recorded sales');
    await click('button:nth-child(2)');
    expect(host.textContent).toContain('Private eBay ads');
    viewer.id='one';
    await draw();
    expect(host.textContent).not.toContain('Private eBay ads');
    await click('.market-finds__history button');
    expect(host.textContent).not.toContain('Reset picks');
    expect(rpc).not.toHaveBeenCalled();
  } finally { await act(() => root.unmount()); client.clear(); vi.unstubAllGlobals(); }
});

it('lets the default Feed show two rows and compare the fifth car in place without a second request', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT',true);
  const client = new QueryClient();
  const host = document.createElement('div'), root = createRoot(host);
  const all = [...rows, ad('5','Opel','GT'), ad('6','Dodge','Dart'), ad('7','Jeep','CJ'), ad('8','Dodge','Coronet')];
  viewer.id = 'grid';
  client.setQueryData(['live-ask-finds','nuke:finds:1:grid',false], { rows: all, matching:8, population:{ asks:2023 } });
  rpc.mockClear();
  const draw = (feedGrid: boolean) => act(() => root.render(<MemoryRouter><QueryClientProvider client={client}>
    <MarketFinds feedGrid={feedGrid} />
  </QueryClientProvider></MemoryRouter>));
  const buttons = () => [...host.querySelectorAll<HTMLButtonElement>('article button')];
  try {
    await draw(false);
    const first = buttons().map(b => b.ariaLabel);
    expect(first).toHaveLength(3);
    await draw(true);
    expect(buttons()).toHaveLength(6);
    expect(buttons().slice(0,3).map(b => b.ariaLabel)).toEqual(first);
    const target = buttons()[4];
    await act(() => target.click());
    expect(buttons()[4]).toBe(target);
    expect(target.closest('article')?.nextElementSibling?.textContent).toContain('20 recorded sales');
    expect(new Set(buttons().map(b => b.ariaLabel)).size).toBe(6);
    await act(() => host.querySelector<HTMLButtonElement>('.market-finds__history button')!.click());
    expect(host.textContent).not.toContain('recorded sales');
    expect(buttons().slice(0,3).map(b => b.ariaLabel)).toEqual(first);
    expect(rpc).not.toHaveBeenCalled();
  } finally { viewer.id = 'one'; await act(() => root.unmount()); client.clear(); vi.unstubAllGlobals(); }
});

it('matches a punctuated model code to its declared family without crossing models or known keys', () => {
  const interest = remember([], { id: 'lot', make: 'Chevrolet', model: 'C-10', year: 1971 }, now);
  const sports = ad('sports', 'Chevrolet', 'Corvette', 1972);
  const pickup = ad('project', 'Chevrolet', 'C10', 1966);
  pickup.title_status = 'missing';
  const second = { ...pickup, model: 'c/10' };
  const top = (row: AskRow) => rankFinds([sports, row], interest, now)[0];
  expect(top(pickup).row).toBe(pickup);
  expect(top(second).reason).toBe('More C10');
  expect(top(second).row.title_status).toBe('missing');
  for (const model of ['K10', 'C20', 'C100', 'C/10 engine', 'C 1 0']) {
    expect(top({ ...pickup, model }).row).toBe(sports);
  }
  expect(top({ ...pickup, position: { ...pickup.position!, family: 'C20' } }).row).toBe(sports);
  expect(rankFinds([sports, pickup], [{ ...interest[0], family: 'other' }], now)[0].row).toBe(sports);
});
