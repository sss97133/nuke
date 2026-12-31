import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, stat, writeFile, rm, symlink, open } from 'node:fs/promises';
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { options, anonymousConfiguration, publicClient, inspectPage, runCoverage, lineageSubjects, inspectSpecification, inspectProvenance, runSpecificationLineage, typedLineageSubjects, inspectTypedSpecifications, inspectTypedProvenance, runTypedSpecificationLineage, inspectReportedWork, inspectReportedSources, runReportedWorkLineage, inspectCommentHeaders, inspectCommentLineage, inspectCommentMeasurements, runCommentLineage, inspectBidHeaders, inspectBidLineage, runBidLineage, acceptanceMatrix, reconcilePopulation, comparePopulations, acquireIdentityEvidence, inspectIdentityEvidence, PUBLIC_ACCEPTANCE, main } from './public-reader-coverage.mjs';

// These are offline detector inputs, never production testimony.
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const env = (role, ref = 'qkgaybvrernstplzjaam') => ({ SUPABASE_ANON_KEY: `test.${Buffer.from(JSON.stringify({ role, ref })).toString('base64url')}.test` });
const parent = n => ({ id: id(n), is_public: true, deleted_at: null, listing_kind: null,
  sale_status: 'sold', auction_outcome: 'sold', canonical_outcome: 'sold', canonical_sold_price: 30000,
  year: 1966, make: 'synthetic', model: 'offline', condition_rating: null, body_style: null, engine_type: null, transmission: null, mileage: null });
const fact = n => ({ vehicle_id: id(n), price_kind: 'sold', price_amount: 30000, price_live: false,
  sold_amount: 30000, sold_on: '2024-01-01', sold_basis: 'status', outcome: 'sold', source_url: 'https://example.com/offline-source' });
const scope = extra => ({ scope: 'sold', after: id(0), pageSize: 20, maxPages: 10, until: Date.now() + 60000, ...extra });
function clientFor(pages, responses) {
  let requests = 0, index = 0;
  return { get requests() { return requests; }, async parents(after) { requests++; return { ok: true, status: 200, durationMs: 1, value: pages[index++] ?? [] }; },
    async rpc(name, args) { requests++; return responses?.shift() ?? { ok: true, status: 200, durationMs: 1, value: args.p_vehicle_ids.map(key => fact(Number(key.slice(-12)))) }; } };
}

test('scope uses explicit finite page/time budgets and a resumable UUID cursor', () => {
  const now = Date.now(), args = ['--out', '/private/receipt', '--scope', 'all', '--page-size', '500', '--after', id(7), '--until', new Date(now + 10000).toISOString()];
  assert.equal(options(args, now).after, id(7));
  assert.equal(options(args, now).pageSize, 500);
  for (const bad of [[], ['--out','a','--out','b'], ['--out','a','--scope','raw'], ['--out','a','--page-size','1001'], ['--out','a','--until','bad'], ['--out','a','--after',"x';delete"], ['--out','a','--max-pages','0']]) assert.throws(() => options(bad, now));
});

test('anonymous assay refuses service JWTs, missing anon config and another project', () => {
  assert.equal(anonymousConfiguration(env('anon')).url, 'https://qkgaybvrernstplzjaam.supabase.co');
  for (const bad of [env('service_role'), env('authenticated'), env('anon', 'anotherproject'), env('anon', null),
    { SUPABASE_SERVICE_ROLE_KEY:'secret' }, { SUPABASE_ANON_KEY:'sb_secret_secret' },
    { SUPABASE_ANON_KEY:'sb_publishable_' }, { SUPABASE_ANON_KEY:'sb_publishable_key\n' },
    { ...env('anon'), SUPABASE_URL:'https://example.com' },
    { SUPABASE_ANON_KEY:'sb_publishable_offline', VITE_SUPABASE_URL:'https://example.com' },
    { ...env('service_role'), VITE_SUPABASE_ANON_KEY:'sb_publishable_offline' },
  ]) assert.throws(() => anonymousConfiguration(bad), { message: 'anonymous_configuration_required' });
});

test('current frontend publishable key works only as apikey, without a bearer identity', async () => {
  const source = await readFile(new URL('../../nuke_frontend/src/lib/env.ts', import.meta.url), 'utf8');
  const key = source.match(/'(sb_publishable_[A-Za-z0-9_-]+)'/)?.[1];
  assert.ok(key, 'the current public frontend configuration uses a publishable key');
  for (const name of ['SUPABASE_ANON_KEY', 'VITE_SUPABASE_ANON_KEY']) {
    const config = anonymousConfiguration({ [name]: key, SUPABASE_SERVICE_ROLE_KEY:'sb_secret_offline',
      VITE_SUPABASE_SERVICE_ROLE_KEY:'sb_secret_offline' });
    const calls = [], client = publicClient(config, async (url, init) => { calls.push({ url, init }); return new Response('[]'); });
    assert.equal((await client.parents(id(0), 20, 'all')).ok, true);
    assert.equal((await client.rpc('vehicle_price_facts', { p_vehicle_ids:[id(1)] })).ok, true);
    for (const { url, init } of calls) {
      assert.equal(new URL(url).origin, 'https://qkgaybvrernstplzjaam.supabase.co');
      const headers = new Headers(init.headers);
      assert.ok(headers.get('apikey') === key);
      assert.equal(headers.has('authorization'), false);
      assert.equal(init.redirect, 'error');
    }
  }
});

test('public transport has exact eligibility, keyed pages and a read-only RPC whitelist', async () => {
  const calls = [], config = anonymousConfiguration(env('anon'));
  const c = publicClient(config, async (url, init) => { calls.push({ url, init }); return new Response('[]', { status: 200 }); });
  await c.parents(id(2), 200, 'sold');
  const u = new URL(calls[0].url);
  assert.equal(u.searchParams.get('id'), `gt.${id(2)}`);
  assert.equal(u.searchParams.get('is_public'),'eq.true');
  assert.equal(u.searchParams.get('deleted_at'),'is.null');
  assert.equal(u.searchParams.get('or'),'(listing_kind.is.null,listing_kind.neq.non_vehicle_item)');
  assert.equal(u.searchParams.get('sale_status'),'eq.sold');
  assert.equal(u.searchParams.get('order'),'id.asc');
  assert.equal(u.searchParams.has('offset'),false);
  assert.equal(calls[0].init.redirect,'error');
  assert.equal(calls[0].init.headers.apikey, config.key);
  assert.equal(calls[0].init.headers.Authorization, `Bearer ${config.key}`);
  await c.rpc('vehicle_price_facts',{ p_vehicle_ids:[id(2)] });
  assert.equal(calls[1].init.method,'POST');
  assert.throws(() => c.rpc('ingest-observation',{}));
  assert.throws(() => c.rpc('vehicle_price_facts',{p_vehicle_ids:['bad']}));
  assert.equal(c.requests,2);
});

test('error response keeps status/code and withholds raw error text', async () => {
  const c = publicClient(anonymousConfiguration(env('anon')), async () => new Response(JSON.stringify({code:'57014',message:'PRIVATE ERROR AND CREDENTIAL'}),{status:500}));
  const r = await c.parents(id(0),20,'sold');
  assert.equal(r.ok,false);assert.equal(r.status,500);assert.equal(r.code,'57014');
  assert.equal(JSON.stringify(r).includes('PRIVATE'),false);
});

test('unknown condition and current metadata stay separate from sale-time matching', () => {
  const p=parent(1);p.body_style='coupe';p.condition_rating=0;
  const r=inspectPage([p],[fact(1)],{after:id(0)});
  assert.equal(r.inspected,1);assert.equal(r.factRows,1);assert.deepEqual(r.failures,{});
  assert.equal(r.currentMetadata.condition,1);assert.equal(r.currentMetadata.body,1);
  assert.equal(r.currentMetadata.engine,0);
  assert.equal(Object.hasOwn(r,'conditionAdjustedPrice'),false);
});

test('private/deleted/nonvehicle or repeated/out-of-order parents fail before child reads', async () => {
  for (const bad of [{...parent(1),is_public:false},{...parent(1),deleted_at:'2024-01-01'},{...parent(1),listing_kind:'non_vehicle_item'}]) {
    const c=clientFor([[bad]]);const r=await runCoverage(c,scope());
    assert.equal(c.requests,1);assert.equal(r.stopReason,'parent_scope_or_cursor_invalid');assert.equal(r.status,'failed');
  }
  assert.equal(inspectPage([parent(2),parent(1)],[]).safe,false);
  assert.equal(inspectPage([parent(1),parent(1)],[]).safe,false);
});

test('foreign and duplicate child rows are detected without retaining foreign IDs', () => {
  const r=inspectPage([parent(1)],[fact(1),fact(1),fact(2)]);
  assert.equal(r.failures.duplicate_fold_row,1);assert.equal(r.failures.fold_returned_unrequested_parent,1);
  assert.equal(r.safe,false);assert.equal(JSON.stringify(r).includes(id(2)),false);
});

test('an explicit no-sale cannot be promoted, and invalid date/amount do not pass', () => {
  const r=inspectPage([{...parent(1),auction_outcome:'no_sale'}],[{...fact(1),sold_amount:-20,sold_on:'2024-02-30'}]);
  assert.equal(r.failures.explicit_no_sale_promoted,1);assert.equal(r.failures.sold_amount_not_positive,1);assert.equal(r.failures.sold_date_invalid,1);
  assert.equal(r.diagnostics.stored_sale_outcome_conflict,1);
});

test('known sold status with unknown date/amount is reported as missing evidence', () => {
  const r=inspectPage([parent(1)],[{...fact(1),price_amount:null,sold_amount:null,sold_on:null,source_url:null}]);
  assert.deepEqual(r.failures,{});assert.equal(r.gaps.sold_amount_unknown,1);assert.equal(r.gaps.sold_date_unknown,1);assert.equal(r.gaps.sold_source_unknown,1);
});

test('canonical asks and bids are not reported as inconsistent sale amounts', () => {
  for (const context of ['for_sale','active','reserve_not_met','unknown',null]) {
    const r=inspectPage([{...parent(1),sale_status:'available',auction_outcome:null,canonical_outcome:context}],
      [{...fact(1),price_kind:'ask',sold_amount:null,sold_on:null,sold_basis:null,outcome:context}],{scope:'all'});
    assert.deepEqual(r.diagnostics,{});
    assert.equal(r.denominators.canonicalSold,0);
  }
  // Whether an ask still stands can be unknown (a car its holder speaks for). A bid always knows its lot.
  for (const [price_kind,left] of [['ask',undefined],['bid',1]]) {
    const r=inspectPage([{...parent(1),sale_status:'available',auction_outcome:null,canonical_outcome:null}],
      [{...fact(1),price_kind,price_live:null,sold_amount:null,sold_on:null,sold_basis:null,outcome:null}],{scope:'all'});
    assert.equal(r.failures.fold_shape_invalid,left);
  }
  const r=inspectPage([parent(1)],[{...fact(1),sold_amount:29000,price_amount:29000}]);
  assert.equal(r.diagnostics.canonical_amount_differs_from_sale_fold,1);
  assert.deepEqual(r.denominators,{supportedSaleBasis:1,soldAmount:1,datedSoldAmount:1,canonicalSold:1});
});

test('a discovery locator is a reconciliation candidate, not verified sale attribution', () => {
  const r=inspectPage([{...parent(1),discovery_url:'https://example.com/other-episode',canonical_outcome:'unknown'}],
    [{...fact(1),source_url:null}]);
  assert.equal(r.gaps.sold_source_unknown,1);
  assert.equal(r.diagnostics.sale_fold_source_missing_with_discovery_locator,1);
  assert.equal(r.diagnostics.supported_sale_basis_without_canonical_sold_context,1);
  assert.equal(r.diagnostics.canonical_amount_differs_from_sale_fold,undefined);
});

test('short server-capped pages continue until an empty keyed page', async () => {
  const c=clientFor([[parent(1)],[parent(2)],[]]),events=[];
  const r=await runCoverage(c,scope(),{emit:x=>events.push(x)});
  assert.equal(r.inspectedRecords,2);assert.equal(r.measuredFoldRecords,2);assert.equal(c.requests,5);
  assert.equal(r.stopReason,'current_scope_exhausted');assert.equal(r.status,'passed_operating_invariants_in_current_scope');
  assert.equal(r.sourceQualification,'unmeasured');assert.equal(r.saleTimeFeatureMatching,'unmeasured');
  assert.equal(r.recordRepairs,0);assert.equal(events.at(-1).type,'summary');
});

test('request failure never becomes zero source coverage and two failures stop for diagnosis', async () => {
  const responses=[{ok:false,status:500,code:'57014'},{ok:false,status:500,code:'57014'}];
  const r=await runCoverage(clientFor([[parent(1)],[parent(2)],[parent(3)]],responses),scope());
  assert.equal(r.inspectedRecords,2);assert.equal(r.measuredFoldRecords,0);assert.equal(r.gaps.fold_records_unmeasured,2);
  assert.equal(r.stopReason,'two_consecutive_fold_failures_inspect_cause_before_resuming');
  assert.equal(r.lastFetchedId,id(2));assert.equal(r.lastFullyMeasuredId,id(0));assert.equal(r.exitCode,1);
});

test('invalid fold shape retains inspected parent coverage and marks fold unmeasured', async () => {
  const r=await runCoverage(clientFor([[parent(1)]],[{ok:true,status:200,value:{unexpected:1}}]),scope());
  assert.equal(r.inspectedRecords,1);assert.equal(r.measuredFoldRecords,0);assert.equal(r.gaps.fold_records_unmeasured,1);assert.equal(r.exitCode,1);
});

test('page and clock caps are incomplete rather than success or corpus exhaustion', async () => {
  const r=await runCoverage(clientFor([[parent(1)],[parent(2)]]),scope({maxPages:1}));
  assert.equal(r.exitCode,2);assert.equal(r.stopReason,'page_budget_reached');
  const q=await runCoverage(clientFor([[parent(1)]]),scope({until:10}),{now:()=>20});
  assert.equal(q.exitCode,2);assert.equal(q.inspectedRecords,0);
  const empty=await runCoverage(clientFor([[]]),scope());assert.equal(empty.exitCode,2);
});

test('private append-only receipt records page evidence, omits raw amounts and secrets', async t => {
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-reader-assay-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const out=path.join(dir,'receipt.jsonl'),printed=[];
  assert.equal(await main(['--out',out],{env:env('anon'),client:clientFor([[parent(1)],[]]),print:x=>printed.push(x)}),0);
  const text=await readFile(out,'utf8'),rows=text.trim().split('\n').map(x=>JSON.parse(x));
  assert.equal(rows[0].anonymous,true);assert.equal(rows[1].result.inspected,1);assert.match(rows[1].inputSha256,/^[a-f0-9]{64}$/);
  assert.equal(rows[0].schemaVersion,'public_reader_coverage_v2');assert.match(rows[0].assaySourceSha256,/^[a-f0-9]{64}$/);
  assert.equal(rows.at(-1).type,'summary');assert.equal(text.includes('30000'),false);assert.equal(text.includes(env('anon').SUPABASE_ANON_KEY),false);
  assert.equal((await stat(out)).mode&0o777,0o600);
  assert.equal(printed.join('').includes('offline-source'),false);
  assert.equal(await main(['--out',out],{env:env('anon'),client:clientFor([]),print:()=>{}}),1);
  await writeFile(path.join(dir,'original'),'original');await symlink(path.join(dir,'original'),path.join(dir,'link'));
  assert.equal(await main(['--out',path.join(dir,'link')],{env:env('anon'),client:clientFor([]),print:()=>{}}),1);
  assert.equal(await readFile(path.join(dir,'original'),'utf8'),'original');
});

const manifest = ids => ({ schemaVersion: 'public_reader_lineage_subjects_v1', population: { key: 'offline-selected-reports', basis: 'Synthetic offline regression manifest, not representative production coverage.', complete: false }, vehicleIds: ids });
const spec = extra => ({ field: 'transmission', value: null, reported_value: 'SYNTHETIC PRIVATE CLAIM', source_observation_id: id(100),
  reported_observed_at: '2026-01-01T00:00:00.123456Z', reported_ingested_at: '2026-01-02T00:00:00Z', as_of_at: '2026-01-03T00:00:00Z',
  reported_method: 'synthetic-offline', reported_confidence: 0, reported_source: 'synthetic-offline', reported_conflict: false, ...extra });
const provenance = (n, s = spec()) => ({ vehicle_id: id(n), field: s.field, observations: [{ id: s.source_observation_id, value: s.reported_value,
  observed_at: s.reported_observed_at, ingested_at: s.reported_ingested_at, extraction_method: s.reported_method, confidence: s.reported_confidence, source_slug: s.reported_source,
  content: 'SYNTHETIC PRIVATE SOURCE BODY' }] });
function lineageClient({ parents = [parent(1)], specs = [spec()], drills } = {}) {
  const calls = [];
  return { calls, get requests() { return calls.length; }, async subjects(ids) { calls.push({ reader: 'vehicles', ids }); return { ok: true, status: 200, value: parents }; },
    async rpc(reader, args) { calls.push({ reader, args });
      return drills?.shift() ?? { ok: true, status: 200, value: reader === 'get_vehicle_specs' ? specs : provenance(Number(args.p_vehicle_id.slice(-12)), specs.find(s => s.field === args.p_field)) }; } };
}

test('lineage requires an explicit unique bounded manifest and cannot disguise price scope', () => {
  assert.deepEqual(lineageSubjects(manifest([id(2), id(1)])).ids, [id(1), id(2)]);
  for (const input of [manifest([]), manifest([id(1), id(1).toUpperCase()]), manifest(['not-a-uuid']), { ...manifest([id(1)]), schemaVersion: 'other' }, manifest(Array(10001).fill(id(1)))]) assert.throws(() => lineageSubjects(input));
  const args = ['--out', '/private/output', '--family', 'specifications', '--subjects', '/private/manifest'];
  assert.equal(options(args).scope, 'explicit_manifest');
  for (const extra of [['--scope','all'],['--after',id(1)],['--page-size','20']]) assert.throws(() => options([...args,...extra]));
  assert.throws(() => options(['--out','/private/output','--family','specifications']));
  assert.throws(() => options(['--out','/private/output','--subjects','/private/manifest']));
});

test('explicit subjects use the public parent gate and core-field-only RPC contracts', async () => {
  const calls = [], c = publicClient(anonymousConfiguration(env('anon')), async (url, init) => { calls.push({url,init}); return new Response('[]'); });
  await c.subjects([id(1),id(2)]);
  const u = new URL(calls[0].url);
  assert.equal(u.searchParams.get('id'), `in.(${id(1)},${id(2)})`); assert.equal(u.searchParams.get('deleted_at'),'is.null');
  assert.equal(u.searchParams.get('is_public'),'eq.true'); assert.equal(u.searchParams.get('limit'),'2');
  assert.throws(() => c.subjects(Array(201).fill(id(1))));
  assert.throws(() => c.rpc('get_vehicle_specs',{p_vehicle_id:'bad'}));
  assert.throws(() => c.rpc('get_field_provenance',{p_vehicle_id:id(1),p_field:'unreviewed_other_field'}));
  assert.throws(() => c.rpc('popup_vehicle_intel',{}));
});

test('chunked provenance bytes are refused during consumption, without raw body or zero evidence', async () => {
  let cancelled = false, sent = 0;
  const stream = new ReadableStream({ pull(controller) { sent++; controller.enqueue(new Uint8Array(1200000)); }, cancel() { cancelled = true; } }, { highWaterMark: 0 });
  const c = publicClient(anonymousConfiguration(env('anon')), async () => new Response(stream));
  const result = await c.rpc('get_field_provenance',{p_vehicle_id:id(1),p_field:'transmission'});
  assert.equal(result.ok,false); assert.equal(result.code,'response_byte_limit'); assert.equal(result.value,undefined);
  assert.equal(cancelled,true); assert.equal(sent,2); assert.equal(result.status,200);
});

