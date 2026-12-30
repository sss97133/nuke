// Actual extractor handler, parsers, identity guard and SDK request construction;
// downstream writer adapters are recorded boundaries, never production calls.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { webcrypto } from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript'),{createClient}=require('@supabase/supabase-js');
const locatorId='00000000-0000-4000-8000-000000000001',ownerId='00000000-0000-4000-8000-000000000002';
const vin='1HGCM82633A004352',url='https://bringatrailer.com/listing/2003-honda-accord-fixture';
// A small PostgREST over in-memory vehicle rows: the filters this extractor uses, the merged/deleted rows left in unless a
// filter drops them, and enforce_vin_uniqueness's own refusal (a deleted holder counts, a merged one does not).
function vehicleTable(rows,u,method,body){
 const cell=(r,k)=>r[k]??null;
 const holds=(r,k,cond)=>{
  if(cond.startsWith('not.'))return !holds(r,k,cond.slice(4));
  const [,op,v]=cond.match(/^(\w+)\.(.*)$/s),x=cell(r,k);
  if(op==='is')return v==='null'?x===null:x===(v==='true');
  if(op==='eq')return x!==null&&String(x)===v;
  if(op==='neq')return x!==null&&String(x)!==v;
  if(op==='in')return x!==null&&v.slice(1,-1).split(',').map(i=>i.replace(/^"|"$/g,'')).includes(String(x));
  if(op==='ilike'||op==='like')return x!==null&&new RegExp('^'+v.replace(/[.*+?^${}()|[\]\\]/g,'\\$&').replace(/%|\\\*/g,'.*')+'$','i').test(String(x));
  assert.fail(`unmodelled vehicles filter ${k}=${cond}`);
 };
 const either=(r,v)=>v.slice(1,-1).split(/,(?![^(]*\))/).some(c=>{const i=c.indexOf('.');return holds(r,c.slice(0,i),c.slice(i+1));});
 const skip=new Set(['select','order','limit','offset','columns','on_conflict']);
 const hit=()=>{let out=rows.filter(r=>[...u.searchParams].every(([k,v])=>skip.has(k)||(k==='or'?either(r,v):holds(r,k,v))));
  const n=u.searchParams.get('limit');return n?out.slice(0,Number(n)):out;};
 const held=(v,self)=>v&&rows.find(r=>r.id!==self&&r.status!=='merged'&&r.vin===v);
 const refuse=(v,o)=>Response.json({code:'23505',message:`VIN or chassis identifier ${v} already exists on vehicle ${o.id}`,details:null,hint:null},{status:409});
 if(method==='GET'||method==='HEAD')return Response.json(hit());
 if(method==='PATCH'){const found=hit();
  for(const r of found){const o=held(body.vin,r.id);if(o)return refuse(body.vin,o);Object.assign(r,body);}
  return Response.json(found);}
 const row=Array.isArray(body)?body[0]:body,o=held(row.vin);if(o)return refuse(row.vin,o);
 const made={id:`00000000-0000-4000-8000-0000000000${20+rows.length}`,...row};rows.push(made);return Response.json([made],{status:201});
}
async function exercise(conflict=false,provided=true,liveStream=false,rows=null,terminals={},chassis=vin){
 const events=[],modules=new Map();let handler;
 const locator={id:locatorId,vin:conflict?'1HGCM82643A004352':null,listing_url:url,status:'active',
  origin_metadata:{source:'bat_auctions_page',platform:'bringatrailer',external_id:'123456'}};
 const owner={id:ownerId,vin,year:2003,make:'Honda',model:'Accord',listing_url:'https://bringatrailer.com/listing/prior-lot',
  discovery_url:'https://bringatrailer.com/listing/prior-lot',platform_source:'bringatrailer',status:'active'};
 const html=`<title>2003 Honda Accord</title><div class="essentials"><strong>Listing Details</strong><ul><li>Chassis: ${chassis}</li></ul></div>
 <div class="post-excerpt">${'This vehicle has documented source history and a manual transmission. '.repeat(20)}</div>
 <script>var data={"comments":[{"id":12345,"post":123456,"type":"bat-bid","bidAmount":15000,"timestamp":1700000000,"authorName":"fixture"}]};</script>`;
 const network=async(raw,init={})=>{
  const u=new URL(raw),method=init.method??'GET',body=init.body?JSON.parse(init.body):null;
  assert.equal(u.origin,'https://fixture.invalid','no publisher or paid calls');
  const table=u.pathname.split('/').at(-1);
  events.push({table,method,body,params:Object.fromEntries(u.searchParams)});
  const object=new Headers(init.headers).get('accept')?.includes('vnd.pgrst.object');
  if(rows&&table==='vehicle_merge_terminal')return Response.json(terminals[body.p_vehicle_id]??null);
  if(rows&&table==='find_vehicle_by_vin')return Response.json(rows.filter(r=>r.vin===body.p_vin&&!r.deleted_at).sort((a,b)=>(a.status==='merged')-(b.status==='merged'))[0]?.id??null);
  if(rows&&table==='vehicles'){
   const res=vehicleTable(rows,u,method,body);
   if(!object||!res.ok)return res;
   const found=await res.json();
   return found.length===1?Response.json(found[0]):Response.json({code:'PGRST116',message:'not one row',details:`The result contains ${found.length} rows`,hint:null},{status:406});
  }
  if(table==='board_record_pair_ready')return terminals.ready==='absent'?Response.json({code:'PGRST202',message:'Could not find the function',details:null,hint:null},{status:404})
   :terminals.ready==='offline'?Response.json({code:'57014',message:'canceling statement'},{status:500}):Response.json(terminals.ready??true);
  if(table==='ingest-observation')return Response.json({success:true,recorded:1});
  if(method!=='GET'&&method!=='HEAD') return Response.json([{id:'00000000-0000-4000-8000-000000000003'}]);
  if(table==='listing_page_snapshots')return Response.json([{id:'00000000-0000-4000-8000-000000000004',html,http_status:200,
   fetched_at:'2026-11-09T00:00:00Z',metadata:{},success:true}]);
  if(table==='live_auction_sources')return Response.json({id:'00000000-0000-4000-8000-000000000005'});
  if(table==='external_identities')return Response.json([{id:'00000000-0000-4000-8000-000000000006',handle:'fixture'}]);
  if(table==='monitored_auctions'&&liveStream==='error')return Response.json({message:'ownership unavailable'},{status:503});
  if(table==='monitored_auctions'&&liveStream==='overflow')return Response.json([{}, {}, {}]);
  if(table==='monitored_auctions'&&liveStream){
   const owners=u.searchParams.get('vehicle_id')??'';
   if(owners&&!owners.includes(locatorId))return Response.json([]);
   return Response.json([{id:'00000000-0000-4000-8000-000000000007',vehicle_id:locatorId,external_auction_url:url,
    auction_end_time:new Date(Date.now()+86400000).toISOString(),is_live:true,
    stream_state:{sessions:liveStream==='newer_frame'?{}:{fixture:{connected:true,at:new Date().toISOString()}},last_frame_received_at:new Date().toISOString()}}]);
  }
  if(table==='vehicles'){
   const selected=u.searchParams.get('id');
   return Response.json(selected===`eq.${locatorId}`?[locator]:selected===`eq.${ownerId}`?[owner]:u.searchParams.has('vin')?[owner]:u.searchParams.has('listing_url')?[locator]:[]);
  }
  return Response.json([]);
 };
 const writer=(name,id)=>{events.push({writer:name,vehicleId:id});};
 const stubs={
  '../_shared/writeGuard.ts':{requireWriteAuth:async()=>null,requireAdminOrService:async()=>null},
  '../_shared/supabaseKeys.ts':{projectSecretKey:()=> 'fixture-secret'},
  '../_shared/batUpsertWithProvenance.ts':{batchUpsertWithProvenance:async(_db,id)=>{writer('provenance',id);return {stats:{}};},quarantineRecord:async()=>assert.fail('unexpected quarantine')},
  '../_shared/observationWriter.ts':{writeObservation:async(_db,p)=>{writer('observation',p.vehicleId);events.at(-1).input=p;},
   writeFieldEvidence:async(_db,id,source,fields)=>{if(terminals.evidence==='offline')throw Error('field_evidence upsert failed: offline');writer('evidence',id);Object.assign(events.at(-1),{source,fields});return [];}},
  './descriptionObservation.ts':{recordListingDescription:async(_db,p)=>{writer('description',p.vehicleId);return {status:'recorded'};}},
  '../_shared/landIdentifierClaims.ts':{landIdentifierClaims:async(_db,p)=>writer('identifiers',p.vehicleId)},
 };
 function load(file){
  if(modules.has(file.href))return modules.get(file.href).exports;
  const module={exports:{}};modules.set(file.href,module);
  const code=ts.transpileModule(readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
  runInNewContext(code,{exports:module.exports,module,Date,performance,URL,Request,Response,Headers,TextEncoder,TextDecoder,Uint8Array,
   crypto:webcrypto,fetch:network,setTimeout,clearTimeout,AbortSignal,atob,btoa,console:{log(){},warn(){},error(){}},
   Deno:{env:{get:key=>key==='SUPABASE_URL'?'https://fixture.invalid':undefined},serve:fn=>{handler=fn;}},
   require:name=>{
    if(stubs[name])return stubs[name];
    if(name.startsWith('https://esm.sh/@supabase/supabase-js'))return {createClient:(base,key,config={})=>createClient(base,key,{...config,global:{...config.global,fetch:network},auth:{persistSession:false}})};
    if(name.startsWith('node:'))return require(name);
    assert.ok(name.startsWith('.'),`unexpected dependency ${name}`);
    return load(new URL(name,file));
   }});
  return module.exports;
 }
 load(new URL('../supabase/functions/extract-bat-core/index.ts',import.meta.url));
 const response=await handler(new Request('https://fixture.invalid/extract',{method:'POST',body:JSON.stringify({url,...(provided?{vehicle_id:locatorId}:{})})}));
 return {status:response.status,body:await response.json(),events,owner};
}
for(const provided of [true,false])test(`actual ${provided?'provided':'URL-resolved'} locator extraction routes downstream identity to the exact VIN owner`,async()=>{
 const r=await exercise(false,provided);assert.equal(r.status,200,JSON.stringify(r.body));
 assert.equal(r.body.vehicle_resolution.canonical_vehicle_id,ownerId);
 for(const name of ['description','observation','provenance'])assert.ok(r.events.some(e=>e.writer===name&&e.vehicleId===ownerId),name);
 const writes=r.events.filter(e=>e.method&&e.method!=='GET'&&e.method!=='HEAD');
 for(const table of ['auction_events','vehicle_events','auction_comments'])assert.ok(writes.some(e=>e.table===table),table+' '+JSON.stringify(r.body));
 for(const e of writes)for(const p of Array.isArray(e.body)?e.body:[e.body])if(p?.vehicle_id)assert.equal(p.vehicle_id,ownerId,e.table);
 const scalar=writes.find(e=>e.table==='vehicles'&&e.method==='PATCH');
 assert.equal(scalar.params.id,`eq.${ownerId}`);assert.equal(scalar.body.listing_url,r.owner.listing_url);
 assert.ok(r.events.findIndex(e=>e.table==='vehicles'&&e.params?.vin) < r.events.findIndex(e=>e.writer||e.method==='PATCH'));
});
for(const provided of [true,false])test(`the ${provided?'provided':'URL-resolved'} board record of a relisted lot keeps the VIN its page states, before the car is written`,async()=>{
 const r=await exercise(false,provided),filed=r.events.filter(e=>e.writer==='evidence');
 assert.equal(r.body.vehicle_resolution.inventory_locator_filed,true);
 assert.equal(filed.length,1);assert.equal(filed[0].vehicleId,locatorId);assert.deepEqual({...filed[0].fields},{vin});
 assert.equal(filed[0].source.platform,'bat');assert.equal(filed[0].source.url,url);
 assert.equal(r.events.findIndex(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')),r.events.indexOf(filed[0]));
 assert.equal(r.events.find(e=>e.table==='vehicles'&&e.method==='PATCH').body.bat_auction_url,url);
});
test('a board record that could not be filed fails the read before the car is written, so the next read files it',async()=>{
 const r=await exercise(false,false,false,null,{evidence:'offline'});assert.equal(r.status,500);assert.match(r.body.error,/field_evidence/);
 assert.equal(r.events.filter(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')).length,0);
});
for(const ready of ['absent',false])test(`without the fold's wait and the header change (${ready}) the lot is read as before and nothing is filed`,async()=>{
 const r=await exercise(false,false,false,null,{ready});assert.equal(r.status,200,JSON.stringify(r.body));
 assert.equal(r.events.filter(e=>e.writer==='evidence').length,0);assert.equal(r.body.vehicle_resolution.inventory_locator_filed,false);
 assert.equal(r.events.find(e=>e.table==='vehicles'&&e.method==='PATCH').body.bat_auction_url,url);
});
test('an unanswered readiness check fails the read before the car is written',async()=>{
 const r=await exercise(false,false,false,null,{ready:'offline'});assert.equal(r.status,500);assert.match(r.body.error,/board_record_pair_ready/);
 assert.equal(r.events.filter(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')).length,0);
});
test('a lot whose own record has the VIN files nothing',async()=>{
 const r=await exercise(false,true,false,[{id:locatorId,vin,year:2003,make:'Honda',model:'Accord',listing_url:url,discovery_url:url,status:'active'}]);
 assert.equal(r.status,200,JSON.stringify(r.body));assert.equal(r.events.filter(e=>e.writer==='evidence').length,0);
});
test('actual conflicting provided identity refuses before any testimony or scalar write',async()=>{
 const r=await exercise(true);assert.equal(r.status,500);assert.match(r.body.error,/contradicts/);
 assert.equal(r.events.filter(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')).length,0);
});
for(const stream of [true,'newer_frame'])test(`redirected locator stream (${stream}) retains auction authority while description uses canonical vehicle`,async()=>{
 const r=await exercise(false,true,stream);assert.equal(r.status,200,JSON.stringify(r.body));
 assert.ok(r.events.some(e=>e.writer==='description'&&e.vehicleId===ownerId));
 assert.ok(r.events.some(e=>e.table==='monitored_auctions'&&e.params.vehicle_id?.includes(locatorId)&&e.params.vehicle_id?.includes(ownerId)));
 assert.equal(r.events.filter(e=>['auction_events','vehicle_events'].includes(e.table)&&e.method!=='GET').length,0);
});
test('unknown redirected stream ownership refuses scalar and testimony writes',async()=>{
 const r=await exercise(false,true,'error');assert.equal(r.status,500);assert.match(r.body.error,/ownership unavailable/);
 assert.equal(r.events.filter(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')).length,0);
});
test('monitor lookup overflow refuses rather than dropping a potentially newer stream',async()=>{
 const r=await exercise(false,true,'overflow');assert.equal(r.status,500);assert.match(r.body.error,/ownership ambiguous/);
 assert.ok(r.events.some(e=>e.table==='monitored_auctions'&&e.params.limit==='3'));
 assert.equal(r.events.filter(e=>e.writer||(e.method&&e.method!=='GET'&&e.method!=='HEAD')).length,0);
});

const goneId='00000000-0000-4000-8000-000000000008',gone={status:'inactive',deleted_at:'2026-03-10T00:00:00Z'};
const car={vin,year:2003,make:'Honda',model:'Accord'},lot={listing_url:url,discovery_url:url};
const revisions=r=>r.events.filter(e=>e.table==='record_revision_item').map(e=>[e.body.p_raised_by,e.body.p_vehicle_id,e.body.p_detail.reason]);
const touched=(r,id)=>r.events.filter(e=>e.writer?e.vehicleId===id:e.method!=='GET'&&e.method!=='HEAD'&&!['record_revision_item','vehicle_merge_terminal'].includes(e.table)&&(e.params.id===`eq.${id}`||JSON.stringify(e.body).includes(id)));
test('a VIN only a deleted vehicle has: the lot makes its own car without it, twice, and the pair is filed',async()=>{
 const rows=[{id:goneId,...car,...gone}],before=JSON.stringify(rows[0]);
 const first=await exercise(false,false,false,rows);assert.equal(first.status,200,JSON.stringify(first.body));
 assert.equal(rows.length,2);const made=rows[1];assert.equal(made.vin??null,null);
 const second=await exercise(false,false,false,rows);assert.equal(second.status,200,JSON.stringify(second.body));
 assert.equal(rows.length,2);assert.equal(made.vin??null,null);assert.equal(JSON.stringify(rows[0]),before);
 for(const r of [first,second]){
  assert.deepEqual(revisions(r),[['extract-bat-core',made.id,'vin_held_by_deleted_vehicle']]);assert.deepEqual(touched(r,goneId),[]);
  const seen=r.events.find(e=>e.writer==='observation');assert.equal(seen.vehicleId,made.id);
  assert.equal(seen.input.evidenceOnly.vin,vin);assert.deepEqual([...seen.input.testimonyOnly],['vin']);
 }
});
for(const provided of [true,false])test(`the lot's own vehicle is deleted (${provided?'provided':'found by URL'}): refused, filed, nothing written`,async()=>{
 const r=await exercise(false,provided,false,[{id:locatorId,...car,vin:null,...lot,...gone}]);
 assert.equal(r.status,500);assert.match(r.body.error,/is deleted/);
 assert.deepEqual(revisions(r),[['extract-bat-core',locatorId,'lot_on_deleted_vehicle']]);
 assert.equal(r.events.filter(e=>e.writer||['vehicles','vehicle_events','auction_events','auction_comments'].includes(e.table)&&e.method!=='GET'&&e.method!=='HEAD').length,0);
});
test("a live car with the VIN stands in for the lot's deleted vehicle",async()=>{
 const rows=[{id:locatorId,...car,vin:null,...lot,...gone},{id:ownerId,...car,status:'active'}];
 const r=await exercise(false,true,false,rows);assert.equal(r.status,200,JSON.stringify(r.body));
 assert.equal(rows.length,2);assert.deepEqual(touched(r,locatorId),[]);assert.deepEqual(revisions(r),[]);assert.ok(touched(r,ownerId).length>3);
});
test("a merged vehicle of the lot answers with its keeper",async()=>{
 const rows=[{id:locatorId,...car,...lot,status:'merged',merged_into_vehicle_id:ownerId},{id:ownerId,...car,status:'active'}];
 const r=await exercise(false,true,false,rows,{[locatorId]:ownerId});assert.equal(r.status,200,JSON.stringify(r.body));
 assert.equal(rows.length,2);assert.deepEqual(touched(r,locatorId),[]);assert.ok(touched(r,ownerId).length>3);
});

for(const [why,holder] of [['live',{status:'active'}],['deleted',gone]])test(`a chassis number a ${why} vehicle has is never sent to the lot's own car, on any read, and is kept as evidence`,async()=>{
 const chassis='9F02R482090',rows=[{id:locatorId,...car,vin:null,...lot,status:'active'},{id:ownerId,...car,make:'Shelby',vin:chassis,...holder}];
 for(let read=0;read<2;read++){
  const r=await exercise(false,true,false,rows,{},chassis);assert.equal(r.status,200,JSON.stringify(r.body));
  const fills=r.events.filter(e=>e.table==='vehicles'&&e.method==='PATCH');
  assert.ok(fills.length>0);assert.deepEqual(fills.filter(e=>'vin' in e.body),[]);assert.deepEqual(touched(r,ownerId),[]);
  const seen=r.events.find(e=>e.writer==='observation');assert.equal(seen.vehicleId,locatorId);
  assert.equal(seen.input.evidenceOnly.vin,chassis);assert.deepEqual([...seen.input.testimonyOnly],['vin']);
  assert.deepEqual(revisions(r),why==='deleted'?[['extract-bat-core',locatorId,'vin_held_by_deleted_vehicle']]:[]);
 }
 assert.equal(rows[0].vin,null);
});
test('a chassis number nobody else has still lands on the car',async()=>{
 const rows=[{id:locatorId,...car,vin:null,...lot,status:'active'}];
 const r=await exercise(false,true,false,rows,{},'9F02R482090');assert.equal(r.status,200,JSON.stringify(r.body));assert.equal(rows[0].vin,'9F02R482090');
});
