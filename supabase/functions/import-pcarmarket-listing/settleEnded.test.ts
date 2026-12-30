// The settle lane over an in-memory episode table, with the lot's page answered by a stubbed fetch.
// deno-lint-ignore-file no-explicit-any
import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';

const base = 'https://fixture.supabase.test', key = 'sb_secret_pcarmarket_settle_fixture';
Deno.env.set('SUPABASE_URL', base);
Deno.env.set('SUPABASE_SERVICE_ROLE_KEY', key);
Deno.env.set('SUPABASE_SECRET_KEYS', JSON.stringify({ default: key }));
const { settleEnded } = await import('./targets.ts');
const { parseLotResult } = await import('./ssrPage.ts');

const ID = '33333333-3333-4333-8333-333333333333', slug = '2023-rolex-daytona-panda-watch', SITE = 'https://pcarmarket.com/auction/';
const band = (k: string, v: string) => `<span class="flex h-6 items-center"><span class="t">${k}</span></span><p data-slot="text">${v}</p>`;
const page = (over: { slug?: string; label?: string; amount?: string; ended?: string } = {}) =>
  `<title>2023 Rolex Daytona Panda Watch</title><meta property="og:url" content="https://www.pcarmarket.com/results/${over.slug ?? slug}"/>`
  + band(over.label ?? 'Bid to', over.amount ?? '$26,000') + band('Ended', 'Jul 13, 2026') + '<h2>Watch Details</h2><dl>'
  + `<div><dt>Auction Type</dt><dd>Reserve</dd></div><div><dt>Ended</dt><dd>${over.ended ?? 'Jul 13, 2026, 8:27 PM'}</dd></div></dl><i>${'x'.repeat(1200)}</i>`;
const episode = (over: Record<string, unknown> = {}) => ({ id: ID, vehicle_id: 'v1', source_platform: 'pcarmarket', source_url: SITE + slug, event_status: 'active',
  ended_at: '2023-10-10T00:00:00+00:00', sold_at: null, current_price: null, final_price: null, metadata: { seller: 'x' }, updated_at: '2026-10-19T16:14:07.683+00:00', ...over });

let web: Record<string, string | undefined> = {}, posted: any[] = [], imported: (() => Response) | null = null;
globalThis.fetch = (async (input: RequestInfo | URL, init?: RequestInit) => {
  const req = new Request(input, init), u = new URL(req.url);
  if (u.pathname.endsWith('/import-pcarmarket-listing')) { posted.push(await req.json()); return imported?.() ?? Response.json({ success: true }); }
  if (u.hostname === 'www.pcarmarket.com') return new Response(web[u.pathname] ?? 'Page not found', { status: web[u.pathname] ? 200 : 404, headers: { 'Content-Type': 'text/html' } });
  return Response.json([]);
}) as typeof fetch;

/** Tables as arrays; only what the lane asks of the client. `beforeWrite` runs between the lane's read and its write. */
function client(tables: Record<string, any[]>, beforeWrite?: () => void) {
  const writes: string[] = [];
  const from = (table: string) => {
    const tests: ((r: any) => boolean)[] = [];
    let patch: any = null;
    const run = () => {
      if (patch) beforeWrite?.();
      const hit = (tables[table] ?? []).filter((r) => tests.every((t) => t(r)));
      if (patch) for (const r of hit) { Object.assign(r, patch); writes.push(`${table}: changed`); }
      return { data: hit.map((r) => ({ ...r })), error: null };
    };
    const q: any = {
      select: () => q, or: () => q, order: () => q, limit: () => q,
      eq: (k: string, v: unknown) => { tests.push((r) => r[k] === v); return q; },
      in: (k: string, v: unknown[]) => { tests.push((r) => v.includes(r[k])); return q; },
      update: (p: any) => { patch = p; return q; },
      insert: (row: any) => { writes.push(`${table}: added`); (tables[table] ??= []).push(row); return Promise.resolve({ error: null }); },
      maybeSingle: () => Promise.resolve({ data: run().data[0] ?? null, error: null }),
      then: (ok: any, no: any) => Promise.resolve(run()).then(ok, no),
    };
    return q;
  };
  return { db: { from }, writes };
}
async function settle(tables: Record<string, any[]>, beforeWrite?: () => void) {
  posted = [];
  const c = client(tables, beforeWrite);
  const out = await settleEnded(c.db, base, 6, 0, Date.now() + 30_000);
  return { out, writes: c.writes, ep: tables.vehicle_events[0], log: tables.extraction_runs?.[0] };
}
const test = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