test('microsecond fold boundaries and zero confidence retain their actual meanings', () => {
  const r = inspectSpecification([spec({ reported_observed_at: '2026-01-03T00:00:00.000001Z' })]);
  assert.equal(r.failures.selected_report_after_fold_cutoff,1); assert.equal(r.gaps.selected_report_confidence_unknown,undefined);
  const offset = inspectSpecification([spec({ reported_observed_at: '2026-01-02T16:00:00-08:00' })]);
  assert.deepEqual(offset.failures,{}); assert.equal(offset.canonicalUnknownWithReport,1); assert.equal(offset.gaps.selected_report_sale_episode_binding_unmeasured,1);
});

test('rooted canonical evidence can coexist with a conflicting selected report', () => {
  const r = inspectSpecification([spec({ value:'OTHER CANONICAL VALUE', reported_value:null, reported_conflict:true, rooted:true }),
    { field:'mileage', value:'123', rooted:false, source_observation_id:null }, { field:'description',value:'SYNTHETIC PRIVATE PROSE' }]);
  assert.equal(r.conflicts,1); assert.equal(r.canonicalWithoutSelectedReport,1); assert.equal(r.unrecognizedFields,1); assert.deepEqual(r.failures,{});
  assert.equal(r.reports[0].reported_conflict,true); assert.equal(inspectSpecification([spec({source_observation_id:null})]).failures.reported_value_without_source_observation,1);
  assert.equal(inspectSpecification([spec(),spec()]).safe,false);
});

test('selected observation identity, value and all known lineage attributes must reach the drill', () => {
  const s = spec(), p = provenance(1,s);
  assert.equal(inspectProvenance(id(1),s,p).lineageMatches,true);
  for (const [field,value,issue] of [['confidence',0.5,'confidence'],['source_slug','foreign-source','source_slug'],['extraction_method','other','method'],['observed_at','2026-02-01Z','event_clock'],['ingested_at','2026-02-01Z','ingest_clock'],['value','OTHER CLAIM','reported_value']]) {
    const bad = structuredClone(p); bad.observations[0][field]=value;
    assert.equal(inspectProvenance(id(1),s,bad).failures[`selected_observation_${issue}_mismatch`],1);
  }
  assert.equal(inspectProvenance(id(2),s,p).failures.provenance_shape_or_subject_invalid,1);
  assert.equal(inspectProvenance(id(1),s,{...p,observations:[]}).failures.selected_observation_missing_from_current_drill,1);
  assert.equal(inspectProvenance(id(1),s,{...p,observations:[...p.observations,...p.observations]}).failures.selected_observation_duplicated_in_drill,1);
});

test('denied subjects never trigger child reads, and raw testimony is omitted from lineage receipts', async () => {
  const c = lineageClient(), events = [];
  const r = await runSpecificationLineage(c,scope(),lineageSubjects(manifest([id(1),id(2),id(3)])),{emit:x=>events.push(x)});
  assert.equal(r.requestedParents,3); assert.equal(r.eligibleParents,1); assert.equal(r.absentOrIneligibleParents,2);
  assert.equal(r.completedParents,1); assert.equal(r.matchingReports,1); assert.equal(r.status,'passed_selected_current_lineage_in_manifest');
  assert.equal(c.calls.filter(x=>x.reader!=='vehicles').length,2); assert.equal(r.conditionAtSale,'unmeasured');
  const text=JSON.stringify(events); for(const privateValue of ['PRIVATE CLAIM','PRIVATE SOURCE BODY',id(2),id(3)]) assert.equal(text.includes(privateValue),false);
  assert.equal(r.databaseWrites,0); assert.equal(r.modelCalls,0); assert.equal(r.recordRepairs,0);
});

test('a malformed or foreign gate fails before source readers and does not retain foreign IDs', async () => {
  const c=lineageClient({parents:[parent(99)]}),events=[];
  const r=await runSpecificationLineage(c,scope(),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
  assert.equal(r.failures.lineage_parent_gate_invalid,1); assert.equal(c.requests,1); assert.equal(JSON.stringify(events).includes(id(99)),false);
});

test('two failed specification reads stop for diagnosis and remain unmeasured', async () => {
  const c=lineageClient({parents:[parent(1),parent(2),parent(3)],drills:[{ok:false,status:500,code:'57014'},{ok:false,status:500,code:'57014'}]});
  const r=await runSpecificationLineage(c,scope(),lineageSubjects(manifest([id(1),id(2),id(3)])));
  assert.equal(r.inspectedParents,2); assert.equal(r.completedParents,0); assert.equal(r.gaps.specification_parents_unmeasured,2);
  assert.equal(r.stopReason,'two_consecutive_lineage_reader_failures_inspect_cause'); assert.equal(r.status,'failed'); assert.equal(c.requests,3);
});

test('provenance refusal and a time cap do not become successful lineage coverage', async () => {
  const c=lineageClient({specs:[spec(),spec({field:'engine_type'})],drills:[{ok:true,status:200,value:[spec(),spec({field:'engine_type'})]},{ok:false,status:200,code:'response_byte_limit'},{ok:false,status:500,code:'57014'}]});
  const r=await runSpecificationLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(r.selectedReports,2); assert.equal(r.drilledReports,0); assert.equal(r.gaps.selected_report_drill_unmeasured,2); assert.equal(r.status,'failed');
  let clock=0;const timed=lineageClient();const rpc=timed.rpc;timed.rpc=async(...args)=>{const value=await rpc(...args);clock=10;return value;};
  const ended=await runSpecificationLineage(timed,scope({until:5}),lineageSubjects(manifest([id(1)])),{now:()=>clock});
  assert.equal(ended.completedParents,0); assert.equal(ended.stopReason,'time_budget_reached'); assert.equal(ended.status,'incomplete'); assert.equal(timed.requests,2);
});

test('lineage CLI keeps a private immutable manifest/assay receipt and a distinct reader family', async t => {
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-lineage-assay-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.jsonl');await writeFile(input,JSON.stringify(manifest([id(1)])));
  assert.equal(await main(['--out',out,'--family','specifications','--subjects',input],{env:env('anon'),client:lineageClient(),print:()=>{}}),0);
  const body=await readFile(out,'utf8'),rows=body.trim().split('\n').map(JSON.parse);
  assert.deepEqual(rows[0].readers,['vehicles','get_vehicle_specs','get_field_provenance']); assert.equal(rows[0].options.scope,'explicit_manifest');
  assert.match(rows.at(-1).manifestSha256,/^[a-f0-9]{64}$/); assert.match(rows[0].assaySourceSha256,/^[a-f0-9]{64}$/);
  assert.equal(body.includes('PRIVATE CLAIM'),false); assert.equal(body.includes('PRIVATE SOURCE BODY'),false); assert.equal((await stat(out)).mode&0o777,0o600);
  assert.equal(await main(['--out',out,'--family','specifications','--subjects',input],{env:env('anon'),client:lineageClient(),print:()=>{}}),1);
});

const typedClaim = extra => ({ property_id: id(300), property_key: 'engine_family_label', data_type: 'string', unit: null,
  value: 'SYNTHETIC FAMILY', status: 'current_canonical_claim', observation_id: id(101), source_observation_id: id(100),
  source_id: id(200), source_url: 'https://example.com/synthetic-private-capture', kind: 'specification',
  extraction_method: 'synthetic-offline', confidence_score: 0, observed_at: '2026-01-02T00:00:00.123456Z', ingested_at: '2026-01-03T00:00:00Z',
  qualifiers: { source_value: 'SYNTHETIC PRIVATE ORIGINAL QUOTATION '.repeat(20), claim_role: 'listing_claim',
    observed_at_basis: 'source_testimony_recorded_at', source_event_time_status: 'unknown',
    source_recorded_at: '2026-01-02T00:00:00.123456Z', source_observed_at: '2026-01-01T00:00:00.123456Z',
    normalization_version: 'retained_engine_family_label_v1', independent_source: false,
    factory_configuration_status: 'unknown', current_configuration_status: 'unknown',
    label_role: 'publisher_powering_engine_label', engine_identity_status: 'unverified', source_capture_sha256: 'a'.repeat(64),
    source_captured_at: '2026-01-01T00:00:00.123456Z', source_capture_basis: 'protected_snapshot',
    source_witness_version: 'retained_description_engine_family_label_v1' }, ...extra });
const typedRow = (n = 1, claims = [typedClaim()]) => ({ vehicle_id: id(n), schema_version: 'vehicle_data_model_v1',
  grain: 'stored_vehicle_record', physical_identity_status: 'unresolved', typed_claims_status: 'current_core_scope_read',
  read_at: '2026-01-04T00:00:00Z', typed_claims: claims, model_scope: { retained_record_fields: 13, record_binding_property_keys: 11,
    canonical_property_keys: 12, source_event_history: 'not_reconstructed', complete_vehicle_model: false, retained_metadata_is_typed_testimony: false },
  retained_record: { property_bindings: [{ value: 'SYNTHETIC METADATA IS NOT TESTIMONY' }] } });
const typedManifest = (ids = [id(1)], claims = [typedClaim()]) => ({ ...manifest(ids), properties: claims.map(c => ({ key:c.property_key, id:c.property_id })) });
const typedDrill = (n = 1, c = typedClaim()) => ({ vehicle_id: id(n), field: c.property_key, observations: [{ ...c.qualifiers,
  id: c.observation_id, value: String(c.value), source_observation_id: c.source_observation_id, source_url: c.source_url,
  kind: c.kind, extraction_method: c.extraction_method, confidence: c.confidence_score, observed_at: c.observed_at, ingested_at: c.ingested_at,
  content: 'SYNTHETIC PRIVATE OBSERVATION BODY' }] });
function typedClient(extra = {}) {
  const calls = [], rows = extra.rows ?? [typedRow()], ok = value => ({ ok:true, status:200, value });
  return { calls, get requests() { return calls.length; }, async subjects(ids) { calls.push({reader:'vehicles', ids}); return extra.gate ?? ok((extra.parents ?? [parent(1)]).filter(p => ids.includes(p.id))); },
    async rpc(reader, args) { calls.push({reader,args});
      if (reader === 'get_vehicle_specs') return extra.bulk ?? ok(rows.filter(r => args.p_vehicle_ids.includes(r.vehicle_id)));
      return extra.drills?.shift() ?? ok(typedDrill(Number(args.p_vehicle_id.slice(-12)), rows.find(r => r.vehicle_id === args.p_vehicle_id).typed_claims.find(c => c.property_key === args.p_field)));
    } };
}

test('typed lineage requires explicit existing property keys and unique expected registry identities', () => {
  assert.equal(typedLineageSubjects(typedManifest()).properties[0].id, id(300));
  for (const properties of [undefined, [], [{key:'other',id:id(300)}], [{key:'engine_family_label',id:'bad'}],
    [{key:'year',id:id(300)},{key:'make',id:id(300)}], [{key:'year',id:id(300)},{key:'year',id:id(301)}],
    [{key:'year',id:id(300),guess:true}]]) assert.throws(() => typedLineageSubjects({...typedManifest(),properties}));
  const args=['--out','private','--family','typed-specifications','--subjects','manifest'];
  assert.equal(options(args).scope,'explicit_manifest');
  for(const flags of [['--scope','all'],['--page-size','20'],['--comment-limit','1000']]) assert.throws(()=>options([...args,...flags]));
});

test('typed bulk RPC allows only an explicit true flag and at most20 distinct valid keys', async () => {
  const calls=[],client=publicClient(anonymousConfiguration(env('anon')),async(url,init)=>{calls.push({url,init});return new Response('[]');});
  await client.rpc('get_vehicle_specs',{p_vehicle_ids:[id(1),id(2)],p_include_typed_claims:true});
  assert.deepEqual(JSON.parse(calls[0].init.body),{p_vehicle_ids:[id(1),id(2)],p_include_typed_claims:true});
  for(const args of [{p_vehicle_ids:[],p_include_typed_claims:true},{p_vehicle_ids:[id(1)],p_include_typed_claims:false},
    {p_vehicle_ids:[id(1)]},{p_vehicle_ids:[id(1)],p_include_typed:true},{p_vehicle_ids:[id(1),id(1)],p_include_typed_claims:true},
    {p_vehicle_ids:Array.from({length:21},(_,n)=>id(n)),p_include_typed_claims:true},{p_vehicle_ids:['bad'],p_include_typed_claims:true},
    {p_vehicle_ids:[id(1)],p_include_typed_claims:true,p_vehicle_id:id(1)}]) assert.throws(()=>client.rpc('get_vehicle_specs',args));
  await client.rpc('get_field_provenance',{p_vehicle_id:id(1),p_field:'engine_family_label'});
  assert.throws(()=>client.rpc('get_field_provenance',{p_vehicle_id:id(1),p_field:'unratified_future_property'}));
  assert.equal(calls.length,2);
});

test('typed envelopes refuse foreign/duplicate parents, changed property identity and metadata promotion', () => {
  const properties=typedLineageSubjects(typedManifest()).properties;
  for(const rows of [[typedRow(2)],[typedRow(),typedRow()], [{...typedRow(),typed_claims_status:'not_requested'}],
    [{...typedRow(),model_scope:{complete_vehicle_model:true,retained_metadata_is_typed_testimony:false}}],
    [typedRow(1,[typedClaim({property_id:id(301)})])],[typedRow(1,[typedClaim({unit:'liters'})])],
    [typedRow(1,[typedClaim({data_type:'integer'})])],[typedRow(1,[typedClaim({value:null})])],
    [typedRow(1,[typedClaim({kind:'bid'})])], [typedRow(1,[typedClaim({source_url:{location:'other'}})])],
    [typedRow(1,[typedClaim(),typedClaim()])]]) assert.equal(inspectTypedSpecifications([id(1)],properties,rows).safe,false);
  const empty=inspectTypedSpecifications([id(1)],properties,[typedRow(1,[])]);
  assert.equal(empty.safe,true);assert.deepEqual(empty.parents[0].unavailable,['engine_family_label']);assert.equal(empty.parents[0].claims.length,0);
});

test('current eleven-key and expanded twelve-key v1 scopes stay distinct, including empty reads', () => {
  // The inspected live v1 owner declares 13 retained fields, 11 record bindings,
  // 11 canonical keys and no reconstructed history. Values here are synthetic.
  const make=typedClaim({property_key:'make',value:'SYNTHETIC MAKE'}),current=typedRow(1,[make]);
  current.model_scope.canonical_property_keys=11;
  const requested=typedManifest([id(1)],[make]).properties;
  assert.equal(inspectTypedSpecifications([id(1)],requested,[current]).safe,true);
  const family=typedRow();
  assert.equal(inspectTypedSpecifications([id(1)],typedManifest().properties,[family]).safe,true);
  family.model_scope.canonical_property_keys=11;
  assert.equal(inspectTypedSpecifications([id(1)],typedManifest().properties,[family]).safe,false);
  // An undeclared family is invalid even when the operator requests only make.
  assert.equal(inspectTypedSpecifications([id(1)],requested,[family]).safe,false);
  const changedHistory=structuredClone(current);changedHistory.model_scope.source_event_history='reconstructed';
  assert.equal(inspectTypedSpecifications([id(1)],requested,[changedHistory]).safe,false);
  const changedBindings=structuredClone(current);changedBindings.model_scope.record_binding_property_keys=12;
  assert.equal(inspectTypedSpecifications([id(1)],requested,[changedBindings]).safe,false);
  const changedFields=structuredClone(current);changedFields.model_scope.retained_record_fields=14;
  assert.equal(inspectTypedSpecifications([id(1)],requested,[changedFields]).safe,false);
  const unknownScope=structuredClone(current);unknownScope.model_scope.canonical_property_keys=13;
  assert.equal(inspectTypedSpecifications([id(1)],requested,[unknownScope]).safe,false);
  const empty=structuredClone(current);empty.typed_claims=[];
  assert.equal(inspectTypedSpecifications([id(1)],requested,[empty]).safe,true);
  delete empty.read_at;
  assert.equal(inspectTypedSpecifications([id(1)],requested,[empty]).safe,false);
  empty.read_at='infinity';
  assert.equal(inspectTypedSpecifications([id(1)],requested,[empty]).safe,false);
});

test('typed projection comparison preserves full quotes, microsecond clocks, zero confidence and explicit uncertainty', () => {
  const c=typedClaim(),drill=typedDrill();
  drill.observations[0].observed_at='2026-01-01T16:00:00.123456-08:00';
  const result=inspectTypedProvenance(id(1),c,typedRow().read_at,drill);
  assert.equal(result.projectionMatches,true);assert.deepEqual(result.failures,{});
  assert.equal(result.originalSourceValidation,'unmeasured');assert.equal(result.registryRatificationValidation,'unmeasured');
  assert.equal(result.gaps.typed_provenance_property_and_source_fk_unprojected,1);
  for(const [field,value,reason] of [['value','ANOTHER CLAIM','typed_observation_value_mismatch'],['source_observation_id',id(999),'typed_source_observation_id_mismatch'],
    ['source_url','https://example.com/other','typed_source_url_mismatch'],['confidence',0.5,'typed_confidence_score_mismatch'],
    ['observed_at','2026-01-02T00:00:00.123457Z','typed_observed_at_mismatch'],
    ['source_value',c.qualifiers.source_value.slice(0,400),'typed_qualifier_source_value_mismatch'],
    ['source_capture_sha256','b'.repeat(64),'typed_qualifier_source_capture_sha256_mismatch'],
    ['property_id',id(998),'typed_property_id_mismatch'],['source_id',id(999),'typed_source_id_mismatch'],
    ['engine_identity_status','verified','typed_qualifier_engine_identity_status_mismatch']]) {
    const changed=typedDrill();changed.observations[0][field]=value;
    assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,changed).failures[reason],1);
  }
});

test('typed numeric/string values remain typed and a family label cannot become verified physical identity', () => {
  for(const [key,data_type,unit,value,text] of [['engine_displacement_l','numeric','liters',5.7,'5.70'],['year','integer',null,1995,'1995']]) {
    const c=typedClaim({property_key:key,data_type,unit,value}),p=typedDrill(1,c);p.observations[0].value=text;
    assert.equal(inspectTypedSpecifications([id(1)],typedManifest([id(1)],[c]).properties,[typedRow(1,[c])]).safe,true);
    assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,p).projectionMatches,true);
    p.observations[0].value='0x10';assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,p).projectionMatches,false);
  }
  const c=typedClaim();c.qualifiers.engine_identity_status='verified';
  assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,typedDrill(1,c)).failures.typed_family_engine_identity_status_invalid,1);
  c.qualifiers.engine_identity_status='unverified';c.observed_at='2026-01-05T00:00:00Z';
  assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,typedDrill(1,c)).failures.typed_observation_after_reader_clock,1);
});

