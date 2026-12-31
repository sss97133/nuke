import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { header, pageQuery, measure, report, run, legacySources } from './photo-library-coverage.mjs';

const user = '12345678-4321-4321-8111-001234567890';
const start = {cutoff:'2026-03-16 19:32:10.123456+00', expected:1001, undated:0, inventory:{pending:1}};
const cursor = ['2026-03-16T18:32:10.123456+00:00',user];
const item = {source:'capture_relay_ios', state:'on_vehicle', filed:true, retired:false, completed:true,
  receipt:true, receipt_link:true, reading:true, keys:3, derived:3, legacy:0, subjects:2, url:true, asset:'a'.repeat(64), drain:'pending'};
const state = () => ({start, cursor, salt:'b'.repeat(64), pages:0, assets:{}, total:{}, sources:{}, dispositions:{}});
const page = frames => ({expected:frames.length, ledger_rows:frames.length, classified_states:frames.length, frames,
  cursor:['2026-03-15T12:00:00+00:00',user]});

test('only explicit owner, ordered UTC intervals and safe exact cursors can enter SQL', () => {
  for (const bad of [user + "'",undefined,'']) assert.throws(() => header(bad));
  for (const bad of ['2026-02-29', '2026-01-01 Z', "2026-02-01'"]) assert.throws(() => header(user,bad));
  assert.throws(() => header(user,'2026-01-02','2026-01-01'));
  assert.match(header(user,'2026-01-02'),/2026-01-02T00:00:00Z/);
  const statement = pageQuery(user,null,state());
  assert.ok(statement.includes(cursor[0]));
  assert.doesNotMatch(statement,/:(owner|cursor|id|since|salt|cutoff)\b/);
  assert.throws(() => pageQuery(user,null,{...state(),cursor:[cursor[0] + "'",user]}));
});

test('inventory assets, frames, current links, legacy links and multiple subjects use distinct counts', () => {
  const s = state();
  measure(s,page([item,{...item, state:'held'},{...item, retired:true},{...item, url:false},
    {...item, asset:null, derived:0, legacy:2, subjects:0}, {...item, asset:null, derived:0,
      keys:0, subjects:0, receipt_link:false}]));
  const r = report(s);
  assert.equal(r.total.frames,6);
  assert.equal(r.total.approved_linked,3);
  assert.equal(r.total.keyed,2);
  assert.equal(r.total.keyed_from_reading,1);
  assert.equal(r.total.legacy_link_only,1);
  assert.equal(r.total.multiple_positions,1);
  assert.equal(r.total.successful_receipt_without_link,1);
  assert.equal(r.reconciled,false);
  assert.deepEqual(r.inventory_local_id_matches.pending,{assets:1,multiple_frames:1,relay:1,keyed_from_reading:1});
  assert.equal(r.dispositions.held.keyed,undefined);
  assert.equal(JSON.stringify(r).includes(item.asset),false);
  assert.equal(JSON.stringify(r).includes(user),false);
});

test('reject incomplete ledgers, unsafe counters and repeated pages', () => {
  for (const bad of [{ledger_rows:0},{classified_states:0},{cursor},{frames:[{...item,keys:1}]},
    {frames:[{...item,source:'__proto__'}]},{frames:[{...item,reading:false}]}]) {
    assert.throws(() => measure(state(),{...page([item]),...bad}));
  }
});

