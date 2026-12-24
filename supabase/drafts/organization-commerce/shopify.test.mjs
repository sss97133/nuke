import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac} from 'node:crypto';
import {verifyInventoryWebhook as verify, inventoryRequest, inventoryResult} from './shopify.mjs';
const connectionId = '50000000-0000-4000-8000-000000000001';
const deliveryId = '70000000-0000-4000-8000-000000000001';
const shopDomain = 'sample.myshopify.com';
const secret = 'fixture-only';
const source = '{"inventory_item_id":271878346596884015,"location_id":24826418,"available":10,"updated_at":"2021-12-31T19:00:00-05:00"}';
function fixture(text = source) {
  const rawBody = Buffer.from(text);
  const headers = {
    'x-shopify-Hmac-Sha256':createHmac('sha256',secret).update(rawBody).digest('base64'),
    'X-Shopify-Webhook-Id':deliveryId,
    'X-Shopify-Topic':'inventory_levels/update',
    'X-Shopify-Shop-Domain':shopDomain,
  };
  return {connectionId,shopDomain,secret,headers,rawBody};
}
test('verified sample retains exact wire digits, offset and repeat delivery ID', () => {
  const f = fixture();
  const expected = {
    p_connection_id:connectionId, p_delivery_id:deliveryId, p_available:10,
    p_inventory_item_id:'271878346596884015',p_location_id:'24826418',
    p_observed_at:'2021-12-31T19:00:00-05:00',
  };
  assert.deepEqual(verify(f),expected);
  assert.deepEqual(verify({...f,headers:new Headers(f.headers)}),expected);
  assert.equal(verify(fixture(source.replace('24826418','9223372036854775807'))).p_location_id,'9223372036854775807');
});
test('rejects incorrect signature, changed bytes and unconfigured route', () => {
  const f=fixture();
  assert.throws(()=>verify({...f,rawBody:Buffer.from(source+' ')}),/signature/);
  assert.throws(()=>verify({...f,secret:'other-fixture'}),/signature/);
  assert.throws(()=>verify({...f,rawBody:source}),/raw bytes/);
  assert.throws(()=>verify({...f,shopDomain:'other.myshopify.com'}),/shop/);
  assert.throws(()=>verify({...f,connectionId:'missing'}),/UUID/);
  for (const [k,v] of Object.entries({
    'x-shopify-Hmac-Sha256':'malformed', 'X-Shopify-Webhook-Id':'',
    'X-Shopify-Topic':'inventory_levels/connect', 'x-shopify-topic':'inventory_levels/update'
  })) assert.throws(()=>verify({...f,headers:{...f.headers,[k]:v}}));
});
test('rejects malformed or untracked data instead of resetting stock', () => {
  for (const bad of ['null','1.2','1.000000000000000000001','false','1000000001','"10"']) {
    assert.throws(()=>verify(fixture(source.replace('":10','":'+bad))),/quantity/);
  }
  for(const id of ['9223372036854775808','-1','1e2','0','null','"024"','{}']) {
    assert.throws(()=>verify(fixture(source.replace('24826418',id))),/ID/);
  }
  assert.throws(()=>verify(fixture(source.replace('12-31','02-31'))),/updated_at/);
  assert.throws(()=>verify(fixture(source.replace('19:00:00-05:00','19:00:00'))),/updated_at/);
  assert.equal(verify(fixture(source.replace('":10','":0'))).p_available,0);
  assert.equal(verify(fixture(source.replace('":10','":-3'))).p_available,-3);
});
const params={operationId:'a0000000-0000-4000-8000-000000000001',inventoryItemId:'271878346596884015',locationId:8001,expected:7,quantity:4};
const request = inventoryRequest(params);
test('single-location correction retains operation ID and explicit previous stock on retry', () => {
  assert.deepEqual(inventoryRequest({...params}),request);
  assert.equal(request.variables.key,params.operationId);
  assert.match(request.query,/@idempotent\(key: \$key\)/);
  assert.deepEqual(request.variables.input.quantities,[{
    inventoryItemId:'gid://shopify/InventoryItem/271878346596884015',
    locationId:'gid://shopify/Location/8001',changeFromQuantity:7,quantity:4
  }]);
  assert.equal(inventoryRequest({...params,expected:0}).variables.input.quantities[0].changeFromQuantity,0);
  for(const bad of [{expected:null},{quantity:1.5},{locationId:Number.MAX_SAFE_INTEGER+1},{operationId:''}]) {
    assert.throws(()=>inventoryRequest({...params,...bad}));
  }
});
function response(group,userErrors=[]) {
  return {data:{inventorySetQuantities:{inventoryAdjustmentGroup:group,userErrors}}};
}
const change={name:'available',quantityAfterChange:4,
  item:{id:'gid://shopify/InventoryItem/271878346596884015'},location:{id:'gid://shopify/Location/8001'}};
