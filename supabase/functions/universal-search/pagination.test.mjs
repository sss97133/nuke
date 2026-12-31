import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

// Execute the actual edge handler offline. Use the repository's installed TS
// compiler, replacing only its network/rate-limit/Deno entry dependencies.
const require = createRequire(new URL('../../../nuke_frontend/package.json', import.meta.url));
const ts = require('typescript');
const compile = name => ts.transpileModule(readFileSync(new URL(name, import.meta.url), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
}).outputText;
const helperModule = { exports: {} };
new Function('exports', compile('./pagination.ts'))(helperModule.exports);
const { candidatePage, preservePrimaryPage } = helperModule.exports;
const regionModule = { exports: {} };
new Function('exports', compile('./regionQuery.ts'))(regionModule.exports);
const boundsModule = { exports: {} };
new Function('exports', compile('./boundsQuery.ts'))(boundsModule.exports);
const listingUrlModule = { exports: {} };
new Function('exports', compile('./listingUrl.ts'))(listingUrlModule.exports);
const liveBidModule = { exports: {} };
new Function('exports', compile('./liveBid.ts'))(liveBidModule.exports);
const lotResultModule = { exports: {} };
new Function('exports', compile('./lotResult.ts'))(lotResultModule.exports);
const handlerCode = compile('./index.ts');
const row = n => ({ id: `vehicle_${String(n).padStart(5, '0')}`, year: 2020, make: 'Porsche', model: 'GT3', relevance: 0.9,
  is_public: true, deleted_at: null, listing_kind: null });
const rows = count => Array.from({ length: count }, (_, i) => row(i));

// Evaluate the relevant PostgREST predicates against current parents. In
// particular, SQL NULL does not satisfy != and top-level OR calls replace one
// another here, so a gate cannot pass merely because its syntax was appended.
const splitClauses = expression => {
  let depth = 0, start = 0; const clauses = [];
  for (let i = 0; i < expression.length; i++) {
    if (expression[i] === '(') depth++;
    else if (expression[i] === ')') depth--;
    else if (expression[i] === ',' && depth === 0) { clauses.push(expression.slice(start, i)); start = i + 1; }
  }
  return [...clauses, expression.slice(start)];
};
const ilikeMatch = (value, pattern) => value != null && new RegExp(`^${String(pattern).split(/(%|_)/).map(part =>
  part === '%' ? '.*' : part === '_' ? '.' : part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('')}$`, 'i').test(String(value));
const matchesExpression = (v, expression) => {
  if (expression.startsWith('and(')) return splitClauses(expression.slice(4, -1)).every(clause => matchesExpression(v, clause));
  if (expression.startsWith('or(')) return splitClauses(expression.slice(3, -1)).some(clause => matchesExpression(v, clause));
  const [, field, operator, value] = expression.match(/^([a-z_]+)\.(is|eq|neq|ilike)\.(.*)$/) || [];
  if (operator === 'is' && value === 'null') return v[field] == null;
  if (operator === 'eq') return v[field] != null && String(v[field]) === value;
  if (operator === 'neq') return v[field] != null && String(v[field]) !== value;
  if (operator === 'ilike') return ilikeMatch(v[field], value);
  throw new Error(`Unexpected fixture predicate: ${expression}`);
};
const applyPredicates = (values, q) => {
  const orExpression = q.ops.filter(op => op[0] === 'or').at(-1)?.[1];
  return values.filter(v => q.ops.every(([op, field, value, other]) => {
    if (op === 'eq') return v[field] === value;
    if (op === 'is') return value === null ? v[field] == null : v[field] === value;
    if (op === 'not' && value === 'is' && other === null) return v[field] != null;
    if (op === 'in') return value.includes(v[field]);
    if (op === 'ilike') return ilikeMatch(v[field], value);
    return true;
  }) && (!orExpression || splitClauses(orExpression).some(clause => matchesExpression(v, clause))));
};

