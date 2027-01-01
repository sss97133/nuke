import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { expectCar, fetchUnlessEmpty, forgetCars } from './emptyReads';

const car = '00000000-0000-0000-0000-000000000001', other = '00000000-0000-0000-0000-000000000002';
const url = (table: string, id = car) => `https://db.test/rest/v1/${table}?select=*&vehicle_id=eq.${id}`;
const json = { headers: { accept: 'application/json' } };
let sent: string[];
const has = (...names: string[]) => () => Promise.resolve({ data: names, error: null });
const read = async (table: string, init: RequestInit = json, id = car) => { const before = sent.length; const r = await fetchUnlessEmpty(url(table, id), init); return { went: sent.length > before, body: await r.text() }; };

beforeEach(() => { vi.useFakeTimers(); forgetCars(); sent = []; vi.stubGlobal('fetch', vi.fn(async (u: string) => { sent.push(u); return new Response('["row"]'); })); });
afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); });

describe('reads that would come back empty', () => {
  it('answers them here and sends the rest', async () => {
    expectCar(car, has('image_sets'));
    expect(await read('vehicle_documents')).toEqual({ went: false, body: '[]' });
    expect((await read('image_sets')).went).toBe(true);
    expect((await read('vehicle_images_public')).went).toBe(true);
    expect((await read('vehicle_documents', json, other)).went).toBe(true);
  });
  it('asks as before when nobody announced a car', async () => { expect((await read('vehicle_documents')).went).toBe(true); });
  it('asks as before when vehicle_has fails, says something else or is slow', async () => {
    for (const ask of [() => Promise.reject(new Error('down')), () => Promise.resolve({ data: null, error: { message: 'no such function' } }), () => Promise.resolve({ data: 'x', error: null })]) {
      forgetCars(); expectCar(car, ask); expect((await read('vehicle_documents')).went).toBe(true);
    }
    forgetCars(); expectCar(car, () => new Promise(() => undefined)); const slow = read('vehicle_documents');
    await vi.advanceTimersByTimeAsync(1200); expect((await slow).went).toBe(true);
  });
  it('stops after the page has loaded, and as soon as something is written', async () => {
    expectCar(car, has()); vi.setSystemTime(Date.now() + 5001); expect((await read('vehicle_documents')).went).toBe(true);
    forgetCars(); expectCar(car, has()); await fetchUnlessEmpty(url('vehicle_views'), { method: 'POST' }); expect((await read('vehicle_documents')).went).toBe(false);
    await fetchUnlessEmpty(url('vehicle_documents'), { method: 'POST' }); expect((await read('vehicle_documents')).went).toBe(true);
  });
  it('leaves single-row and counted reads alone', async () => {
    expectCar(car, has());
    expect((await read('vehicle_valuations', { headers: { accept: 'application/vnd.pgrst.object+json' } })).went).toBe(true);
    expect((await read('vehicle_documents', { headers: { prefer: 'count=exact' } })).went).toBe(true);
    expect((await read('vehicle_documents', { method: 'HEAD' })).went).toBe(true);
  });
});