test('missing quote/clock projections and withdrawn claims stay unmeasured; duplicates and wrong subjects fail', () => {
  const c=typedClaim();
  for(const key of ['source_value','source_recorded_at','independent_source','engine_identity_status']) {
    const p=typedDrill();delete p.observations[0][key];
    assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,p).projectionMatches,false);
  }
  const withdrawn=inspectTypedProvenance(id(1),c,typedRow().read_at,{...typedDrill(),observations:[]});
  assert.equal(withdrawn.projectionMatches,false);assert.equal(withdrawn.gaps.typed_observation_unavailable_in_current_drill,1);assert.deepEqual(withdrawn.failures,{});
  const duplicate=typedDrill();duplicate.observations.push(duplicate.observations[0]);
  assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,duplicate).failures.typed_observation_duplicated_in_drill,1);
  assert.equal(inspectTypedProvenance(id(2),c,typedRow().read_at,typedDrill()).failures.typed_provenance_shape_or_subject_invalid,1);
  const missing=typedClaim();delete missing.qualifiers.source_value;
  assert.equal(inspectTypedProvenance(id(1),missing,typedRow().read_at,typedDrill()).gaps.typed_qualifier_source_value_unprojected,1);
  const invalid=typedClaim({confidence_score:NaN});
  assert.equal(inspectTypedProvenance(id(1),invalid,typedRow().read_at,typedDrill(1,invalid)).failures.typed_confidence_invalid,1);
});

test('repeated captures of one listing assertion are counted, not mistaken for support or for a mismatch', async () => {
  // Live 2026-10-15: one displacement claim's provenance listed 16 rows from 16 identical captures of one page.
  const c=typedClaim(),drill=typedDrill(),repeat=n=>({...drill.observations[0],id:id(700+n),source_observation_id:id(800+n)});
  drill.observations.push(repeat(1),repeat(2),{...repeat(3),value:'ANOTHER CLAIM'},{...repeat(4),source_url:'https://example.com/other-page'},
    {...repeat(5),source_value:'SYNTHETIC PRIVATE DIFFERENT QUOTATION'});
  const result=inspectTypedProvenance(id(1),c,typedRow().read_at,drill);
  assert.equal(result.repeatedListingAssertions,2,'Only same page, value and quotation');assert.equal(result.projectionMatches,true);
  assert.deepEqual(result.failures,{});assert.equal(result.gaps.typed_provenance_repeated_listing_assertion,1);
  assert.equal(inspectTypedProvenance(id(1),c,typedRow().read_at,typedDrill()).repeatedListingAssertions,0);
  const repeated=typedDrill();repeated.observations.push(repeat(1));
  const r=await runTypedSpecificationLineage(typedClient({drills:[{ok:true,status:200,value:repeated}]}),scope(),typedLineageSubjects(typedManifest()));
  assert.equal(r.claimsWithRepeatedAssertion,1);assert.equal(r.repeatedAssertionObservations,1);assert.equal(r.gaps.typed_provenance_repeated_listing_assertion,1);
  assert.equal(r.matchedProjectionPairs,1);
});

test('typed runner gates denied parents, emits only private hashes/counters and cannot claim source truth', async () => {
  const client=typedClient(),events=[];
  const r=await runTypedSpecificationLineage(client,scope(),typedLineageSubjects(typedManifest([id(1),id(2)])),{emit:x=>events.push(x)});
  assert.equal(r.eligibleParents,1);assert.equal(r.absentOrIneligibleParents,1);assert.equal(r.matchedProjectionPairs,1);assert.equal(r.unmeasuredPairs,0);
  assert.equal(r.supportedAnswerCoverage,'unmeasured');assert.equal(r.sourceQualification,'unmeasured');assert.equal(r.databaseWrites,0);assert.equal(r.modelCalls,0);
  assert.deepEqual(client.calls[1].args,{p_vehicle_ids:[id(1)],p_include_typed_claims:true});
  assert.equal(r.status,'matched_current_typed_projections_in_manifest');
  const output=JSON.stringify(events);for(const raw of ['PRIVATE ORIGINAL','PRIVATE OBSERVATION','SYNTHETIC FAMILY','https://example.com',id(2)])assert.equal(output.includes(raw),false);
});

test('empty and withheld typed responses never count metadata or unavailable answers as successful projections', async () => {
  for(const rows of [[typedRow(1,[])],[]]) {
    const c=typedClient({rows}),r=await runTypedSpecificationLineage(c,scope(),typedLineageSubjects(typedManifest()));
    assert.equal(r.matchedProjectionPairs,0);assert.equal(r.exitCode,2);assert.equal(c.requests,2);assert.equal(r.supportedAnswerCoverage,'unmeasured');
    assert.equal(r.unavailablePairs+r.unmeasuredPairs,1);
  }
  const c=typedClient({parents:[]}),r=await runTypedSpecificationLineage(c,scope(),typedLineageSubjects(typedManifest()));
  assert.equal(c.requests,1);assert.equal(r.eligiblePairs,0);assert.equal(r.exitCode,2);
});

test('unsafe typed gate and bulk output stop without foreign IDs or child reads', async () => {
  for(const extra of [{gate:{ok:true,value:[parent(999)]}},{bulk:{ok:true,value:[typedRow(999)]}}]) {
    const c=typedClient(extra),events=[],r=await runTypedSpecificationLineage(c,scope(),typedLineageSubjects(typedManifest()),{emit:x=>events.push(x)});
    assert.equal(r.status,'failed');assert.ok(c.requests<=2);assert.equal(JSON.stringify(events).includes(id(999)),false);
  }
});

test('typed requests are batched to20 and two reader failures stop with unmeasured pairs', async () => {
  const ids=Array.from({length:45},(_,n)=>id(n+1)),parents=ids.map((_,n)=>parent(n+1));
  const c=typedClient({parents,bulk:{ok:false,status:500,code:'57014'}});
  const r=await runTypedSpecificationLineage(c,scope(),typedLineageSubjects(typedManifest(ids)));
  assert.equal(r.stopReason,'two_typed_reader_failures_inspect_cause');assert.equal(r.unmeasuredPairs,40);assert.equal(r.ungatedParents,5);
  assert.deepEqual(c.calls.filter(x=>x.reader==='get_vehicle_specs').map(x=>x.args.p_vehicle_ids.length),[20,20]);
});

test('typed deadline and provenance body refusal remain unmeasured and preserve finite stop reasons', async () => {
  let clock=0;const c=typedClient(),rpc=c.rpc;c.rpc=async(...args)=>{const result=await rpc(...args);clock=10;return result;};
  const timed=await runTypedSpecificationLineage(c,scope({until:5}),typedLineageSubjects(typedManifest()),{now:()=>clock});
  assert.equal(timed.stopReason,'time_budget_reached');assert.equal(timed.unmeasuredPairs,1);assert.equal(c.requests,2);
  const refused=typedClient({drills:[{ok:false,status:200,code:'response_byte_limit'}]});
  const r=await runTypedSpecificationLineage(refused,scope(),typedLineageSubjects(typedManifest()));
  assert.equal(r.drilledClaims,0);assert.equal(r.unmeasuredPairs,1);assert.equal(r.status,'failed');
  const pageClient=typedClient({parents:Array.from({length:21},(_,n)=>parent(n+1)),rows:[]});
  const limited=await runTypedSpecificationLineage(pageClient,scope({maxPages:1}),typedLineageSubjects(typedManifest(Array.from({length:21},(_,n)=>id(n+1)))));
  assert.equal(limited.stopReason,'page_budget_reached');assert.equal(limited.ungatedParents,1);assert.equal(pageClient.requests,2);
});

test('typed CLI preserves the distinct mode, manifest identity, exclusive receipt and omitted testimony', async t => {
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-typed-lineage-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.jsonl');await writeFile(input,JSON.stringify(typedManifest()));
  const args=['--out',out,'--family','typed-specifications','--subjects',input];
  assert.equal(await main(args,{env:env('anon'),client:typedClient(),print:()=>{}}),0);
  const body=await readFile(out,'utf8'),rows=body.trim().split('\n').map(JSON.parse),summary=rows.at(-1);
  assert.equal(rows[0].options.family,'typed-specifications');assert.equal(summary.matchedProjectionPairs,1);
  assert.equal(summary.supportedAnswerCoverage,'unmeasured');assert.match(summary.manifestSha256,/^[a-f0-9]{64}$/);
  assert.equal(body.includes('PRIVATE ORIGINAL'),false);assert.equal(body.includes('SYNTHETIC FAMILY'),false);assert.equal((await stat(out)).mode&0o777,0o600);
  assert.equal(await main(args,{env:env('anon'),client:typedClient(),print:()=>{}}),1);
});

const WORK = 'Work in September 2026 included SYNTHETIC PRIVATE WORK.';
const RECOMMENDED_CLAUSE = 'The SYNTHETIC PRIVATE PART was replaced in July 2023';
const RECOMMENDED = `${RECOMMENDED_CLAUSE}, an inspection at that time recommended SYNTHETIC PRIVATE FOLLOW-UP.`;
const report = (n = 1, extra = {}) => ({ observation_id: id(400 + n), kind: 'activity', report_status: 'publisher_reported_completion',
  occurrence_status: 'unverified', performer_id: null, performer_status: 'unknown', independent_source: false, intent_status: 'unknown',
  observed_at_basis: 'source_testimony_recorded_at', reported_date: '2026-09', reported_date_label: 'September 2026', date_precision: 'month',
  performed_clause: WORK, source_value: WORK, source_observation_id: id(500), source_id: id(200),
  source_url: 'https://bringatrailer.com/listing/synthetic-private-listing/', source_captured_at: '2026-10-10T02:40:06.123456Z',
  source_recorded_at: '2026-10-10T02:40:08.811435+00:00', source_capture_sha256: 'c'.repeat(64), source_capture_basis: 'direct_fetch',
  source_witness_version: 'retained_description_reported_work_v1', observed_at: '2026-10-10T02:40:08.811435+00:00',
  ingested_at: '2026-10-15T07:00:00.000001+00:00', confidence_score: 0.4, ...extra });
const recommendedReport = () => report(2, { performed_clause: RECOMMENDED_CLAUSE, source_value: RECOMMENDED, reported_date: '2023-07', reported_date_label: 'July 2023' });
const reportSource = (extra = {}) => ({ id: id(500), vehicle_id: id(1), kind: 'listing', is_superseded: false, source_id: id(200),
  source_url: 'https://bringatrailer.com/listing/synthetic-private-listing/', observed_at: '2026-10-10T02:40:06.123456+00:00',
  ingested_at: '2026-10-10T02:40:08.811435+00:00', extraction_method: 'html_description_capture',
  content_text: `SYNTHETIC PRIVATE SOURCE BODY opens here. ${WORK} ${RECOMMENDED} It closes here.`,
  source_captured_at: '2026-10-10T02:40:06.123456Z', source_capture_sha256: 'c'.repeat(64), source_capture_basis: 'direct_fetch',
  extractor_input_truncated: false, ...extra });
const buildLog = (reports = [report(), recommendedReport()], work = []) => ({ work_records: work, reported_work: reports });
function reportClient(extra = {}) {
  const calls = [], ok = value => ({ ok: true, status: 200, value });
  return { calls, get requests() { return calls.length; },
    async subjects(ids) { calls.push({ reader: 'vehicles', ids }); return extra.gate ?? ok((extra.parents ?? [parent(1)]).filter(p => ids.includes(p.id))); },
    async rpc(reader, args) { calls.push({ reader, args }); return extra.logs?.shift() ?? extra.log ?? ok(buildLog()); },
    async reportSources(vehicleId, ids) { calls.push({ reader: 'vehicle_observations', vehicleId, ids });
      return extra.sources?.shift() ?? ok((extra.rows ?? [reportSource()]).filter(x => ids.includes(x.id))); } };
}

test('reported-work family needs an explicit manifest and the opt-in reader with exact arguments', async () => {
  const args = ['--out', 'private', '--family', 'reported-work', '--subjects', 'manifest'];
  assert.equal(options(args).scope, 'explicit_manifest');
  assert.throws(() => options(['--out', 'private', '--family', 'reported-work']));
  for (const flags of [['--scope', 'all'], ['--page-size', '20'], ['--bid-limit', '1000']]) assert.throws(() => options([...args, ...flags]));
  const calls = [], client = publicClient(anonymousConfiguration(env('anon')), async (url, init) => { calls.push({ url, init }); return new Response('[]'); });
  await client.rpc('vehicle_build_log_public', { p_vehicle_id: id(1), p_include_reported: true });
  assert.match(calls[0].url, /\/rest\/v1\/rpc\/vehicle_build_log_public$/);
  assert.deepEqual(JSON.parse(calls[0].init.body), { p_vehicle_id: id(1), p_include_reported: true });
  for (const bad of [{ p_vehicle_id: id(1) }, { p_vehicle_id: id(1), p_include_reported: false }, { p_vehicle_id: 'bad', p_include_reported: true },
    { p_vehicle_id: id(1), p_include_reported: true, p_limit: 5 }, { p_vehicle_ids: [id(1)], p_include_reported: true }]) {
    assert.throws(() => client.rpc('vehicle_build_log_public', bad));
  }
  await client.reportSources(id(1), [id(500)]);
  const drill = new URL(calls[1].url);
  assert.equal(drill.pathname, '/rest/v1/vehicle_observations');
  assert.equal(drill.searchParams.get('id'), `in.(${id(500)})`); assert.equal(drill.searchParams.get('vehicle_id'), `eq.${id(1)}`);
  assert.match(drill.searchParams.get('select'), /content_text/);
  assert.equal(/source_observation_id|performed_clause|reported_date/.test(drill.searchParams.get('select')), false, 'Parent listing fields only; the activity child stays private');
  assert.throws(() => client.reportSources('bad', [id(500)])); assert.throws(() => client.reportSources(id(1), []));
  assert.equal(calls.length, 2);
});

test('matching reports drill to the exact source sentence and keep recommendation context out of the performed clause', async () => {
  const client = reportClient(), events = [];
  const r = await runReportedWorkLineage(client, scope(), lineageSubjects(manifest([id(1), id(2)])), { emit: x => events.push(x) });
  assert.equal(r.status, 'matched_current_reported_work_in_manifest'); assert.equal(r.exitCode, 0);
  assert.equal(r.eligibleParents, 1); assert.equal(r.absentOrIneligibleParents, 1);
  assert.equal(r.selectedReports, 2); assert.equal(r.matchingReports, 2); assert.equal(r.sourcesFound, 2);
  assert.equal(r.sourceCapability, 'reader_asserted'); assert.equal(r.publisherTruth, 'unmeasured'); assert.equal(r.physicalOccurrence, 'unmeasured');
  assert.equal(r.supportedAnswerCoverage, 'unmeasured'); assert.equal(r.databaseWrites, 0); assert.equal(r.modelCalls, 0);
  assert.deepEqual(client.calls.filter(c => c.reader === 'vehicle_observations').map(c => c.ids), [[id(500)]], 'One drill per parent, distinct sources');
  const output = JSON.stringify(events);
  for (const raw of ['SYNTHETIC PRIVATE', 'synthetic-private-listing', id(2)]) assert.equal(output.includes(raw), false);
});

test('an absent opt-in overload is incomplete, never agreement, and stops before any source read', async () => {
  const client = reportClient({ log: { ok: false, status: 404, code: 'PGRST202' } });
  const r = await runReportedWorkLineage(client, scope(), lineageSubjects(manifest([id(1)])));
  assert.equal(r.status, 'incomplete'); assert.equal(r.exitCode, 2); assert.equal(r.stopReason, 'reported_work_reader_absent');
  assert.equal(r.gaps.reported_work_reader_absent, 1); assert.equal(r.matchingReports, 0); assert.deepEqual(r.failures, {});
  assert.equal(client.calls.some(c => c.reader === 'vehicle_observations'), false);
});

test('zero reports is missing support, and legacy confirmed rows are counted, not treated as reports', async () => {
  const client = reportClient({ log: { ok: true, status: 200, value: buildLog([], [{ observation_id: id(9), item: 'SYNTHETIC PRIVATE LEGACY' }]) } });
  const r = await runReportedWorkLineage(client, scope(), lineageSubjects(manifest([id(1)])));
  assert.equal(r.status, 'measured_with_missing_or_unmatched_reports'); assert.equal(r.exitCode, 2);
  assert.equal(r.parentsWithoutReports, 1); assert.equal(r.gaps.reported_work_absent_for_parent, 1); assert.equal(r.legacyWorkRecords, 1);
  assert.equal(r.selectedReports, 0); assert.equal(client.calls.some(c => c.reader === 'vehicle_observations'), false);
});

test('a repeated listing sentence is inflation, not corroboration', () => {
  // Live 2026-10-15: one listing page held 16 identical captures; each is the same assertion.
  const repeat = report(3, { source_observation_id: id(501) });
  assert.equal(inspectReportedWork(buildLog([report(), repeat])).failures.reported_work_repeated_listing_sentence, 1);
  const otherPage = report(3, { source_observation_id: id(501), source_url: 'https://bringatrailer.com/listing/synthetic-relisting/' });
  assert.deepEqual(inspectReportedWork(buildLog([report(), otherPage])).failures, {}, 'A different listing page is a separate publication');
  assert.equal(inspectReportedWork(buildLog([report(), report()])).failures.reported_work_observation_duplicated, 1);
});

test('v2 passive-sentence witnesses are accepted beside v1 only when the performed clause is the whole sentence', async () => {
  const PASSIVE = 'The SYNTHETIC PRIVATE FLUID was flushed in September 2026.';
  const v2 = report(3, { source_witness_version: 'retained_description_reported_work_v2', performed_clause: PASSIVE, source_value: PASSIVE });
  const inspected = inspectReportedWork(buildLog([report(), v2]));
  assert.deepEqual(inspected.failures, {}); assert.equal(inspected.reports.length, 2);
  const rows = [reportSource({ content_text: `SYNTHETIC PRIVATE SOURCE BODY opens here. ${WORK} ${PASSIVE} It closes here.` })];
  const client = reportClient({ log: { ok: true, status: 200, value: buildLog([report(), v2]) }, rows });
  const r = await runReportedWorkLineage(client, scope(), lineageSubjects(manifest([id(1)])));
  assert.equal(r.status, 'matched_current_reported_work_in_manifest'); assert.equal(r.matchingReports, 2); assert.deepEqual(r.failures, {});
  const PREFIX = 'The SYNTHETIC PRIVATE FLUID was flushed in September 2026';
  const partial = report(3, { source_witness_version: 'retained_description_reported_work_v2', performed_clause: PREFIX, source_value: `${PREFIX}, and SYNTHETIC PRIVATE MORE.` });
  assert.equal(inspectReportedWork(buildLog([partial])).failures.reported_work_v2_clause_not_whole_sentence, 1);
  for (const version of ['retained_description_reported_work_v3', 'retained_description_engine_family_label_v1', null]) {
    const refused = inspectReportedWork(buildLog([report(1, { source_witness_version: version })]));
    assert.equal(refused.failures.reported_work_source_witness_version_invalid, 1, String(version)); assert.equal(refused.reports.length, 0);
  }
});