function edgeFixture({ ranked = rows(305), direct = [], ilike = [], year = [], vin = [], vinLookup = null, vinLookupError = false, deep = [], fuzzy = [], parents = [], missingIds = [], tags = [], owned = [],
  rankedError = () => false, enrichmentError = () => false, directError = false, ilikeError = false,
  verifiedUser = null, authThrows = false, eligibilityError = () => false, expand = {}, expandError = false, region = null, urlIds = null, within = null, events = [], facts = [], later = { data: [], error: null } } = {}) {
  const calls = [], allVehicles = new Map([...ranked, ...direct, ...ilike, ...year, ...vin, ...owned,
    ...deep.map(v => ({ ...v, id: v.vehicle_id })), ...fuzzy.map(v => ({ ...v, id: v.vehicle_id })), ...parents].map(v => [v.id, v]));
  for (const id of missingIds) allVehicles.delete(id);
  const respond = q => {
    calls.push(q);
    if (q.table === 'user_vehicle_links') return { data: owned.map(v => ({ vehicle_id: v.id })) };
    if (q.table === 'image_tags') return { data: tags };
    if (q.table === 'vehicle_events') return { data: applyPredicates(events, q) };
    if (q.table !== 'vehicles') return { data: [] };
    if (q.ops.some(op => op[0] === 'in' && op[1] === 'listing_url')) return { data: applyPredicates([...allVehicles.values()], q) };
    const ids = q.ops.find(op => op[0] === 'in')?.[2];
    if (ids) return enrichmentError(q) || eligibilityError(q) ? { data: null, error: { message: 'enrichment/eligibility failure' } }
      : { data: applyPredicates(ids.map(id => allVehicles.get(id)).filter(Boolean), q) };
    const source = q.ops.some(op => op[0] === 'textSearch') ? direct
      : q.ops.some(op => op[0] === 'ilike' && op[1] === 'vin') ? vin
      : q.ops.some(op => op[0] === 'eq' && op[1] === 'year') ? year : ilike;
    const failure = source === direct ? directError : source === ilike ? ilikeError : false;
    if (failure) return { data: null, error: { message: 'reader failure' } };
    const range = q.ops.find(op => op[0] === 'range');
    const limit = q.ops.find(op => op[0] === 'limit');
    const eligible = applyPredicates(source, q);
    return { data: range ? eligible.slice(range[1], range[2] + 1) : eligible.slice(0, limit?.[1] ?? eligible.length) };
  };
  const client = {
    auth: { async getUser(token) {
      calls.push({ auth: 'getUser', token });
      if (authThrows) throw new Error('Auth unavailable');
      return verifiedUser ? { data: { user: { id: verifiedUser } }, error: null }
        : { data: { user: null }, error: { message: 'Invalid token' } };
    } },
    from(table) {
      const q = { table, ops: [] }, builder = {};
      for (const method of ['select', 'eq', 'is', 'not', 'ilike', 'contains', 'in', 'or', 'order', 'range', 'limit', 'textSearch'])
        builder[method] = (...args) => { q.ops.push([method, ...args]); return builder; };
      builder.then = (resolve, reject) => Promise.resolve().then(() => respond(q)).then(resolve, reject);
      return builder;
    },
    async rpc(name, args) {
      calls.push({ rpc: name, args });
      if (name === 'search_vehicles_fts') return rankedError(args) ? { data: null, error: { message: 'ranked timeout' } }
        : { data: ranked.slice(args.offset_count || 0, (args.offset_count || 0) + args.limit_count) };
      if (name === 'vehicle_by_vin_public') return vinLookupError ? { data: null, error: { message: 'locator unavailable' } }
        : { data: vinLookup ?? vin.filter(v => v.is_public === true && !v.deleted_at
          && String(v.vin).trim().toUpperCase() === args.p_vin.trim().toUpperCase()).slice(0, 5).map(v => ({ id: v.id })) };
      if (name === 'search_vehicles_region') return region ? region(args) : { data: null, error: { code: '22023', message: 'no point for city' } };
      // listing_url_vehicle_ids: absent (as before its migration) unless a fixture names its answer
      if (name === 'listing_url_vehicle_ids') return urlIds ? urlIds(args) : { data: null, error: { code: 'PGRST202', message: 'not found' } };
      if (name === 'search_vehicles_within') return within ? within(args) : { data: null, error: { code: 'PGRST202', message: 'not found' } };
      if (name === 'vehicle_price_facts') return { data: facts.filter(f => args.p_vehicle_ids.includes(f.vehicle_id)) };
      if (name === 'vehicle_later_sales') return later;
      if (name === 'search_vehicles_deep') return { data: deep };
      if (name === 'search_vehicles_fuzzy') return { data: fuzzy };
      if (name === 'expand_search_query') {
        if (expandError) return { data: null, error: { message: 'expand failed' } };
        const word = String(args.raw_query).trim().toLowerCase();
        return { data: expand[word] ?? word };
      }
      return { data: [] };
    },
  };
  let handler;
  const dependency = name => {
    if (name === 'https://esm.sh/@supabase/supabase-js@2') return { createClient: () => client };
    if (name === './pagination.ts') return helperModule.exports;
    if (name === './regionQuery.ts') return regionModule.exports;
    if (name === './boundsQuery.ts') return boundsModule.exports;
    if (name === './listingUrl.ts') return listingUrlModule.exports;
    if (name === './liveBid.ts') return liveBidModule.exports;
    if (name === './lotResult.ts') return lotResultModule.exports;
    if (name === '../_shared/rateLimit.ts') return { checkRateLimit: async () => ({ allowed: true }), getClientIp: () => 'offline', rateLimitHeaders: () => ({}) };
    if (name === '../_shared/supabaseKeys.ts') return { projectSecretKey: () => 'offline-service-key' };
    throw new Error(`Unexpected dependency ${name}`);
  };
  new Function('require', 'Deno', 'console', 'exports', handlerCode)(dependency,
    { env: { get: () => '' }, serve: value => { handler = value; } }, { error() {} }, {});
  return { calls, async search(body, authenticated = false) {
    const headers = { 'Content-Type': 'application/json' };
    if (authenticated) headers.Authorization = `Bearer ${typeof authenticated === 'string' ? authenticated : `fixture.${Buffer.from(JSON.stringify({ sub: 'untrusted_claim' })).toString('base64url')}.fixture`}`;
    const response = await handler(new Request('https://example.invalid/search', { method: 'POST', headers, body: JSON.stringify({ query: 'porsche', limit: 100, includeAI: false, ...body }) }));
    return { status: response.status, ...await response.json() };
  } };
}

test('mixed 94-vehicle first page and later pages cover every candidate with no gaps or repeated categories', async () => {
  const f = edgeFixture({ tags: Array.from({ length: 10 }, (_, i) => ({ tag_name: `porsche_${i}`, confidence: 100 })) });
  const seen = [];
  let offset = 0, source;
  do {
    const r = await f.search({ offset, vehicle_source: source });
    assert.equal(r.status, 200); assert.equal(r.total_count, null); assert.equal(r.meta.total_count, null);
    const vehicles = r.results.filter(v => v.type === 'vehicle');
    seen.push(...vehicles.map(v => v.id));
    if (offset === 0) { assert.equal(vehicles.length, 94); assert.equal(r.meta.next_offset, 94); assert.equal(r.results.length, 100); }
    else assert(r.results.every(v => v.type === 'vehicle'));
    source = r.meta.vehicle_source; offset = r.meta.next_offset;
  } while (offset !== null);
  assert.deepEqual(seen, rows(305).map(v => v.id));
  assert.equal(f.calls.filter(c => c.table === 'image_tags').length, 1);
  assert.equal(f.calls.filter(c => c.rpc === 'search_vehicles_deep' || c.rpc === 'search_vehicles_fuzzy').length, 0);
});

