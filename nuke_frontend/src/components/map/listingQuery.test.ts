import { describe, expect, it, vi } from 'vitest';
import {
  listingParams,
  listingQueryFromParams,
  parseListingSearch,
  postedWindow,
  readListingCohort,
  viewedMembers,
} from './listingQuery';
import { readZip } from './oneMapService';

describe('listing searches and reachable records', () => {
  const now = new Date('2026-12-04T15:40:00Z');
  it.each([
    '1975–76 GM trucks in Colorado',
    '1975-6 GM pickups in CO',
    '1975 through 1976 General Motors trucks from Colorado',
  ])('preserves the full query in %s', (text) => {
    const q = parseListingSearch(text);
    expect(q).toMatchObject({ p_state: 'CO', p_year_min: 1975, p_year_max: 1976, p_make: 'GM', p_body: 'truck' });
    expect(listingQueryFromParams(listingParams(q))).toEqual(q);
  });
  it('uses the previous calendar week only for posting evidence and retains filters on drill', () => {
    const trucks = parseListingSearch('show me all the trucks in the USA');
    expect(trucks.p_body).toBe('truck');
    const co = parseListingSearch('Colorado', trucks);
    expect(parseListingSearch('1975–76 GM posted last week', co, now)).toMatchObject({
      p_body: 'truck',
      p_make: 'GM',
      p_state: 'CO',
      p_year_min: 1975,
      p_year_max: 1976,
      p_posted_from: '2026-11-23T00:00:00.000Z',
      p_posted_before: '2026-11-30T00:00:00.000Z',
    });
    expect(postedWindow('rolling', now)).toEqual({
      p_posted_from: '2026-11-28T00:00:00.000Z',
      p_posted_before: '2026-12-05T00:00:00.000Z',
    });
    const viewed = parseListingSearch('I viewed last week', co, now);
    expect(viewed.p_viewed_from).toBe('2026-11-23T00:00:00.000Z');
    expect(viewed.p_posted_from).toBeUndefined();
    expect(() => parseListingSearch('red long bed in Colorado')).toThrow(/Unrecognized/);
  });
  it('applies viewing dates to local IDs and posting dates independently, without caching history', async () => {
    const id = '11111111-1111-4111-8111-111111111111';
    const query = parseListingSearch('I saw a 1975-6 GM truck last week posted in Colorado', {}, now);
    expect(query).toMatchObject({ p_year_min: 1975, p_year_max: 1976, p_state: 'CO', p_viewed: true });
    expect(query.p_posted_from).toBeUndefined();
    const history = [{ vehicleId: id, timestamp: Date.parse('2026-11-28') }, {
      vehicleId: id,
      timestamp: Date.parse('2026-11-26'),
    }, { vehicleId: '22222222-2222-4222-8222-222222222222', timestamp: Date.parse('2026-12-01') }];
    const members = viewedMembers(query, history);
    expect(members).toEqual([id]);
    expect(listingParams(query).toString()).not.toContain(id);
    const fetch = vi.fn().mockImplementation(() =>
      Promise.resolve(
        new Response(JSON.stringify({
          total: 1,
          areas: [],
          coarse_count: 1,
          area_level: 'county',
          vehicles: [],
          next_offset: null,
          coverage_ready: true,
          as_of: null,
        })),
      )
    );
    vi.stubGlobal('fetch', fetch);
    try {
      await readListingCohort(query, 0, new AbortController().signal, []);
      expect(fetch).not.toHaveBeenCalled();
      await readListingCohort(query, 0, new AbortController().signal, members);
      await readListingCohort(query, 0, new AbortController().signal, members);
      expect(fetch).toHaveBeenCalledTimes(2);
      const [url, init] = fetch.mock.calls[0];
      expect(url).not.toContain(id);
      expect(init.cache).toBe('no-store');
      expect(JSON.parse(init.body)).toMatchObject({ p_vehicle_ids: [id], p_make: 'GM', p_state: 'CO' });
      expect(init.body).not.toContain('viewed');
      const both = parseListingSearch('I viewed last week and posted last 7 days', {}, now);
      expect(both.p_viewed_from).toBe('2026-11-23T00:00:00.000Z');
      expect(both.p_posted_from).toBe('2026-11-28T00:00:00.000Z');
    } finally {
      vi.unstubAllGlobals();
    }
  });
  it.each([
    'I saw a 1975-6 GM truck last week in Colorado',
    'last week I saw a 1975-6 GM truck in Colorado',
    'I know I saw this 1975-6 GM truck last week and it was posted in Colorado',
  ])('uses the visit date when the driver remembers %s', (search) => {
    const q = parseListingSearch(search, {}, now);
    expect(q).toMatchObject({
      p_year_min: 1975, p_year_max: 1976, p_state: 'CO', p_make: 'GM', p_body: 'truck',
      p_viewed: true, p_viewed_from: '2026-11-23T00:00:00.000Z', p_viewed_before: '2026-11-30T00:00:00.000Z',
    });
    expect(q.p_posted_from).toBeUndefined();
  });
  it('replaces the previous place when typing a new ZIP and keeps vehicle filters', () => {
    const previous = { p_state: 'CO', p_county: '08031', p_city: 'Denver', p_body: 'truck' as const };
    expect(parseListingSearch('90210', previous)).toEqual({ p_zip: '90210', p_body: 'truck' });
    const named = parseListingSearch('90210 California', previous);
    expect(named).toMatchObject({ p_state: 'CA', p_zip: '90210', p_body: 'truck' });
    expect(named.p_county).toBeUndefined();
  });
  it('resets a prior GM/Colorado search for all US trucks, and handles Alaska, Hawaii and West Virginia', () => {
    const colorado = parseListingSearch('1975-6 GM trucks in Colorado');
    expect(parseListingSearch('all trucks in the USA', colorado)).toEqual(
      expect.objectContaining({ p_body: 'truck' }),
    );
    expect(parseListingSearch('all trucks in the USA', colorado).p_make).toBeUndefined();
    for (const [name, code] of [['Alaska', 'AK'], ['Hawaii', 'HI'], ['West Virginia', 'WV']]) {
      expect(parseListingSearch(name).p_state).toBe(code);
    }
    expect(listingQueryFromParams(new URLSearchParams())).toEqual({});
    expect(() => listingQueryFromParams(new URLSearchParams('posted_before=nonsense'))).toThrow(/valid map date/);
  });
  it('requests exactly the UTC days shown for ZIP location evidence', async () => {
    const fetch = vi.fn().mockResolvedValue(new Response('[]'));
    vi.stubGlobal('fetch', fetch);
    try {
      await readZip('80202', '08031', '2026-11-04', '2026-12-04');
      const p = new URL(fetch.mock.calls[0][0]).searchParams;
      expect(p.getAll('observed_at')).toEqual(['gte.2026-11-04T00:00:00Z', 'lt.2026-12-05T00:00:00.000Z']);
    } finally {
      vi.unstubAllGlobals();
    }
  });
});
