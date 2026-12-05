import { readFileSync } from 'node:fs';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { readListingSuggestions } from './listingSuggestions';
import type { CohortQuery } from './listingQuery';

const car = { id: '00000000-0000-4000-8000-000000000042' };
function cohort(vehicles: typeof car[] = [], areas: { key: string; label: string; count: number }[] = []) {
  return {
    total: vehicles.length,
    coverage_ready: true,
    area_level: 'state',
    vehicles,
    areas,
    coarse_count: 0,
    next_offset: null,
  };
}
type Request = CohortQuery & { p_limit: number; p_vehicle_ids?: string[] };
function fixture(reader: (request: Request) => ReturnType<typeof cohort>) {
  const calls: Request[] = [];
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string, init: RequestInit = {}) => {
      if (url.startsWith('/data/')) {
        return Response.json(
          JSON.parse(
            readFileSync(new URL('../../../public/data/us-states-10m.json', import.meta.url), 'utf8'),
          ),
        );
      }
      if (url.includes('/us_zctas?')) return Response.json([{ county_fips: '06037' }]);
      const request = JSON.parse(String(init.body)) as Request;
      calls.push(request);
      return Response.json(reader(request));
    }),
  );
  return calls;
}
afterEach(() => vi.unstubAllGlobals());
describe('geographic map suggestions', () => {
  it('uses the recorded ZIP parent before its state and preserves posting and local viewing membership', async () => {
    const calls = fixture((q) => cohort(q.p_county === '06037' ? [car] : []));
    const q = {
      p_zip: '90210',
      p_make: 'GM',
      p_body: 'truck' as const,
      p_year_min: 1975,
      p_year_max: 1976,
      p_posted_from: '2026-11-23T00:00:00Z',
      p_viewed: true,
    };
    const data = await readListingSuggestions(q, new AbortController().signal, [car.id]);
    expect(data?.scope).toBe('In the county mapped to ZIP 90210');
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject({
      p_state: 'CA',
      p_county: '06037',
      p_make: 'GM',
      p_body: 'truck',
      p_year_min: 1975,
      p_year_max: 1976,
      p_posted_from: q.p_posted_from,
      p_vehicle_ids: [car.id],
      p_limit: 6,
    });
    expect(calls[0]).not.toHaveProperty('p_zip');
  });
  it('prefers a Census-bordering state with records over a larger distant population', async () => {
    const calls = fixture((q) =>
      q.p_state ? cohort([car]) : cohort([car], [
        { key: 'CA', label: 'California', count: 50 },
        { key: 'WY', label: 'Wyoming', count: 2 },
        { key: 'UT', label: 'Utah', count: 7 },
      ])
    );
    const data = await readListingSuggestions(
      { p_state: 'CO', p_year_min: 1971 },
      new AbortController().signal,
    );
    expect(data?.scope).toBe('In Utah, bordering Colorado');
    expect(calls.map((q) => [q.p_state, q.p_limit])).toEqual([[undefined, 6], ['UT', 6]]);
  });
  it('labels national suggestions when the state shares no boundary with the represented states', async () => {
    const calls = fixture(() => cohort([car], [{ key: 'CA', label: 'California', count: 1 }]));
    const data = await readListingSuggestions(
      { p_state: 'HI', p_year_min: 1970 },
      new AbortController().signal,
    );
    expect(data?.scope).toBe('Across the United States');
    expect(calls).toHaveLength(1);
  });
});
