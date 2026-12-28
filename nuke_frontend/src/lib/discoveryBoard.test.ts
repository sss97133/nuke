import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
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

describe('public requests during application startup', () => {
  const html = readFileSync(new URL('../../index.html', import.meta.url), 'utf8');
  const script = html.match(/<script id="discovery-opening">([\s\S]*?)<\/script>/)?.[1];
  if (!script) throw Error('Missing discovery opening script');

  function start(url: string, mode = 'production', fail = false, appearance?: Record<string, string>) {
    const request = vi.fn<(url: string, init: RequestInit) => Promise<Response>>(async () => {
      if (fail) throw Error('offline');
      return new Response('ok');
    });
    const timer = vi.fn<(_expire: () => void, _ttl: number) => void>();
    const window = { fetch: request, AbortSignal, AbortController } as unknown as Window;
    const documentElement = { setAttribute: vi.fn(), removeAttribute: vi.fn() };
    const getItem = vi.fn((name: string) => appearance?.[name] ?? null);
    runInNewContext(script!.replace('%MODE%', mode), {
      document: { documentElement },
      localStorage: appearance && { getItem }, matchMedia: () => ({ matches: true }),
      Date: class extends Date { constructor() { super(2026, 11, 16, 8, 0); } },
      window, location: new URL(url, 'https://nuke.ag'), URLSearchParams, setTimeout: timer,
      fetch: request, AbortController, AbortSignal,
    });
    return { window, request, timer, documentElement, getItem };
  }

  it('restores the full readable homepage when the app cannot mount', () => {
    const { documentElement, timer } = start('/');
    expect(documentElement.setAttribute).toHaveBeenCalledWith('data-opening-discovery', '');
    const restore = timer.mock.calls.find(([, delay]) => delay === 4000);
    expect(restore).toBeDefined();
    restore![0]();
    expect(documentElement.removeAttribute).toHaveBeenCalledWith('data-opening-discovery');
    for (const url of ['/market', '/journal', '/?tab=market', '/?code=test', '/#signin', 'https://cars.nuke.ag/']) {
      const skipped = start(url, 'production', false, { themePreference: 'dark' });
      expect(skipped.documentElement.setAttribute).not.toHaveBeenCalled();
      expect(skipped.getItem).not.toHaveBeenCalled();
    }
  });

  it('only reads appearance settings after starting both fixed requests and respects the morning boundary', () => {
    const example = (settings: Record<string, string>) => start('/', 'production', false, settings);
    const dark = example({ themePreference: 'dark' });
    expect(dark.documentElement.setAttribute).toHaveBeenCalledWith('data-theme', 'dark');
    expect(dark.getItem.mock.calls).toEqual([['themePreference']]);
    expect(dark.getItem.mock.invocationCallOrder[0]).toBeGreaterThan(dark.request.mock.invocationCallOrder[1]);
    expect(example({ themeAutoSource_v2: 'system' }).documentElement.setAttribute).toHaveBeenCalledWith('data-theme', 'dark');
    expect(example({}).documentElement.setAttribute).toHaveBeenCalledWith('data-theme', 'light');
    const scheduled = (end: string) => example({ themeSchedule: JSON.stringify({ start: '22:00', end }) });
    expect(scheduled('08:01').documentElement.setAttribute).toHaveBeenCalledWith('data-theme', 'dark');
    expect(scheduled('08:00').documentElement.setAttribute).toHaveBeenCalledWith('data-theme', 'light');
  });

  it('starts only the public reads for the opening route, then releases unclaimed responses', async () => {
    for (const route of ['/', '/?tab=discover', '/?tab=projects', '/?tab=projects&view=donor', '/?tab=projects&seller=only']) {
      const { window, request, timer } = start(route);
      const pools = route.includes('projects') ? ['leads'] : ['auctions', 'offers'];
      expect(request.mock.calls.map(([url]) => url)).toEqual(pools.map(p => '/api/discovery?pool=' + p));
      const opened = window.__nukeOpeningBoards!;
      expect([...opened.keys()]).toEqual(pools);
      for (const [, init] of request.mock.calls) {
        expect(init).toEqual({ credentials: 'omit', referrerPolicy: 'no-referrer', signal: expect.any(AbortSignal) });
      }
      for (const entry of opened.values()) expect(await entry.read).toHaveProperty('response');
      expect(timer).toHaveBeenCalledWith(expect.any(Function), 14000);
      timer.mock.calls[0][0]();
      expect(opened.size).toBe(0);
      expect(window.__nukeOpeningBoards).toBeUndefined();
    }
  });

  const ad = 'ask.00000000-0000-0000-0000-000000000001.00000000-0000-0000-0000-000000000002';
  const other = ad.replace('001.', '003.').replace(/2$/, '4');

  it('starts the same anonymous read for a question, a comparison or an ad within Projects', () => {
    for (const search of [
      'need=running', 'need=whole&order=price', 'seller=parts&view=open&need=body',
      'view=project&seller=project&need=clean_title&order=price',
      'seller=only&find=' + ad, 'pair=' + ad + '~' + other,
      new URLSearchParams({ need: 'running', pair: ad + '~' + other, find: other }).toString(),
    ]) {
      const { window, request } = start('/?tab=projects&' + search);
      expect([...window.__nukeOpeningBoards!.keys()]).toEqual(['leads']);
      expect(request).toHaveBeenCalledOnce();
      expect(request).toHaveBeenCalledWith('/api/discovery?pool=leads', {
        credentials: 'omit', referrerPolicy: 'no-referrer', signal: expect.any(AbortSignal),
      });
    }
  });

  it('leaves other hosts, paths, account links, fragments and unknown parameters alone', () => {
    for (const url of ['https://cars.nuke.ag/', 'https://preview.vercel.app/', '/login', '/vehicle/id',
      '/#signin', '/?code=test', '/?tab=discover&code=test', '/?tab=market', '/?tab=projects&view=unknown',
      '/?tab=projects&seller=only&extra=1', '/?find=lot.test', '/?tab=projects&need=body#signin',
      '/?tab=projects&need=running&code=test', '/?tab=projects&need=body&need=whole',
      '/?tab=projects&need=engine', '/?tab=projects&seller=dealer', '/?tab=projects&order=date',
      '/?tab=projects&pair=' + ad, '/?tab=projects&pair=' + ad + '~' + other + '~' + ad,
      '/?tab=projects&find=ask.abc', '/?tab=projects&find=' + ad + '&tab=garage']) {
      expect(start(url).request).not.toHaveBeenCalled();
    }
    expect(start('/', 'development').request).not.toHaveBeenCalled();
  });

  it('makes a failed read available once without an unhandled rejection or immediate retry', async () => {
    const { window, request } = start('/?tab=projects', 'production', true);
    const entry = window.__nukeOpeningBoards!.get('leads')!;
    expect(await entry.read).toHaveProperty('error.message', 'offline');
    entry.controller.abort();
    expect(request.mock.calls[0][1].signal?.aborted).toBe(true);
    expect(request).toHaveBeenCalledOnce();
  });
});