test('reader rows cannot add a performer, confirm occurrence, invent a day or blur the clocks', () => {
  for (const [extra, reason] of [
    [{ performer_id: id(9) }, 'reported_work_performer_id_invalid'], [{ performer_status: 'known' }, 'reported_work_performer_status_invalid'],
    [{ occurrence_status: 'confirmed' }, 'reported_work_occurrence_status_invalid'], [{ independent_source: true }, 'reported_work_independent_source_invalid'],
    [{ kind: 'work_record' }, 'reported_work_kind_invalid'], [{ date_precision: 'day' }, 'reported_work_date_precision_invalid'],
    [{ reported_date: '2026-09-01' }, 'reported_work_month_invalid'], [{ reported_date_label: 'October 2026' }, 'reported_work_month_label_mismatch'],
    [{ reported_date: '2026-11', reported_date_label: 'November 2026', performed_clause: 'Work in November 2026 included X.', source_value: 'Work in November 2026 included X.' }, 'reported_work_month_after_capture'],
    [{ performed_clause: RECOMMENDED, source_value: RECOMMENDED, reported_date: '2023-07', reported_date_label: 'July 2023' }, 'reported_work_recommendation_in_performed_clause'],
    [{ performed_clause: 'Work in September 2026 included other work.' }, 'reported_work_clause_not_source_prefix'],
    [{ observed_at: '2026-10-10T02:40:08.811436+00:00' }, 'reported_work_observation_clock_basis_mismatch'],
    [{ source_captured_at: '2026-10-10T02:40:09Z' }, 'reported_work_capture_after_source_recording'],
    [{ ingested_at: '2026-10-10T02:40:08.811434+00:00' }, 'reported_work_recorded_before_source'],
    [{ source_recorded_at: '2026-10-10 02:40:08' }, 'reported_work_clock_invalid'], [{ confidence_score: 0.9 }, 'reported_work_confidence_invalid'],
    [{ source_capture_sha256: 'short' }, 'reported_work_capture_witness_invalid'], [{ source_url: 'http://bringatrailer.com/listing/x/' }, 'reported_work_source_url_invalid'],
    [{ source_value: `${WORK} ${'x'.repeat(300)}`, performed_clause: WORK }, 'reported_work_text_invalid'],
  ]) {
    const inspected = inspectReportedWork(buildLog([report(1, extra)]));
    assert.equal(inspected.failures[reason], 1, reason); assert.equal(inspected.reports.length, 0, `${reason} is not drilled`);
  }
  assert.equal(inspectReportedWork(buildLog([{ ...report(), performer_name: 'SYNTHETIC PRIVATE' }])).failures.reported_work_shape_invalid, 1);
  for (const value of [[], { work_records: [] }, { work_records: [], reported_work: [], extra: [] }, { work_records: [], reported_work: Array(201).fill(report()) }]) {
    assert.equal(inspectReportedWork(value).safe, false);
  }
});

test('source drills keep withheld, missing and oversized sources as gaps and fail every custody mismatch', () => {
  const run = (rows, reports = [report()]) => inspectReportedSources(id(1), reports, rows);
  assert.equal(run([reportSource()]).matchedReports, 1);
  assert.equal(run([]).gaps.reported_source_unavailable_in_current_read, 1);
  assert.equal(run([reportSource({ content_text: null })]).gaps.reported_source_text_withheld, 1);
  assert.equal(run([reportSource({ content_text: `${WORK} ${'y'.repeat(32001)}` })]).gaps.reported_source_text_oversized, 1);
  for (const [extra, reason] of [
    [{ content_text: 'Work in September 2026 included SYNTHETIC PRIVATE WORK, and more.' }, 'reported_source_sentence_not_found'],
    [{ content_text: `Prefix ${WORK}` }, 'reported_source_sentence_not_found'],
    [{ is_superseded: true }, 'reported_source_not_current_native_listing'], [{ kind: 'comment' }, 'reported_source_not_current_native_listing'],
    [{ extraction_method: 'html_match' }, 'reported_source_not_current_native_listing'], [{ source_id: id(201) }, 'reported_source_id_mismatch'],
    [{ source_url: 'https://bringatrailer.com/listing/other/' }, 'reported_source_url_mismatch'],
    [{ ingested_at: '2026-10-10T02:40:08.811436+00:00' }, 'reported_source_recording_clock_mismatch'],
    [{ source_captured_at: '2026-10-10T02:40:06.123457Z', observed_at: '2026-10-10T02:40:06.123457Z' }, 'reported_source_capture_clock_mismatch'],
    [{ observed_at: '2026-10-10T02:40:07+00:00' }, 'reported_source_observation_not_capture_clock'],
    [{ source_capture_sha256: 'd'.repeat(64) }, 'reported_source_capture_witness_mismatch'], [{ source_capture_basis: 'protected_snapshot' }, 'reported_source_capture_witness_mismatch'],
    [{ extractor_input_truncated: true }, 'reported_source_truncated_or_unqualified'], [{ extractor_input_truncated: null }, 'reported_source_truncated_or_unqualified'],
  ]) assert.equal(run([reportSource(extra)]).failures[reason], 1, reason);
  // The PostgreSQL microsecond instant, not the string, is compared.
  assert.equal(run([reportSource({ observed_at: '2026-10-09T19:40:06.123456-07:00' })]).matchedReports, 1);
  for (const rows of [[reportSource({ vehicle_id: id(2) })], [reportSource({ id: id(999) })], [reportSource(), reportSource()], null]) assert.equal(run(rows).safe, false);
});

test('source-wide completion qualifications prevent an exact sentence from passing reported-work lineage', async () => {
  // The existing retained-work witness withholds these governing contexts across sentence boundaries.
  // Matching the isolated sentence must not turn a stale or misprojected reader row into agreement.
  for (const [version, sentence] of [
    ['retained_description_reported_work_v1', 'Work in September 2026 included rebuilding the carburetor.'],
    ['retained_description_reported_work_v2', 'The SYNTHETIC PRIVATE FLUID was flushed in September 2026.'],
  ]) {
    const r = report(1, { source_witness_version: version, source_value: sentence, performed_clause: sentence });
    const ordinary = reportSource({ content_text: `SYNTHETIC PRIVATE SOURCE BODY opens here. ${sentence} It closes here.` });
    assert.equal(inspectReportedSources(id(1), [r], [ordinary]).matchedReports, 1);
    for (const context of ['The work was never completed.', 'The following work was not performed.',
      'Only the following proposed work is described.', 'This was recommended for the next service.',
      `The following ${'😀'.repeat(101)} proposed work is described.`]) {
      const content_text = `SYNTHETIC PRIVATE SOURCE BODY opens here. ${context}\n${sentence} It closes here.`;
      const rows = [reportSource({ content_text })], inspected = inspectReportedSources(id(1), [r], rows);
      assert.equal(inspected.matchedReports, 0, `${version}: ${context}`);
      assert.equal(inspected.failures.reported_source_completion_context_withheld, 1);
      const events = [], result = await runReportedWorkLineage(reportClient({ log: { ok: true, status: 200, value: buildLog([r]) }, rows }),
        scope(), lineageSubjects(manifest([id(1)])), { emit: x => events.push(x) });
      assert.equal(result.status, 'failed'); assert.equal(result.exitCode, 1); assert.equal(result.matchingReports, 0);
      assert.equal(result.unmeasuredReports, 1); assert.equal(JSON.stringify(events).includes('SYNTHETIC PRIVATE'), false);
    }
  }
  const rows = [reportSource({ content_text: `SYNTHETIC PRIVATE SOURCE BODY opens here. ${WORK} Recommended work is separate.` })];
  assert.equal(inspectReportedSources(id(1), [report()], rows).matchedReports, 1, 'Unrelated recommendations do not negate a completion assertion');
});

test('unsafe reader or source output stops without foreign IDs; two reader failures and the deadline stay unmeasured', async () => {
  for (const extra of [{ log: { ok: true, status: 200, value: { reported_work: [] } } }, { rows: [reportSource({ vehicle_id: id(999) })] }, { gate: { ok: true, value: [parent(999)] } }]) {
    const events = [], r = await runReportedWorkLineage(reportClient(extra), scope(), lineageSubjects(manifest([id(1)])), { emit: x => events.push(x) });
    assert.equal(r.status, 'failed'); assert.equal(JSON.stringify(events).includes(id(999)), false);
  }
  const parents = [parent(1), parent(2), parent(3)], failing = { ok: false, status: 500, code: '57014' };
  const failed = reportClient({ parents, logs: [failing, failing, { ok: true, status: 200, value: buildLog() }] });
  const r = await runReportedWorkLineage(failed, scope(), lineageSubjects(manifest([id(1), id(2), id(3)])));
  assert.equal(r.stopReason, 'two_reported_work_reader_failures_inspect_cause'); assert.equal(r.completedParents, 0); assert.equal(r.status, 'failed');
  let clock = 0; const timed = reportClient(), rpc = timed.rpc; timed.rpc = async (...args) => { const result = await rpc(...args); clock = 10; return result; };
  const late = await runReportedWorkLineage(timed, scope({ until: 5 }), lineageSubjects(manifest([id(1)])), { now: () => clock });
  assert.equal(late.stopReason, 'time_budget_reached'); assert.equal(late.status, 'incomplete'); assert.equal(late.matchingReports, 0);
  assert.equal(timed.calls.some(c => c.reader === 'vehicle_observations'), false);
});

test('reported-work CLI writes a private exclusive receipt with its readers and no source text', async t => {
  const dir = await mkdtemp(path.join(tmpdir(), 'nuke-reported-work-')); t.after(() => rm(dir, { recursive: true, force: true }));
  const input = path.join(dir, 'manifest.json'), out = path.join(dir, 'receipt.jsonl'); await writeFile(input, JSON.stringify(manifest([id(1)])));
  const args = ['--out', out, '--family', 'reported-work', '--subjects', input];
  assert.equal(await main(args, { env: env('anon'), client: reportClient(), print: () => {} }), 0);
  const body = await readFile(out, 'utf8'), rows = body.trim().split('\n').map(JSON.parse);
  assert.deepEqual(rows[0].readers, ['vehicles', 'vehicle_build_log_public', 'vehicle_observations']); assert.equal(rows[0].options.family, 'reported-work');
  assert.equal(rows.at(-1).matchingReports, 2); assert.equal(body.includes('SYNTHETIC PRIVATE'), false); assert.equal((await stat(out)).mode & 0o777, 0o600);
  assert.equal(await main(args, { env: env('anon'), client: reportClient(), print: () => {} }), 1);
});

const comment = (n, extra = {}) => ({ id: id(100 + n), vehicle_id: id(1), auction_event_id: id(10),
  posted_at: '2026-10-01T10:00:00.123456+00:00', platform: 'bat', external_identity_id: id(20),
  author_external_identity_id: null, comment_type: 'comment', is_seller: false, ...extra });
function commentClient(extra = {}) {
  const calls = [], ok = value => ({ ok: true, status: 200, durationMs: 1, value });
  return { calls, get requests() { return calls.length; },
    async subjects(ids) { calls.push({ reader: 'vehicles', ids }); return ok(extra.parents ?? [parent(1)]); },
    async commentHeaders(vehicleId, cursor) {
      calls.push({ reader: 'auction_comments', vehicleId, cursor });
      const rows = [...(extra.headers ?? [comment(1)])].sort((a,b)=>b.id.localeCompare(a.id));
      return extra.headerResponse ?? ok(rows.filter(c=>!cursor || c.id < cursor.id).slice(0,extra.serverPageSize ?? 200));
    },
    async sourceAuctions(vehicleId, ids) { calls.push({ reader: 'auction_events', vehicleId, ids }); return extra.auctionResponse ?? ok(extra.auctions ?? [{ id: id(10), vehicle_id: vehicleId, source: 'bat' }]); },
    async sourceIdentities(ids) { calls.push({ reader: 'external_identities', ids }); return extra.identityResponse ?? ok(extra.identities ?? [{ id: id(20), platform: 'bat' }]); },
  };
}

test('comment family requires an explicit manifest and rejects a price cursor', () => {
  const defaults=options(['--out','private','--family','comments','--subjects','manifest']);
  assert.equal(defaults.scope,'explicit_manifest');assert.equal(defaults.commentLimit,1000);
  for (const extra of [[], ['--subjects','manifest','--scope','all'], ['--subjects','manifest','--after',id(1)], ['--subjects','manifest','--page-size','20']])
    assert.throws(() => options(['--out','private','--family','comments',...extra]));
});

test('comment collection ceiling is explicit, finite and isolated from other reader families', () => {
  const args=['--out','private','--family','comments','--subjects','manifest','--comment-limit'];
  assert.equal(options([...args,'10000']).commentLimit,10000);
  for (const bad of ['0','999','10001','1.5','Infinity','no-limit']) assert.throws(()=>options([...args,bad]));
  assert.throws(()=>options(['--out','private','--comment-limit','10000']));
  assert.throws(()=>options(['--out','private','--family','specifications','--subjects','manifest','--comment-limit','10000']));
});

test('comment transport selects only bounded non-bid headers and parent-scoped source metadata', async () => {
  const routes = [], c = publicClient(anonymousConfiguration(env('anon')), async (url, init) => {
    routes.push([new URL(url),init]); return new Response('[]',{status:200});
  });
  await c.commentHeaders(id(1)); await c.sourceAuctions(id(1),[id(10)]); await c.sourceIdentities([id(20)]);
  assert.equal(routes[0][0].searchParams.get('vehicle_id'),`eq.${id(1)}`);
  assert.equal(routes[0][0].searchParams.get('bid_amount'),'is.null'); assert.equal(routes[0][0].searchParams.get('limit'),'200');
  assert.equal(routes[0][0].searchParams.get('order'),'posted_at.desc,id.desc');
  assert.equal(routes[1][0].searchParams.get('vehicle_id'),`eq.${id(1)}`);
  assert.equal(routes[2][0].searchParams.get('select'),'id,platform');
  for (const [url, init] of routes) {
    assert.equal(init.method,undefined);
    for (const unsafe of ['comment_text','author_username','handle','metadata','raw_data','*']) assert.equal(url.searchParams.get('select').includes(unsafe),false);
  }
  assert.throws(()=>c.sourceAuctions(undefined,[id(10)])); assert.throws(()=>c.sourceIdentities([id(20),id(20)]));
  assert.throws(()=>c.sourceIdentities(Array.from({length:201},(_,i)=>id(i)))); assert.throws(()=>c.commentHeaders('private;drop'));
  await c.commentHeaders(id(1),{id:id(101),postedAt:'2026-10-01T10:00:00.123456+00:00'});
  assert.equal(routes[3][0].searchParams.get('and'),`(or(comment_type.is.null,comment_type.neq.bid),or(posted_at.lt."2026-10-01T10:00:00.123456+00:00",and(posted_at.eq."2026-10-01T10:00:00.123456+00:00",id.lt.${id(101)})))`);
  assert.throws(()=>c.commentHeaders(id(1),{id:id(101),postedAt:'2026-10-01),or(id.neq.null)'}));
});

test('comment header scope checks precede cap refusal and prevent unsafe child reads', () => {
  assert.equal(inspectCommentHeaders(id(1),[comment(1)]).safe,true);
  for (const rows of [[comment(1),comment(1)],[comment(1,{vehicle_id:id(2)})],[comment(1,{comment_type:'bid'})],
    [comment(1,{external_identity_id:'a handle'})],[comment(1,{author_external_identity_id:undefined})],[comment(1,{is_seller:'true'})]])
    assert.equal(inspectCommentHeaders(id(1),rows).safe,false);
  const capped=Array.from({length:1001},(_,i)=>comment(i));
  const result=inspectCommentHeaders(id(1),capped);assert.equal(result.safe,true);assert.equal(result.complete,false);
  assert.equal(result.gaps.comment_header_cap_unmeasured,1);assert.deepEqual(result.headers,[]);assert.deepEqual(result.identityIds,[]);
  capped[1000]=comment(1000,{vehicle_id:id(99)});assert.equal(inspectCommentHeaders(id(1),capped).safe,false);
});

test('author keys preserve absence, one-column projection gaps and conflicts without choosing a winner', () => {
  const rows=[comment(1),comment(2,{external_identity_id:null}),comment(3,{external_identity_id:null,author_external_identity_id:id(20)}),
    comment(4,{author_external_identity_id:id(20)}),comment(5,{author_external_identity_id:id(21)})];
  const result=inspectCommentLineage(rows,[{id:id(10),vehicle_id:id(1),source:'bat'}],[{id:id(20),platform:'bat'},{id:id(21),platform:'cars-and-bids'}]);
  assert.deepEqual(result.identityStates,{absent:1,legacyOnly:1,canonicalOnly:1,agreeing:1,conflicting:1});
  assert.equal(result.gaps.indexed_author_key_absent_with_legacy_identity,1);assert.equal(result.gaps.retained_author_identity_keys_differ,1);
  assert.equal(result.gaps.recorded_identity_namespace_differs_unassayed_alias,1);assert.equal(result.matchingRecordedNamespaces,4);
  assert.equal(result.matchedAuctionParents,5);assert.equal(result.gaps.comment_author_identity_unestablished,1);
});

test('source namespace aliases, missing public context and uninterpretable clocks remain unknown', () => {
  const result=inspectCommentLineage([comment(1,{posted_at:'infinity'}),comment(2,{auction_event_id:null,external_identity_id:id(22)})],
    [{id:id(10),vehicle_id:id(1),source:'bringatrailer'}],[{id:id(20),platform:'bringatrailer'}]);
  assert.equal(result.gaps.source_post_clock_not_interpretable,1);assert.equal(result.gaps.recorded_auction_source_label_differs_unassayed_alias,1);
  assert.equal(result.gaps.recorded_identity_namespace_differs_unassayed_alias,1);assert.equal(result.gaps.reported_identity_context_unavailable,1);
  assert.equal(result.gaps.source_auction_parent_unavailable_or_unlinked,1);assert.equal(result.matchingRecordedNamespaces,0);
});

test('comment lineage denies private subjects before children and omits raw testimony and handles', async () => {
  const c=commentClient({headers:[comment(1,{comment_text:'PRIVATE QUOTE',author_username:'PRIVATE HANDLE'})]}),events=[];
  const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1),id(2)])),{emit:x=>events.push(x)});
  assert.equal(r.gatedParents,2);assert.equal(r.absentOrIneligibleParents,1);assert.equal(r.completedParents,1);
  assert.equal(r.measuredCommentHeaders,1);assert.equal(r.identityStates.legacyOnly,1);assert.equal(r.matchingRecordedNamespaces,1);
  assert.equal(c.calls.filter(x=>x.reader!=='vehicles').length,4);assert.equal(r.status,'passed_current_comment_header_lineage_in_manifest');
  for (const text of ['PRIVATE QUOTE','PRIVATE HANDLE',id(2)]) assert.equal(JSON.stringify(events).includes(text),false);
  assert.equal(r.databaseWrites,0);assert.equal(r.recordRepairs,0);assert.equal(r.modelCalls,0);
});

test('foreign and duplicated child contexts fail without retaining their IDs', async () => {
  for (const extra of [{auctions:[{id:id(10),vehicle_id:id(99),source:'bat'}]},
    {identities:[{id:id(99),platform:'bat'}]}, {identities:[{id:id(20),platform:'bat'},{id:id(20),platform:'bat'}]}]) {
    const c=commentClient(extra),events=[];
    const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
    assert.equal(r.failures.comment_context_scope_or_shape_invalid,1);assert.equal(r.completedParents,0);
    assert.equal(JSON.stringify(events).includes(id(99)),false);assert.equal(r.status,'failed');
  }
});

test('native header overflow refuses totals and skips source context, rather than inspecting a sample', async () => {
  const c=commentClient({headers:Array.from({length:1001},(_,i)=>comment(i))}),events=[];
  const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
  assert.equal(c.requests,7);assert.equal(r.completedParents,0);assert.equal(r.measuredCommentHeaders,0);assert.equal(r.exitCode,2);
  assert.equal(r.gaps.comment_header_cap_unmeasured,1);assert.equal(events.find(x=>x.type==='comment_parent_unmeasured').atLeast,1001);
  assert.equal(c.calls.some(x=>x.reader==='auction_events'||x.reader==='external_identities'),false);
});