test('vehicle-only searches use all slots and page membership follows raw candidates through display filters', async () => {
  const vehicles = rows(205); vehicles[3].canonical_vehicle_type = 'BOAT'; vehicles[4].relevance = 0.8;
  const f = edgeFixture({ ranked: vehicles });
  const first = await f.search({ types: ['vehicle'] });
  assert.equal(first.results.length, 98); assert.equal(first.meta.next_offset, 100); assert.equal(first.meta.has_more, true);
  const second = await f.search({ types: ['vehicle'], offset: first.meta.next_offset, vehicle_source: first.meta.vehicle_source });
  assert.deepEqual(second.results.map(v => v.id), vehicles.slice(100, 200).map(v => v.id));
  assert.equal(second.meta.next_offset, 200);
  const last = await f.search({ types: ['vehicle'], offset: 200, vehicle_source: 'ranked' });
  assert.equal(last.results.length, 5); assert.equal(last.meta.has_more, false); assert.equal(last.meta.next_offset, null);
});

test('mixed display sorting preserves non-UUID candidate rank across first and later pages', async () => {
  const ranked = rows(205).reverse().map((v, i) => ({ ...v, primary_image_url: i % 2 ? 'https://example.invalid/image' : null }));
  const f = edgeFixture({ ranked, tags: Array.from({ length: 10 }, (_, i) => ({ tag_name: `tag_${i}`, confidence: 1000 })) });
  const seen = [];
  let offset = 0, source;
  do {
    const result = await f.search({ offset, vehicle_source: source });
    assert.equal(result.status, 200);
    seen.push(...result.results.filter(r => r.type === 'vehicle').map(r => r.id));
    if (!offset) assert.equal(result.results.length, 100);
    offset = result.meta.next_offset; source = result.meta.vehicle_source;
  } while (offset !== null);
  assert.deepEqual(seen, ranked.map(v => v.id));
  const only = await f.search({ types: ['vehicle'] });
  assert.deepEqual(only.results.map(v => v.id), ranked.slice(0, 100).map(v => v.id));
});

test('restoring reader order retains supplement positions and skips absent primary candidates', () => {
  const first = row(2), second = row(1), supplement = { id: 'supplement' };
  const result = preservePrimaryPage([supplement, second, first, first], new Set(['absent', first.id, second.id]), 3);
  assert.deepEqual(result, [supplement, first, second]);
});

test('supplemental category and owned-vehicle ranking cannot evict any consumed primary ID', async () => {
  const f = edgeFixture({ verifiedUser: 'offline_user', owned: [row(304)], tags: Array.from({ length: 10 }, (_, i) => ({ tag_name: `tag_${i}`, confidence: 1000 })) });
  const r = await f.search({}, true);
  assert.equal(r.meta.next_offset, 94); assert.equal(r.results.length, 100);
  for (const v of rows(94)) assert(r.results.some(result => result.id === v.id));
  const later = await f.search({ offset: 94, vehicle_source: 'ranked' }, true);
  assert.deepEqual(later.results.map(v => v.id), rows(194).slice(94).map(v => v.id));
});

test('ILIKE replacement and direct fallback keep the same reader and stable tie-break on continuation', async () => {
  const ilike = edgeFixture({ ranked: [], ilike: rows(205) });
  const first = await ilike.search({ query: 'porsche gt3', types: ['vehicle'] });
  assert.equal(first.meta.vehicle_source, 'ilike'); assert.equal(first.meta.next_offset, 100);
  const next = await ilike.search({ query: 'porsche gt3', types: ['vehicle'], offset: 100, vehicle_source: first.meta.vehicle_source });
  assert.deepEqual(next.results.map(v => v.id), rows(200).slice(100).map(v => v.id));
  assert.equal(ilike.calls.filter(c => c.rpc === 'search_vehicles_fts').length, 1);
  assert(ilike.calls.filter(c => c.table === 'vehicles').every(c => c.ops.some(op => op[0] === 'order' && op[1] === 'id')));
  const direct = edgeFixture({ direct: rows(205), rankedError: () => true });
  const d1 = await direct.search({ types: ['vehicle'] });
  assert.equal(d1.meta.vehicle_source, 'direct');
  const d2 = await direct.search({ types: ['vehicle'], offset: d1.meta.next_offset, vehicle_source: 'direct' });
  assert.deepEqual(d2.results.map(v => v.id), rows(200).slice(100).map(v => v.id));
  assert.equal(direct.calls.filter(c => c.rpc === 'search_vehicles_fts').length, 1);
});

test('a typed budget goes to the reader as limits, keeps its order and pages on its own source', async () => {
  const parents = rows(150), page = args => ({ data: parents.slice(args.p_offset, args.p_offset + args.p_limit).map(v => ({ vehicle_id: v.id })) });
  const f = edgeFixture({ ranked: [], parents, missingIds: [row(3).id], within: page });
  const query = 'Ford Bronco 1966-1977 under 25k';
  const first = await f.search({ query, types: ['vehicle'] });
  assert.equal(first.status, 200); assert.equal(first.meta.vehicle_source, 'within'); assert.equal(first.meta.next_offset, 100);
  const next = await f.search({ query, types: ['vehicle'], offset: 100, vehicle_source: 'within' });
  assert.equal(next.meta.has_more, false);
  assert.deepEqual([...first.results, ...next.results].map(v => v.id), parents.map(v => v.id).filter(id => id !== row(3).id));
  const calls = f.calls.filter(c => c.rpc === 'search_vehicles_within').map(c => c.args);
  assert.deepEqual(calls[0], { p_words: 'ford & bronco', p_price_min: null, p_price_max: 25000, p_year_min: 1966, p_year_max: 1977, p_limit: 101, p_offset: 0 });
  assert(!f.calls.some(c => c.rpc === 'search_vehicles_fts'));
});

test('a failed limit reader falls back on page one only, and years alone are limits too', async () => {
  const down = edgeFixture();
  const first = await down.search({ query: 'porsche under 25k', types: ['vehicle'] });
  assert.equal(first.status, 200); assert.equal(first.meta.vehicle_source, 'ranked');
  assert.equal((await down.search({ query: 'porsche under 25k', offset: 100, vehicle_source: 'within' })).status, 500);
  assert.equal((await down.search({ query: 'porsche', offset: 100, vehicle_source: 'within' })).status, 400);
  const years = edgeFixture({ ranked: [], parents: rows(2), within: () => ({ data: rows(2).map(v => ({ vehicle_id: v.id })) }) });
  const found = await years.search({ query: 'porsche 1970-1979', types: ['vehicle'] });
  assert.equal(found.meta.vehicle_source, 'within'); assert.equal(found.results.length, 2);
  const { args } = years.calls.find(c => c.rpc === 'search_vehicles_within');
  assert.deepEqual([args.p_words, args.p_price_min, args.p_price_max, args.p_year_min, args.p_year_max], ['porsche', null, null, 1970, 1979]);
});

