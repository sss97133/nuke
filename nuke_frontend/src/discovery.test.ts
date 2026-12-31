// What a crawler or link preview reads on the open job, provider and organization pages, and the work sitemap.
// The middleware is called directly with fetch stubbed to fixtures in the live readers' shapes (2026-10-19).
import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { HEADER_CSS_RULES } from './lib/discoveryFace';

const SHELL = '<!doctype html><html><head><title>Nuke</title>' +
  '<meta name="description" content="x" /><link rel="canonical" href="https://nuke.ag" />' +
  '<meta property="og:title" content="x" /><meta property="og:description" content="x" /><meta property="og:type" content="website" />' +
  '<meta property="og:url" content="x" /><meta property="og:image" content="https://nuke.ag/og-image.png" />' +
  '<meta name="twitter:title" content="x" /><meta name="twitter:description" content="x" /><meta name="twitter:image" content="x" />' +
  '</head><body><div id="root"></div></body></html>';

const WO = '3df0f925-1b79-49b4-9181-fd0f4c6e14ad';
const WO2 = '11111111-1111-4111-8111-111111111111';
const VEH = 'a90c008a-3379-41d8-9eb2-b4eda365d74c';
const UID = '0b9f107a-d124-49de-9ded-94698f63c1c4';
const ORG = '50c4c2f1-3e91-44bb-9600-2168e0037ff4';
const PERSONAL = /(@[a-z0-9.-]+\.[a-z]{2,}|\d{3}[-. )]\d{3}[-. ]\d{4}|Jane Customer|Private Shop LLC|\$\d)/i;

type Fixtures = Record<string, unknown>;
function stub(fx: Fixtures) {
  vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
    const u = String(input);
    const rpc = /\/rpc\/([a-z_]+)/.exec(u)?.[1];
    if (rpc) {
      const key = rpc === 'open_requirements_read' && init?.body && JSON.parse(String(init.body)).p_after ? 'open_requirements_read:2' : rpc;
      return key in fx ? new Response(JSON.stringify(fx[key])) : new Response('{"message":"unavailable"}', { status: 400 });
    }
    const rest = /\/rest\/v1\/([a-z_]+)\?/.exec(u)?.[1];
    // The vehicle page's events arrive embedded in one vehicles read.
    if (u.includes('sold:vehicle_events')) return new Response(JSON.stringify([{ sold: fx['rest:vehicle_events'] ?? [], listing: [] }]));
    if (rest) return new Response(JSON.stringify(fx[`rest:${rest}`] ?? []));
    return new Response(SHELL);
  }));
}

async function call(path: string, fx: Fixtures, accept = 'text/html') {
  stub(fx);
  const mod = await import('../middleware');
  const res = await mod.default(new Request(`https://nuke.ag${path}`, { headers: { Accept: accept } }));
  return res ? { res, body: await res.text() } : null;
}
const meta = (html: string, prop: string) => new RegExp(`<meta (?:property|name)="${prop}" content="([^"]*)"`).exec(html)?.[1] ?? null;

const BOARD = {
  as_of: '2026-10-19T21:00:00Z', next_after: null, coverage: { total_open: 2 },
  rows: [
    { requirement_id: 'r1', requirement_kind: 'skill', description: 'Factory radiator top brackets', work_order_id: WO, display_title: '83 GMC C10 - Drivetrain & Suspension Service',
      vehicle_label: { text: '1983 GMC K2500 Sierra Classic' }, area_band: { city: 'Boulder City', state: 'NV' } },
    { requirement_id: 'r2', requirement_kind: 'inspection', description: 'Road-test inspection', work_order_id: WO, display_title: '83 GMC C10 - Drivetrain & Suspension Service' },
  ],
};