test('explicit larger ceiling completes a high-volume collection only after an empty keyed page', async () => {
  const headers=Array.from({length:1001},(_,i)=>comment(i));
  const checked=inspectCommentHeaders(id(1),headers,10000);
  assert.equal(checked.complete,true);assert.equal(checked.headers.length,1001);
  assert.equal(inspectCommentHeaders(id(1),headers,Infinity).safe,false);
  const c=commentClient({headers}),events=[];
  const r=await runCommentLineage(c,scope({commentLimit:10000}),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
  assert.equal(r.commentLimit,10000);assert.equal(r.measuredCommentHeaders,1001);assert.equal(r.completedParents,1);
  assert.equal(r.identityStates.legacyOnly,1001);assert.equal(r.exitCode,0);assert.deepEqual(r.failures,{});
  assert.equal(events.filter(x=>x.type==='comment_source_page').at(-1).returned,0);
  assert.equal(c.calls.filter(x=>x.reader==='auction_comments').length,7);
  assert.match(r.boundary,/10000/);assert.match(r.boundary,/resource ceiling/);
});

test('two similar comment-reader failures stop even when successful gate or header reads intervene', async () => {
  const c=commentClient({parents:[parent(1),parent(2),parent(3)],identityResponse:{ok:false,status:403,code:'42501'}});
  c.commentHeaders=async (vehicleId,cursor)=>{c.calls.push({reader:'auction_comments',vehicleId});return {ok:true,value:cursor?[]:[comment(1,{vehicle_id:vehicleId})]};};
  const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1),id(2),id(3)])));
  assert.equal(r.inspectedParents,2);assert.equal(r.completedParents,0);assert.equal(r.gaps.comment_context_parent_unmeasured,2);
  assert.equal(r.stopReason,'repeated_comment_reader_failure_inspect_cause');assert.equal(r.measuredCommentHeaders,0);assert.equal(r.status,'failed');
});

test('empty native comments are a measured empty header collection, not zero mood or missing model work', async () => {
  const c=commentClient({headers:[]}),r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(r.completedParents,1);assert.equal(c.requests,2);assert.equal(r.measuredCommentHeaders,0);assert.deepEqual(r.gaps,{});
  for (const absent of ['mood','processedComments','independentSources','verifiedPeople']) assert.equal(absent in r,false);
});

test('comment CLI records its distinct readonly family and private source hash', async t => {
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-comment-assay-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.jsonl');await writeFile(input,JSON.stringify(manifest([id(1)])));
  assert.equal(await main(['--out',out,'--family','comments','--subjects',input],{env:env('anon'),client:commentClient(),print:()=>{}}),0);
  const rows=(await readFile(out,'utf8')).trim().split('\n').map(JSON.parse);
  assert.deepEqual(rows[0].readers,['vehicles','auction_comments','auction_events','external_identities']);assert.equal(rows.at(-1).identityStates.legacyOnly,1);
  assert.match(rows[0].assaySourceSha256,/^[a-f0-9]{64}$/);assert.equal((await stat(out)).mode&0o777,0o600);
});

test('short comment pages seek until empty and count every header once', async () => {
  const c=commentClient({headers:[comment(1),comment(2),comment(3)],serverPageSize:1});
  const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(r.measuredCommentHeaders,3);assert.equal(r.completedParents,1);
  assert.deepEqual(c.calls.filter(x=>x.reader==='auction_comments').map(x=>x.cursor?.id),[undefined,id(103),id(102),id(101)]);
  assert.equal(r.stopReason,'manifest_exhausted');assert.equal(r.exitCode,0);
});

test('comment seek retains PostgreSQL microseconds, timezone equivalence and UUID tie order', async () => {
  const c=commentClient(),pages=[
    [comment(3,{posted_at:'2026-10-01T10:00:00.123456+00:00'})],
    [comment(2,{posted_at:'2026-10-01T03:00:00.123456-07:00'})],
    [comment(4,{posted_at:'2026-10-01T10:00:00.123455+00:00'})],[],
  ];
  c.commentHeaders=async (vehicleId,cursor)=>{c.calls.push({reader:'auction_comments',vehicleId,cursor});return {ok:true,value:pages.shift()};};
  const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(r.measuredCommentHeaders,3);assert.deepEqual(r.failures,{});
  assert.equal(c.calls[2].cursor.postedAt,'2026-10-01T10:00:00.123456+00:00');
  assert.equal(c.calls[3].cursor.postedAt,'2026-10-01T03:00:00.123456-07:00');
});

test('repeated or out-of-order comment pages refuse the whole collection before context reads', async () => {
  for (const pages of [[[comment(1)],[comment(1)]],[[comment(1)],[comment(2)]],
    [[comment(1,{posted_at:'2026-10-01T10:00:00.123455+00:00'})],[comment(2)]]]) {
    const c=commentClient(),events=[];
    c.commentHeaders=async vehicleId=>{c.calls.push({reader:'auction_comments',vehicleId});return {ok:true,value:pages.shift()};};
    const r=await runCommentLineage(c,scope(),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
    assert.equal(r.failures.comment_header_order_or_repeated_id,1);assert.equal(r.measuredCommentHeaders,0);
    assert.equal(r.completedParents,0);assert.equal(r.status,'failed');
    assert.equal(c.calls.some(x=>x.reader==='auction_events'||x.reader==='external_identities'),false);
    assert.equal(events.some(x=>x.type==='comment_parent'),false);
  }
});

test('uninterpretable cursor, collection page budget and elapsed clock remain unmeasured', async () => {
  const subjects=lineageSubjects(manifest([id(1)]));
  const bad=await runCommentLineage(commentClient({headers:[comment(1,{posted_at:'uninterpretable'})]}),scope(),subjects);
  assert.equal(bad.gaps.comment_clock_cursor_unmeasured,1);assert.equal(bad.completedParents,0);assert.equal(bad.exitCode,2);
  const c=commentClient();let index=100;
  c.commentHeaders=async vehicleId=>{c.calls.push({reader:'auction_comments',vehicleId});return {ok:true,value:[comment(index--)]};};
  const paged=await runCommentLineage(c,scope(),subjects);
  assert.equal(paged.gaps.comment_collection_page_budget_unmeasured,1);assert.equal(paged.measuredCommentHeaders,0);
  assert.equal(paged.completedParents,0);assert.equal(paged.exitCode,2);assert.equal(c.requests,101);
  const timed=commentClient();let clock=0;
  timed.commentHeaders=async vehicleId=>{timed.calls.push({reader:'auction_comments',vehicleId});clock=10;return {ok:true,value:[comment(1)]};};
  const ended=await runCommentLineage(timed,scope({until:5}),subjects,{now:()=>clock});
  assert.equal(ended.stopReason,'time_budget_reached');assert.equal(ended.gaps.comment_collection_time_unmeasured,1);
  assert.equal(ended.completedParents,0);assert.equal(ended.measuredCommentHeaders,0);assert.equal(ended.exitCode,2);
});

const bid = (n, extra={}) => ({comment_id:id(100+n),vehicle_id:id(1),observed_at:'2026-10-01T10:00:00.123456+00:00',
  comment_type:'bid',platform:'bat',external_identity_id:id(20),auction_event_id:id(10),source_category:'auction',source_slug:'bat',...extra});
const bidSource = (n, extra={}) => comment(n,{comment_type:'bid',...extra});
function bidClient(extra={}) {
  const c=commentClient(extra),ok=value=>({ok:true,status:200,durationMs:1,value});
  c.bidHeaders=async (vehicleId,after)=>{
    c.calls.push({reader:'vehicle_comments_unified',vehicleId,after});
    const rows=[...(extra.bids??[bid(1)])].sort((a,b)=>a.comment_id.localeCompare(b.comment_id));
    return extra.bidResponse??ok(rows.filter(x=>!after||x.comment_id>after).slice(0,extra.serverPageSize??200));
  };
  c.bidOrigins=async (vehicleId,ids)=>{c.calls.push({reader:'auction_comments',vehicleId,ids});
    return extra.nativeResponse??ok((extra.origins??[bidSource(1)]).filter(x=>ids.includes(x.id)));};
  c.bidObservationOrigins=async (vehicleId,ids)=>{c.calls.push({reader:'vehicle_observations',vehicleId,ids});
    return extra.observationResponse??ok((extra.observations??[]).filter(x=>ids.includes(x.id)));};
  return c;
}

test('positive bid family uses explicit subjects and its own finite collection ceiling',()=>{
  const args=['--out','private','--family','bids','--subjects','manifest'];
  assert.equal(options(args).bidLimit,1000);assert.equal(options([...args,'--bid-limit','10000']).bidLimit,10000);
  for(const value of ['999','10001','Infinity','1.5'])assert.throws(()=>options([...args,'--bid-limit',value]));
  assert.throws(()=>options(['--out','private','--family','bids']));
  assert.throws(()=>options([...args,'--comment-limit','10000']));
  assert.throws(()=>options(['--out','private','--family','comments','--subjects','manifest','--bid-limit','10000']));
});

test('positive bid transport is metadata-only, parent-scoped and never reads restricted bat_bids',async()=>{
  const urls=[],c=publicClient(anonymousConfiguration(env('anon')),async url=>{urls.push(new URL(url));return new Response('[]',{status:200});});
  await c.bidHeaders(id(1),id(101));await c.bidOrigins(id(1),[id(101)]);await c.bidObservationOrigins(id(1),[id(102)]);
  assert.equal(urls[0].pathname,'/rest/v1/vehicle_comments_unified');assert.equal(urls[0].searchParams.get('bid_amount'),'gt.0');
  assert.equal(urls[0].searchParams.get('comment_id'),`gt.${id(101)}`);assert.equal(urls[0].searchParams.get('order'),'comment_id.asc');
  for(const u of urls){assert.equal(u.searchParams.get('vehicle_id'),`eq.${id(1)}`);assert.equal(u.pathname.includes('bat_bids'),false);
    for(const field of ['bid_amount','comment_text','author_username','structured_data','metadata','*'])assert.equal(u.searchParams.get('select').includes(field),false);}
  assert.throws(()=>c.bidHeaders(id(1),'a handle'));assert.throws(()=>c.bidOrigins(undefined,[id(101)]));
  assert.throws(()=>c.bidObservationOrigins(undefined,[id(102)]));assert.throws(()=>c.bidOrigins(id(1),[id(101),id(101)]));
});

test('bid header validator rejects foreign, duplicate, unsupported-source and malformed identities',()=>{
  assert.equal(inspectBidHeaders(id(1),[bid(1)]),true);
  assert.equal(inspectBidHeaders(id(1),[bid(1,{observed_at:null})]),true);
  for(const rows of [[bid(1),bid(1)],[bid(1,{vehicle_id:id(9)})],[bid(1,{source_category:'user'})],
    [bid(1,{external_identity_id:'a handle'})],[bid(1,{auction_event_id:undefined})],[bid(1,{source_slug:null})]])
    assert.equal(inspectBidHeaders(id(1),rows),false);
});

test('native bid projection keeps source microseconds and exposes fields that fail to reach the view',()=>{
  const source=[bidSource(1,{author_external_identity_id:id(20)})],auctions=[{id:id(10),vehicle_id:id(1),source:'bat'}],identities=[{id:id(20),platform:'bat'}];
  const equal=inspectBidLineage([bid(1,{observed_at:'2026-10-01T03:00:00.123456-07:00'})],source,[],[],auctions,identities);
  assert.equal(equal.matchingNativeProjections,1);assert.equal(equal.finiteNativePostClocks,1);assert.equal(equal.nativeAuthorStates.agreeing,1);
  assert.deepEqual(equal.failures,{});assert.equal(equal.matchingAuctionParents,1);
  const mismatch=inspectBidLineage([bid(1,{observed_at:'2026-10-01T10:00:00.123455+00:00',external_identity_id:id(21)})],source,[],[],auctions,identities);
  assert.equal(mismatch.matchingNativeProjections,0);assert.equal(mismatch.failures.native_bid_post_clock_projection_mismatch,1);
  assert.equal(mismatch.failures.native_bid_projection_external_identity_id_mismatch,1);
});

test('unknown native clock/platform and source-slug default cannot imply timed BaT bidding',()=>{
  const r=inspectBidLineage([bid(1,{observed_at:null,platform:null})],[bidSource(1,{posted_at:null,platform:null})],[],[],[],[]);
  assert.equal(r.matchingNativeProjections,1);assert.equal(r.finiteNativePostClocks,0);
  assert.equal(r.gaps.native_bid_post_clock_unmeasured,1);assert.equal(r.gaps.source_slug_defaults_bat_without_retained_platform,1);
  assert.equal(r.matchingRecordedIdentityNamespaces,0);assert.equal(r.gaps.source_auction_parent_unavailable_or_unlinked,1);
});

test('observation bid role, supersession and native source pointer remain distinct from native bid events',()=>{
  const h=bid(2,{source_category:'observation',platform:null,external_identity_id:null,auction_event_id:null,source_slug:'unknown'});
  const obs={id:id(102),vehicle_id:id(1),observed_at:h.observed_at,kind:'comment',source_comment_id:id(103),confidence_score:0.6,is_superseded:true,extraction_method:'offline-model'};
  const r=inspectBidLineage([h],[],[obs],[bidSource(3)],[],[]);
  assert.equal(r.observationHeaders,1);assert.equal(r.nativeHeaders,0);assert.equal(r.matchingObservationClocks,1);
  assert.equal(r.linkedObservationSourceComments,1);assert.equal(r.gaps.observation_bid_source_role_and_episode_unqualified,1);
  assert.equal(r.gaps.superseded_observation_exposed_as_positive_bid,1);assert.equal(r.nativeAuthorStates.absent,0);
});

test('bid runner gates private parents, follows short pages to empty and omits all payloads',async()=>{
  const c=bidClient({bids:[bid(1,{comment_text:'PRIVATE QUOTE',bid_amount:999999}),bid(2)],
    origins:[bidSource(1,{author_username:'PRIVATE HANDLE'}),bidSource(2)],serverPageSize:1}),events=[];
  const r=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1),id(2)])),{emit:x=>events.push(x)});
  assert.equal(r.absentOrIneligibleParents,1);assert.equal(r.completedParents,1);assert.equal(r.measured.bidHeaders,2);
  assert.equal(r.measured.matchingNativeProjections,2);assert.equal(r.nativeAuthorStates.legacyOnly,2);
  assert.deepEqual(c.calls.filter(x=>x.reader==='vehicle_comments_unified').map(x=>x.after),[undefined,id(101),id(102)]);
  for(const text of ['PRIVATE QUOTE','PRIVATE HANDLE','999999',id(2)])assert.equal(JSON.stringify(events).includes(text),false);
  assert.equal(r.databaseWrites,0);assert.equal(r.modelCalls,0);assert.equal(r.exitCode,0);
});

test('unsafe bid gate/headers/origin context stop without exposing foreign identifiers',async()=>{
  for(const extra of [{parents:[parent(9)]},{bids:[bid(1,{vehicle_id:id(9)})]},
    {nativeResponse:{ok:true,value:[bidSource(1,{vehicle_id:id(9)})]}},
    {nativeResponse:{ok:true,value:[bidSource(1),bidSource(1)]}}]){
    const c=bidClient(extra),events=[],r=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1)])),{emit:x=>events.push(x)});
    assert.equal(r.status,'failed');assert.equal(r.completedParents,0);assert.equal(JSON.stringify(events).includes(id(9)),false);
  }
});

test('bid observation context follows only its exact typed public source pointer and retains unknown role',async()=>{
  const h=bid(2,{source_category:'observation',platform:null,external_identity_id:null,auction_event_id:null,source_slug:'unknown'});
  const obs={id:id(102),vehicle_id:id(1),observed_at:h.observed_at,kind:'comment',source_comment_id:id(103),confidence_score:0.6,is_superseded:true,extraction_method:'offline-model'};
  const c=bidClient({bids:[h],observations:[obs],origins:[bidSource(3)]});
  const r=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(r.completedParents,1);assert.equal(r.measured.observationHeaders,1);assert.equal(r.measured.nativeHeaders,0);
  assert.equal(r.measured.linkedObservationSourceComments,1);assert.equal(r.measured.matchingObservationClocks,1);
  assert.equal(r.gaps.observation_bid_source_role_and_episode_unqualified,1);assert.equal(r.gaps.superseded_observation_exposed_as_positive_bid,1);
  assert.deepEqual(c.calls.find(x=>x.reader==='auction_comments').ids,[id(103)]);assert.equal(r.exitCode,0);
});

test('repeated or out-of-order bid UUID pages refuse source/context claims',async()=>{
  for(const pages of [[[bid(2)],[bid(1)]],[[bid(1)],[bid(1)]],[[bid(2),bid(1)]]]){
    const c=bidClient();c.bidHeaders=async vehicleId=>{c.calls.push({reader:'vehicle_comments_unified',vehicleId});return {ok:true,value:pages.shift()};};
    const r=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1)])));
    assert.equal(r.failures.bid_header_order_or_repeated_id,1);assert.equal(r.measured.bidHeaders,0);assert.equal(r.exitCode,1);
    assert.equal(c.calls.some(x=>x.reader==='auction_comments'),false);
  }
});

test('bid reader/context failures stop after two similar failures and never become zero relationships',async()=>{
  for(const extra of [{bidResponse:{ok:false,status:503,code:'57014'}},{nativeResponse:{ok:false,status:403,code:'42501'}}]){
    const c=bidClient({...extra,parents:[parent(1),parent(2),parent(3)]});
    if(!extra.bidResponse)c.bidHeaders=async (vehicleId,after)=>{c.calls.push({reader:'vehicle_comments_unified',vehicleId,after});return {ok:true,value:after?[]:[bid(1,{vehicle_id:vehicleId})]};};
    const r=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1),id(2),id(3)])));
    assert.equal(r.inspectedParents,2);assert.equal(r.stopReason,'repeated_bid_reader_failure_inspect_cause');
    assert.equal(r.completedParents,0);assert.equal(r.measured.bidHeaders,0);assert.equal(r.exitCode,1);
  }
});

test('bid collection caps/time/refused projection shape stay unmeasured',async()=>{
  const bids=Array.from({length:1001},(_,i)=>bid(i)),origins=Array.from({length:1001},(_,i)=>bidSource(i));
  const c=bidClient({bids,origins}),cap=await runBidLineage(c,scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(cap.completedParents,0);assert.equal(cap.measured.bidHeaders,0);assert.equal(cap.gaps.bid_collection_cap_unmeasured,1);assert.equal(cap.exitCode,2);
  assert.equal(c.calls.some(x=>x.reader==='auction_comments'),false);
  const large=await runBidLineage(bidClient({bids,origins}),scope({bidLimit:10000}),lineageSubjects(manifest([id(1)])));
  assert.equal(large.completedParents,1);assert.equal(large.measured.bidHeaders,1001);assert.equal(large.exitCode,0);
  const timed=bidClient();let clock=0;
  timed.bidHeaders=async vehicleId=>{timed.calls.push({reader:'vehicle_comments_unified',vehicleId});clock=10;return {ok:true,value:[bid(1)]};};
  const end=await runBidLineage(timed,scope({until:5}),lineageSubjects(manifest([id(1)])),{now:()=>clock});
  assert.equal(end.stopReason,'time_budget_reached');assert.equal(end.completedParents,0);assert.equal(end.exitCode,2);
});

test('bid CLI retains its reader family and finite private source-hash receipt',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-bid-assay-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.jsonl');await writeFile(input,JSON.stringify(manifest([id(1)])));
  assert.equal(await main(['--out',out,'--family','bids','--subjects',input],{env:env('anon'),client:bidClient(),print:()=>{}}),0);
  const rows=(await readFile(out,'utf8')).trim().split('\n').map(JSON.parse);
  assert.equal(rows[0].readers.includes('vehicle_comments_unified'),true);assert.equal(rows[0].readers.includes('bat_bids'),false);
  assert.equal(rows[0].options.bidLimit,1000);assert.equal(rows.at(-1).measured.matchingNativeProjections,1);
  assert.equal((await stat(out)).mode&0o777,0o600);assert.match(rows[0].assaySourceSha256,/^[a-f0-9]{64}$/);
});

