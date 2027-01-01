// What the edge middleware answers when it cannot read its data store. The vehicle API says "not found" only when the read
// worked and found nothing; a refused or failed read is a 503 with Retry-After. On 2026-10-28 Supabase answered 402 to every
// request and the API reported it as 404, which hid the outage from every probe.
// The middleware is called directly with fetch stubbed (the same shape as discovery.test.ts).
import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const VEH = 'a90c008a-3379-41d8-9eb2-b4eda365d74c';
const ROW = { id: VEH, year: 1973, make: 'Datsun', model: '240Z', trim: null, sale_price: null };

type Reply = (url: string) => Response | Promise<Response>;
function upstream(reply: Reply) {
  const mock = vi.fn(async (input: RequestInfo | URL) => reply(String(input)));
  vi.stubGlobal('fetch', mock);
  return mock;
}
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
const refused = (status: number) => json({ message: 'refused' }, status);

async function call(path: string, accept = '*/*') {
  const mod = await import('../middleware');
  return mod.default(new Request(`https://nuke.ag${path}`, { headers: { Accept: accept } }));
}

/** The one shape every failed read must take: 503, the refusing status (null when none), retry in 30 s, never cached. */
async function expectUnavailable(res: Response | undefined, upstreamStatus: number | null) {
  expect(res!.status).toBe(503);
  expect(await res!.json()).toEqual({ error: 'upstream unavailable', upstream_status: upstreamStatus });
  expect(res!.headers.get('Retry-After')).toBe('30');
  expect(res!.headers.get('Cache-Control')).toBe('no-store');
  expect(res!.headers.get('Access-Control-Allow-Origin')).toBe('*');
  expect(res!.headers.get('Content-Type')).toContain('application/json');
}

