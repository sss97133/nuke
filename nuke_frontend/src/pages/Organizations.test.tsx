/** @vitest-environment jsdom */
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const db = vi.hoisted(() => ({ asked: [] as string[][], rows: [] as Record<string, unknown>[], count: 0, withCars: 0, error: null as unknown }));
vi.mock('../lib/supabase', () => ({ supabase: { from: () => {
  const calls: string[] = [];
  db.asked.push(calls);
  const read: Record<string, unknown> = { then: (done: (v: unknown) => unknown) => Promise.resolve(calls.some(c => c.startsWith('gt ')) ? { count: db.withCars, error: null }
    : calls[0].includes('"head":true') ? { count: 4552, error: null } : { data: db.error ? null : db.rows, count: db.count, error: db.error }).then(done) };
  for (const m of ['select', 'eq', 'gt', 'or', 'order', 'limit']) read[m] = (...a: unknown[]) => { calls.push(`${m} ${a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' ')}`); return read; };
  return read;
} } }));
vi.mock('../components/common/OrgLogo', () => ({ OrgLogo: () => null }));
import Organizations from './Organizations';

const org = (id: string, business_name: string, total_vehicles: number, business_type = 'auction_house') => ({ id, business_name, business_type, total_vehicles, created_at: '2026-01-01', is_tradable: false });
(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
let box: HTMLDivElement, root: Root;
beforeEach(() => {
  vi.useFakeTimers(); box = document.createElement('div'); document.body.append(box); root = createRoot(box);
  Object.assign(db, { asked: [], count: 4552, withCars: 301, error: null, rows: [{ ...org('1', 'Mecum Auctions', 193002), city: 'Not Provided', state: 'WI' }, org('2', 'Facebook Marketplace', 14545, 'marketplace'), org('3', 'Facebook Marketplace', 176599, 'collection'), org('4', 'A Quiet Shop', 0, 'garage')] });
});
afterEach(async () => { await act(async () => root.unmount()); box.remove(); vi.useRealTimers(); });
const open = async (at = '/org') => { await act(async () => root.render(<MemoryRouter initialEntries={[at]}><Organizations /></MemoryRouter>)); await act(async () => { await vi.advanceTimersByTimeAsync(400); }); };
const list = () => db.asked.filter(c => c.some(x => x.startsWith('limit'))).at(-1)!;

it('asks the database for the ones with the most cars, and says how many there are', async () => {
  await open();
  expect(list().filter(c => c.startsWith('order'))[0]).toBe('order total_vehicles {"ascending":false,"nullsFirst":false}');
  expect(box.textContent).toContain('4,552, 301 of them with cars on file');
  expect(box.textContent).toContain('4 of 4,552 shown');
  expect([...box.querySelectorAll('h3')].map(h => h.textContent)).toEqual(['Mecum Auctions', 'Facebook Marketplace', 'A Quiet Shop']);
  expect(box.querySelector('a[href="/org/3"]')).not.toBeNull();   // of two records with one name, the one with more cars
  expect(box.textContent).toContain('No cars on file yet');
  expect(box.textContent).not.toMatch(/GMV|MODERATE|STUB|PENDING DATA|Not Provided/);
});
it('searches all of them, not only the ones on the page', async () => {
  await open('/org?search=' + encodeURIComponent('rust, "gold"') + '&type=garage');
  expect(list()).toContain('eq business_type garage');
  expect(list().find(c => c.startsWith('or '))).toBe('or business_name.ilike.%rust%gold%,description.ilike.%rust%gold%,city.ilike.%rust%gold%,state.ilike.%rust%gold%');
});
it('says so when they could not be read, and reads again', async () => {
  db.error = { message: 'no' };
  await open();
  expect(box.querySelector('[role="alert"]')?.textContent).toContain('could not be read');
  db.error = null;
  await act(async () => box.querySelector<HTMLButtonElement>('[role="alert"] button')!.click()); await act(async () => { await vi.advanceTimersByTimeAsync(400); });
  expect(box.querySelector('[role="alert"]')).toBeNull();
});