test('a watch: its episode takes the stated bid and close, the wrong date stays in the history, and nothing else is written', async () => {
  web = { [`/results/${slug}`]: page() };
  const { out, writes, ep, log } = await settle({ vehicle_events: [episode()] });
  assertEquals([ep.event_status, ep.current_price, ep.final_price, ep.ended_at, ep.sold_at], ['reserve_not_met', 26000, null, '2026-07-13T20:27:00.000Z', null]);
  assertEquals(ep.metadata.clock_corrections.map((c: any) => [c.field, c.was, c.now]), [['ended_at', '2023-10-10T00:00:00+00:00', '2026-07-13T20:27:00.000Z']]);
  assertEquals([ep.metadata.seller, ep.metadata.settled.basis, ep.id, ep.vehicle_id], ['x', 'results_page', ID, 'v1']);
  assertEquals([writes, posted], [['vehicle_events: changed', 'extraction_runs: added'], []]);
  assertEquals([out.settled, out.reasons, log.metadata.reasons, log.metadata.unsettled], [1, { closed_not_a_car: 1 }, { closed_not_a_car: 1 }, []]);
});

test('a sold tool kit with no date on file takes the sale and both clocks, with no correction', async () => {
  web = { [`/results/${slug}`]: page({ label: 'Sold', amount: '$2,000' }) };
  const { ep } = await settle({ vehicle_events: [episode({ ended_at: null })] });
  assertEquals([ep.event_status, ep.final_price, ep.ended_at, ep.sold_at, ep.metadata.clock_corrections], ['sold', 2000, '2026-07-13T20:27:00.000Z', '2026-07-13T20:27:00.000Z', undefined]);
});

test('a page that names another lot writes nothing', async () => {
  web = { [`/results/${slug}`]: page({ slug: `${slug}-2` }) };
  const { ep, out, log } = await settle({ vehicle_events: [episode()] });
  assertEquals([ep, out.settled, log.metadata.unsettled], [episode(), 0, [{ url: SITE + slug, reason: 'address_mismatch' }]]);
});

test('an episode another writer closed in between is left as that writer left it', async () => {
  web = { [`/results/${slug}`]: page() };
  const tables = { vehicle_events: [episode()] };
  const { ep, out } = await settle(tables, () => { Object.assign(tables.vehicle_events[0], { event_status: 'sold', final_price: 9 }); });
  assertEquals([ep.event_status, ep.final_price, out.reasons], ['sold', 9, { changed_meanwhile: 1 }]);
});

test('a clock the supersession writer locked is not moved', async () => {
  web = { [`/results/${slug}`]: page({ label: 'Sold', amount: '$2,000' }) };
  const { ep } = await settle({ vehicle_events: [episode({ metadata: { clock_locked_by_supersession: { fields: ['ended_at', 'sold_at'] } } })] });
  assertEquals([ep.event_status, ep.ended_at, ep.sold_at, ep.metadata.clock_corrections], ['sold', '2023-10-10T00:00:00+00:00', null, undefined]);
});

test('each reason a lot stays open is counted and names the lot', async () => {
  const at = (s: string, id: string) => episode({ id, source_url: SITE + s });
  web = { '/results/lot-open': page({ slug: 'lot-open', label: 'Current bid' }), '/results/lot-blank': page({ slug: 'lot-blank', ended: '' }), '/results/lot-car': page({ slug: 'lot-car' }).replace('Watch Details', 'Car Details') };
  imported = () => Response.json({ success: false, refused: 'different_car' }, { status: 409 });
  const { out, log } = await settle({ vehicle_events: [at('lot-open', 'a'), at('lot-blank', 'b'), at('lot-car', 'c'), at('lot-gone', 'd')] });
  imported = null;
  assertEquals(out.reasons, { still_open: 1, no_result_on_page: 1, refused_different_car: 1, page_not_found: 1 });
  assertEquals([log.source, log.metadata.unsettled.length, posted.length], ['pcarmarket-settle', 4, 1]);
});

