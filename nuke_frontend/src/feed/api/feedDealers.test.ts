import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { runInNewContext } from 'node:vm';
import ts from 'typescript';
import { expect, it } from 'vitest';
import { admitCards } from '../../../../supabase/functions/feed-query/admission';
import { cursorAt, fromPlace, placeAfter, placeOf } from '../../../../supabase/functions/feed-query/keyset';

// Dealer exclusion in feed-query runs on fetched rows, never as SQL not.in (NOT x = ANY(156 ids) made the planner
// seq-scan the whole vehicle_valuation_feed view for every page; 2026-12-03).
const DEALER = '00000000-0000-4000-8000-00000000d0d0';
const OTHER = '00000000-0000-4000-8000-00000000a0a0';
function handler(pages: any[][], missing: string[] = []) {
  const reads: Array<{ table: string; clauses: any[] }> = [];
  let serve!: (request: Request) => Promise<Response>;
  let feedRead = 0;
  const db = {
    rpc(name: string, args: { p_vehicle_ids: string[] }) {
      reads.push({ table: name, clauses: [args.p_vehicle_ids] });
      return { data: args.p_vehicle_ids.map(vehicle_id => ({ vehicle_id, image_url: 'https://fixture.test/' + vehicle_id })), error: null };
    },
    from(table: string) {
    const read = { table, clauses: [] as any[] };
    const result = () => {
      reads.push(read);
      if (table === 'vehicles' && read.clauses.some(c => c[0] === 'in')) {
        const ids: string[] = read.clauses.find(c => c[0] === 'in')[2];
        return { data: ids.filter(id => !missing.includes(id)).map(id => ({
          id, is_public: true, deleted_at: null, listing_kind: 'vehicle',
        })), error: null };
      }
      if (table === 'organizations') return { data: [{ id: DEALER }], error: null };
      if (table === 'vehicle_valuation_feed') return { data: pages[feedRead++] ?? [], error: null };
      return { data: table === 'portfolio_stats_cache' ? null : [], count: 0, error: null };
    };
    const q: any = { then: (yes: any, no: any) => Promise.resolve(result()).then(yes, no) };
    for (const method of ['select','eq','is','in','gte','lte','gt','lt','not','or','order','limit','single','maybeSingle']) {
      q[method] = (...args: any[]) => { read.clauses.push([method,...args]); return q; };
    }
    return q;
  } };
  const source = readFileSync(resolve(process.cwd(), '../supabase/functions/feed-query/index.ts'), 'utf8').replace(/^import .*$/gm, '');
  const code = ts.transpileModule(source, { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.None } }).outputText;
  runInNewContext(code, { Deno: { env: { get: () => '' }, serve: (fn: any) => { serve = fn; } },
    admitCards, cursorAt, fromPlace, placeAfter, placeOf, createClient: () => db, corsHeaders: {}, projectSecretKey: () => '', Request, Response, console: { warn() {}, error() {} } });
  const request = (body: any) => serve(new Request('https://fixture.test/feed-query', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }));
  return { request, reads };
}
const row = (i: number, org: string | null) => ({ display_price: 1000,
  vehicle_id: `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`, origin_organization_id: org,
  feed_rank_score: 100 - i, created_at: '2026-12-01T00:00:00+00:00', event_at: '2026-12-01T00:00:00+00:00',
});

it('excludes dealers, not rows without an organization, and keeps reading past a dealer run', async () => {
  const first = [row(1, null), row(2, DEALER), row(3, DEALER)];
  const second = [row(4, OTHER), row(5, OTHER)];
  const h = handler([first, second]);
  const response = await h.request({ sort: 'feed_rank', limit: 2 });
  expect(response.status).toBe(200);
  const feed = h.reads.filter(r => r.table === 'vehicle_valuation_feed');
  expect(feed).toHaveLength(2);
  for (const r of feed) {
    expect(r.clauses.some(c => c[1] === 'origin_organization_id')).toBe(false);
    expect(r.clauses).toContainEqual(['or', 'has_photos.eq.true,primary_image_url.not.is.null,display_price.not.is.null']);
    expect(r.clauses.some(c => c[0] === 'not' && c[2] === 'in')).toBe(false);
  }
  expect(feed[0].clauses).toContainEqual(['limit', 3]);
  expect(feed[1].clauses).toContainEqual(['limit', 2]);
  const body = await response.json();
  expect(body.items.map((i: any) => i.id)).toEqual([row(1, null).vehicle_id, row(4, null).vehicle_id]);
  expect(body.next_cursor).not.toBeNull();
});

it('reads once and adds no organization clause when dealers are shown', async () => {
  const h = handler([[row(1, DEALER), row(2, OTHER)]]);
  const response = await h.request({ sort: 'feed_rank', limit: 5, include_dealers: true });
  const body = await response.json();
  expect(body.items).toHaveLength(2);
  const feed = h.reads.filter(r => r.table === 'vehicle_valuation_feed');
  expect(feed).toHaveLength(1);
  expect(feed[0].clauses.some(c => c[1] === 'origin_organization_id')).toBe(false);
});