test('restart without replay after failed query, bind scope and support read-only progress', async t => {
  const dir = mkdtempSync(join(tmpdir(),'library-test-'));
  t.after(() => rmSync(dir,{recursive:true,force:true}));
  const checkpoint = join(dir,'private.json');
  const args = ['--user',user,'--checkpoint',checkpoint];
  const reads = [start,page(Array(1000).fill(item))];
  const first = await run(args,() => reads.shift());
  assert.equal(first.exhausted,false);
  assert.equal(statSync(checkpoint).mode & 0o077,0);
  const bytes = readFileSync(checkpoint);
  const fail = () => { throw Error('unexpected query'); };
  await assert.rejects(run(args,fail),/unexpected query/);
  await assert.rejects(run([...args,'--from','2026-01-01'],fail),/scope/);
  assert.equal((await run([...args,'--status'],fail)).total.frames,1000);
  assert.deepEqual(readFileSync(checkpoint),bytes);
  const end = await run(args,sql => {
    assert.ok(sql.includes('2026-03-15T12:00:00+00:00'));
    return {...page([item]),cursor:['2026-03-14T12:00:00+00:00',user]};
  });
  assert.equal(end.total.frames,1001);
  assert.equal(end.reconciled,true);
  assert.equal((await run(args,fail)).inventory_local_id_matches.pending.assets,1);
});
test('small pages resume at the same scope without truncating the report', async t => {
  const dir = mkdtempSync(join(tmpdir(),'small-library-test-'));
  t.after(() => rmSync(dir,{recursive:true,force:true}));
  const args = ['--user',user,'--checkpoint',join(dir,'private.json')];
  let calls = 0;
  const partial = await run([...args,'--small'],sql => {
    if (++calls === 1) return {...start,expected:201};
    assert.match(sql,/LIMIT 200\b/);
    return page(Array(200).fill(item));
  });
  assert.equal(partial.exhausted,false);
  const end = await run(args,sql => {
    assert.match(sql,/LIMIT 1000\b/);
    return {...page([item]),cursor:['2026-03-14T12:00:00+00:00',user]};
  });
  assert.equal(end.total.frames,201);
  assert.equal(end.reconciled,true);
});

