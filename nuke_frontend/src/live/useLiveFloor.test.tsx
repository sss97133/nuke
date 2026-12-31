// @vitest-environment jsdom
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const asked = vi.hoisted(() => ({ since: [] as string[], landed: 0, channel: vi.fn(), rows: vi.fn() }));
vi.mock('./offers', () => ({ getOfferCounts: async () => ({}) }));
vi.mock('../lib/supabase', () => ({ supabase: {
  rpc: (...args: unknown[]) => asked.rows(...args), channel: asked.channel,
  from: () => ({ select: (_columns: string, options?: { count: string; head: boolean }) => options
    ? { gt: async (_column: string, since: string) => { asked.since.push(since); return { count: asked.landed }; } }
    : { in: () => Object.assign(Promise.resolve({ data: [] }), { eq: async () => ({ data: [] }) }) } }),
} }));
import { useLiveFloor } from './useLiveFloor';

let root: Root, state: DocumentVisibilityState, floor: ReturnType<typeof useLiveFloor>;
const Floor = () => { floor = useLiveFloor(); return null; };
const turn = (to: DocumentVisibilityState, ms = 0) => act(async () => { state = to; document.dispatchEvent(new Event('visibilitychange')); await vi.advanceTimersByTimeAsync(ms); });

beforeEach(async () => {
  (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers({ now: new Date('2026-12-31T12:00:00Z') }); state = 'visible'; asked.since = []; asked.landed = 0;
  asked.rows.mockResolvedValue({ data: [{ id: 'car' }], error: null });
  vi.spyOn(document, 'visibilityState', 'get').mockImplementation(() => state);
  root = createRoot(document.createElement('div'));
  await act(async () => root.render(<Floor />));
});
afterEach(async () => { await act(async () => root.unmount()); vi.useRealTimers(); vi.restoreAllMocks(); });

it('counts what landed since the floor was read when the person comes back, and starts again after a refresh', async () => {
  expect(floor.rows.map(row => row.id)).toEqual(['car']);
  asked.landed = 3;
  await turn('hidden', 120_000); await turn('visible');
  expect([floor.newCount, asked.since]).toEqual([3, ['2026-12-31T12:00:00.000Z']]);
  await act(async () => { await floor.refresh(); });
  expect(floor.newCount).toBe(0);
  asked.landed = 0;
  await turn('hidden', 60_000); await turn('visible');
  expect([floor.newCount, asked.since.at(-1)]).toEqual([0, '2026-12-31T12:02:00.000Z']);
  expect(asked.channel).not.toHaveBeenCalled();
});