test('ranked, enrichment and continued fallback failures cannot issue an exhausted or advanced cursor', async () => {
  for (const [options, body] of [
    [{ rankedError: () => true, directError: true }, {}],
    [{ rankedError: args => args.offset_count > 0 }, { offset: 94, vehicle_source: 'ranked' }],
    [{ enrichmentError: () => true }, { offset: 94, vehicle_source: 'ranked' }],
    [{ directError: true }, { offset: 94, vehicle_source: 'direct' }],
    [{ ilikeError: true }, { query: 'porsche gt3', offset: 94, vehicle_source: 'ilike' }],
  ]) {
    const r = await edgeFixture(options).search(body);
    assert.equal(r.status, 500); assert.equal(r.success, false); assert.equal(r.meta, undefined);
  }
});

test('bare-year search uses an ordered candidate cursor and never repeats its first page', async () => {
  const f = edgeFixture({ year: rows(105) });
  const first = await f.search({ query: '2020' });
  assert.equal(first.meta.next_offset, 100); assert.equal(first.meta.vehicle_source, 'year');
  const next = await f.search({ query: '2020', offset: 100, vehicle_source: 'year' });
  assert.deepEqual(next.results.map(v => v.id), rows(105).slice(100).map(v => v.id));
  assert.equal(next.meta.has_more, false);
});

test('invalid or capped offsets are errors rather than silently clamped repeated pages', async () => {
  for (const body of [{ offset: 10001 }, { offset: -1 }, { offset: 1.5 }, { offset: 'NaN' }, { limit: 0 }, { vehicle_source: 'unknown' },
    { vehicle_source: 'year' }, { query: '2020', vehicle_source: 'ranked' }]) {
    const r = await edgeFixture().search(body); assert.equal(r.status, 400); assert.equal(r.success, false); assert.equal(r.meta, undefined);
  }
});

test('candidate lookahead and supplemental selection retain exact boundaries without a manufactured total', () => {
  const p = candidatePage(rows(101), 94, 100);
  assert.equal(p.consumed, 100); assert.equal(p.next_offset, 194); assert.equal(p.rows.at(-1).id, row(99).id);
  const results = [{ id: 'tag' }, ...rows(3)];
  assert.deepEqual(preservePrimaryPage(results, new Set(rows(3).map(v => v.id)), 3), rows(3));
});

test('offset ceiling reports unread candidates separately from exhausted pages, including year search', async () => {
  for (const query of ['porsche', '2020']) {
    const f = edgeFixture({ ranked: rows(10201), year: rows(10201) });
    const source = query === '2020' ? 'year' : 'ranked';
    const boundary = await f.search({ query, offset: 9900, vehicle_source: source });
    assert.equal(boundary.meta.next_offset, 10000); assert.equal(boundary.meta.pagination_limited, false);
    const limited = await f.search({ query, offset: 10000, vehicle_source: source });
    assert.equal(limited.status, 200); assert.equal(limited.meta.has_more, true);
    assert.equal(limited.meta.next_offset, null); assert.equal(limited.meta.pagination_limited, true);
    assert.equal(limited.results.length, 100); assert.equal(limited.meta.total_count, null);
  }
  const exhausted = await edgeFixture({ ranked: rows(10025) }).search({ offset: 10000, vehicle_source: 'ranked' });
  assert.equal(exhausted.meta.has_more, false); assert.equal(exhausted.meta.pagination_limited, false);
  assert.equal(exhausted.meta.next_offset, null);
});

test('forged, malformed, anonymous and unverifiable tokens never authorize owned-vehicle reads', async () => {
  for (const [token, authThrows] of [[true, false], ['malformed', false], [false, false], [true, true]]) {
    const f = edgeFixture({ owned: [{ ...row(999), is_public: false }], authThrows });
    const r = await f.search({}, token);
    assert.equal(r.status, 200); assert.equal(r.success, true);
    assert(!f.calls.some(c => c.table === 'user_vehicle_links'));
    assert(!f.calls.some(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'in' && op[2].includes(row(999).id))));
    assert(!r.results.some(v => v.id === row(999).id));
    // Only a JWT-shaped token is worth asking Auth about; 'malformed' never reaches it.
    assert.equal(f.calls.filter(c => c.auth === 'getUser').length, token === true ? 1 : 0);
  }
});

test('a signed-out visitor key (publishable key or anon JWT) skips the Auth round trip', async () => {
  const anonJwt = `h.${Buffer.from(JSON.stringify({ role: 'anon', iss: 'supabase' })).toString('base64url')}.s`;
  for (const token of ['sb_publishable_fixture', anonJwt]) {
    const f = edgeFixture({ verifiedUser: 'would_be_owner', owned: [{ ...row(999), is_public: false }] });
    const r = await f.search({}, token);
    assert.equal(r.status, 200);
    assert.equal(f.calls.filter(c => c.auth === 'getUser').length, 0);
    assert(!f.calls.some(c => c.table === 'user_vehicle_links'));
  }
});

test('verified Auth identity, never the untrusted payload sub, authorizes the existing owned-vehicle boost', async () => {
  const f = edgeFixture({ verifiedUser: 'verified_owner', owned: [{ ...row(999), is_public: false }] });
  const r = await f.search({}, true);
  assert.equal(r.status, 200);
  const linkQuery = f.calls.find(c => c.table === 'user_vehicle_links');
  assert.deepEqual(linkQuery.ops.find(op => op[0] === 'eq'), ['eq', 'user_id', 'verified_owner']);
  assert(r.results.some(v => v.id === row(999).id));
  assert.equal(r.meta.next_offset, 94);
});

