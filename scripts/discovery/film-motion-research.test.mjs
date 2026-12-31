import test from 'node:test';
import assert from 'node:assert/strict';
import {eventSQL, research} from './film-motion-research.mjs';

const event = '00000000-0000-4000-8000-000000000001';
const row = {event_id:event,snapshot_id:'snap',binding:'matched',
  requests:[{comment_id:'question',status:'open'}]};
const markup = items => JSON.stringify(items).replaceAll('&','&amp;').replaceAll('"','&quot;');
const item = {identifier:123,provider:'mediaos',title:'Roof & vents',url:'private',oembedHtml:'untrusted'};

test('one typed event and no interpolated free text',()=>{
  assert.throws(()=>eventSQL(event + "'"));
  assert.match(eventSQL(event),new RegExp("e.id = '" + event + "'::uuid"));
  assert.ok(!eventSQL(event).includes(':event_id'));
});

test('inline and offloaded snapshots agree and a clip does not close a question',async()=>{
  const gallery = markup([item]);
  const inline = await research({...row,gallery});
  const stored = await research({...row,html_storage_path:'retained'},async()=>'<div data-video-gallery-items="'+gallery+'">');
  assert.deepEqual(inline,stored);
  assert.deepEqual(inline.clips,[{identifier:'123',ordinal:0,provider:'mediaos',title:'Roof & vents',review:'unverified'}]);
  assert.equal(stored.requests[0].status,'open');
  assert.equal(stored.snapshot_id,'snap');
  assert.doesNotMatch(JSON.stringify(stored),/private|untrusted|retained/);
});

test('conflicts never fetch and gaps remain distinct',async()=>{
  for (const [source,status] of [
    [{snapshot_id:null},'no_retained_body'],[{},'no_gallery_field'],
    [{gallery:'[]'},'empty_gallery'],[{gallery:'['},'invalid_gallery'],
    [{gallery:markup([{...item,provider:'other'}])},'unsupported_entries'],
    [{over_budget:true},'body_budget'],[{html_storage_path:'../other'},'locator_mismatch'],
  ]) assert.equal((await research({...row,...source})).gallery_status,status);
  let fetched=false;
  const conflict=await research({...row,binding:'identity_conflict',html_storage_path:'other'},()=>{fetched=true;});
  assert.equal(conflict.gallery_status,'identity_conflict');
  assert.equal(fetched,false);
  assert.equal((await research({...row,html_storage_path:'gone'},async()=>{throw Error('offline')})).gallery_status,'storage_unavailable');
});

test('missing vehicle attestation stays unconfirmed even with useful media',async()=>{
  const review = await research({...row,binding:'unconfirmed',gallery:markup([{},item])});
  assert.equal(review.binding,'unconfirmed');
  assert.equal(review.gallery_status,'unsupported_entries');
  assert.equal(review.clips[0].ordinal,1);
});