const reads = (path: string, days: number, over: Record<string, unknown> = {}) => Array.from({ length: days }, (_, i) =>
  ({ listing_url: `https://www.pcarmarket.com/${path}/${slug}`, http_status: 404, fetched_at: `2026-12-${30 - i}T10:00:00+00:00`, ...over }));
const reading = (sale_status: string) => ({ id: 'obs1', vehicle_id: 'v1', source_url: SITE + slug, kind: 'listing', is_superseded: false,
  observed_at: '2026-02-11T15:37:53+00:00', structured_data: { sale_status, sale_price: 119000 } });

test('a page gone on both addresses for three days: ended, result unknown, reason page gone; the date and price are not touched', async () => {
  web = {};
  const { ep, out } = await settle({ vehicle_events: [episode()], listing_page_snapshots: [...reads('results', 3), ...reads('auction', 3)], vehicle_observations: [reading('available')] });
  assertEquals([ep.event_status, ep.ended_at, ep.current_price, ep.final_price, ep.metadata.clock_corrections], ['ended', '2023-10-10T00:00:00+00:00', null, null, undefined]);
  assertEquals([ep.metadata.settled.result, ep.metadata.settled.reason, ep.metadata.settled.page_gone.since, out.reasons], ['unknown', 'page_gone', '2026-12-28T10:00:00+00:00', { closed_page_gone: 1 }]);
});

test('a page gone, with a sale stored while it loaded: the stored sale, by the id of the reading', async () => {
  web = {};
  const { ep, out } = await settle({ vehicle_events: [episode({ sold_at: '2026-02-11T15:37:53.511+00:00' })], listing_page_snapshots: [...reads('results', 3), ...reads('auction', 3)], vehicle_observations: [reading('sold')] });
  assertEquals([ep.event_status, ep.final_price, ep.sold_at, ep.metadata.settled.source, out.reasons], ['sold', 119000, '2023-10-10T00:00:00+00:00', 'vehicle_observations/obs1', { closed_from_stored_sale: 1 }]);
  assertEquals(ep.metadata.clock_corrections.map((c: any) => [c.field, c.was]), [['sold_at', '2026-02-11T15:37:53.511+00:00']]);
});

test('two days, one address only, three reads on one day, or a load in between: the lot stays open', async () => {
  web = {};
  const auction = reads('auction', 3), oneDay = [1, 2, 3].map((h) => reads('results', 1, { fetched_at: `2026-12-30T0${h}:00:00+00:00` })[0]);
  const loaded = [...reads('results', 2), reads('results', 1, { http_status: 200, fetched_at: '2026-12-28T12:00:00+00:00' })[0], reads('results', 1, { fetched_at: '2026-12-27T10:00:00+00:00' })[0]];
  for (const results of [reads('results', 2), [], oneDay, loaded]) {
    const { ep, out } = await settle({ vehicle_events: [episode()], listing_page_snapshots: [...results, ...auction] });
    assertEquals([ep, out.reasons], [episode(), { page_not_found: 1 }]);
  }
});

Deno.test('parseLotResult reads no result from a page without a close, a price for Sold, or its own address', () => {
  assertEquals(parseLotResult(page({ amount: '—' })), { status: 'ended', amount: undefined, endedAt: '2026-07-13T20:27:00.000Z', slug });
  assertEquals([parseLotResult(page({ label: 'Sold', amount: '—' })), parseLotResult(page({ ended: 'Jul 13, 2099, 8:27 PM' })), parseLotResult(page().replace('og:url', 'og:x'))], [null, null, null]);
});