test('VIN exact/partial, year and direct readers enforce all public gates while admitting NULL listing kinds', async () => {
  const vin = '1HGCM82633A004352';
  const candidates = rows(6).map(v => ({ ...v, vin }));
  candidates[0].is_public = false;
  candidates[1].deleted_at = '2026-10-13T00:00:00Z';
  candidates[2].listing_kind = 'non_vehicle_item';
  candidates[4].listing_kind = 'vehicle';
  candidates[5].is_public = null;
  for (const [options, request] of [
    [{ vin: candidates }, { query: vin }],
    [{ vin: candidates.map(v => ({ ...v, vin: `prefix${vin}` })) }, { query: vin }],
    [{ year: candidates }, { query: '2020' }],
    [{ direct: candidates, rankedError: () => true }, { query: 'porsche', types: ['vehicle'] }],
  ]) {
    const r = await edgeFixture(options).search(request);
    assert.equal(r.status, 200);
    assert.deepEqual(r.results.map(v => v.id), [row(3).id, row(4).id]);
  }
});

test('ILIKE composes eligibility, query, location and body groups without replacing the public gate', async () => {
  const candidates = rows(8).map(v => ({ ...v, city: 'Reno', body_style: 'coupe' }));
  candidates[0].is_public = false;
  candidates[1].deleted_at = '2026-10-13T00:00:00Z';
  candidates[2].listing_kind = 'non_vehicle_item';
  candidates[4].listing_kind = 'vehicle';
  candidates[5].city = 'Seattle';
  candidates[6].body_style = 'sedan';
  candidates[7].make = 'Volvo'; candidates[7].model = '240';
  const f = edgeFixture({ ilike: candidates });
  const r = await f.search({ query: 'porsche gt3', vehicle_source: 'ilike', location: 'Reno', body_style: 'coupe' });
  assert.equal(r.status, 200); assert.deepEqual(r.results.map(v => v.id), [row(3).id, row(4).id]);
  const lookup = f.calls.find(c => c.table === 'vehicles' && !c.ops.some(op => op[0] === 'in'));
  assert.equal(lookup.ops.filter(op => op[0] === 'or').length, 1);
});

test('a fully ineligible stale ranked page retains raw candidate continuation without exposing payloads', async () => {
  const ranked = rows(101), parents = ranked.slice(0, 100).map((v, i) => ({ ...v,
    ...(i % 4 === 0 ? { is_public: false } : i % 4 === 1 ? { deleted_at: '2026-10-13T00:00:00Z' }
      : i % 4 === 2 ? { listing_kind: 'non_vehicle_item' } : { is_public: null }),
  }));
  const f = edgeFixture({ ranked, parents });
  const first = await f.search({ types: ['vehicle'] });
  assert.equal(first.status, 200); assert.deepEqual(first.results, []);
  assert.equal(first.meta.has_more, true); assert.equal(first.meta.next_offset, 100);
  assert.equal(first.meta.consumed_candidates, 100); assert.equal(first.meta.vehicle_source, 'ranked');
  const next = await f.search({ types: ['vehicle'], offset: 100, vehicle_source: 'ranked' });
  assert.deepEqual(next.results.map(v => v.id), [row(100).id]); assert.equal(next.meta.has_more, false);
});

test('deep/fuzzy payloads require current eligible parents, including current non-auto classification', async () => {
  for (const source of ['deep', 'fuzzy']) {
    const candidates = rows(6).map(v => ({ ...v, vehicle_id: v.id, match_source: 'comment', snippet: `snippet_${v.id}` }));
    const parents = rows(6);
    parents[0].is_public = false; parents[1].deleted_at = '2026-10-13T00:00:00Z';
    parents[2].listing_kind = 'non_vehicle_item'; parents[5].canonical_vehicle_type = 'BOAT';
    const f = edgeFixture({ ranked: [], [source]: candidates, parents, missingIds: [row(3).id] });
    const r = await f.search({ types: ['vehicle'] });
    assert.equal(r.status, 200); assert.deepEqual(r.results.map(v => v.id), [row(4).id]);
    for (const n of [0,1,2,3,5]) assert(!JSON.stringify(r).includes(`snippet_${row(n).id}`));
  }
});

test('deep/fuzzy eligibility lookup failures fail the page with no advanced/exhausted cursor', async () => {
  for (const source of ['deep', 'fuzzy']) {
    const f = edgeFixture({ ranked: [], [source]: [{ ...row(1), vehicle_id: row(1).id }], eligibilityError: () => true });
    const r = await f.search({ types: ['vehicle'] });
    assert.equal(r.status, 500); assert.equal(r.success, false); assert.deepEqual(r.results, []); assert.equal(r.meta, undefined);
  }
});

test('RPC over-return cannot expand deep/fuzzy current-parent validation beyond their bounded batches', async () => {
  for (const [source, bound] of [['deep', 20], ['fuzzy', 10]]) {
    const f = edgeFixture({ ranked: [], [source]: rows(bound + 5).map(v => ({ ...v, vehicle_id: v.id })) });
    const r = await f.search({ types: ['vehicle'] });
    assert.equal(r.status, 200); assert.equal(r.results.length, bound);
    const lookup = f.calls.find(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'in'));
    assert.equal(lookup.ops.find(op => op[0] === 'in')[2].length, bound);
  }
});

test('verified private-owned result survives but cannot receive a stale public deep/fuzzy payload', async () => {
  const owned = { ...row(999), is_public: false };
  const stale = { ...row(999), vehicle_id: owned.id, match_source: 'comment', snippet: 'unvalidated_private_snippet' };
  const f = edgeFixture({ ranked: [], owned: [owned], parents: [owned], deep: [stale], fuzzy: [stale], verifiedUser: 'verified_owner' });
  const r = await f.search({}, true);
  assert.equal(r.status, 200); assert.deepEqual(r.results.map(v => v.id), [owned.id]);
  assert.equal(r.results[0].relevance_score, 1.5);
  assert(!JSON.stringify(r).includes('unvalidated_private_snippet'));
});