const group={referenceDocumentUri:request.variables.input.referenceDocumentUri,changes:[change]};
test('accepts a matching receipt and distinguishes stale from rejected', () => {
  assert.deepEqual(inventoryResult(request,200,response(group)),{state:'applied',operationId:params.operationId,quantity:4});
  for(const [code,state] of [['CHANGE_FROM_QUANTITY_STALE','stale'],['COMPARE_QUANTITY_STALE','stale'],
    ['IDEMPOTENCY_KEY_PARAMETER_MISMATCH','rejected'],['INVALID_LOCATION','rejected']]) {
    assert.deepEqual(inventoryResult(request,200,response(null,[{code}])),{state,codes:[code]});
  }
});
test('timeout, partial response, conflicting side effects or mismatched receipt stay unconfirmed', () => {
  for(const [status,body] of [
    [0,null],[429,response(group)],[502,response(group)],[200,null],[200,{data:{}}],
    [200,{...response(group),errors:[{message:'incomplete'}]}],
    [200,response(null,[{code:'IDEMPOTENCY_CONCURRENT_REQUEST'}])],
    [200,response(group,[{code:'INVALID'}])],[200,response(null)],
    [200,response({...group,referenceDocumentUri:'nuke://inventory/operation/unrelated'})],
    [200,response({...group,changes:[change,change]})],
    ...[{item:null},{location:{id:'elsewhere'}},{quantityAfterChange:7},{name:'on_hand'}]
      .map(extra=>[200,response({...group,changes:[{...change,...extra}]})]),
  ]) assert.equal(inventoryResult(request,status,body).state,'ambiguous');
});

test('connector accepts a signed count and keeps a delivery timeout unconfirmed', async () => {
  const {inventorySync}=await import('./shopify.mjs');
  const f=fixture(),calls=[];
  let queued=true;
  const sync=inventorySync({...f, rpc:async (name,args)=>{
    calls.push({name,args});
    if(name==='claim_shopify_operation'&&queued){
      queued=false;
      return {operationId:deliveryId,attempt:1,inventoryItemId:'271878346596884015',locationId:'24826418',quantity:8,expected:10};
    }
    return null;
  },admin:async ()=>{throw Error('test delivery timeout')}});
  assert.throws(()=>sync.receive(Buffer.from('{}'),f.headers),/signature/);
  assert.equal(calls.length,0);
  await sync.receive(f.rawBody,f.headers);
  assert.deepEqual(calls[0],{name:'apply_shopify_level',args:verify(f)});
  assert.equal((await sync.sendNext()).state,'ambiguous');
  assert.deepEqual(calls[2],{name:'finish_shopify_operation',args:{p_operation_id:deliveryId,p_attempt:1,p_result:'ambiguous'}});
  assert.equal(await sync.sendNext(),null);
});

test('invalid job is closed before sending', async () => {
  const {inventorySync}=await import('./shopify.mjs');
  const f=fixture(),calls=[];
  let sent=false;
  const sync=inventorySync({...f, rpc:async (name,args)=>{
    calls.push({name,args});
    if(name==='claim_shopify_operation') return {...params,attempt:1,quantity:1_000_000_001};
  },admin:async ()=>{sent=true}});
  assert.equal((await sync.sendNext()).state,'rejected');
  assert.equal(sent,false);
  assert.equal(calls[1].name,'finish_shopify_operation');
  assert.equal(calls[1].args.p_result,'rejected');
});

test('Admin pages keep exact IDs, distinguish zero from missing, and fail closed on partial responses', async () => {
  const {inventorySync}=await import('./shopify.mjs');
  const f=fixture(),calls=[];
  const id=(kind,id)=>'gid://shopify/'+kind+'/'+id;
  const level={location:{id:id('Location','8001')},updatedAt:'2026-01-21T17:00:00Z',quantities:[{name:'available',quantity:0}]};
  const item={id:id('InventoryItem','271878346596884015'),tracked:true,inventoryLevel:level};
  const variant={id:id('ProductVariant','501'),displayName:'Pack',sku:'P1',product:{id:id('Product','301')},inventoryItem:item};
  const productVariants={pageInfo:{hasNextPage:true,endCursor:'next'},nodes:[
    variant,{...variant,inventoryItem:{...item,tracked:false}},{...variant,inventoryItem:{...item,inventoryLevel:null}}
  ]};
  const pending=[];
  const sync=inventorySync({...f,admin:async (params)=>{calls.push(params);return {status:200,body:pending.shift()}},
    rpc:async (name,args)=>({name,args})});
  pending.push({data:{productVariants}});
  const page=await sync.catalogPage('8001');
  assert.equal(page.next,'next');
  assert.deepEqual(page.items.map(row=>[row.status,row.available]),[['tracked',0],['untracked',undefined],['no_level',undefined]]);
  assert.deepEqual(page.items[0].provenance,{connection_id:f.connectionId,shopify_product_id:'301',
    shopify_variant_id:'501',inventory_item_id:'271878346596884015'});
  pending.push({data:{productVariants:{pageInfo:{hasNextPage:false},nodes:[]}}});
  assert.deepEqual(await sync.catalogPage('8001',page.next),{items:[],next:null});
  assert.equal(calls[1].variables.after,'next');
  pending.push({data:{productVariants},errors:[{message:'partial'}]});
  await assert.rejects(sync.catalogPage('8001'),/Admin read/);
  const position={variantId:'501',locationId:'8001',inventoryItemId:'271878346596884015'};
  pending.push({data:{productVariant:variant}},{data:{productVariant:variant}});
  await assert.rejects(sync.refresh({...position,variantId:'502'}),/mapping/);
  const {name,args}=await sync.refresh(position);
  assert.equal(name,'apply_shopify_level');
  assert.equal(args.p_available,0);
  assert.equal(args.p_variant_id,'501');
  assert.equal(args.p_observed_at,level.updatedAt);
  assert.ok(Number.isFinite(Date.parse(args.p_snapshot_started_at)));
});