test('backlog counts shared frames once and only credits scoped approved rows', async t => {
  const dir = mkdtempSync(join(tmpdir(),'library-backlog-'));
  t.after(() => rmSync(dir,{recursive:true,force:true}));
  const args = ['--user',user,'--checkpoint',join(dir,'private.json')];
  let calls = 0;
  const r = await run([...args,'--backlog','--small'],sql => {
    if (++calls === 1) return {...start,expected:3};
    assert.match(sql,/image_stage_gaps\(ARRAY/);
    assert.match(sql,/LIMIT 50\b/);
    assert.match(sql,/state='on_vehicle' AND filed AND url AND NOT retired/);
    return {...page([item,item,{...item,state:'held'}]),
      outstanding:[['classifier','deep_reading'],['deep_reading']]};
  });
  assert.deepEqual(r.backlog,{approved_frames:2,frames_with_work:2,
    stages:{classifier:1,deep_reading:2}});
  const fail = () => { throw Error('unexpected query'); };
  await assert.rejects(run([...args,'--status'],fail),/scope/);
  assert.deepEqual((await run([...args,'--backlog','--status'],fail)).backlog,r.backlog);
  assert.doesNotMatch(pageQuery(user,null,state()),/image_stage_gaps/);
});

test('missing stage results cannot turn into a zero backlog', () => {
  const scoped = () => ({...state(),backlog:{approved_frames:0,frames_with_work:0,stages:{}}});
  for (const outstanding of [null,undefined,[[]],[['constructor']],[['one','one']],[['one'],['two']]]) {
    assert.throws(() => measure(scoped(),{...page([item]),outstanding}));
  }
  const empty = scoped();
  measure(empty,{...page([{...item,state:'held'}]),outstanding:[]});
  assert.equal(report(empty).backlog.approved_frames,0);
  assert.equal(report(empty).backlog.frames_with_work,0);
});

const key = n => '10000000-0000-4000-b000-' + String(n).padStart(12,'0');
const claim = n => ({vehicle:key(n),image:key(10+n),parent:key(20+n),child:key(30+n),witness:key(40+n),
  parent_witness:key(50+n),successor_hash:'a'.repeat(64),no_url_or_stamp:true,hold:null});
const span = (n, children=[key(30+n)]) => ({vehicle:key(n),images:[key(10+n)],candidate_rows:children.length,
  fingerprint:createHash('sha256').update([...children].sort().join(',')).digest('hex')});

async function legacyFixture(t, size) {
  const dir = mkdtempSync(join(tmpdir(),'library-legacy-test-'));
  t.after(() => rmSync(dir,{recursive:true,force:true}));
  const checkpoint = join(dir,'checkpoint'), manifest = join(dir,'private.json');
  const args = ['--user',user,'--checkpoint',checkpoint];
  let calls = 0;
  await run(args,() => ++calls === 1 ? {...start,expected:size}
    : page(Array(size).fill({...item,derived:0,legacy:2,subjects:0})));
  const discovery = {checked_at:start.cutoff,owned:size,vehicles:size,properties:3,guards:2,notifies:false,
    writer:'834c1203211d4733d2e8b084c696235a',scopes:Array.from({length:size},(_,i)=>span(i))};
  const detail = {sampled:size,classified:size,distinct_frames:size,claims:Array.from({length:size},(_,i)=>claim(i))};
  const plan = (first=discovery, rows=detail, last=first) => {
    const queue = [first,rows,last];
    return legacySources([...args,'--manifest',manifest],sql => {
      assert.ok(sql.includes(start.cutoff) && sql.includes(user));
      assert.doesNotMatch(sql.replace(/--.*/g,''),/:(owner|cutoff|since|props|frames)\b|\b(INSERT|UPDATE|DELETE|CALL)\b/i);
      return queue.shift();
    });
  };
  return {args,checkpoint,manifest,discovery,detail,plan};
}

test('legacy preflight requires exact whole-vehicle set equality and exports only passing evidence IDs', async t => {
  const {checkpoint,manifest,discovery,detail,plan} = await legacyFixture(t,5);
  const bytes = readFileSync(checkpoint);
  discovery.scopes = [span(0,[key(30),key(80)]),span(1,[key(31),key(90)]),span(2,[key(91)]),
    {...span(3),candidate_rows:501,fingerprint:null},span(4)];
  detail.claims.push({...claim(0),child:key(80),witness:key(81)});
  detail.claims[0].private_text = 'hidden';
  detail.claims[4].hold = 'prior';
  const r = await plan();
  assert.equal(r.passing_frames,1);
  assert.equal(r.passing_claims,2);
  assert.equal(r.passing_frames_without_url_or_stamp,1);
  assert.equal(r.frames_with_row_holds,1);
  assert.equal(r.held_frames,4);
  assert.deepEqual(r.scope_holds,{other_candidates:2,over_limit:1,claim_hold:1});
  assert.deepEqual(r.row_holds,{prior:1});
  assert.doesNotMatch(JSON.stringify(r),/[a-f0-9-]{36}/);
  assert.equal(statSync(manifest).mode & 0o777,0o600);
  const out = readFileSync(manifest,'utf8');
  assert.equal(JSON.parse(out).passing[0].claims[0].child,key(30));
  for (const secret of ['hidden',user,key(90),key(31),key(34)]) assert.ok(!out.includes(secret));
  await assert.rejects(plan(),/new absolute path/);
  assert.deepEqual(readFileSync(checkpoint),bytes);
});

test('legacy preflight fails closed on drift, missing guards, malformed evidence and unknown options', async t => {
  const {args,manifest,discovery,detail,plan} = await legacyFixture(t,1);
  const row = detail.claims[0];
  const fail = () => { throw Error('unexpected query'); };
  await assert.rejects(legacySources([...args,'--apply'],fail),/Unknown option/);
  await assert.rejects(legacySources([...args,'--backlog'],fail),/scope/);
  for (const change of [{writer:null},{guards:1},{notifies:true},{properties:2},{owned:50001},{vehicles:501},
    {scopes:[{...span(0),images:["'"]}]}]) await assert.rejects(plan({...discovery,...change}));
  for (const change of [{distinct_frames:0},{claims:[row,row]},{claims:[{...row,parent_witness:null}]},
    {claims:[{...row,vehicle:key(4)}]},{claims:[{...row,hold:key(8)}]}]) {
    await assert.rejects(plan(discovery,{...detail,...change}),/ledger|evidence/);
  }
  await assert.rejects(plan(discovery,detail,{...discovery,scopes:[span(0,[key(90)])]}),/changed/);
  const shifted = await plan(discovery,{...detail,claims:[]});
  assert.equal(shifted.baseline_counts_match,false);
  assert.equal(shifted.passing_vehicles,0);
  assert.equal(existsSync(manifest),false);
});