test('a known typo is corrected before the ranked search, so it takes the indexed path', async () => {
  const synonyms = { chevorlet: 'chevrolet', gt: 'gran turismo', chevy: 'chevrolet' };
  const typo = edgeFixture({ expand: synonyms });
  const r = await typo.search({ query: 'chevorlet' });
  assert.equal(r.status, 200);
  const fts = typo.calls.filter(c => c.rpc === 'search_vehicles_fts');
  assert.equal(fts.length, 1);
  assert.equal(fts[0].args.query_text, 'chevrolet');
  assert.equal(typo.calls.filter(c => c.rpc === 'search_vehicles_deep' || c.rpc === 'search_vehicles_fuzzy').length, 0);

  // A multi-word expansion is not adopted: "gt" stays one required term.
  const multi = edgeFixture({ expand: synonyms });
  await multi.search({ query: 'porsche gt' });
  assert.equal(multi.calls.find(c => c.rpc === 'search_vehicles_fts').args.query_text, 'porsche & gt');

  // A nickname becomes the make; words with no entry keep their spelling.
  const nick = edgeFixture({ expand: synonyms });
  await nick.search({ query: 'chevy k5' });
  assert.equal(nick.calls.find(c => c.rpc === 'search_vehicles_fts').args.query_text, 'chevrolet & k5');

  // A failed lookup keeps the query as typed.
  const failed = edgeFixture({ expand: synonyms, expandError: true });
  await failed.search({ query: 'chevorlet' });
  assert.equal(failed.calls.find(c => c.rpc === 'search_vehicles_fts').args.query_text, 'chevorlet');
});

test('every page of a corrected query searches the same terms', async () => {
  const f = edgeFixture({ expand: { porche: 'porsche' } });
  let offset = 0, source; const terms = new Set();
  do {
    const r = await f.search({ query: 'porche', offset, vehicle_source: source });
    assert.equal(r.status, 200);
    source = r.meta.vehicle_source; offset = r.meta.next_offset;
  } while (offset !== null);
  for (const c of f.calls.filter(c => c.rpc === 'search_vehicles_fts')) terms.add(c.args.query_text);
  assert.deepEqual([...terms], ['porsche']);
});

test('single-character model terms reach ranked search on every page', async () => {
  for (const [query, expected] of [
    ['2004 Ford T BIRD', '2004 & ford & t & bird'],
    ['Ford Model T', 'ford & model & t'],
    ['BMW 3', 'bmw & 3'],
    ['the Ford - T', 'ford & t'],
  ]) {
    const f = edgeFixture();
    const first = await f.search({ query });
    await f.search({ query, offset: first.meta.next_offset, vehicle_source: first.meta.vehicle_source });
    assert.deepEqual(f.calls.filter(c => c.rpc === 'search_vehicles_fts').map(c => c.args.query_text), [expected, expected]);
  }
});


test('a pasted link to a listing Nuke holds opens that public vehicle', async () => {
  const car = { ...row(3), listing_url: 'https://bringatrailer.com/listing/2022-lamborghini-aventador-10' };
  const f = edgeFixture({ parents: [car] });
  const r = await f.search({ query: 'https://www.BringATrailer.com/listing/2022-lamborghini-aventador-10/?utm_source=x' });
  assert.equal(r.status, 200);assert.equal(r.query_type, 'url');
  assert.deepEqual(r.results.map(v => [v.id, v.type]), [[car.id, 'vehicle']]);
  assert.equal(r.ai_suggestion, undefined);
  const q = f.calls.find(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'in' && op[1] === 'listing_url'));
  assert.ok(q.ops.some(op => op[0] === 'eq' && op[1] === 'is_public' && op[2] === true), 'public filter applied');
});
test('a link to a private, deleted or unknown listing opens nothing and routes to extraction', async () => {
  const url = 'https://bringatrailer.com/listing/x';
  const hidden = { ...row(4), listing_url: url, is_public: false }, gone = { ...row(5), listing_url: url, deleted_at: '2026-10-01' };
  const f = edgeFixture({ parents: [hidden, gone] });
  const r = await f.search({ query: url });
  assert.deepEqual(r.results, []);
  assert.match(r.ai_suggestion, /extraction/);
  const unknown = await edgeFixture().search({ query: 'https://carsandbids.com/auctions/none' });
  assert.deepEqual(unknown.results, []);
});
test('a pasted Craigslist post page opens the vehicles its post id names, through the public filter, reader order kept', async () => {
  const pasted = 'https://lasvegas.craigslist.org/cto/d/las-vegas-1972-chevy-k10/8010914250.html';
  const first = { ...row(11), listing_url: 'https://craigslist.org/view/d/las-vegas-1972-chevy-k10/abc' };
  const twin = { ...row(12), listing_url: null }, hidden = { ...row(13), is_public: false };
  const f = edgeFixture({ parents: [twin, first, hidden], urlIds: args => ({ data: args.p_url === pasted
    ? [first, twin, hidden].map(v => ({ vehicle_id: v.id, matched_by: 'craigslist_post_id' })) : [] }) });
  const r = await f.search({ query: pasted });
  assert.equal(r.status, 200);assert.equal(r.query_type, 'url');
  assert.deepEqual(r.results.map(v => v.id), [first.id, twin.id]);
  assert.equal(r.ai_suggestion, undefined);
  assert.deepEqual(f.calls.find(c => c.rpc === 'listing_url_vehicle_ids').args, { p_url: pasted });
  const q = f.calls.find(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'in' && op[1] === 'id'));
  assert.ok(q.ops.some(op => op[0] === 'eq' && op[1] === 'is_public' && op[2] === true), 'public filter applied');
  assert.ok(!f.calls.some(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'in' && op[1] === 'listing_url')));
  const miss = await edgeFixture({ parents: [first], urlIds: () => ({ data: [] }) })
    .search({ query: 'https://lasvegas.craigslist.org/cto/d/x/1000000001.html' });
  assert.deepEqual(miss.results, []);
  assert.match(miss.ai_suggestion, /extraction/);
});
test('VIN search reuses indexed locator and current rows without an exact ILIKE scan', async () => {
  const vin = '1HGCM82633A004352', vehicle = { ...row(7), vin: ' 1hgcm82633a004352 ' };
  const f = edgeFixture({ vin: [vehicle], vinLookup: [{ id: vehicle.id, sale_price: 999999, model: 'stale locator value' }] });
  const r = await f.search({ query: vin });
  assert.equal(r.status, 200);assert.equal(r.query_type, 'vin');
  assert.deepEqual(r.results.map(v => v.id), [vehicle.id]);
  assert.equal(r.results[0].title, '2020 Porsche GT3');
  assert.notEqual(r.results[0].metadata.sale_price, 999999);
  assert.deepEqual(f.calls.find(c => c.rpc === 'vehicle_by_vin_public').args, { p_vin: vin });
  assert.equal(f.calls.filter(c => c.table === 'vehicles' && c.ops.some(op => op[0] === 'ilike' && op[1] === 'vin')).length, 0);
});
test('VIN locator cannot leak private, deleted, missing, non-vehicle or changed-VIN parents', async () => {
  const vin = '1HGCM82633A004352', candidates = rows(5).map(v => ({ ...v, vin }));
  candidates[0].is_public = false;candidates[1].deleted_at = '2026-10-01';
  candidates[2].listing_kind = 'non_vehicle_item';candidates[3].vin = '1HGCM82633A004353';
  const f = edgeFixture({ parents: candidates, vinLookup: candidates.map(v => ({ id: v.id })), missingIds: [candidates[4].id] });
  const r = await f.search({ query: vin });
  assert.equal(r.status, 200);assert.deepEqual(r.results, []);
});
test('failed, malformed or over-bound VIN locators are unavailable, never guessed absence or raw fallback', async () => {
  for (const config of [{ vinLookupError: true }, { vinLookup: {} }, { vinLookup: [{ id: null }] }, { vinLookup: rows(6) }]) {
    const f = edgeFixture(config), r = await f.search({ query: '1HGCM82633A004352' });
    assert.equal(r.status, 500);assert.equal(r.success, false);assert.deepEqual(r.results, []);
    assert.equal(f.calls.filter(c => c.table === 'vehicles').length, 0);
  }
});