const measurement = (n, extra = {}) => comment(n, {
  sentiment_score: null, analyzed_at: null, community_stance_score: null, condition_polarity: null,
  stance_scored_at: null, stance_model: null, rubric_version: null, ...extra,
});

test('measurement scope is explicitly opted into only for the comments family', () => {
  const args = ['--out','private','--family','comments','--subjects','manifest'];
  assert.equal(options([...args,'--comment-measurements','true']).commentMeasurements,true);
  assert.equal(options(args).commentMeasurements,undefined);
  for (const bad of ['false','1','unbounded']) assert.throws(()=>options([...args,'--comment-measurements',bad]));
  for (const family of ['price','specifications','bids']) assert.throws(()=>options(['--out','private','--family',family,'--subjects','manifest','--comment-measurements','true']));
});

test('optional measurement transport selects provenance fields without source text or handles', async () => {
  const urls = [], c=publicClient(anonymousConfiguration(env('anon')),async url=>{urls.push(new URL(url));return new Response('[]');});
  await c.commentHeaders(id(1)); await c.commentHeaders(id(1),undefined,true);
  assert.equal(urls[0].searchParams.get('select').includes('sentiment_score'),false);
  for (const field of ['sentiment_score','analyzed_at','community_stance_score','condition_polarity','stance_scored_at','stance_model','rubric_version']) assert.equal(urls[1].searchParams.get('select').split(',').includes(field),true);
  for (const field of ['comment_text','author_username','extracted_claims','bid_amount']) assert.equal(urls[1].searchParams.get('select').split(',').includes(field),false);
  assert.equal(urls[1].searchParams.get('limit'),'200');assert.equal(urls[1].searchParams.get('vehicle_id'),`eq.${id(1)}`);
  assert.throws(()=>c.commentHeaders(id(1),undefined,'true'));
});

test('zero scores are retained, and a stance rubric cannot qualify sentiment provenance', () => {
  const r=inspectCommentMeasurements([measurement(1,{sentiment_score:0,community_stance_score:0,condition_polarity:'0',
    analyzed_at:'2026-10-02T10:00:00Z',stance_scored_at:'2026-10-02T10:00:00Z',stance_model:'offline-model',rubric_version:2})]);
  for (const axis of Object.values(r.axes)) {assert.equal(axis.validStoredScore,1);assert.equal(axis.zeroStoredScore,1);assert.equal(axis.unscored,0);assert.equal(axis.invalidStoredScore,0);}
  assert.equal(r.axes.stance.versionedMetadata,1);assert.equal(r.axes.condition.versionedMetadata,1);
  assert.equal(r.axes.sentiment.versionedMetadata,0);assert.equal(r.axes.sentiment.methodUnestablished,1);assert.equal(r.axes.sentiment.rubricUnestablished,1);
  assert.deepEqual(r.failures,{});assert.equal(Object.hasOwn(r,'mean'),false);
});

test('NULL scores, unavailable columns and invalid booleans have separate denominators', () => {
  const r=inspectCommentMeasurements([measurement(1),comment(2),measurement(3,{community_stance_score:false})]);
  assert.equal(r.axes.stance.unscored,1);assert.equal(r.axes.stance.unavailable,1);assert.equal(r.axes.stance.invalidStoredScore,1);
  assert.equal(r.axes.stance.validStoredScore,0);assert.equal(r.failures.stance_stored_score_outside_reader_scale,1);
  assert.equal(r.gaps.stance_measurement_column_unavailable,1);
});

test('a stance-only comment remains measurable with NULL sentiment and condition', () => {
  const r=inspectCommentMeasurements([measurement(1,{community_stance_score:-0.5})]);
  assert.equal(r.axes.stance.validStoredScore,1);assert.equal(r.axes.sentiment.unscored,1);assert.equal(r.axes.condition.unscored,1);
  assert.equal(r.axes.stance.methodUnestablished,1);assert.equal(r.axes.stance.rubricUnestablished,1);
});

test('invalid scales and non-finite numeric strings never count as valid measurements', () => {
  for (const score of [2,-2,'Infinity','NaN','',true,{},[]]) {
    const r=inspectCommentMeasurements([measurement(1,{community_stance_score:score})]);
    assert.equal(r.axes.stance.invalidStoredScore,1);assert.equal(r.axes.stance.validStoredScore,0);
  }
  const r=inspectCommentMeasurements([measurement(1,{sentiment_score:101,condition_polarity:-1.01})]);
  assert.equal(r.axes.sentiment.invalidStoredScore,1);assert.equal(r.axes.condition.invalidStoredScore,1);
  assert.equal(inspectCommentMeasurements([measurement(1,{sentiment_score:'-100',community_stance_score:'1'})]).axes.stance.validStoredScore,1);
});

test('source-post and scoring clocks stay distinct; missing, day-only and infinite clocks are unqualified', () => {
  const r=inspectCommentMeasurements([measurement(1,{posted_at:'infinity',sentiment_score:1,community_stance_score:0.5,
    analyzed_at:'2026-10-02',stance_scored_at:null,stance_model:'offline-model',rubric_version:2})]);
  assert.equal(r.axes.stance.sourceClockMissing,1);assert.equal(r.axes.stance.analysisClockMissing,1);assert.equal(r.axes.stance.versionedMetadata,0);
  assert.equal(r.axes.sentiment.sourceClockMissing,1);assert.equal(r.axes.sentiment.analysisClockMissing,1);
});

test('rubric versions and model hashes are kept in separate bounded strata', () => {
  const base={community_stance_score:0.5,condition_polarity:-0.5,stance_scored_at:'2026-10-02T10:00:00Z'};
  const r=inspectCommentMeasurements([measurement(1,{...base,rubric_version:1,stance_model:'model-a'}),
    measurement(2,{...base,rubric_version:2,stance_model:'model-a'}),measurement(3,{...base,rubric_version:2,stance_model:'model-b'})]);
  assert.equal(Object.keys(r.axes.stance.strata).length,3);assert.equal(r.axes.stance.versionedMetadata,3);
  assert.equal(JSON.stringify(r).includes('model-a'),false);assert.equal(JSON.stringify(r).includes('model-b'),false);
  for (const rubric of [0,-1,1.5,'2',32768]) assert.equal(inspectCommentMeasurements([measurement(1,{...base,rubric_version:rubric,stance_model:'model-a'})]).axes.stance.rubricUnestablished,1);
});

test('stratum budget preserves coverage counts and reports unretained headers explicitly', () => {
  const rows=Array.from({length:70},(_,i)=>measurement(i,{community_stance_score:0.5,stance_model:`offline-${i}`,rubric_version:2}));
  const r=inspectCommentMeasurements(rows);
  assert.equal(r.axes.stance.validStoredScore,70);assert.equal(Object.keys(r.axes.stance.strata).length,64);assert.equal(r.axes.stance.strataUnretained,6);
  assert.equal(r.gaps.stance_measurement_strata_budget_unmeasured,6);
});

test('measurement receipts contain only completed public collections and omit score payloads', async () => {
  const c=commentClient({headers:[measurement(1,{sentiment_score:0.314159265359,community_stance_score:0,
    comment_text:'PRIVATE QUOTE',author_username:'PRIVATE HANDLE',stance_model:'PRIVATE MODEL VALUE',rubric_version:2})]}),events=[];
  const r=await runCommentLineage(c,scope({commentMeasurements:true}),lineageSubjects(manifest([id(1),id(2)])),{emit:x=>events.push(x)});
  assert.equal(r.commentMeasurements.headers,1);assert.equal(r.commentMeasurements.axes.sentiment.validStoredScore,1);assert.equal(r.commentMeasurements.axes.stance.validStoredScore,1);
  assert.equal(r.absentOrIneligibleParents,1);assert.equal(r.databaseWrites,0);assert.equal(r.modelCalls,0);
  for (const text of ['PRIVATE QUOTE','PRIVATE HANDLE','PRIVATE MODEL VALUE','0.314159265359',id(2)]) assert.equal(JSON.stringify(events).includes(text),false);
  const old=await runCommentLineage(commentClient(),scope(),lineageSubjects(manifest([id(1)])));
  assert.equal(Object.hasOwn(old,'commentMeasurements'),false);
});

test('overflow and failed context cannot establish measurement totals from a partial collection', async () => {
  for (const extra of [{headers:Array.from({length:1001},(_,i)=>measurement(i,{community_stance_score:0.5}))},
    {headers:[measurement(1,{community_stance_score:0.5})],auctionResponse:{ok:false,status:500,code:'reader_http_failure'}}]) {
    const r=await runCommentLineage(commentClient(extra),scope({commentMeasurements:true}),lineageSubjects(manifest([id(1)])));
    assert.equal(r.commentMeasurements.headers,0);assert.equal(r.commentMeasurements.axes.stance.validStoredScore,0);assert.equal(r.completedParents,0);
    assert.notEqual(r.exitCode,0);
  }
});

test('measurement scope survives CLI receipts with restrictive output permissions', async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'nuke-comment-measurements-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.jsonl');await writeFile(input,JSON.stringify(manifest([id(1)])));
  const c=commentClient({headers:[measurement(1,{community_stance_score:0})]});
  assert.equal(await main(['--out',out,'--family','comments','--subjects',input,'--comment-measurements','true'],{env:env('anon'),client:c,print:()=>{}}),0);
  const rows=(await readFile(out,'utf8')).trim().split('\n').map(JSON.parse);
  assert.equal(rows[0].options.commentMeasurements,true);assert.equal(rows.at(-1).commentMeasurements.axes.stance.validStoredScore,1);
  assert.equal((await stat(out)).mode&0o777,0o600);
});

test('the manifest summary bounds combined strata across complete parents without losing coverage', async () => {
  const ok=value=>({ok:true,value});
  const calls=[],c={get requests(){return calls.length;},
    async subjects(){calls.push('gate');return ok([parent(1),parent(2)]);},
    async commentHeaders(vehicleId,cursor){calls.push('headers');const offset=vehicleId===id(1)?0:40;
      return ok(cursor?[]:Array.from({length:40},(_,i)=>measurement(offset+i,{vehicle_id:vehicleId,
        auction_event_id:null,external_identity_id:null,author_external_identity_id:null,
        community_stance_score:0,stance_model:`offline-${offset+i}`,rubric_version:2})).reverse());},
  };
  const r=await runCommentLineage(c,scope({commentMeasurements:true}),lineageSubjects(manifest([id(1),id(2)])));
  const m=r.commentMeasurements;
  assert.equal(r.completedParents,2);assert.equal(m.headers,80);assert.equal(m.axes.stance.validStoredScore,80);
  assert.equal(Object.keys(m.axes.stance.strata).length,64);assert.equal(m.axes.stance.strataUnretained,16);
  assert.equal(m.gaps.stance_measurement_strata_budget_unmeasured,16);assert.equal(r.exitCode,0);
});


const matrixNow = Date.parse('2026-10-13T02:40:00Z');
const matrixInput = extra => ({ schemaVersion: 'public_inventory_acceptance_v1',
  population: { key: 'offline_fixture', kind: 'explicit_manifest', measuredAt: '2026-10-13T02:00:00Z', denominator: null },
  targetPlanComplete: false, assessments: [], targets: [], ...extra });
const readySubject = () => {
  const capability = PUBLIC_ACCEPTANCE[0];
  const gates = Object.fromEntries(capability.gates.map(gate => [gate, { status: 'passed',
    receipt: { id: 'offline_proof', sha256: 'a'.repeat(64), capability: capability.id, key: 'subject_1', gate,
      measuredAt: gate === 'freshness' ? new Date(matrixNow).toISOString() : '2026-10-13T02:00:00Z', basis: gate === 'public_delivery' ? 'anonymous_runtime'
        : ['source_fidelity','semantic_quality'].includes(gate) ? 'independent_review' : 'deterministic_population_assay' },
    ...(gate === 'freshness' ? { metrics: { ageSeconds: 10 } } : gate === 'service' ? { metrics: { p95Ms: 20, errorRate: 0 } } : {}) }]));
  return { capability: capability.id, key: 'subject_1', objectives: { freshnessSeconds: 30, p95Ms: 50, errorRateMax: 0.01 }, gates };
};

test('empty acceptance matrix exposes unassessed public outcomes and no fleet percentage', () => {
  const r = acceptanceMatrix(matrixInput(), matrixNow);
  assert.equal(r.criteria.length,3); assert(r.criteria.every(c=>c.state==='not_assessed'));
  assert.equal(r.population.coverage,null); assert.equal(r.population.fleetReadinessMeasured,false);
  assert.equal(r.publicReadinessCertificate,false); assert.equal(r.networkRequests,0);
  assert(r.criteria.find(c=>c.id==='one_inventory').knownBoundary.includes('private'));
});

test('supplied ready gates stay scoped and absence of objectives cannot pass', () => {
  const a = readySubject(), r = acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow);
  assert.equal(r.assessments[0].state,'ready'); assert.equal(r.population.coverage,null);
  assert.equal(r.criteria[0].fullPopulationReadiness,null);
  delete a.objectives;
  const absent=acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow);
  assert.equal(absent.assessments[0].state,'not_assessed');
  assert(absent.assessments[0].reasons.includes('freshness_service_objectives_missing'));
});

test('private or fixture receipts cannot certify public delivery or independent quality', () => {
  for (const basis of ['service_runtime','offline_fixture','deterministic_population_assay']) {
    const a=readySubject();a.gates.public_delivery.receipt.basis=basis;
    assert.equal(acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow).assessments[0].state,'not_assessed');
  }
  const a=readySubject();a.gates.semantic_quality.receipt.basis='anonymous_runtime';
  assert.equal(acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow).assessments[0].state,'not_assessed');
});

test('gate witness must match subject, capability, gate and nonfuture clock', () => {
  for (const [k,v] of [['key','other'],['capability','one_inventory'],['gate','service'],['measuredAt','2027-01-01T00:00:00Z']]) {
    const a=readySubject();a.gates.evidence.receipt[k]=v;
    assert.equal(acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow).assessments[0].state,'not_assessed');
  }
});

test('failed, missing and stale evidence preserve blocker reasons; metrics are required', () => {
  const a=readySubject();a.gates.evidence={status:'failed',reason:'missing_source_witness'};delete a.gates.identity_context;
  const r=acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow).assessments[0];
  assert.equal(r.state,'blocked');assert(r.reasons.includes('evidence:missing_source_witness'));
  assert(r.reasons.includes('identity_context_unassessed'));
  const b=readySubject();b.gates.freshness.metrics.ageSeconds=31;
  assert.equal(acceptanceMatrix(matrixInput({assessments:[b]}),matrixNow).assessments[0].state,'blocked');
  delete b.gates.freshness.metrics;
  assert.equal(acceptanceMatrix(matrixInput({assessments:[b]}),matrixNow).assessments[0].state,'not_assessed');
});

test('matrix refuses duplicate subjects, unknown gates and false population reconciliation', () => {
  const a=readySubject();assert.throws(()=>acceptanceMatrix(matrixInput({assessments:[a,a]}),matrixNow));
  a.gates.made_up={status:'passed'};assert.throws(()=>acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow));
  assert.throws(()=>acceptanceMatrix(matrixInput({population:{key:'bad_total',kind:'exhausted_manifest',measuredAt:'2026-10-13T02:00:00Z',denominator:10}}),matrixNow));
});

test('configured targets are not collection coverage; missing scope and held access remain work', () => {
  const r=acceptanceMatrix(matrixInput({targets:[{id:'fb_marketplace',source:'facebook',channel:'Marketplace',access:'held'}]}),matrixNow);
  const t=r.targetPlan.targets[0];assert.equal(t.state,'blocked');assert(t.reasons.includes('region_missing'));
  assert(t.reasons.includes('access_held'));assert.equal(t.enumeration,'not_assessed');assert.equal(r.targetPlan.coverageMeasured,false);
  assert(r.targetPlan.reasons.includes('intended_source_inventory_incomplete'));
});

test('matrix CLI performs no network and retains a private non-overwritten receipt', async () => {
  const dir=await mkdtemp(path.join(tmpdir(),'public-acceptance-'));
  try {
    const input=path.join(dir,'manifest.json'),out=path.join(dir,'receipt.json');
    await writeFile(input,JSON.stringify(matrixInput()));
    const prints=[];const dependencies={print:x=>prints.push(x),env:{},client:{parents(){throw new Error('network forbidden')}}};
    assert.equal(await main(['--acceptance-matrix',input,'--out',out],dependencies),0);
    const r=JSON.parse(await readFile(out,'utf8'));assert.equal(r.networkRequests,0);assert.equal(r.criteria[0].state,'not_assessed');
    assert.equal((await stat(out)).mode & 0o777,0o600);
    assert.equal(await main(['--acceptance-matrix',input,'--out',out],dependencies),1);
    assert.equal(await main(['--acceptance-matrix',input,'--out',out,'--live','true'],dependencies),1);
  } finally { await rm(dir,{recursive:true,force:true}); }
});


test('old low-age freshness receipts expire by elapsed time since measurement', () => {
  const a=readySubject();a.gates.freshness.receipt.measuredAt='2026-10-13T02:00:00Z';
  const r=acceptanceMatrix(matrixInput({assessments:[a]}),matrixNow).assessments[0];
  assert.equal(r.state,'blocked');assert(r.reasons.includes('freshness_objective_failed'));
  const g=r.gates.find(g=>g.gate==='freshness');
  assert.deepEqual(g.metrics,{measuredAt:'2026-10-13T02:00:00Z',ageSecondsAtMeasurement:10,effectiveAgeSeconds:2410});
  const b=readySubject();b.gates.freshness.receipt.measuredAt=new Date(matrixNow-20_000).toISOString();
  assert.equal(acceptanceMatrix(matrixInput({assessments:[b]}),matrixNow).assessments[0].state,'ready');
  assert.equal(acceptanceMatrix(matrixInput({assessments:[b]}),matrixNow+1).assessments[0].state,'blocked');
});

const digest = value => createHash('sha256').update(value).digest('hex');
const streamSubject = key => ({ type: 'subject', key, grain: 'public_vehicle_record', capabilities: ['find_open'] });
const identityFields = ['year', 'make', 'model'];
const identityHash = 'e'.repeat(64);
function identitySubject(n, plausible = 0) {
  return { vehicleId: id(n), publicEligible: true, values: { year: 1960, make: 'synthetic', model: 'offline' }, identitySha256: identityHash,
    facets: Object.fromEntries(identityFields.map(f => [f, { typedCount: plausible, plausibleCount: plausible, otherTypedCount: 0, legacyCount: 0, legacyMatchingCount: 0 }])) };
}
function identityConfig(config, budget = {}) {
  return { mode: 'public_identity_evidence_v1', configuration: config,
    budget: { batchSize: 200, maxRequests: 100, pauseMs: 100, until: new Date(matrixNow + 60000).toISOString(), ...budget } };
}
function identityReply(mode, extra = {}) {
  return { schemaVersion: 'public_identity_evidence_v1', mode, measuredAt: new Date(matrixNow).toISOString(), ownerSha256: 'f'.repeat(64), ...extra };
}
function identityInventory(subjects, candidates = [], hasMore = false) {
  const last = candidates.at(-1);
  return identityReply('inventory', { subjects, candidates, hasMore, candidatePageExhausted: !hasMore,
    nextCursor: hasMore ? { vehicleId: last.vehicleId, observationId: last.observationId } : null });
}
function identityClaim(n, field, serial) {
  return { vehicleId: id(n), propertyKey: field, observationId: id(serial), sourceObservationId: id(serial + 10000),
    method: 'retained_listing_property_projection_v1', profile: 'offline' };
}
function identityChecked(c) {
  return { ...c, publicEligible: true, custodyMatches: true, matchesDisplayedValue: true, qualified: true, identitySha256: identityHash,
    sourceId: id(999), sourceRecordedAt: new Date(matrixNow - 1000).toISOString(), sourceObservedAt: null,
    claimRecordedAt: new Date(matrixNow - 1000).toISOString(), claimObservedAt: new Date(matrixNow - 1000).toISOString(),
    sourceEventTimeStatus: 'unknown', identityResolutionStatus: 'unverified' };
}
const identityDeps = { now: () => matrixNow, pause: async () => {} };