describe('fixed anonymous projections', () => {
  it('uses the existing board decoder, preserves the clock and drops unrelated lots and new fields', () => {
    const data = publicBoard('auctions', source, now);
    if (!('auctions' in data)) throw Error('Expected the auction board');
    const decoded = readPulseAuctions(data);
    expect(decoded.syncedAt).toBe(Date.parse(source.synced_at));
    expect(decoded.auctions.map(l => l.title)).toEqual([
      'Ordinary car closing soon', '10-Mile 1960 Ford Galaxie', '25-Years-Owned 1960 Ford Galaxie',
    ]);
    expect(JSON.stringify(data)).not.toContain('extra');
    expect(() => publicBoard('auctions', { ...source, columns: [] }, now)).toThrow();
    expect(() => readPulseAuctions({ ...source, columns: ['model', ...PULSE_COLUMNS.slice(1)] })).toThrow();
  });

  it('retains the currency only for public listings that remained in the response', () => {
    const listing = 'https://bringatrailer.com/listing/selected';
    const rows = source.auctions.map((row, i) => row.map((field, j) => j === 10 ? (i === 1 ? listing + '/' : 'url-' + i) : field));
    const data = publicBoard('auctions', { ...source, auctions: rows,
      bid_units: { [listing]: 'GBP', 'url-0': 'EUR', 'url-2': 'invalid', 'url-4': 'USD', private: 'GBP' } }, now);
    if (!('auctions' in data)) throw Error('Expected the auction board');
    expect(data).toMatchObject({ bid_units: { [listing]: 'GBP' } });
    expect(Object.keys((data as { bid_units: object }).bid_units)).toEqual([listing]);
    expect(readPulseAuctions(data).auctions.map(l => l.currency)).toEqual(['GBP', 'XXX', 'XXX']);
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

describe('concurrent public reads in the same worker', () => {
  it('shares one read per pool, then discards the result', async () => {
    const calls = await Promise.all([
      ...Array.from({ length: 12 }, () => invoke('GET', { pool: 'auctions' })),
      invoke('GET', { pool: 'classifieds' }, false, { rows: [], as_of: at(-1) }),
      invoke('GET', { pool: 'auctions', extra: 'x' }),
      invoke('POST', { pool: 'auctions' }),
    ]);
    expect(calls.slice(0, 12).map(c => c.upstream.mock.calls.length)).toEqual([1, ...Array(11).fill(0)]);
    for (const c of calls.slice(0, 12)) {
      expect(c.status).toBe(200);
      expect(c.result).toEqual(calls[0].result);
      expect(c.headers).toEqual(calls[0].headers);
    }
    expect(calls[12].upstream).toHaveBeenCalledOnce();
    expect(calls[12].result).toEqual({ rows: [], as_of: at(-1) });
    expect(calls.slice(13).map(c => c.status)).toEqual([400, 405]);
    const fresh = await invoke('GET', { pool: 'auctions' });
    expect(fresh.upstream).toHaveBeenCalledOnce();
    expect(fresh.status).toBe(200);
  });

  it('never retains a failed upstream or invalid projection', async () => {
    vi.spyOn(console, 'error').mockImplementation(() => {});
    for (const error of [true, false]) {
      const failures = await Promise.all(Array.from({ length: 5 }, () => invoke('GET', { pool: 'auctions' }, error, {})));
      expect(failures.filter(c => c.upstream.mock.calls.length)).toHaveLength(1);
      for (const c of failures) {
        expect(c.status).toBe(502);
        expect(c.headers['Cache-Control']).toBe('no-store');
      }
      const next = await invoke('GET', { pool: 'auctions' });
      expect(next.upstream).toHaveBeenCalledOnce();
      expect(next.status).toBe(200);
    }
  });
});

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

describe('priced offers and the wider US project sample', () => {
  const ad = { vehicle_id: 'car', event_id: 'event', observation_id: null, asking_price: 1300,
    make: 'Test', model: 'Coupe', year: 1975, source: 'facebook_marketplace', url: 'https://www.facebook.com/marketplace/item/912345678/',
    witnessed_at: at(-3), first_seen_at: at(-5), live_until: at(150), serverNotes: 'do not disclose' };
  const project = { by_board: true, by_share: false, by_price: false, whole: true, method: 'fb_direct_input',
    recorded_at: at(-3), ingested_at: at(-2), seller: 'parts_only', call: 'open', priority: 0,
    matched_by: 'item', facts: ['engine'], content_text: 'do not disclose' };
  const review = { ...ad, project, observation_id: 'origin', live_until: at(67), structured_data: 'do not disclose' };
  const offers = { method: 'classified_discovery_v1', as_of: at(-1), scanned: 3, rows: [ad, { ...ad, event_id: 'other',
    vehicle_id: 'different', seller_type: 'dealer', project }], reviews: [review] };
  const coverage = { priced: 400, sampled: 22, regions: 1, added: 6, added_matching: 1, with_photo: 20,
    with_account: 9, with_signal: 2, assessed: 2, matching: 1, by_source: { facebook_marketplace: 1 },
    by_call: { open: 1 } };
  const board = { method: 'classified_projects_v2', window_hours: 72, as_of: at(-1), coverage, rows: [review] };

  it('binds reviews while preserving page order and the shorter expiration, without sharing unrelated fields', async () => {
    const r = await invoke('GET', { pool: 'offers' }, false, offers);
    expect(r.status).toBe(200);
    expect(r.headers['Cache-Control']).toContain('s-maxage=90,');
    expect(r.upstream).toHaveBeenCalledOnce();
    expect(JSON.parse(r.upstream.mock.calls[0][1].body)).toEqual({ p_sort: 'discovery', p_limit: 160, p_hours: 72,
      p_min_taste: null, p_low_ask: true, p_ebay_private: false, p_offset: 0 });
    expect(JSON.stringify(r.result)).not.toContain('do not disclose');
    const data = r.result as { rows: Record<string, unknown>[] };
    expect(data.rows).toHaveLength(2);
    expect(data.rows[0]).toMatchObject({ event_id: 'event', observation_id: 'origin', live_until: at(67),
      project: { by_board: true, call: 'open', seller: 'parts_only' } });
    expect(data.rows[1]).toMatchObject({ event_id: 'other', seller_type: null });
    expect(data.rows[1]).not.toHaveProperty('project');
  });

  it('fails closed on an orphan, duplicate, changed price, item, testimony, or clocks', () => {
    const changed = [{ asking_price: 1200 }, { url: ad.url + '2' }, { source: 'craigslist' }, { year: 1974 },
      { event_id: 'else' }, { vehicle_id: 'unrelated' }, { observation_id: null }, { live_until: at(151) },
      { witnessed_at: at(-2) }, { first_seen_at: at(-6) }, { price_kind: 'buy_it_now' },
      { project: { ...project, matched_by: 'pointer' } }, { project: { ...project, by_price: true } }];
    for (const patch of changed) {
      expect(() => publicBoard('offers', { ...offers, reviews: [{ ...review, ...patch }] }, now)).toThrow();
    }
    for (const change of [{ reviews: [review, review] }, { rows: [ad, ad] }, { scanned: 1 },
      { scanned: 161 }, { method: 'unrelated' }, { rows: [{ ...ad, observation_id: 'unrelated' }] }]) {
      expect(() => publicBoard('offers', { ...offers, ...change }, now)).toThrow();
    }
  });

  it('keeps dealer and private labels specific to confirmed eBay items', () => {
    const sale = { ...ad, source: 'ebay_motors', price_kind: 'buy_it_now', observation_id: 'same' };
    for (const role of ['dealer', 'private seller']) {
      const row = { ...sale, seller_type: role };
      const proof = { ...review, ...row, project: { ...project, matched_by: 'pointer', method: 'ebay_browse_api_v1' } };
      expect(publicBoard('offers', { ...offers, rows: [row], reviews: [proof] }, now)).toMatchObject({
        rows: [{ seller_type: role, observation_id: 'same', project: { by_board: true } }],
      });
      for (const patch of [{ observation_id: 'different' }, { seller_type: null }]) {
        expect(() => publicBoard('offers', { ...offers, rows: [row], reviews: [{ ...proof, ...patch }] }, now)).toThrow();
      }
    }
  });

  it('keeps seller labels independent of the assessment and rejects unknown labels on both boards', () => {
    const readers = (seller: unknown) => {
      const proof = { ...review, project: { ...project, seller } };
      return [
        () => publicBoard('leads', { ...board, rows: [proof] }, now),
        () => publicBoard('offers', { ...offers, reviews: [proof] }, now),
      ];
    };
    for (const seller of [null, 'parts_only', 'parts', 'options', 'project', 'mechanic']) {
      for (const read of readers(seller)) {
        expect(read()).toHaveProperty('rows.0.project', expect.objectContaining({ seller, call: 'open' }));
      }
    }
    for (const invalid of [undefined, '', 'donor', { label: 'parts_only' }]) {
      for (const read of readers(invalid)) expect(read).toThrow();
    }
  });

  it('carries only typed seller warnings with the matching review on both public boards', () => {
    const warning = { ...project, call: 'donor', priority: 3, facts: ['running', 'body', 'frame'],
      unsafe_frame: true, dead_battery: true, phone: 'do not disclose' };
    const proof = { ...review, project: warning };
    const ranking = { ...board, rows: [proof], coverage: { ...coverage, by_call: { donor: 1 } } };
    for (const result of [publicBoard('leads', ranking, now),
      publicBoard('offers', { ...offers, reviews: [proof] }, now)]) {
      expect(result).toMatchObject({ rows: expect.arrayContaining([expect.objectContaining({
        project: expect.objectContaining({ unsafe_frame: true, dead_battery: true }),
      })]) });
      expect(JSON.stringify(result)).not.toContain('do not disclose');
    }
    const invalid = { ...warning, unsafe_frame: { text: 'do not disclose' }, dead_battery: 'yes' };
    const output = publicBoard('leads', { ...ranking, rows: [{ ...review, project: invalid }] }, now);
    expect(JSON.stringify(output)).not.toMatch(/do not disclose|unsafe_frame|dead_battery/);
  });

  it('keeps both method versions distinct and accounts for additional price leads once', async () => {
    const r = await invoke('GET', { pool: 'leads' }, false, board);
    expect(r.headers['Cache-Control']).toContain('s-maxage=600');
    expect(r.status).toBe(200);
    expect(JSON.parse(r.upstream.mock.calls[0][1].body)).toMatchObject({ p_sort: 'project_leads', p_low_ask: false, p_limit: 200 });
    expect(r.result).toMatchObject({ method: board.method, coverage, rows: [{ project: { by_board: true } }] });
    expect(JSON.stringify(r.result)).not.toContain('do not disclose');
    expect(() => publicBoard('projects', board, now)).toThrow();
    for (const patch of [{ added: 5 }, { added: 161 }, { added: undefined }, { added_matching: 0 }, { added_matching: 2 }]) {
      expect(() => publicBoard('leads', { ...board, coverage: { ...coverage, ...patch } }, now)).toThrow();
    }
    for (const pool of ['leads', 'offers']) {
      const invalid = await invoke('GET', { pool, seller: 'only' }, false, board);
      expect(invalid.status).toBe(400);
      expect(invalid.upstream).not.toHaveBeenCalled();
    }
  });
});