// Mirrors the reader's caps: a page holds at most 100 rows, and `hidden` rows are dropped after paging (no longer public).
const regionAnswer = (args, n = 3, hidden = new Set()) => {
  const limit = Math.min(args.p_limit, 100);
  return { data: {
    region: { kind: args.p_state ? 'state' : 'radius', state: args.p_state ?? 'NV', zip: args.p_zip ?? null, radius_mi: args.p_radius_mi },
    total: n, by_source: [{ source: 'craigslist', vehicles: n, listed_30d: n }], unplaced_in_state: null, as_of: 'now', limit,
    vehicles: Array.from({ length: Math.max(0, Math.min(n - args.p_offset, limit)) }, (_, i) => args.p_offset + i)
      .filter(k => !hidden.has(k)).map(k => ({ id: `region_${k}`,
        year: 1972, make: 'Ford', model: 'Bronco', city: 'Austin', state: 'TX', source: 'craigslist', distance_mi: null })),
  } };
};

test('a region phrase goes to search_vehicles_region with the remaining words, and pages on its own source', async () => {
  const f = edgeFixture({ region: args => regionAnswer(args, 3) });
  const r = await f.search({ query: 'Ford Bronco in Texas', limit: 2 });
  assert.equal(r.status, 200);
  const call = f.calls.find(c => c.rpc === 'search_vehicles_region');
  assert.equal(call.args.p_query, 'Ford Bronco'); assert.equal(call.args.p_state, 'TX');
  assert.deepEqual(r.results.map(v => v.id), ['region_0', 'region_1']);
  assert.equal(r.meta.vehicle_source, 'region'); assert.equal(r.meta.next_offset, 2); assert.equal(r.total_count, 3);
  assert.deepEqual(r.meta.by_source, [{ source: 'craigslist', vehicles: 3, listed_30d: 3 }]);
  const next = await f.search({ query: 'Ford Bronco in Texas', limit: 2, offset: 2, vehicle_source: 'region' });
  assert.deepEqual(next.results.map(v => v.id), ['region_2']); assert.equal(next.meta.next_offset, null);
  const zip = await f.search({ query: 'trucks within 100 mi of 89101' });
  const zcall = f.calls.filter(c => c.rpc === 'search_vehicles_region').at(-1);
  assert.equal(zip.status, 200); assert.equal(zcall.args.p_zip, '89101'); assert.equal(zcall.args.p_radius_mi, 100);
  assert.equal(zcall.args.p_query, 'trucks');
});

test('a full region page of 100 still pages on: the reader caps a page at 100 and the total says more exist', async () => {
  const f = edgeFixture({ region: args => regionAnswer(args, 250) });
  const r = await f.search({ query: 'Porsche in California', limit: 100 });
  assert.equal(r.results.length, 100); assert.equal(r.meta.has_more, true); assert.equal(r.meta.next_offset, 100);
  const last = await f.search({ query: 'Porsche in California', limit: 100, offset: 200, vehicle_source: 'region' });
  assert.equal(last.results.length, 50); assert.equal(last.meta.has_more, false); assert.equal(last.meta.next_offset, null);
});

test('a region page with rows dropped for visibility moves a full window on, and stops at the reader offset cap', async () => {
  const f = edgeFixture({ region: args => regionAnswer(args, 10, new Set([1])) });
  const r = await f.search({ query: 'Ford Bronco in Texas', limit: 3 });
  assert.deepEqual(r.results.map(v => v.id), ['region_0', 'region_2']);
  assert.equal(r.meta.next_offset, 3);
  const g = edgeFixture({ region: args => regionAnswer(args, 5000) });
  const deep = await g.search({ query: 'Ford Bronco in Texas', limit: 100, offset: 1950, vehicle_source: 'region' });
  assert.equal(deep.meta.has_more, true); assert.equal(deep.meta.next_offset, null); assert.equal(deep.meta.pagination_limited, true);
});