test('identity evidence distinguishes unsupported lineage, disagreement, refused witnesses and unknowns', () => {
  const s = identitySubject(1, 1), claims = identityFields.map((f, i) => identityChecked(identityClaim(1, f, 10 + i)));
  assert.equal(inspectIdentityEvidence(s, claims).evidenceGate, 'passed');
  assert.equal(inspectIdentityEvidence(s, claims).readiness, 'not_assessed');
  claims[0].matchesDisplayedValue = false;
  assert.equal(inspectIdentityEvidence(s, claims).facets.year.state, 'value_disagreement');
  claims[0].qualified = false; claims[0].custodyMatches = false;
  assert.equal(inspectIdentityEvidence(s, claims).facets.year.state, 'invalid_supported_witness');
  s.facets.year.legacyCount = 1;
  assert.equal(inspectIdentityEvidence(s, claims).facets.year.state, 'unsupported_method');
  assert.equal(inspectIdentityEvidence(s, claims, false).facets.model.state, 'incomplete');
  assert.equal(inspectIdentityEvidence(identitySubject(2), []).facets.year.state, 'missing_in_supported_paths');
});

test('identity acquisition exhausts source candidates without calling the population ready', async t => {
  const { config } = await populationFixture(t, [1, 2].map(n => streamSubject(id(n))));
  const candidates = identityFields.map((f, i) => identityClaim(1, f, i + 10)), rows = [], calls = [];
  const result = await acquireIdentityEvidence(identityConfig(config), { ...identityDeps, emit: r => rows.push(r), query: async a => {
    calls.push(a);
    return a.mode === 'inventory' ? identityInventory([identitySubject(1, 1), identitySubject(2)], candidates)
      : identityReply('custody', { results: candidates.map(identityChecked) });
  } });
  assert.equal(calls.length, 2); assert.equal(result.inspected, 2); assert.equal(result.collected, 2);
  assert.deepEqual(result.evidenceGateTotals, { passed: 1, not_assessed: 1 });
  assert.equal(result.ready, 0); assert.equal(result.notAssessed, 2); assert.equal(result.fullPopulationAcquired, true);
  assert.equal(result.population.fullRetained.count, 12); assert.equal(result.anonymousDeliveryMeasured, false);
  assert.equal(rows.filter(r => r.type === 'identity_evidence').length, 2);
});

test('identity acquisition verifies every manifest byte before any production read', async t => {
  const { config } = await populationFixture(t, [streamSubject(id(1))]);
  await writeFile(config.manifest.path, '\n', { flag: 'a' });
  let calls = 0;
  await assert.rejects(acquireIdentityEvidence(identityConfig(config), { ...identityDeps, query: () => { calls++; } }), /stream_data_after_end/);
  assert.equal(calls, 0);
});

test('identity acquisition accounts for private, missing and failed batches and stops after two failures', async t => {
  const { config } = await populationFixture(t, [1, 2, 3, 4].map(n => streamSubject(id(n))));
  let calls = 0; const rows = [];
  const result = await acquireIdentityEvidence(identityConfig(config, { batchSize: 1 }), { ...identityDeps, emit: r => rows.push(r), query: () => {
    calls++;
    if (calls === 1) return identityInventory([{ vehicleId: id(1), publicEligible: false }]);
    throw new Error('PRIVATE DATABASE ERROR');
  } });
  assert.equal(calls, 3); assert.equal(result.inspected, 3); assert.equal(result.collected, 1);
  assert.equal(result.stopReason, 'identity_read_failed'); assert.equal(result.uninspectedInFullPopulation, 1);
  assert.equal(result.notAssessed, 4); assert.equal(result.fullPopulationAcquired, false);
  assert.equal(JSON.stringify(rows).includes('PRIVATE DATABASE ERROR'), false);
  assert.equal(rows[1].reason, 'cohort_member_not_public_now');
});

test('identity acquisition refuses foreign, duplicate, changed and incomplete custody results', async t => {
  const { config } = await populationFixture(t, [streamSubject(id(1))]);
  const candidates = identityFields.map((f, i) => identityClaim(1, f, 10 + i));
  for (const mutate of [
    r => { r.results[0].vehicleId = id(9); }, r => { r.results[1] = r.results[0]; },
    r => { r.results.pop(); }, r => { r.results[0].identitySha256 = 'a'.repeat(64); },
    r => { r.ownerSha256 = 'b'.repeat(64); }, r => { r.results[0].publicEligible = false; },
    r => { r.results[0].sourceObservationId = id(999); }, r => { delete r.results[0].sourceRecordedAt; },
  ]) {
    const result = await acquireIdentityEvidence(identityConfig(config), { ...identityDeps, query: a => {
      if (a.mode === 'inventory') return identityInventory([identitySubject(1, 1)], candidates);
      const r = identityReply('custody', { results: candidates.map(identityChecked) }); mutate(r); return r;
    } });
    assert.equal(result.evidenceGateTotals.passed, 0); assert.equal(result.collected, 0);
    assert.equal(result.facets.year.incomplete, 1);
  }
});

test('identity pagination consumes every candidate and refuses a false exhausted tail', async t => {
  const { config } = await populationFixture(t, [streamSubject(id(1))]);
  const candidates = Array.from({ length: 101 }, (_, i) => identityClaim(1, identityFields[i % 3], i + 10));
  const s = identitySubject(1);
  for (const c of candidates) { s.facets[c.propertyKey].typedCount++; s.facets[c.propertyKey].plausibleCount++; }
  let requests = 0;
  const result = await acquireIdentityEvidence(identityConfig(config), { ...identityDeps, query: a => {
    requests++;
    if (a.mode === 'custody') return identityReply('custody', { results: candidates.filter(c => a.candidateIds.includes(c.observationId)).map(identityChecked) });
    if (!a.cursor) return identityInventory([s], candidates.slice(0, 100), true);
    assert.equal(a.cursor.observationId, candidates[99].observationId);
    return identityInventory([s], candidates.slice(100));
  } });
  assert.equal(requests, 4); assert.equal(result.evidenceGateTotals.passed, 1);
  const bad = await acquireIdentityEvidence(identityConfig(config), { ...identityDeps, query: a => a.mode === 'inventory'
    ? identityInventory([s], candidates.slice(0, 100)) : identityReply('custody', { results: candidates.slice(0, 100).map(identityChecked) }) });
  assert.equal(bad.collected, 0); assert.equal(bad.reasons.identity_candidate_exhaustion_mismatch, 1);
});

test('identity request budget cannot turn an unvisited custody page into missing evidence', async t => {
  const { config } = await populationFixture(t, [1, 2].map(n => streamSubject(id(n))));
  const candidates = identityFields.map((f, i) => identityClaim(1, f, i + 10));
  let calls = 0;
  const result = await acquireIdentityEvidence(identityConfig(config, { batchSize: 1, maxRequests: 1 }), {
    ...identityDeps, query: () => { calls++; return identityInventory([identitySubject(1, 1)], candidates); } });
  assert.equal(calls, 1); assert.equal(result.stopReason, 'identity_request_budget');
  assert.equal(result.collected, 0); assert.equal(result.inspected, 1); assert.equal(result.uninspectedInFullPopulation, 1);
  assert.equal(result.facets.year.incomplete, 1); assert.equal(result.notAssessed, 2);
});

test('identity CLI writes exclusive private hashed segments and preserves dated population scope', async t => {
  const { config, dir } = await populationFixture(t, [streamSubject(id(1))]);
  const inputPath = path.join(dir, 'identity-config.json'), out = path.join(dir, 'identity.jsonl');
  await writeFile(inputPath, JSON.stringify(identityConfig(config)));
  const deps = { ...identityDeps, print: () => {}, query: () => identityInventory([identitySubject(1)]) };
  assert.equal(await main(['--identity-evidence', inputPath, '--out', out], deps), 0);
  assert.equal((await stat(out)).mode & 0o777, 0o600);
  const text = await readFile(out, 'utf8'), lines = text.trimEnd().split('\n'), last = JSON.parse(lines.at(-1));
  assert.equal(last.precedingOutputSha256, digest(lines.slice(0, -1).join('\n') + '\n'));
  assert.equal(last.precedingOutputRows, 2); assert.equal(last.population.measuredAt, config.population.measuredAt);
  assert.equal(await main(['--identity-evidence', inputPath, '--out', out], deps), 1);
  assert.equal(await readFile(out, 'utf8'), text);
});

test('identity segments cannot claim skipped subjects were measured or accept an arbitrary resume key', async t => {
  const { config } = await populationFixture(t, [1, 2].map(n => streamSubject(id(n))));
  const input = { ...identityConfig(config), after: id(1) };
  const result = await acquireIdentityEvidence(input, { ...identityDeps, query: a => identityInventory(a.vehicleIds.map(v => identitySubject(Number(v.slice(-12))))) });
  assert.equal(result.inspected, 1); assert.equal(result.uninspectedInFullPopulation, 1);
  assert.equal(result.fullPopulationAcquired, false); assert.equal(result.notAssessed, 2);
  input.after = id(3);
  await assert.rejects(acquireIdentityEvidence(input, { ...identityDeps, query: () => { throw Error('must not query'); } }), /resume_key_outside_manifest/);
});

test('identity range retry reads only the exact failed interval and retains the full denominator', async t => {
  const { config } = await populationFixture(t, [1, 2, 3, 4, 5, 6].map(n => streamSubject(id(n))));
  const input = { ...identityConfig(config), after: id(2), through: id(4) }, calls = [], rows = [];
  const candidates = [3, 4].flatMap(n => identityFields.map((f, i) => identityClaim(n, f, n * 10 + i)));
  const result = await acquireIdentityEvidence(input, { ...identityDeps, emit: r => rows.push(r), query: a => {
    calls.push(a); assert.deepEqual(a.vehicleIds, [id(3), id(4)]);
    return a.mode === 'inventory' ? identityInventory([identitySubject(3, 1), identitySubject(4, 1)], candidates)
      : identityReply('custody', { results: candidates.map(identityChecked) });
  } });
  assert.equal(calls.length, 2); assert.equal(result.collected, 2); assert.equal(result.inspected, 2);
  assert.equal(result.through, id(4)); assert.equal(result.resumeAfter, id(4));
  assert.equal(result.stopReason, 'range_boundary_reached'); assert.equal(result.rangeExhausted, true);
  assert.equal(result.segmentExhausted, false); assert.equal(result.fullPopulationAcquired, false);
  assert.equal(result.uninspectedInFullPopulation, 4); assert.equal(result.notAssessed, 6); assert.equal(result.ready, 0);
  assert.equal(rows[0].through, id(4)); assert.deepEqual(rows.filter(r => r.type === 'identity_evidence').map(r => r.key), [id(3), id(4)]);
});

test('identity range rejects invalid endpoints and still verifies the manifest beyond its bound before querying', async t => {
  const { config } = await populationFixture(t, [1, 2, 3].map(n => streamSubject(id(n))));
  let calls = 0; const deps = { ...identityDeps, query: () => { calls++; throw Error('must not query'); } };
  for (const through of [id(1), id(2), id(4), 'invalid']) {
    await assert.rejects(acquireIdentityEvidence({ ...identityConfig(config), after: id(2), through }, deps), /invalid_identity_evidence_scope|end_key_outside_manifest/);
  }
  await writeFile(config.manifest.path, '\n', { flag: 'a' });
  await assert.rejects(acquireIdentityEvidence({ ...identityConfig(config), through: id(1) }, deps), /stream_data_after_end/);
  assert.equal(calls, 0);
});

test('identity range cannot hide a custody budget stop or two failed reads at its endpoint', async t => {
  const { config } = await populationFixture(t, [1, 2, 3, 4].map(n => streamSubject(id(n))));
  const input = { ...identityConfig(config, { batchSize: 1, maxRequests: 1 }), after: id(1), through: id(3) };
  const candidate = identityClaim(2, 'year', 20), s = identitySubject(2);
  s.facets.year.typedCount = s.facets.year.plausibleCount = 1;
  const budget = await acquireIdentityEvidence(input, { ...identityDeps, query: () => identityInventory([s], [candidate]) });
  assert.equal(budget.stopReason, 'identity_request_budget'); assert.equal(budget.rangeExhausted, false);
  assert.equal(budget.inspected, 1); assert.equal(budget.collected, 0); assert.equal(budget.uninspectedInFullPopulation, 3);
  input.budget.maxRequests = 10;
  let calls = 0;
  const failures = await acquireIdentityEvidence(input, { ...identityDeps, query: () => { calls++; throw Error('read failed'); } });
  assert.equal(calls, 2); assert.equal(failures.resumeAfter, id(3)); assert.equal(failures.rangeExhausted, false);
  assert.equal(failures.stopReason, 'identity_read_failed'); assert.equal(failures.collected, 0);
  assert.equal(failures.notAssessed, 4); assert.equal(failures.retryRanges.length, 2);
});

test('identity bound at the actual manifest tail keeps full and resumed population accounting distinct', async t => {
  const { config } = await populationFixture(t, [1, 2].map(n => streamSubject(id(n))));
  for (const after of [undefined, id(1)]) {
    const result = await acquireIdentityEvidence({ ...identityConfig(config), after, through: id(2) }, {
      ...identityDeps, query: a => identityInventory(a.vehicleIds.map(v => identitySubject(Number(v.slice(-12))))) });
    assert.equal(result.stopReason, 'manifest_exhausted'); assert.equal(result.rangeExhausted, true);
    assert.equal(result.segmentExhausted, true); assert.equal(result.fullPopulationAcquired, after === undefined);
    assert.equal(result.uninspectedInFullPopulation, after === undefined ? 0 : 1);
  }
});

test('identity bounded CLI reports successful range traversal without claiming a full scan', async t => {
  const { config, dir } = await populationFixture(t, [1, 2, 3].map(n => streamSubject(id(n))));
  const inputPath = path.join(dir, 'range-config.json'), out = path.join(dir, 'range.jsonl');
  await writeFile(inputPath, JSON.stringify({ ...identityConfig(config), after: id(1), through: id(2) }));
  assert.equal(await main(['--identity-evidence', inputPath, '--out', out], {
    ...identityDeps, print: () => {}, query: a => { assert.deepEqual(a.vehicleIds, [id(2)]); return identityInventory([identitySubject(2)]); }
  }), 0);
  const lines = (await readFile(out, 'utf8')).trimEnd().split('\n'), last = JSON.parse(lines.at(-1));
  assert.equal(last.precedingOutputSha256, digest(lines.slice(0, -1).join('\n') + '\n'));
  assert.equal(last.rangeExhausted, true); assert.equal(last.segmentExhausted, false);
  assert.equal(last.uninspectedInFullPopulation, 2); assert.equal(last.fullPopulationAcquired, false);
});
const streamAssessment = key => {
  const a = readySubject(); a.key = key;
  for (const gate of Object.values(a.gates)) gate.receipt.key = key;
  return { type: 'assessment', grain: 'public_vehicle_record', ...a };
};

async function writePopulationStream(dir, name, rows, population) {
  const filePath = path.join(dir, name), file = await open(filePath, 'w');
  const whole = createHash('sha256'), content = createHash('sha256');
  let count = 0, buffer = '';
  try {
    for (const row of rows) {
      const line = JSON.stringify(row) + '\n';
      whole.update(line); content.update(line); count++; buffer += line;
      if (buffer.length > 65536) { await file.writeFile(buffer); buffer = ''; }
    }
    const end = JSON.stringify({ type: 'end', populationKey: population.key, grain: population.grain,
      measuredAt: population.measuredAt, window: population.window, rows: count, exhausted: true,
      sha256: content.digest('hex') }) + '\n';
    whole.update(end); await file.writeFile(buffer + end);
  } finally { await file.close(); }
  return { path: filePath, rows: count, sha256: whole.digest('hex'), exhausted: true };
}

async function populationFixture(t, subjects = [streamSubject('subject_1')], assessments = [], size = subjects.length) {
  const dir = await mkdtemp(path.join(tmpdir(), 'public-population-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const population = { key: 'offline_fixture', grain: 'public_vehicle_record', filter: 'offline eligible records',
    measuredAt: '2026-10-13T02:00:00Z', window: { start: '2026-10-13T01:00:00Z', end: '2026-10-13T02:00:00Z' },
    denominator: size, fullRetained: { count: size + 10, grain: 'vehicle_record' }, fullPublic: { count: size + 5, grain: 'public_vehicle_record' },
    evidenceStage: 'cached_census', sourceReceipt: { id: 'offline_census_fixture', sha256: 'b'.repeat(64) } };
  const config = { schemaVersion: 'public_inventory_acceptance_v1', mode: 'population_reconciliation_v1', population,
    capabilities: [{ id: 'find_open', grain: population.grain, eligibilityRule: 'offline public records including missing evidence', eligibleCount: size }],
    manifest: await writePopulationStream(dir, 'subjects.jsonl', subjects, population),
    assessments: await writePopulationStream(dir, 'assessments.jsonl', assessments, population) };
  return { dir, config };
}

test('population reconciliation retains omitted members and gate intersections beside independent denominators', async t => {
  const blocked = streamAssessment('subject_2');
  blocked.gates.evidence = { status: 'failed', reason: 'source_witness_missing' };
  blocked.gates.public_delivery = { status: 'failed', reason: 'anonymous_reader_denied' };
  const { config } = await populationFixture(t, ['subject_1', 'subject_2', 'subject_3'].map(streamSubject),
    [streamAssessment('subject_1'), blocked]);
  const output = [], r = await reconcilePopulation(config, { now: matrixNow, emit: x => output.push(x) });
  const c = r.capabilities[0];
  assert.deepEqual(c.totals, { ready: 1, blocked: 1, not_assessed: 1 });
  assert.equal(c.eligibleCount, 3); assert.equal(c.missingAssessments, 1); assert.equal(c.assessmentReceipts, 2);
  assert.equal(r.population.fullRetained.count, 13); assert.equal(r.population.fullPublic.count, 8);
  assert.equal(r.inputs.manifest.rows, 3); assert.equal(r.inputs.assessments.rows, 2);
  assert.equal(c.failedGateIntersections['evidence+public_delivery'], 1);
  assert.equal(c.gates.evidence.reasons['evidence:source_witness_missing'], 1);
  assert.deepEqual({ ...c.gates.public_delivery, reasons: undefined }, { passed: 1, failed: 1, not_assessed: 1, reasons: undefined });
  const rows = output.filter(x => x.type === 'assessment');
  assert.deepEqual(rows.map(x => x.key), ['subject_1', 'subject_2', 'subject_3']);
  assert.equal(rows[2].assessmentProvided, false); assert.equal(rows[2].evaluation, undefined);
  assert(r.reasonSets[rows[2].reasonSet].gates.every(x => x.status === 'not_assessed'));
  assert(r.unmeasuredCapabilities.every(x => x.eligibleCount === null && x.state === 'not_assessed'));
  assert.equal(r.populationReconciled, true); assert.equal(r.publicReadinessCertificate, false);
  assert.equal(r.gateEvidenceIndependentlyVerified, false); assert.equal(r.networkRequests, 0);
});

test('empty sparse receipts cannot create pass evidence or remove any eligible subject', async t => {
  const { config } = await populationFixture(t, [streamSubject('a'), streamSubject('b')]);
  config.capabilities[0].gates = []; // A supplied declaration cannot weaken the fixed contract.
  const r = await reconcilePopulation(config, { now: matrixNow });
  assert.deepEqual(r.capabilities[0].totals, { ready: 0, blocked: 0, not_assessed: 2 });
  assert.equal(r.capabilities[0].missingAssessments, 2);
  assert.equal(Object.keys(r.reasonSets).length, 1);
  assert.equal(Object.keys(r.capabilities[0].gates).length, PUBLIC_ACCEPTANCE[0].gates.length);
  assert.equal(r.inputs.assessments.contentSha256, digest(''));
});

test('duplicate and reordered subject or assessment keys fail even with valid input hashes', async t => {
  for (const keys of [['a', 'a'], ['b', 'a']]) {
    const f = await populationFixture(t, keys.map(streamSubject));
    await assert.rejects(reconcilePopulation(f.config, { now: matrixNow }), /duplicate_or_unsorted_subject_key/);
    const g = await populationFixture(t, ['a', 'b'].map(streamSubject), keys.map(streamAssessment));
    await assert.rejects(reconcilePopulation(g.config, { now: matrixNow }), /duplicate_or_unsorted_assessment_key/);
  }
  const { config } = await populationFixture(t, ['a', 'a-'].map(streamSubject), ['a', 'a-'].map(streamAssessment));
  assert.equal((await reconcilePopulation(config, { now: matrixNow })).capabilities[0].totals.ready, 2);
});

test('unmatched, ineligible and wrong-grain keys never enter the reconciled population', async t => {
  for (const key of ['a', 'z']) {
    const { config } = await populationFixture(t, [streamSubject('m')], [streamAssessment(key)]);
    await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /unmatched_assessment_key/);
  }
  for (const change of [a => { a.capability = 'one_inventory'; }, a => { a.grain = 'public_presentation_question'; }]) {
    const a = streamAssessment('subject_1'); change(a);
    const { config } = await populationFixture(t, undefined, [a]);
    await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /ineligible_assessment_key|assessment_grain_mismatch/);
  }
  for (const row of [{ ...streamSubject('subject_1'), grain: 'vehicle_record' },
    { ...streamSubject('subject_1'), capabilities: [] }, { ...streamSubject('subject_1'), capabilities: ['one_inventory'] }]) {
    const { config } = await populationFixture(t, [row]);
    await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /subject_key_or_grain|subject_capability_membership/);
  }
});