describe('discovery faces', () => {
  beforeEach(() => {
    vi.stubEnv('SUPABASE_URL', 'https://example.supabase.co');
    vi.stubEnv('SUPABASE_ANON_KEY', 'anon');
    vi.stubEnv('SUPABASE_SERVICE_ROLE_KEY', 'service-key-for-tests');
    vi.resetModules();
  });
  afterEach(() => { vi.unstubAllEnvs(); vi.unstubAllGlobals(); });

  it('/jobs states the reader total and lists requests with links', async () => {
    const out = await call('/jobs', { open_requirements_read: BOARD });
    expect(out!.body).toContain('<title>Jobs looking for someone | Nuke</title>');
    expect(meta(out!.body, 'og:description')).toContain('2 open requests on Nuke (read 2026-10-19)');
    expect(out!.body).toContain(`<link rel="canonical" href="https://nuke.ag/jobs" />`);
    expect(out!.body).toContain(`href="https://nuke.ag/jobs/${WO}"`);
    expect(out!.body).toContain('Skill: Factory radiator top brackets · 83 GMC C10 - Drivetrain &amp; Suspension Service · 1983 GMC K2500 Sierra Classic · Boulder City, NV');
  });

  it('/jobs/:id describes the job by title, vehicle, stage and requirement count, with no payments or customer', async () => {
    const out = await call(`/jobs/${WO}`, {
      work_order_job_path_read: { work_order_id: WO, display_title: '83 GMC C10 - Drivetrain & Suspension Service', vehicle_id: VEH,
        vehicle_label: { text: '1983 GMC K2500 Sierra Classic' }, customer_name: 'Jane Customer',
        stages: { intake: { state: 'recorded' }, plan: { state: 'partial' }, terms: { state: 'partial' }, execution: { state: 'absent' }, accounting: { state: 'recorded', paid: 4200 } } },
      work_order_resources_read: { requirements: [{ requirement_kind: 'skill', description: 'Factory radiator top brackets' }, { requirement_kind: 'skill', description: 'Spark plugs' }] },
      'rest:vehicles': [{ primary_image_url: 'https://images.example/k2500.jpg' }],
      'rest:vehicle_images': [{ id: 'img-1' }],
    });
    const html = out!.body;
    expect(html).toContain('<title>83 GMC C10 - Drivetrain &amp; Suspension Service | Nuke jobs</title>');
    expect(meta(html, 'og:description')).toBe('1983 GMC K2500 Sierra Classic · Furthest stage on record: Quote and acceptance partly recorded · 2 requirements listed · Open job on Nuke; technicians offer, the customer chooses');
    expect(meta(html, 'og:image')).toBe('https://images.example/k2500.jpg');
    expect(meta(html, 'og:type')).toBe('article');
    expect(html).toContain('<li>Skill: Spark plugs</li>');
    expect(html).not.toMatch(PERSONAL);
    expect(html).not.toContain('4200');
    expect(html).not.toMatch(/accounting/i);
  });

  it('uses the default preview image when the vehicle photo is not shown to the public', async () => {
    const out = await call(`/jobs/${WO}`, {
      work_order_job_path_read: { display_title: 'Job', vehicle_id: VEH, stages: {} },
      'rest:vehicles': [{ primary_image_url: 'https://images.example/held.jpg' }],
      'rest:vehicle_images': [],
    });
    expect(meta(out!.body, 'og:image')).toBe('https://nuke.ag/og-image.png');
  });

  it('pages public organizations past the 1,000-row response cap', async () => {
    const page = (start: number, n: number) => Array.from({ length: n }, (_, i) => ({ id: `00000000-0000-4000-8000-${String(start + i).padStart(12, '0')}` }));
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL) => {
      const u = String(input);
      if (u.includes('/rest/v1/organizations')) {
        const offset = Number(/offset=(\d+)/.exec(u)?.[1] ?? 0);
        return new Response(JSON.stringify(offset === 0 ? page(0, 1000) : offset === 1000 ? page(1000, 1000) : page(2000, 3)));
      }
      if (u.includes('/rpc/')) return new Response('{"message":"x"}', { status: 400 });
      return new Response(SHELL);
    }));
    const mod = await import('../middleware');
    const res = await mod.default(new Request('https://nuke.ag/sitemap-work.xml'));
    const xml = await res!.text();
    expect((xml.match(/\/org\//g) ?? []).length).toBe(2003);
    expect(res!.headers.get('x-nuke-sitemap')).toBe('jobs=unread;providers=unread;organizations=ok');
  });

  it('/jobs/:id draws the header with the app\'s own markup and embeds a public header payload', async () => {
    const out = await call(`/jobs/${WO}`, {
      work_order_job_path_read: { work_order_id: WO, display_title: 'Brakes </script><b>x', vehicle_id: VEH, vehicle_label: { text: '1983 GMC K2500' },
        request_source_label: 'Requested on the web', customer_name: 'Jane Customer',
        stages: { intake: { state: 'recorded' }, terms: { state: 'partial' }, accounting: { state: 'recorded', paid: 4200 } } },
      work_order_resources_read: { requirements: [] },
    });
    const html = out!.body;
    expect(html).toContain('<style id="nuke-face-css">');
    expect(html).toContain('<header class="k-section k-masthead"><div class="job-masthead"><h1 class="k-entity">Brakes &lt;/script&gt;&lt;b&gt;x</h1>');
    expect(html).toContain(`<a class="job-link" href="https://nuke.ag/vehicle/${VEH}"><span class="k-body">1983 GMC K2500</span></a>`);
    const raw = /<script type="application\/json" id="nuke-job-header">([\s\S]*?)<\/script>/.exec(html)![1];
    expect(raw).not.toContain('</script>');
    expect(JSON.parse(raw)).toEqual({ work_order_id: WO, display_title: 'Brakes </script><b>x', vehicle_label: { text: '1983 GMC K2500' }, vehicle_id: VEH,
      request_source_label: 'Requested on the web', stages: { intake: 'recorded', terms: 'partial' } });
    expect(html).not.toMatch(PERSONAL);
    expect(html).not.toContain('4200');
  });

  it('the server header copies rules that still exist verbatim in the kit and job-page stylesheets', () => {
    const css = readFileSync(new URL('./kit/kit.css', import.meta.url), 'utf8') + readFileSync(new URL('./pages/jobs/job-page.css', import.meta.url), 'utf8');
    for (const rule of HEADER_CSS_RULES) expect(css).toContain(rule);
  });

  it.each([['/login', 'Sign in to Nuke'], ['/work', 'Work'], ['/work/setup', 'Set up your provider page'], ['/work/setup/', 'Set up your provider page']])(
    '%s paints static, noindexed text with no reads', async (path, heading) => {
      const out = await call(path, {});
      expect(out!.body).toContain(`<main><h1>${heading}</h1><p>`);
      expect(out!.body).toContain('<meta name="robots" content="noindex" />');
      const calls = (globalThis.fetch as unknown as { mock: { calls: unknown[][] } }).mock.calls.map(c => String(c[0]));
      expect(calls.some(u => u.includes('/rest/v1/'))).toBe(false);
    });

  it('leaves other /work routes to the app', async () => {
    expect(await call('/work/market', {})).toBeNull();
  });

  it('falls through to the app shell when a job is not open, or the id is not a UUID', async () => {
    expect(await call(`/jobs/${WO2}`, {})).toBeNull();
    expect(await call('/jobs/not-a-uuid', {})).toBeNull();
    expect(await call(`/jobs/${WO}`, { work_order_job_path_read: {} }, 'application/json')).toBeNull();
  });

  it('/providers/:handle shows evidence-derived skills and the area band, never account settings, shops or hand-entered rows', async () => {
    const out = await call('/providers/tigwelder', {
      'rest:profiles': [{ id: UID }],
      provider_profile_read: {
        subject: { kind: 'user', handle: 'tigwelder', city: 'Boulder City', state: 'NV' },
        claims: { account: { role: 'admin', user_type: 'professional', profession: 'mechanic' } },
        capabilities: { items: [{ capability_type: 'welding_tig', derivation: 'evidence_fold' }, { capability_type: 'fabrication_exhaust', derivation: 'evidence_fold' },
          { capability_type: 'upholstery', derivation: 'legacy_hand_entered' }] },
        service_area: { state: 'declared', city: 'Boulder City', state_code: 'NV', radius_miles: 25, mobile: true },
        identity_bridge: { state: 'evidenced' }, facilities: [{ name: 'Private Shop LLC' }], work_record: { jobs: { jobs: 3 } },
      },
    });
    const d = meta(out!.body, 'og:description')!;
    expect(out!.body).toContain('<title>@tigwelder · work record | Nuke</title>');
    expect(d).toBe('Skills from evidence: welding tig, fabrication exhaust · Area: Boulder City, NV within 25 miles, travels to the vehicle · Technician link backed by work · 3 jobs on record');
    expect(out!.body).not.toMatch(/admin|professional|upholstery/i);
    expect(out!.body).not.toMatch(PERSONAL);
    expect(meta(out!.body, 'og:type')).toBe('profile');
  });

  it('a private or unknown profile keeps the plain shell', async () => {
    expect(await call('/providers/nobody', { 'rest:profiles': [] })).toBeNull();
    expect(await call('/providers/bad%20handle!', {})).toBeNull();
    expect(await call(`/providers/actor/${UID}`, {})).toBeNull();
  });

  it('/org/:id gives the name, place and supply kinds without amounts', async () => {
    const out = await call(`/org/${ORG}`, {
      'rest:organizations': [{ id: ORG, business_name: "Tom's Offroad", city: 'Las Vegas', state: 'NV', business_type: 'garage' }],
      organization_supply_read: { work_recorded_on_nuke: { kinds: [{ supply_kind: 'offroad_parts', times: 35, last_on: '2025-09-18' }] }, amount_paid: 9999 },
    });
    expect(out!.body).toContain("<title>Tom's Offroad | Nuke</title>");
    expect(meta(out!.body, 'og:description')).toBe('Garage · Las Vegas, NV · Supplies on record: offroad parts (35 purchase records, last 2025-09-18)');
    expect(out!.body).not.toContain('9999');
    expect(await call('/org/dashboard', {})).toBeNull();
  });

  it('/sitemap-work.xml lists open jobs once, public providers and public organizations, as valid sitemap XML', async () => {
    const out = await call('/sitemap-work.xml', {
      open_requirements_read: { ...BOARD, rows: [...BOARD.rows, { work_order_id: 'not-a-uuid' }], next_after: 'r2' },
      'open_requirements_read:2': { as_of: BOARD.as_of, next_after: null, rows: [{ work_order_id: WO2 }] },
      discovery_providers_read: { providers: [{ handle: 'tig welder', updated_at: '2026-10-18T00:00:00Z' }] },
      'rest:organizations': [{ id: ORG, updated_at: '2026-10-19T00:00:00Z' }, { id: 'bad' }],
    });
    const xml = out!.body;
    expect(out!.res.headers.get('Content-Type')).toContain('application/xml');
    expect(out!.res.headers.get('x-nuke-sitemap')).toBe('jobs=ok;providers=ok;organizations=ok');
    expect(xml.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">')).toBe(true);
    const locs = [...xml.matchAll(/<url><loc>([^<]+)<\/loc>(?:<lastmod>\d{4}-\d{2}-\d{2}<\/lastmod>)?<\/url>/g)].map(m => m[1]);
    expect(locs).toEqual(['https://nuke.ag/jobs', `https://nuke.ag/jobs/${WO}`, `https://nuke.ag/jobs/${WO2}`,
      'https://nuke.ag/providers/tig%20welder', `https://nuke.ag/org/${ORG}`]);
    expect((xml.match(/<url>/g) ?? []).length).toBe(locs.length);
    expect(xml).toContain('</urlset>');
  });

  it('keeps serving the sitemap when a reader fails, and says which', async () => {
    const out = await call('/sitemap-work.xml', { open_requirements_read: BOARD });
    expect(out!.res.headers.get('x-nuke-sitemap')).toBe('jobs=ok;providers=unread;organizations=ok');
    expect(out!.body).toContain(`https://nuke.ag/jobs/${WO}`);
  });

  it('/vehicle/:id canonicalizes to its own URL, not the homepage', async () => {
    const out = await call(`/vehicle/${VEH}`, {
      'rest:vehicles': [{ id: VEH, year: 1983, make: 'GMC', model: 'K2500', trim: 'Sierra Classic', sale_price: 31000 }],
      vehicle_price_facts: [{ vehicle_id: VEH, outcome: 'unknown', sold_amount: null }],
    });
    expect(out!.body).toContain(`<link rel="canonical" href="https://nuke.ag/vehicle/${VEH}" />`);
    expect(out!.body).toContain('<title>1983 GMC K2500 Sierra Classic | Nuke</title>');
    expect(out!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');
    // vehicles.sale_price alone is not a sold event (it can be an unsold high bid).
    expect(out!.body).not.toContain('31,000');
    expect(out!.body).toContain('No recorded sold event');
    expect(out!.body).toContain('"@type":"FAQPage"');
  });

  it('/vehicle/:id lists a cited sold event and cohort median, and ignores vehicles.sale_price', async () => {
    const out = await call(`/vehicle/${VEH}`, {
      'rest:vehicles': [{
        id: VEH, year: 1983, make: 'GMC', model: 'K2500', trim: 'Sierra Classic',
        sale_price: 31000, nuke_estimate: 45000, updated_at: '2026-11-20T12:00:00Z',
      }],
      'rest:vehicle_events': [{
        id: 'evt-1', event_status: 'sold', final_price: 27500, currency_code: 'USD',
        sold_at: '2026-10-02T18:00:00Z', source_platform: 'Bring a Trailer',
        source_url: 'https://bringatrailer.com/listing/1983-gmc-k2500/',
        price_verification: 'verified', sale_truth_role: 'primary',
      }],
      vehicle_price_facts: [{ vehicle_id: VEH, outcome: 'sold', sold_amount: 27500, sold_on: '2026-10-02', sold_amount_from: 'vehicle_events' }],
      get_make_model_terminal: {
        resolved: true,
        price_distribution: { populated: true, median: 57208, n: 105, observed_at: '2026-11-20T00:00:00Z' },
        comps: {
          populated: true,
          rows: [{
            vehicle_id: '11111111-1111-4111-8111-111111111111', year: 1983, make: 'GMC', model: 'K2500',
            sale_price: 64000, sold_date: '2026-09-01', listing_url: 'https://bringatrailer.com/listing/other/',
          }],
        },
      },
    });
    expect(out!.body).toContain('$27,500');
    expect(out!.body).toContain('2026-10-02');
    expect(out!.body).toContain('https://bringatrailer.com/listing/1983-gmc-k2500/');
    expect(out!.body).toContain('Median sale $57,208');
    expect(out!.body).toContain('$64,000');
    expect(out!.body).toContain('href="https://nuke.ag/cohort/gmc/k2500/1983"');
    expect(out!.body).not.toContain('31,000');
    expect(out!.body).not.toContain('45,000');
  });

  it('/cohort/:make/:model/:year canonicalizes to the lowercase path and shows a median when recorded', async () => {
    const out = await call('/cohort/Chevrolet/Chevelle/1967', {
      get_make_model_terminal: {
        resolved: true,
        price_distribution: { populated: true, median: 57208, n: 105, observed_at: '2026-11-20T00:00:00Z' },
      },
    });
    expect(out!.body).toContain('<link rel="canonical" href="https://nuke.ag/cohort/chevrolet/chevelle/1967" />');
    expect(out!.body).toContain('<title>1967 Chevrolet Chevelle value: $57,208 | Nuke</title>');
    expect(out!.body).toContain('Median sale $57,208 · 105 recorded sales · Observed 2026-11-20');
    expect(out!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');
  });

  it('shares a pending anonymous year read across both HTML routes, then reads afresh', async () => {
    vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'anon');
    const { default: middleware } = await import('../middleware');
    const pending: Array<{ args: Record<string, unknown>, key: string | null }> = [];
    let release!: () => void;
    const gate = new Promise<void>(resolve => { release = resolve; });
    let eventReads = 0;
    vi.stubGlobal('fetch', vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = String(input);
      if (url.includes('/rpc/get_make_model_terminal')) {
        const args = JSON.parse(String(init?.body));
        pending.push({ args, key: new Headers(init?.headers).get('apikey') });
        await gate;
        return Response.json({ resolved: true, price_distribution: { populated: true, median: args.p_year, n: 1 } });
      }
      if (url.includes('listing:vehicle_events')) { eventReads++; return Response.json([{ sold: [], listing: [] }]); }
      if (url.includes('/vehicles?')) return Response.json([{ id: VEH, make: 'Sample', model: 'Alpha', year: 1980 }]);
      return new Response(SHELL);
    }));

    const read = async (path: string, accept = 'text/html') =>
      (await middleware(new Request('https://nuke.ag' + path, { headers: { Accept: accept } })))!.text();
    await read(`/api/v1/vehicle/${VEH}`);
    await read(`/vehicle/${VEH}`, 'application/json');
    expect(pending).toHaveLength(0);

    const cohort = '/cohort/sample/alpha/1980';
    const group = Promise.all([...Array.from({ length: 8 }, () => read(cohort)), read(`/vehicle/${VEH}`)]);
    const otherYear = read('/cohort/sample/alpha/1981');
    const otherModel = read('/cohort/sample/beta/1980');
    await vi.waitFor(() => expect(eventReads).toBe(1));
    release();
    const bodies = await group;
    expect(bodies.every(body => body.includes('$1,980'))).toBe(true);
    expect(await otherYear).toContain('$1,981');
    await otherModel;
    expect(pending).toHaveLength(3);
    expect(pending[0]).toEqual({
      key: 'anon', args: { p_make: 'Sample', p_model: 'Alpha', p_year: 1980, p_grain: 'year' },
    });
    await read(cohort);
    expect(pending).toHaveLength(4);
  });

  it('does not retain an unavailable or unresolved terminal or send a missing vehicle year as zero', async () => {
    const path = '/cohort/sample/alpha/1980';
    await call(path, {});
    await call(path, { get_make_model_terminal: { resolved: false } });
    expect(vi.mocked(fetch).mock.calls.filter(([url]) => String(url).includes('/rpc/get_make_model_terminal'))).toHaveLength(1);
    const good = await call(path, { get_make_model_terminal: {
      resolved: true, price_distribution: { populated: true, median: 3500, n: 1 },
    } });
    expect(good!.body).toContain('$3,500');
    await call(`/vehicle/${VEH}`, { 'rest:vehicles': [{ id: VEH, make: 'Sample', model: 'Alpha', year: null }] });
    expect(vi.mocked(fetch).mock.calls.some(([url]) => String(url).includes('/rpc/get_make_model_terminal'))).toBe(false);
  });

  it('/cohort hubs list makes, models and years from make_model_profiles and self-canonicalize', async () => {
    const profiles = [
      { canonical_make: 'Chevrolet', canonical_model: 'Chevelle', year: 1967, updated_at: '2026-11-20' },
      { canonical_make: 'Chevrolet', canonical_model: 'Chevelle', year: 1966, updated_at: '2026-11-18' },
      { canonical_make: 'Ford', canonical_model: 'Mustang', year: 1966, updated_at: '2026-09-01' },
    ];
    const index = await call('/cohort', { 'rest:make_model_profiles': profiles });
    expect(index!.body).toContain('<link rel="canonical" href="https://nuke.ag/cohort" />');
    expect(index!.body).toContain('<title>Vehicle cohorts | Nuke</title>');
    expect(index!.body).toContain('href="https://nuke.ag/cohort/chevrolet"');
    expect(index!.body).toContain('href="https://nuke.ag/cohort/ford"');
    expect(index!.body).toContain('"@type":"CollectionPage"');
    expect(index!.body).not.toContain('$');

    const make = await call('/cohort/chevrolet', { 'rest:make_model_profiles': profiles });
    expect(make!.body).toContain('<link rel="canonical" href="https://nuke.ag/cohort/chevrolet" />');
    expect(make!.body).toContain('<title>Chevrolet cohorts | Nuke</title>');
    expect(make!.body).toContain('href="https://nuke.ag/cohort/chevrolet/chevelle"');
    expect(make!.body).not.toContain('/ford/');
    expect(make!.body).not.toContain('$');

    const model = await call('/cohort/chevrolet/chevelle', { 'rest:make_model_profiles': profiles });
    expect(model!.body).toContain('<link rel="canonical" href="https://nuke.ag/cohort/chevrolet/chevelle" />');
    expect(model!.body).toContain('<title>Chevrolet Chevelle years | Nuke</title>');
    expect(model!.body).toContain('href="https://nuke.ag/cohort/chevrolet/chevelle/1966"');
    expect(model!.body).toContain('href="https://nuke.ag/cohort/chevrolet/chevelle/1967"');
    expect(model!.body).not.toContain('/1969');
    expect(model!.body).not.toContain('$');
  });

  it('home and market faces link to /cohort', async () => {
    const out = await call('/', {});
    expect(out!.body).toContain('href="https://nuke.ag/cohort"');
    expect(out!.body).toContain('href="https://nuke.ag/valuation"');
    expect(out!.body).toContain('href="https://nuke.ag/developers"');
    expect(out!.body).toContain('href="https://nuke.ag/mcp-advisor"');
    expect(out!.body).toContain('href="https://nuke.ag/use"');
    expect(out!.body).toContain('href="https://nuke.ag/about"');
    expect(out!.body).toContain('href="https://nuke.ag/methodology"');
    expect(out!.body).toContain('href="https://nuke.ag/sources"');
    expect(out!.body).toContain('href="https://nuke.ag/api/docs"');
    expect(out!.body).toContain('href="https://nuke.ag/compare"');
  });

  it('/valuation and /developers prerender with self-canonicals and JSON-LD', async () => {
    const valuation = await call('/valuation', {});
    expect(valuation!.body).toContain('<link rel="canonical" href="https://nuke.ag/valuation" />');
    expect(valuation!.body).toContain('<title>Recorded sale prices | Nuke</title>');
    expect(valuation!.body).toContain('valuation_by_ymm');
    expect(valuation!.body).toContain('"@type":"WebApplication"');
    expect(valuation!.body).toContain('"@type":"FAQPage"');
    expect(valuation!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');

    const dev = await call('/developers', {});
    expect(dev!.body).toContain('<link rel="canonical" href="https://nuke.ag/developers" />');
    expect(dev!.body).toContain('<title>Developers | Nuke</title>');
    expect(dev!.body).toContain('https://nuke.ag/mcp/advisor');
    expect(dev!.body).toContain('find_asset');
    expect(dev!.body).toContain('"@type":"FAQPage"');
    expect(dev!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');
  });

  it('/mcp-advisor prerenders a how-to with a self-canonical and does not capture the protocol URL', async () => {
    const page = await call('/mcp-advisor', {});
    expect(page!.body).toContain('<link rel="canonical" href="https://nuke.ag/mcp-advisor" />');
    expect(page!.body).toContain('<title>Nuke Asset Advisor MCP | Nuke</title>');
    expect(page!.body).toContain('find_asset');
    expect(page!.body).toContain('https://nuke.ag/mcp/advisor');
    expect(page!.body).toContain('https://cursor.com/docs/mcp');
    expect(page!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');
    expect(await call('/mcp/advisor', {})).toBeNull();
  });

  it('/use and /use/dealers prerender with self-canonicals and no invented prices', async () => {
    const index = await call('/use', {});
    expect(index!.body).toContain('<link rel="canonical" href="https://nuke.ag/use" />');
    expect(index!.body).toContain('<title>Use cases | Nuke</title>');
    expect(index!.body).toContain('href="https://nuke.ag/use/dealers"');
    expect(index!.body).toContain('"@type":"FAQPage"');
    const dealers = await call('/use/dealers', {});
    expect(dealers!.body).toContain('<link rel="canonical" href="https://nuke.ag/use/dealers" />');
    expect(dealers!.body).toContain('/dealer/:orgId/bulk-editor');
    expect(dealers!.body).toContain('"@type":"WebPage"');
    const auctions = await call('/use/auction-houses', {});
    expect(auctions!.body).toContain('Bring a Trailer listing URLs only');
  });

  it('/about, /methodology, /grades, and /sources prerender with self-canonicals and no invented prices', async () => {
    const about = await call('/about', {});
    expect(about!.body).toContain('<link rel="canonical" href="https://nuke.ag/about" />');
    expect(about!.body).toContain('<title>About | Nuke</title>');
    expect(about!.body).toContain('"@type":"FAQPage"');
    expect(about!.body).toContain('does not fall back to a typed number');
    expect(about!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');

    const method = await call('/methodology', {});
    expect(method!.body).toContain('<link rel="canonical" href="https://nuke.ag/methodology" />');
    expect(method!.body).toContain('<title>Methodology | Nuke</title>');
    expect(method!.body).toContain('capped at 0.6');
    expect(method!.body).toContain('"@type":"WebPage"');

    const grades = await call('/grades', {});
    expect(grades!.body).toContain('<link rel="canonical" href="https://nuke.ag/grades" />');
    expect(grades!.body).toContain('<title>Graded predictions | Nuke</title>');
    expect(grades!.body).toContain('does not fall back to a typed number');
    expect(grades!.body).toContain('"@type":"Dataset"');
    expect(grades!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');

    const sources = await call('/sources', {
      market_sources_read: {
        as_of: '2026-10-16T04:47:00Z',
        columns: ['source', 'name', 'category', 'held_lots', 'held_at', 'population', 'population_method', 'population_confidence', 'population_at'],
        rows: [
          ['mecum', 'Mecum Auctions', 'auction', 213935, '2026-10-16T00:30:07Z', 268979, 'enumerated', 0.85, '2026-10-15T01:00:00Z'],
          ['bat', 'Bring a Trailer', 'auction', 254485, '2026-10-16T00:30:07Z', null, null, null, null],
        ],
      },
    });
    expect(sources!.body).toContain('<link rel="canonical" href="https://nuke.ag/sources" />');
    expect(sources!.body).toContain('<title>Sources | Nuke</title>');
    expect(sources!.body).toContain('market_sources_read');
    expect(sources!.body).toContain('254,485 lots held (counted 2026-10-16)');
    expect(sources!.body).toContain('source total unknown.');
    expect(sources!.res.headers.get('x-nuke-board')).toBe('ok');
  });

  it('/compare and vs-pages prerender with self-canonicals, citations, and no invented prices', async () => {
    const index = await call('/compare', {});
    expect(index!.body).toContain('<link rel="canonical" href="https://nuke.ag/compare" />');
    expect(index!.body).toContain('<title>Compare Nuke | Nuke</title>');
    expect(index!.body).toContain('href="https://nuke.ag/compare/nuke-vs-hagerty"');
    expect(index!.body).toContain('"@type":"FAQPage"');

    const hagerty = await call('/compare/nuke-vs-hagerty', {});
    expect(hagerty!.body).toContain('<link rel="canonical" href="https://nuke.ag/compare/nuke-vs-hagerty" />');
    expect(hagerty!.body).toContain('https://www.hagerty.com/media/market-trends/hagerty-insider/how-the-hagerty-price-guide-is-made/');
    expect(hagerty!.body).not.toContain('<link rel="canonical" href="https://nuke.ag" />');

    const bat = await call('/compare/nuke-vs-bat-results', {});
    expect(bat!.body).toContain('View 275,777 Completed Auctions');
    expect(bat!.body).toContain('https://bringatrailer.com/auctions/results/');

    const alt = await call('/alternatives', {});
    expect(alt!.body).toContain('<link rel="canonical" href="https://nuke.ag/alternatives" />');
    expect(alt!.body).toContain('<title>Alternatives to Nuke | Nuke</title>');
  });
});