test('a place the reader cannot resolve falls back to the ordinary search', async () => {
  const f = edgeFixture({ region: null });
  const r = await f.search({ query: 'porsche in red' });
  assert.equal(r.status, 200);
  assert.equal(f.calls.filter(c => c.rpc === 'search_vehicles_region').length, 1);
  assert.notEqual(r.meta.vehicle_source, 'region');
  assert(r.results.some(v => v.type === 'vehicle'));
});

test('one or two vehicles are real matches even when the query is a short vintage VIN', async () => {
  const request = { query: '111A22L334455', includeAI: true };
  for (const n of [1, 2]) {
    const result = await edgeFixture({ ranked: rows(n) }).search(request);
    assert.equal(result.status, 200);
    assert.equal(result.results.length, n);
    assert.equal(result.ai_suggestion, undefined);
  }
  const empty = await edgeFixture({ ranked: [] }).search(request);
  assert.equal(empty.results.length, 0);
  assert.match(empty.ai_suggestion, /Try searching/);
  const optedOut = await edgeFixture({ ranked: [] }).search({ ...request, includeAI: false });
  assert.equal(optedOut.ai_suggestion, undefined);
});

test('a live lot carries the bid of its own open event, never the car\'s older figure', async () => {
  const close = new Date(Date.now() + 86_400_000).toISOString(), over = new Date(Date.now() - 86_400_000).toISOString();
  const [live, quiet, ended, sold] = rows(4);
  Object.assign(live, { sale_status: 'auction_live', auction_end_date: close, high_bid: 79250 });
  Object.assign(quiet, { sale_status: 'auction_live', auction_end_date: close, high_bid: 79250 });
  Object.assign(ended, { sale_status: 'ended', auction_end_date: over, high_bid: 60100 });
  Object.assign(sold, { sale_status: 'sold', sale_price: 84900, high_bid: 84900 });
  const event = { event_type: 'auction', event_status: 'active', source_platform: 'bat', bid_count: 3, current_price: 10000, currency_code: 'USD', ended_at: close };
  const { results } = await edgeFixture({ ranked: [live, quiet, ended, sold], events: [{ ...event, vehicle_id: live.id },
    { ...event, vehicle_id: quiet.id, current_price: null }, { ...event, vehicle_id: ended.id }] }).search({ query: 'porsche', limit: 10 });
  const bid = v => { const m = results.find(r => r.id === v.id).metadata; return [m.current_bid, m.currency]; };
  assert.deepEqual(bid(live), [10000, 'USD']);
  for (const v of [quiet, ended, sold]) assert.deepEqual(bid(v), [undefined, undefined]);
  assert.ok(!JSON.stringify(results).includes('79250') && !JSON.stringify(results).includes('60100'));
});

test('an unsold car carries its last lot\'s word and bid, and a sold one keeps its sale', async () => {
  const [unsold, sold, open] = rows(3);
  Object.assign(unsold, { sale_status: 'not_sold', auction_outcome: 'reserve_not_met', sale_price: 29200 });
  Object.assign(sold, { sale_status: 'sold', auction_outcome: 'sold', sale_price: 84900 });
  Object.assign(open, { sale_status: 'available', sale_price: 61000 });
  const f = edgeFixture({ ranked: [unsold, sold, open],
    facts: [{ vehicle_id: unsold.id, price_kind: 'bid', price_amount: 26000, price_live: false, bid_amount: 26000, bid_on: '2025-08-15' }],
    events: [{ vehicle_id: unsold.id, event_type: 'auction', event_status: 'reserve_not_met', current_price: 26000, currency_code: 'USD', ended_at: '2025-08-15T19:00:00Z' },
      { vehicle_id: open.id, event_type: 'auction', event_status: 'sold', final_price: 61000, sold_at: '2020-01-01T00:00:00Z' }] });
  const { results } = await f.search({ query: 'porsche', limit: 10 });
  const of = v => { const m = results.find(r => r.id === v.id).metadata; return [m.lot_result, m.high_bid, m.sale_price, m.sale_confirmed]; };
  assert.deepEqual(of(unsold), ['RESERVE NOT MET', 26000, undefined, undefined]);
  assert.deepEqual(of(sold), [undefined, undefined, 84900, undefined]);
  assert.deepEqual(of(open), [undefined, undefined, 61000, true]);
  assert.ok(!JSON.stringify(results).includes('29200'));
  assert.deepEqual(f.calls.filter(c => c.rpc === 'vehicle_price_facts').map(c => c.args.p_vehicle_ids.length), [2]);
});

test('a sale after the unsold lot is shown only when vehicle_later_sales gives one, asked once for all unsold cars', async () => {
  const cars = rows(2);
  for (const c of cars) Object.assign(c, { sale_status: 'not_sold', auction_outcome: 'reserve_not_met', sale_price: null });
  const shown = async later => {
    const f = edgeFixture({ ranked: cars, later });
    const r = (await f.search({ query: 'porsche', limit: 10 })).results;
    const m = r.find(x => x.id === cars[0].id).metadata;
    return [m.lot_result, m.sale_price, m.sold_on, r.find(x => x.id === cars[1].id).metadata.lot_result,
      f.calls.filter(c => c.rpc === 'vehicle_later_sales').map(c => c.args.p_vehicle_ids.length).join()];
  };
  const sale = { vehicle_id: cars[0].id, amount: 63000, currency_code: 'USD', sold_on: '2026-11-04' };
  assert.deepEqual(await shown({ data: [sale] }), [undefined, 63000, '2026-11-04', 'RESERVE NOT MET', '2']);
  assert.deepEqual(await shown({ data: [] }), ['RESERVE NOT MET', undefined, undefined, 'RESERVE NOT MET', '2']);
  assert.deepEqual(await shown({ data: null, error: { message: 'timeout' } }), ['RESERVE NOT MET', undefined, undefined, 'RESERVE NOT MET', '2']);
});