test('population and capability counts, grain and measurement windows are enforced', async t => {
  const { config } = await populationFixture(t);
  for (const mutate of [c => { c.population.denominator++; }, c => { c.capabilities[0].eligibleCount = 0; },
    c => { c.population.fullPublic.count = 0; }, c => { c.population.fullRetained.count = 0; },
    c => { c.capabilities[0].id = 'one_inventory'; }, c => { c.capabilities[0].grain = 'public_record_question'; },
    c => { c.population.measuredAt = '2027-01-01T00:00:00Z'; }, c => { c.population.window.start = '2026-10-14T00:00:00Z'; },
    c => { c.population.measuredAt = '2026-10-13'; }, c => { c.population.window.end = '2026-10-13T02:10:00Z'; }]) {
    const altered = structuredClone(config); mutate(altered);
    await assert.rejects(reconcilePopulation(altered, { now: matrixNow }));
  }
});

test('terminal receipts must match counts, hashes, population, grain, window and exhaustion', async t => {
  for (const name of ['manifest', 'assessments']) {
    for (const mutate of [r => { r.rows++; }, r => { r.sha256 = '0'.repeat(64); }, r => { r.exhausted = false; },
      r => { r.populationKey = 'wrong'; }, r => { r.grain = 'public_presentation_question'; },
      r => { r.measuredAt = '2026-10-13T01:59:00Z'; }, r => { r.window.start = '2026-10-12T00:00:00Z'; }]) {
      const { config } = await populationFixture(t), d = config[name];
      const lines = (await readFile(d.path, 'utf8')).trimEnd().split('\n');
      const end = JSON.parse(lines.at(-1)); mutate(end); lines[lines.length - 1] = JSON.stringify(end);
      const bytes = lines.join('\n') + '\n'; await writeFile(d.path, bytes); d.sha256 = digest(bytes);
      const emitted = [];
      await assert.rejects(reconcilePopulation(config, { now: matrixNow, emit: r => emitted.push(r) }), /stream_end_receipt_mismatch/);
      assert.equal(emitted.some(r => r.type === 'summary'), false);
    }
  }
});

test('truncated tails, trailing data and descriptor mismatches fail without a completion summary', async t => {
  for (const name of ['manifest', 'assessments']) {
    for (const change of [bytes => bytes.slice(0, -1), bytes => bytes.slice(0, bytes.lastIndexOf('\n', bytes.length - 2) + 1),
      bytes => bytes + '\n', bytes => bytes + JSON.stringify(streamSubject('z')) + '\n']) {
      const { config } = await populationFixture(t), d = config[name], bytes = change(await readFile(d.path, 'utf8'));
      await writeFile(d.path, bytes); d.sha256 = digest(bytes);
      await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /truncated_or_end_missing|data_after_end/);
    }
    for (const change of [d => { d.sha256 = '0'.repeat(64); }, d => { d.exhausted = false; }, d => { d.rows++; }]) {
      const { config } = await populationFixture(t); change(config[name]);
      await assert.rejects(reconcilePopulation(config, { now: matrixNow }));
    }
  }
});

test('malformed JSON and oversized records fail explicitly without silently clipping a stream', async t => {
  for (const firstLine of ['{broken}\n', '[]\n', '\n', JSON.stringify({ ...streamSubject('subject_1'), unexpected: 'x'.repeat(1_000_000) }) + '\n']) {
    const { config } = await populationFixture(t), d = config.manifest;
    await writeFile(d.path, firstLine); d.sha256 = digest(firstLine);
    await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /invalid_stream_json|invalid_stream_row|stream_line_too_large/);
  }
});

test('streaming mode reuses gate qualification and cannot certify private, wrong-key or unknown gates', async t => {
  for (const mutate of [a => { a.gates.public_delivery.receipt.basis = 'service_runtime'; },
    a => { a.gates.evidence.receipt.key = 'wrong'; }, a => { a.gates.semantic_quality.receipt.basis = 'anonymous_runtime'; },
    a => { delete a.objectives; }, a => { delete a.gates.service.metrics; }]) {
    const a = streamAssessment('subject_1'); mutate(a);
    const { config } = await populationFixture(t, undefined, [a]);
    const r = await reconcilePopulation(config, { now: matrixNow });
    assert.deepEqual(r.capabilities[0].totals, { ready: 0, blocked: 0, not_assessed: 1 });
    if (!a.objectives) for (const gate of ['freshness', 'service']) {
      assert.equal(r.capabilities[0].gates[gate].passed, 0);
      assert.equal(r.capabilities[0].gates[gate].not_assessed, 1);
    }
  }
  const a = streamAssessment('subject_1'); a.gates.invented_gate = { status: 'passed' };
  const { config } = await populationFixture(t, undefined, [a]);
  await assert.rejects(reconcilePopulation(config, { now: matrixNow }), /unknown_acceptance_gate/);
});

test('large streaming manifests reconcile past the explicit compiler cap and retain their final missing member', async t => {
  const size = 30_001;
  function* subjects() { for (let i = 0; i < size; i++) yield streamSubject(id(i)); }
  const { config } = await populationFixture(t, subjects(), [streamAssessment(id(size - 2))], size);
  let emitted = 0, last;
  const r = await reconcilePopulation(config, { now: matrixNow, emit: row => {
    if (row.type === 'assessment') { emitted++; last = row; }
  } });
  assert.equal(emitted, size); assert.equal(last.key, id(size - 1)); assert.equal(last.state, 'not_assessed');
  assert.equal(r.inputs.manifest.rows, size); assert.equal(r.capabilities[0].missingAssessments, size - 1);
  assert.deepEqual(r.capabilities[0].totals, { ready: 1, blocked: 0, not_assessed: size - 1 });
  assert.equal(Object.keys(r.reasonSets).length, 2);
});

test('population CLI is offline, exclusive/private, and hashes its complete output before its terminal summary', async t => {
  const { config, dir } = await populationFixture(t, [streamSubject('a'), streamSubject('b')]);
  const input = path.join(dir, 'config.json'), output = path.join(dir, 'receipt.jsonl');
  for (const name of ['manifest', 'assessments']) config[name].path = path.basename(config[name].path);
  await writeFile(input, JSON.stringify(config));
  const printed = [], deps = { now: () => matrixNow, print: x => printed.push(x), env: {}, client: { parents() { throw new Error('network forbidden'); } } };
  assert.equal(await main(['--reconcile-population', input, '--out', output], deps), 0);
  const bytes = await readFile(output, 'utf8'), lines = bytes.trimEnd().split('\n'), report = JSON.parse(lines.at(-1));
  assert.equal(lines.length, 4); assert.equal(report.status, 'reconciled');
  assert.equal(report.precedingOutputRows, 3); assert.equal(report.precedingOutputSha256, digest(lines.slice(0, -1).join('\n') + '\n'));
  assert.equal(report.inputSha256, digest(await readFile(input))); assert.match(report.assaySourceSha256, /^[a-f0-9]{64}$/);
  assert.equal((await stat(output)).mode & 0o777, 0o600);
  assert.equal(await main(['--reconcile-population', input, '--out', output], deps), 1);
  assert.equal(await main(['--reconcile-population', input, '--out', output, '--live', 'true'], deps), 1);
});

const comparisonInput = (before, after) => ({ schemaVersion: 'public_inventory_acceptance_v1', mode: 'population_comparison_v1',
  before: { evaluatedAt: new Date(matrixNow).toISOString(), configuration: structuredClone(before) },
  after: { evaluatedAt: new Date(matrixNow).toISOString(), configuration: structuredClone(after) } });
const blockedAssessment = key => {
  const a = streamAssessment(key); a.gates.evidence = { status: 'failed', reason: 'source_witness_missing' }; return a;
};

test('population comparison separates shared readiness transitions, unknowns, arrivals and departures', async t => {
  const before = await populationFixture(t, ['a', 'b', 'c', 'd', 'e'].map(streamSubject),
    [blockedAssessment('a'), streamAssessment('b'), streamAssessment('d'), streamAssessment('e')]);
  const after = await populationFixture(t, ['a', 'b', 'c', 'd', 'f'].map(streamSubject),
    [streamAssessment('a'), blockedAssessment('b'), streamAssessment('c'), streamAssessment('f')]);
  const rows = [], r = await comparePopulations(comparisonInput(before.config, after.config), { now: matrixNow, emit: x => rows.push(x) });
  const c = r.capabilities[0];
  assert.equal(c.sharedPairs, 4);
  assert.deepEqual(c.beforeTotals, { ready: 3, blocked: 1, not_assessed: 1 });
  assert.deepEqual(c.afterTotals, { ready: 3, blocked: 1, not_assessed: 1 });
  assert.deepEqual(c.arrivals, { ready: 1, blocked: 0, not_assessed: 0 });
  assert.deepEqual(c.departures, { ready: 1, blocked: 0, not_assessed: 0 });
  assert.equal(c.newlyReadyDecisions, 2); assert.equal(c.noLongerReadyDecisions, 2);
  assert.equal(c.netReadyDecisionChangeInSharedPopulation, 0); assert.equal(c.netReadyPopulationChange, 0);
  assert.equal(c.newlyReadyUnderUnchangedObjectives, 1); assert.equal(c.noLongerReadyUnderUnchangedObjectives, 1);
  assert.equal(c.netReadyChangeUnderUnchangedObjectives, 0);
  assert.equal(c.unchangedObjectiveTransitions.blocked.ready, 1);
  assert.equal(c.changedObjectiveTransitions.not_assessed.ready, 1);
  assert.equal(c.changedObjectiveTransitions.ready.not_assessed, 1);
  assert.equal(c.objectiveChanges, 2);
  assert.equal(rows.filter(x => x.type === 'transition').length, 4);
  assert.equal(rows.at(-1).status, 'reconciled');
  assert.equal(r.before.population.fullRetained.count, 15); assert.equal(r.after.population.fullPublic.count, 10);
  assert.equal(r.publicReadinessCertificate, false); assert.equal(r.gateEvidenceIndependentlyVerified, false);
});

test('changed service objectives cannot masquerade as an improvement under the same objectives', async t => {
  const a = streamAssessment('a'), b = streamAssessment('a');
  a.objectives.p95Ms = 1; // A fails service; B passes only because the objective changes.
  const before = await populationFixture(t, [streamSubject('a')], [a]);
  const after = await populationFixture(t, [streamSubject('a')], [b]);
  const r = await comparePopulations(comparisonInput(before.config, after.config), { now: matrixNow });
  assert.equal(r.capabilities[0].transitions.blocked.ready, 1);
  assert.equal(r.capabilities[0].unchangedObjectiveTransitions.blocked.ready, 0);
  assert.equal(r.capabilities[0].changedObjectiveTransitions.blocked.ready, 1);
  assert.equal(r.capabilities[0].newlyReadyUnderUnchangedObjectives, 0);
  assert.equal(r.capabilities[0].netReadyChangeUnderUnchangedObjectives, 0);
});

test('comparison applies each evaluation clock and exposes freshness expiry as a regression', async t => {
  const fixture = await populationFixture(t, [streamSubject('a')], [streamAssessment('a')]);
  const input = comparisonInput(fixture.config, fixture.config);
  input.after.evaluatedAt = new Date(matrixNow + 31_000).toISOString();
  const r = await comparePopulations(input, { now: matrixNow + 31_000 });
  assert.equal(r.capabilities[0].unchangedObjectiveTransitions.ready.blocked, 1);
  assert.equal(r.capabilities[0].netReadyChangeUnderUnchangedObjectives, -1);
});

test('comparison refuses changed eligibility, grain, contract and reversed/future clocks', async t => {
  const fixture = await populationFixture(t);
  for (const mutate of [i => { i.after.configuration.population.filter += ' narrower'; },
    i => { i.after.configuration.capabilities[0].eligibilityRule += ' narrower'; },
    i => { i.after.configuration.population.grain = 'vehicle_record'; },
    i => { i.mode = 'other'; }, i => { i.after.evaluatedAt = '2027-01-01T00:00:00Z'; },
    i => { i.after.configuration.population.measuredAt = '2026-10-12T02:00:00Z';
      i.after.configuration.population.window = { start: '2026-10-12T01:00:00Z', end: '2026-10-12T02:00:00Z' }; },
    i => { i.before.evaluatedAt = new Date(matrixNow + 1).toISOString(); }]) {
    const input = structuredClone(comparisonInput(fixture.config, fixture.config)); mutate(input);
    await assert.rejects(comparePopulations(input, { now: matrixNow }));
  }
});

test('a broken tail on either population fails comparison without a completion summary or hung producer', async t => {
  for (const side of ['before', 'after']) for (const name of ['manifest', 'assessments']) {
    const before = await populationFixture(t, ['a', 'b'].map(streamSubject), [streamAssessment('a')]);
    const after = await populationFixture(t, ['a', 'b'].map(streamSubject), [streamAssessment('b')]);
    const input = comparisonInput(before.config, after.config), descriptor = input[side].configuration[name];
    const bytes = (await readFile(descriptor.path, 'utf8')).slice(0, -1);
    await writeFile(descriptor.path, bytes); descriptor.sha256 = digest(bytes);
    const rows = [];
    await assert.rejects(comparePopulations(input, { now: matrixNow, emit: x => rows.push(x) }), /stream_truncated/);
    assert.equal(rows.some(x => x.type === 'summary'), false);
  }
});

test('large comparison preserves the missing tail and handles empty populations in bounded pull streams', async t => {
  const size = 30_001;
  function* subjects() { for (let i = 0; i < size; i++) yield streamSubject(id(i)); }
  const before = await populationFixture(t, subjects(), [], size);
  const after = await populationFixture(t, subjects(), [streamAssessment(id(size - 1))], size);
  const r = await comparePopulations(comparisonInput(before.config, after.config), { now: matrixNow });
  assert.equal(r.capabilities[0].sharedPairs, size);
  assert.equal(r.capabilities[0].transitions.not_assessed.ready, 1);
  assert.equal(r.capabilities[0].transitions.not_assessed.not_assessed, size - 1);
  const empty = await populationFixture(t, [], []);
  const arrival = await comparePopulations(comparisonInput(empty.config, after.config), { now: matrixNow });
  assert.equal(arrival.capabilities[0].sharedPairs, 0); assert.equal(arrival.capabilities[0].arrivals.ready, 1);
  assert.equal(arrival.capabilities[0].arrivals.not_assessed, size - 1);
});

test('comparison CLI is offline, private, exclusive and records its complete output digest', async t => {
  const fixture = await populationFixture(t, [streamSubject('a')], []);
  const input = path.join(fixture.dir, 'comparison.json'), out = path.join(fixture.dir, 'delta.jsonl');
  const config = comparisonInput(fixture.config, fixture.config);
  for (const side of ['before', 'after']) for (const name of ['manifest', 'assessments'])
    config[side].configuration[name].path = path.basename(config[side].configuration[name].path);
  await writeFile(input, JSON.stringify(config));
  const deps = { now: () => matrixNow, print() {}, env: {}, client: { parents() { throw new Error('network forbidden'); } } };
  assert.equal(await main(['--compare-populations', input, '--out', out], deps), 0);
  const lines = (await readFile(out, 'utf8')).trimEnd().split('\n'), result = JSON.parse(lines.at(-1));
  assert.equal(result.status, 'reconciled'); assert.equal(result.capabilities[0].netReadyPopulationChange, 0);
  assert.equal(result.precedingOutputSha256, digest(lines.slice(0, -1).join('\n') + '\n'));
  assert.equal(result.precedingOutputRows, 1); assert.equal(result.inputSha256, digest(await readFile(input)));
  assert.equal(result.networkRequests, 0); assert.equal((await stat(out)).mode & 0o777, 0o600);
  assert.equal(await main(['--compare-populations', input, '--out', out], deps), 1);
  assert.equal(await main(['--compare-populations', input, '--out', out, '--live', 'true'], deps), 1);
});

test('non-regular stream and configuration paths refuse without waiting for a FIFO writer', async t => {
  const fixture = await populationFixture(t, [], []);
  const fifo = path.join(fixture.dir, 'pipe'); execFileSync('mkfifo', [fifo]);
  const input = comparisonInput(fixture.config, fixture.config);
  input.after.configuration.manifest.path = fifo;
  const config = path.join(fixture.dir, 'fifo-comparison.json'); await writeFile(config, JSON.stringify(input));
  const modulePath = new URL('./public-reader-coverage.mjs', import.meta.url).pathname;
  for (const [mode, file] of [['--compare-populations', config], ['--compare-populations', fifo],
    ['--reconcile-population', fifo], ['--acceptance-matrix', fifo]]) {
    const result = spawnSync(process.execPath, [modulePath, mode, file, '--out', path.join(fixture.dir, `out-${mode}-${path.basename(file)}`)],
      { encoding: 'utf8', timeout: 2000 });
    assert.equal(result.error, undefined); assert.equal(result.status, 1);
    assert.match(result.stdout, /stream_not_regular_file|config_size_or_type|input_size_or_type/);
  }
});