it('checks current vehicle eligibility in batches and refills before advancing the cursor', async () => {
  const [a, b, c, d] = [1, 2, 3, 4].map(i => row(i, OTHER));
  const h = handler([[a, b, c], [d]], [b.vehicle_id]);
  const response = await h.request({ sort: 'feed_rank', limit: 2 });
  const result = await response.json();
  expect(response.status).toBe(200);
  expect(result.items.map((v: any) => [v.id, v.thumbnail_url])).toEqual(
    [a, c].map(r => [r.vehicle_id, 'https://fixture.test/' + r.vehicle_id]));
  expect(result.next_cursor).toBe(c.feed_rank_score + '::' + c.vehicle_id);
  const checks = h.reads.filter(r => r.table === 'vehicles' && r.clauses.some(c => c[0] === 'in'));
  expect(checks).toHaveLength(2);
  for (const { clauses } of checks) {
    expect(clauses).toContainEqual(['eq', 'is_public', true]);
    expect(clauses).toContainEqual(['is', 'deleted_at', null]);
    expect(clauses).toContainEqual(['eq', 'listing_kind', 'vehicle']);
  }
  expect(h.reads.filter(r => r.table === 'vehicle_card_images').map(r => r.clauses[0]))
    .toEqual([[a.vehicle_id, b.vehicle_id, c.vehicle_id], [d.vehicle_id]]);
});

it('continues past repeated admission gaps without leaking a rejected id into the cursor', async () => {
  const page = Array.from({ length: 58 }, (_, i) => row(i + 1, OTHER));
  const h = handler([page.slice(0,51), page.slice(51,53), page.slice(53,55), page.slice(55,57),
    page.slice(49)], page.slice(49,57).map(r => r.vehicle_id));
  const first = await (await h.request({ sort: 'feed_rank', limit: 50 })).json();
  expect(first.items).toHaveLength(49);
  expect(first.next_cursor).toBe(page[48].feed_rank_score + '::' + page[48].vehicle_id);
  const next = await (await h.request({ sort: 'feed_rank', limit: 50, cursor: first.next_cursor })).json();
  expect(next.items.map((item: any) => item.id)).toEqual([page[57].vehicle_id]);
  expect(next.next_cursor).toBeNull();
});

it('does not skip an unread newer listing in the other time stream when refills run out', async () => {
  const [a, b, c, d, e, f, g, h, i, j] = Array.from({ length: 10 }, (_, n) => row(n + 1, OTHER));
  const r = handler([[a, b, c], [{ ...j, sale_status: 'auction_live' }], [d, e], [f, g], [h, i]],
    [b, c, d, e, f, g, h, i].map(row => row.vehicle_id));
  const result = await (await r.request({ sort: 'newest', limit: 2 })).json();
  expect(result.items.map((item: any) => item.id)).toEqual([a.vehicle_id]);
  expect(result.next_cursor).toBe(a.event_at + '::' + a.vehicle_id);
});

it('reports incomplete reads when every candidate is ineligible and no public cursor is safe', async () => {
  const hidden = Array.from({ length: 153 }, (_, i) => row(i + 1, OTHER));
  const h = handler([hidden.slice(0,3), hidden.slice(3,53), hidden.slice(53,103), hidden.slice(103)],
    hidden.map(r => r.vehicle_id));
  const response = await h.request({ sort: 'feed_rank', limit: 2 });
  expect(response.status).toBe(503);
  expect(await response.text()).not.toContain(hidden[0].vehicle_id);
});

it('fills a price page past the last priced vehicle and starts the next one among the rest', async () => {
  const [a, b, c] = [row(1, null), { ...row(2, null), display_price: null }, { ...row(3, null), display_price: null }];
  const h = handler([[a], [b, c]]);
  const body = await (await h.request({ sort: 'price_high', limit: 2 })).json();
  expect(body.items.map((i: any) => i.id)).toEqual([a.vehicle_id, b.vehicle_id]);
  expect(body.next_cursor).toBe(`null::${b.vehicle_id}`);
  const next = handler([[c]]);
  const rest = await (await next.request({ sort: 'price_high', limit: 2, cursor: body.next_cursor })).json();
  expect(rest.items.map((i: any) => i.id)).toEqual([c.vehicle_id]);
  expect(rest.next_cursor).toBeNull();
  const read = next.reads.find(r => r.table === 'vehicle_valuation_feed')!;
  expect(read.clauses).toContainEqual(['is', 'display_price', null]);
  expect(read.clauses).toContainEqual(['gt', 'vehicle_id', b.vehicle_id]);
});
