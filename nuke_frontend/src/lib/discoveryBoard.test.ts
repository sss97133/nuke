import type { VercelRequest, VercelResponse } from '@vercel/node';
import { afterEach, describe, expect, it, vi } from 'vitest';
import handler from '../../api/discovery';
import { discoveryRequests, publicBoard } from './discoveryBoard';
import { PULSE_COLUMNS, readPulseAuctions } from '../pages/market/useMarketPulse';

vi.mock('./supabase', () => ({ supabase: {} }));
const now = Date.now();
const at = (hours: number) => new Date(now + hours * 3600000).toISOString();
const entry = (title: string, hours = 30) => ['id', 1960, 'Ford', 'Galaxie', 1000, at(hours), at(-1), at(-10),
  'photo', true, 'url', title, null, null, null, null, null, 'extra'];
const source = { columns: [...PULSE_COLUMNS, 'new_field'], synced_at: at(-0.2), auctions: [
  entry('Ordinary car later'), entry('Ordinary car closing soon', 3), entry('10-Mile 1960 Ford Galaxie'),
  entry('25-Years-Owned 1960 Ford Galaxie'), entry('1960 Ford Galaxie Project', -2),
] };

afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('fixed anonymous projections', () => {
  it('uses the existing board decoder, preserves the clock and drops unrelated lots and new fields', () => {
    const data = publicBoard('auctions', source, now);
    const decoded = readPulseAuctions(data);
    expect(decoded.syncedAt).toBe(Date.parse(source.synced_at));
    expect(decoded.auctions.map(l => l.title)).toEqual([
      'Ordinary car closing soon', '10-Mile 1960 Ford Galaxie', '25-Years-Owned 1960 Ford Galaxie',
    ]);
    expect(JSON.stringify(data)).not.toContain('extra');
    expect(() => publicBoard('auctions', { ...source, columns: [] }, now)).toThrow();
    expect(() => readPulseAuctions({ ...source, columns: ['model', ...PULSE_COLUMNS.slice(1)] })).toThrow();
  });

  it('omits coordinates and unknown payload fields, keeping the disclosure and price sample', () => {
    const ad = { vehicle_id: 'car', lat: 1, lng: 2, raw_text: 'private', title_status: 'missing',
      position: { family: 'Galaxie', asked: { n: 12, by_source: { House: 12 }, ignored: 'unneeded' } } };
    expect(JSON.parse(JSON.stringify(publicBoard('classifieds', { as_of: at(-1), rows: [ad] }, now)))).toEqual({
      as_of: at(-1), rows: [{ vehicle_id: 'car', title_status: 'missing',
        position: { family: 'Galaxie', asked: { n: 12, by_source: { House: 12 } }, sold: null } }],
    });
  });
});

async function invoke(method: string, query: Record<string, unknown>, error = false, data: unknown = source) {
  vi.stubEnv('SUPABASE_URL', 'https://test.example');
  vi.stubEnv('SUPABASE_PUBLISHABLE_KEY', 'publishable');
  const upstream = vi.fn().mockResolvedValue(error ? new Response('', { status: 500 }) : Response.json(data));
  vi.stubGlobal('fetch', upstream);
  const headers: Record<string,string> = {};
  let status = 0;
  let result: unknown;
  const response = {
    status(n: number) { status = n; return this; },
    setHeader(name: string, value: string) { headers[name] = value; },
    end() {}, json(value: unknown) { result = value; },
  };
  await handler({ method, query, headers: { cookie: 'unused', authorization: 'unused' } } as unknown as VercelRequest,
    response as unknown as VercelResponse);
  return { upstream, status, headers, result };
}

describe('discovery response', () => {
  it('caches a successful public projection with the fixed RPC only', async () => {
    const r = await invoke('GET', { pool: 'auctions' });
    expect(r.status).toBe(200);
    expect(r.headers['Cache-Control']).toBe('public, max-age=0, s-maxage=90, stale-while-revalidate=60, stale-if-error=1200');
    expect(r.upstream).toHaveBeenCalledOnce();
    expect(r.upstream).toHaveBeenCalledWith('https://test.example/rest/v1/rpc/market_pulse_live', expect.objectContaining({
      headers: { 'Content-Type': 'application/json', apikey: 'publishable' },
      body: JSON.stringify(discoveryRequests.auctions.body),
    }));
    expect(JSON.stringify(r.result)).not.toContain('extra');
  });

  it('shares one public project sample and drops ad text, metadata and incidental fields', async () => {
    const input = {
      method: 'classified_projects_v1', as_of: at(-0.2), window_hours: 72,
      coverage: { priced: 28, sampled: 16, regions: 2, with_photo: 12, with_account: 9, with_signal: 5, assessed: 2,
        matching: 1, by_source: { facebook_marketplace: 1, other: 'private' }, by_call: { donor: 1 }, internal: 'private' },
      rows: [{ year: 1986, content_text: 'private', position: { family: 'private' },
        project: { call: 'donor', seller: 'parts_only', whole: true, facts: ['frame'], priority: 1, by_price: true,
          by_share: false, matched_by: 'item', method: 'fb_direct_input', recorded_at: at(-1), ingested_at: at(-1),
          metadata: 'private' } }],
    };
    const r = await invoke('GET', { pool: 'projects' }, false, input);
    expect(r.status).toBe(200);
    expect(r.headers['Cache-Control']).toContain('s-maxage=600');
    expect(JSON.stringify(r.result)).not.toContain('private');
    expect(r.upstream).toHaveBeenCalledOnce();
    expect(r.upstream).toHaveBeenCalledWith('https://test.example/rest/v1/rpc/classified_ask_finds', expect.objectContaining({
      headers: { 'Content-Type': 'application/json', apikey: 'publishable' },
      body: JSON.stringify({ p_low_ask: false, p_ebay_private: false, p_hours: 72, p_min_taste: null,
        p_sort: 'projects', p_limit: 200, p_offset: 0 }),
    }));
    expect(() => publicBoard('projects', { ...input, rows: [] }, now)).toThrow();
    expect(() => publicBoard('projects', { ...input, method: 'unknown' }, now)).toThrow();
    expect(() => publicBoard('projects', { ...input, rows: [{ project: { ...input.rows[0].project, facts: ['private'] } }] }, now)).toThrow();
    const filtered = await invoke('GET', { pool: 'projects', seller: 'only' }, false, input);
    expect(filtered.status).toBe(400);
    expect(filtered.upstream).not.toHaveBeenCalled();
  });

  it('rejects unknown requests before the database read, without caching an error', async () => {
    for (const [method, query, code] of [
      ['POST', { pool: 'auctions' }, 405], ['GET', { pool: 'unrelated' }, 400],
      ['GET', { pool: 'classifieds', p_lat: 1 }, 400], ['GET', { pool: ['auctions', 'classifieds'] }, 400],
    ] as const) {
      const r = await invoke(method, query);
      expect(r.status).toEqual(code);
      expect(r.upstream).not.toHaveBeenCalled();
      expect(r.headers['Cache-Control']).toEqual('no-store');
    }
    vi.spyOn(console, 'error').mockImplementation(() => {});
    const failure = await invoke('GET', { pool: 'classifieds' }, true);
    expect(failure.status).toBe(502);
    expect(failure.headers['Cache-Control']).toEqual('no-store');
    expect(failure.upstream).toHaveBeenCalledOnce();
  });
});
