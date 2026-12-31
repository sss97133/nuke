// @vitest-environment jsdom
import React, { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { useAnalysisSignals } from './useAnalysisSignals';

type Row = { id: string; widget_slug: string; label: string | null; severity: string; stale_at: string; dismissed_until: string | null };
const api = vi.hoisted(() => ({ rows: [] as unknown[] }));
// Answers like the data API: the filters the hook sends decide which rows come back.
vi.mock('../../../lib/supabase', () => ({
  supabase: { from: () => {
    let rows = [...api.rows] as Row[];
    const q: any = {
      select: () => q, eq: () => q, order: () => q,
      is: (k: keyof Row, v: null) => { rows = rows.filter(r => r[k] === v); return q; },
      gt: (k: keyof Row, v: string) => { rows = rows.filter(r => String(r[k]) > v); return q; },
      then: (done: (r: { data: Row[] }) => void) => Promise.resolve({ data: rows }).then(done),
    };
    return q;
  } },
}));

const row = (id: string, stale_at: string, label: string | null = 'stable'): Row =>
  ({ id, widget_slug: 'market-velocity', label, severity: 'info', stale_at, dismissed_until: null });

async function shown(rows: Row[]) {
  api.rows = rows;
  const root = createRoot(document.createElement('div'));
  let result: ReturnType<typeof useAnalysisSignals> | undefined;
  function Probe() { result = useAnalysisSignals('car'); return null; }
  try {
    await act(async () => { root.render(<Probe />); });
    await vi.waitFor(() => expect(result!.loading).toBe(false));
    return result!.signals.map(s => s.id);
  } finally { await act(async () => root.unmount()); }
}

beforeEach(() => { vi.useFakeTimers({ now: new Date('2026-12-31T10:00:00Z'), toFake: ['Date'] }); });
afterEach(() => { vi.useRealTimers(); });

it('shows a signal only while it holds by its own expiry', async () => {
  expect(await shown([row('april', '2026-04-15T06:31:54.000Z'), row('today', '2026-12-31T18:00:00.000Z'),
    row('unlabelled', '2026-12-31T18:00:00.000Z', null)])).toEqual(['today']);
});
it('shows none when every signal has expired', async () => {
  expect(await shown([row('april', '2026-04-15T06:31:54.000Z')])).toEqual([]);
});