describe('middleware when the data store cannot be read', () => {
  beforeEach(() => {
    vi.stubEnv('SUPABASE_URL', 'https://example.supabase.co');
    vi.stubEnv('SUPABASE_SERVICE_ROLE_KEY', 'service-key-for-tests');
    vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'anon');
    vi.resetModules();
  });
  afterEach(() => { vi.unstubAllEnvs(); vi.unstubAllGlobals(); });

  describe('/api/v1/vehicle/:id', () => {
    it.each([[`/api/v1/vehicle/${VEH}`, '*/*'], [`/vehicle/${VEH}`, 'application/json']])('%s returns the description as a signed-out visitor reads it', async (path, accept) => {
      const fetched = upstream((url) => json(url.includes('/rpc/vehicle_descriptions_read') ? [{ vehicle_id: VEH, description: 'Runs well. Call ****' }] : [{ ...ROW, vin: '7025550148' }]));
      const body = await (await call(path, accept))!.json();
      expect(body.data).toEqual({ ...ROW, vin: '7025550148', description: 'Runs well. Call ****' });
      const [car, words] = fetched.mock.calls as unknown as [string, RequestInit][];
      // The row is read with the service key, so it never asks for the words themselves.
      expect(car[0]).not.toContain('description');
      expect((words[1].headers as Record<string, string>).apikey).toBe('anon');
      expect(words[0]).toBe(`https://example.supabase.co/rest/v1/rpc/vehicle_descriptions_read?p_vehicle_ids={${VEH}}`);
    });


    it('serves same-lot typed claims via the anon reader, preserving raw metadata and unknown total', async () => {
      const listing = 'https://bringatrailer.com/listing/fixture';
      const claims = [
        { property_key: 'mileage_miles', value: 50, unit: 'miles', source_url: listing, status: 'current_canonical_claim',
          observation_id: 'mileage-claim', source_observation_id: 'native-source',
          qualifiers: { claim_role: 'listing_claim', reading_role: 'odometer_display', true_mileage_status: 'unknown',
            source_value: '50 miles since refurbishment.' } },
        { property_key: 'engine_configuration', value: 'V8', source_url: listing, status: 'current_canonical_claim',
          observation_id: 'engine-claim', source_observation_id: 'native-source',
          qualifiers: { claim_role: 'listing_claim' } },
      ];
      const fetcher = upstream(url => json(url.includes('rpc/get_vehicle_specs') ? [{ vehicle_id: VEH, typed_claims: claims }]
        : url.includes('/rpc/') ? [] : [{ ...ROW, listing_url: listing, mileage: 10000, engine_type: '6-Cylinder' }]));
      const { data } = await (await call(`/api/v1/vehicle/${VEH}`))!.json();
      expect(data).toMatchObject({ mileage: 50, retained_record_mileage: 10000, mileage_basis: 'source_reported_odometer',
        true_mileage_status: 'unknown', engine_type: 'V8', retained_record_engine_type: '6-Cylinder' });
      const specs = (fetcher.mock.calls as unknown as [string, RequestInit][]).find(([url]) => url.includes('rpc/get_vehicle_specs'))!;
      expect((specs[1].headers as Record<string, string>).apikey).toBe('anon');
      expect(JSON.parse(String(specs[1].body))).toEqual({ p_vehicle_ids: [VEH], p_include_typed_claims: true });
    });
    it('returns explicitly unassayed raw fields when the optional public custody read fails', async () => {
      upstream(url => url.includes('rpc/get_vehicle_specs') ? refused(500) : json(url.includes('/rpc/') ? [] :
        [{ ...ROW, listing_url: 'https://bringatrailer.com/listing/fixture', mileage: 7000 }]));
      const res = await call(`/api/v1/vehicle/${VEH}`);
      expect(res!.status).toBe(200);
      const { data } = await res!.json();
      expect(data).toMatchObject({ mileage: 7000, retained_record_mileage: 7000,
        mileage_basis: 'retained_record_unassayed', true_mileage_status: 'unknown', mileage_claim: null });
    });

    it('answers 503 when only the description cannot be read, and never returns the car as if it had none', async () => {
      upstream((url) => (url.includes('/rpc/') ? refused(500) : json([ROW])));
      await expectUnavailable(await call(`/api/v1/vehicle/${VEH}`), 500);
    });

    it('answers 404 only when the read worked and found no public vehicle', async () => {
      const fetched = upstream(() => json([]));
      const res = await call(`/api/v1/vehicle/${VEH}`);
      expect(res!.status).toBe(404);
      expect(await res!.json()).toEqual({ error: 'Vehicle not found', message: 'Vehicle does not exist or is not public.' });
      expect(String(fetched.mock.calls[0][0])).toContain(`/rest/v1/vehicles?id=eq.${VEH}&is_public=eq.true`);
    });

    it.each([401, 402, 404, 429, 500, 521])('answers 503 with upstream_status %i when the read is refused', async (status) => {
      upstream(() => refused(status));
      await expectUnavailable(await call(`/api/v1/vehicle/${VEH}`), status);
    });

    it('answers 503 with a null upstream_status when the read throws', async () => {
      upstream(() => { throw new TypeError('fetch failed'); });
      await expectUnavailable(await call(`/api/v1/vehicle/${VEH}`), null);
    });

    it.each([['an HTML page', '<html>maintenance</html>'], ['a JSON object', '{"message":"maintenance"}'], ['nothing', '']])(
      'answers 503 with a null upstream_status when a 200 carries %s instead of rows', async (_what, body) => {
        upstream(() => new Response(body, { status: 200 }));
        await expectUnavailable(await call(`/api/v1/vehicle/${VEH}`), null);
      });

    it('serves the vehicle when the read returns its row', async () => {
      upstream((url) => json(url.includes('/rpc/') ? [] : [ROW]));
      const res = await call(`/api/v1/vehicle/${VEH}`);
      expect(res!.status).toBe(200);
      const body = await res!.json();
      expect(body.data).toEqual({ ...ROW, description: null });
      expect(body.meta.api_url).toBe(`https://nuke.ag/api/v1/vehicle/${VEH}`);
      expect(res!.headers.get('Cache-Control')).toContain('s-maxage=300');
    });
  });

  describe('sale_price as it is given out', () => {
    const RAW = { ...ROW, sale_price: 577500 };
    const answers = (facts: () => Response) => upstream((url) => (url.includes('rpc/vehicle_price_facts') ? facts() : json([RAW])));
    const fact = (f: object) => () => json([{ vehicle_id: VEH, ...f }]);

    it.each([
      ['the reader gives the same amount', fact({ outcome: 'sold', sold_amount: 577500, sold_amount_from: 'sale_price' }), 577500],
      ['the reader refuses it', fact({ outcome: 'sold', sold_amount: null, sold_amount_from: null }), null],
      ['the reader falls back to a column with the refused amount', fact({ outcome: 'sold', sold_amount: 577500, sold_amount_from: 'winning_bid' }), null],
      ['the vehicle did not sell', fact({ outcome: 'reserve_not_met', sold_amount: null, sold_amount_from: null }), null],
      ['the reader fails', () => refused(500), null],
      ['the reader answers something else', () => json({ message: 'maintenance' }), null],
    ])('when %s', async (_when, facts, given) => {
      for (const [path, accept] of [[`/api/v1/vehicle/${VEH}`, '*/*'], [`/vehicle/${VEH}`, 'application/json']]) {
        answers(facts);
        const { data } = await (await call(path, accept))!.json();
        expect(Object.keys(data)).toContain('sale_price');
        expect(data.sale_price).toBe(given);
      }
    });

    it.each([
      ['the reader converted it', 624000, { currency_code: 'CHF', fx_to_usd: null }, 624000],
      ['nobody stored its dollars, and its event has the rate', 577500, { currency_code: 'CHF', fx_to_usd: 1.2 }, 693000],
      ['nobody knows its dollars', 577500, { currency_code: 'CHF', fx_to_usd: null }, null],
      ['its event does not say the currency', 577500, { currency_code: null, fx_to_usd: null }, 577500],
      ['another event has the same amount in dollars', 577500, { currency_code: 'CHF', fx_to_usd: 1.2 }, 577500, { currency_code: 'USD' }],
    ])('of a sale abroad when %s', async (_when, sold_amount, event, given, other?: object) => {
      upstream((url) => json(url.includes('rpc/vehicle_price_facts') ? [{ vehicle_id: VEH, outcome: 'sold', sold_amount, sold_amount_from: 'sale_price' }]
        : url.includes('/rpc/') ? []
          : [{ ...RAW, trust: { untrusted: false, sale_price: 577500 }, sold: [event, ...(other ? [other] : [])].map((e) => ({ final_price: 577500, ...e })) }]));
      const { data } = await (await call(`/api/v1/vehicle/${VEH}`))!.json();
      expect(data).toEqual({ ...ROW, sale_price: given, description: null });
    });

    it('keeps an answer without a price for a short time only when the reader failed', async () => {
      answers(() => refused(500));
      expect((await call(`/api/v1/vehicle/${VEH}`))!.headers.get('Cache-Control')).toBe('public, s-maxage=30');
    });

    it('asks the price reader once', async () => {
      const fetched = answers(fact({ outcome: 'unknown' }));
      await call(`/api/v1/vehicle/${VEH}`);
      expect(fetched.mock.calls.filter(([url]) => String(url).includes('rpc/vehicle_price_facts'))).toHaveLength(1);
    });
  });

  describe('/vehicle/:id', () => {
    it('tells a JSON client the data store is down', async () => {
      upstream(() => refused(402));
      await expectUnavailable(await call(`/vehicle/${VEH}`, 'application/json'), 402);
    });

    it('leaves a page request to the app shell when the read fails', async () => {
      const fetched = upstream(() => refused(402));
      expect(await call(`/vehicle/${VEH}`, 'text/html')).toBeUndefined();
      expect(fetched).toHaveBeenCalledTimes(1);
    });

    it('still answers a JSON client with the row when the read works', async () => {
      upstream(() => json([ROW]));
      const res = await call(`/vehicle/${VEH}`, 'application/json');
      expect(res!.status).toBe(200);
      expect((await res!.json()).data.id).toBe(VEH);
    });
  });

  describe('/vehicle/:id event rows', () => {
    const SOLD = {
      id: 'e1', source_platform: 'example_house', source_url: 'https://example.com/lot/1', event_status: 'sold', final_price: 41000,
      currency_code: 'USD', sold_at: '2024-05-01T00:00:00Z', ended_at: '2024-05-01T00:00:00Z', price_verification: null, sale_truth_role: null,
    };
    const LISTING = {
      id: 'e2', source_platform: 'example_market', source_url: 'https://example.com/ad/2', event_status: 'active', buy_now_price: 38500,
      currency_code: 'USD', started_at: '2026-01-02T00:00:00Z', created_at: '2026-01-03T00:00:00Z', metadata: null,
    };
    const SHELL = '<!doctype html><html><head><title>Nuke</title></head><body><div id="root"></div></body></html>';
    /** The page with the event read answered by `events`; every other read finds nothing. */
    async function page(events: () => Response, facts: () => Response = () => json([{ vehicle_id: VEH, outcome: 'sold', sold_amount: 41000, sold_on: '2024-05-01', sold_amount_from: 'sale_price' }])) {
      const urls: string[] = [];
      upstream((url) => {
        if (url === 'https://nuke.ag/') return new Response(SHELL);
        if (url.includes('rpc/vehicle_price_facts')) return facts();
        if (url.includes('vehicle_events')) { urls.push(url); return events(); }
        if (url.includes('/rest/v1/vehicles?')) return json([ROW]);
        return json([]);
      });
      const res = await call(`/vehicle/${VEH}`, 'text/html');
      expect(res!.status).toBe(200);
      return { html: await res!.text(), urls };
    }

    it('reads the sold events and the listing in one request, each with its own filter, order and limit', async () => {
      const { html, urls } = await page(() => json([{ sold: [SOLD], listing: [LISTING] }]));
      expect(urls).toHaveLength(1);
      const q = new URL(urls[0]).searchParams;
      expect([q.get('id'), q.get('is_public')]).toEqual([`eq.${VEH}`, 'eq.true']);
      expect([q.get('sold.event_status'), q.get('sold.final_price'), q.get('sold.order'), q.get('sold.limit')])
        .toEqual(['eq.sold', 'gt.0', 'sold_at.desc.nullslast', '20']);
      expect([q.get('listing.event_type'), q.get('listing.order'), q.get('listing.limit')]).toEqual(['eq.listing', 'created_at.desc', '5']);
      expect(html).toContain('41,000');
      expect(html).toContain('Asking price $38,500');
    });

    it('says the sale history could not be read, and shows no listing, when the read is refused', async () => {
      const { html } = await page(() => refused(500));
      expect(html).toContain('could not be read at this moment');
      expect(html).not.toContain('Asking price');
    });

    it.each([['one part is missing', [{ sold: [] }]], ['the body is not rows', { message: 'maintenance' }]])(
      'treats the read as failed when %s', async (_what, body) => {
        expect((await page(() => json(body))).html).toContain('could not be read at this moment');
      });

    it('shows the page without any sale amount when the price reader fails', async () => {
      const { html } = await page(() => json([{ sold: [SOLD], listing: [LISTING] }]), () => refused(500));
      expect(html).not.toContain('41,000');
      expect(html).toContain('could not be read at this moment');
      expect(html).toContain('Asking price $38,500');
    });

    it('reaches the events through a foreign key no later migration drops or renames', () => {
      const dir = resolve(process.cwd(), '../supabase/migrations');
      const breaking = readdirSync(dir).filter((f) => f >= '20261225' && f.endsWith('.sql')).filter((f) =>
        /(DROP CONSTRAINT( IF EXISTS)?|RENAME CONSTRAINT) "?vehicle_events_vehicle_id_fkey/i.test(readFileSync(resolve(dir, f), 'utf8')));
      expect(breaking).toEqual([]);
    });

    it('does not claim a failed read when the vehicle has no events', async () => {
      const { html } = await page(() => json([{ sold: [], listing: [] }]));
      expect(html).not.toContain('could not be read at this moment');
    });
  });

  describe('/sitemap-work.xml', () => {
    it('answers 503 with the refusing status when no reader answers, not a sitemap with no pages', async () => {
      upstream(() => refused(402));
      await expectUnavailable(await call('/sitemap-work.xml'), 402);
    });

    it('reports the first status that refused when the readers fail in different ways', async () => {
      upstream((url) => {
        if (url.includes('open_requirements_read')) throw new TypeError('fetch failed');
        if (url.includes('discovery_providers_read')) return refused(429);
        return refused(500);
      });
      await expectUnavailable(await call('/sitemap-work.xml'), 429);
    });

    it('answers 200 when every reader answers, even with nothing to list', async () => {
      upstream((url) => {
        if (url.includes('open_requirements_read')) return json({ as_of: '2026-10-28T00:00:00Z', next_after: null, rows: [] });
        if (url.includes('discovery_providers_read')) return json({ providers: [] });
        return json([]);
      });
      const res = await call('/sitemap-work.xml');
      expect(res!.status).toBe(200);
      expect(res!.headers.get('x-nuke-sitemap')).toBe('jobs=ok;providers=ok;organizations=ok');
      expect(await res!.text()).toContain('<loc>https://nuke.ag/jobs</loc>');
    });
  });
});
