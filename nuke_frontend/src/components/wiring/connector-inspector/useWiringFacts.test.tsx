// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import { useWiringFacts, type WiringFacts } from './useWiringFacts';

// The API as it is: one answer holds at most 1,000 rows, whatever is asked, and does not say that there were more.
const api = vi.hoisted(() => ({ rows: [] as unknown[], error: null as null | { message: string }, order: '' }));
vi.mock('../../../lib/supabase', () => ({
  supabase: {
    from: () => {
      let from = 0, to = Infinity;
      const q: any = {
        order: (c: string) => { api.order = c; return q; },
        range: (a: number, b: number) => { from = a; to = b; return q; },
        limit: (n: number) => { to = n - 1; return q; },
        then: (ok: (v: unknown) => unknown) => Promise.resolve(api.error ? { data: null, error: api.error }
          : { data: api.rows.slice(from, Math.min(to + 1, from + 1000)), error: null }).then(ok),
      };
      for (const m of ['select', 'eq']) q[m] = () => q;
      return q;
    },
  },
}));

async function read(): Promise<WiringFacts> {
  (globalThis as any).IS_REACT_ACT_ENVIRONMENT = true;
  let seen: WiringFacts | undefined;
  const Probe = () => { seen = useWiringFacts('car'); return null; };
  const root = createRoot(document.createElement('div'));
  await act(async () => { root.render(<Probe />); });
  await act(async () => { await new Promise((r) => { setTimeout(r, 0); }); });
  await act(async () => { root.unmount(); });
  return seen!;
}

it('reads the facts past one answer of the API, in the order of their id', async () => {
  api.error = null;
  api.rows = Array.from({ length: 1003 }, (_, i) => ({ id: String(i), structured_data: { wire_id: `W${i}`, value: i }, source: null }));
  const f = await read();
  expect([f.loaded, f.error, f.total, api.order]).toEqual([true, null, 1003, 'id']);
  expect(f.byWire.w1002[0].value).toBe('1002');
});

it('says so when the facts cannot be read', async () => {
  api.error = { message: 'no answer' };
  const f = await read();
  expect([f.loaded, f.error, f.total]).toEqual([true, 'no answer', 0]);
});
