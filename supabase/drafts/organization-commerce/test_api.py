"""Role and state-transition tests over an actual loopback PostgREST server."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import json
import os
import subprocess
from postgrest_harness import serve

def uid(group,n):
    return f"{group}0000000-0000-4000-8000-{n:012d}"
def sql(query):
    return subprocess.check_output(["psql","-X","-v","ON_ERROR_STOP=1","-Atq","-c",query],text=True).strip()
def ok(message):
    print("PASS",message,flush=True)

shop,other,channel=[uid(2,i) for i in [1,2,3]]
owner,clerk,other_manager,editor,collector,manager=1,2,3,4,5,13
worker="service_role"
def call(who,method,path,data=None,statuses=(200,201,204)):
    user=uid(1,who) if isinstance(who,int) else who
    status,body=http.request(method,path,user=user,data=data,headers={'Prefer':'return=representation'})
    assert status in statuses,(who,method,path,status,str(body)[:460])
    return body
def get(who,path):
    return call(who,'GET',path)
def post(who,path,data):
    return call(who,'POST',path,data)
def rpc(who,name,**kw):
    return post(who,"/rpc/"+name,kw)
def blocked(who,method,path,data=None,codes=(401,403)):
    call(who,method,path,data,codes)
def position(key,**values):
    return dict(dict(organization_id=shop,product_id=uid(3,1),stock_key=key,
        location="Main",form="sealed_pack",basis="shop_stock",quantity=5,reason="Opening count"),**values)
def create(who,key,**values):
    return post(who,"/inventory",position(key,**values))[0]
def item(i):
    return "/inventory?id=eq."+i
def update(who,i,rev,qty):
    return call(who,"PATCH",item(i),dict(revision=rev,quantity=qty,reason="Stocktake"))
def issue(asset,org,purpose='inventory',brief=None):
    return dict(p_asset_id=asset,p_organization_id=org,p_purpose=purpose,p_terms="Only for the specified purpose",
                p_expires_at="2099-12-01T00:00:00Z",p_brief=brief,p_basis="consignment" if purpose=="inventory" else None)

def stock_checks():
    global pack
    pack=create(clerk,'P001')['id']
    assert get(owner,item(pack))[0]['quantity']==5
    assert update(owner,pack,2,4)[0]['revision']==2
    assert get(clerk,item(pack))[0]['quantity']==4
    first=get(manager,'/inventory_events?order=revision')
    assert [(x['before_quantity'],x['quantity'],x['actor_id']) for x in first]==[(None,5,uid(1,clerk)),(5,4,uid(1,owner))]
    ok("Verified clerk opened stock, owner recounted, manager saw both attributed events.")
    assert get(other_manager,'/inventory')==[]
    assert update(other_manager,pack,3,99)==[]
    for person in (other_manager,editor,collector,6,7,8,9,10,11,12):
        assert get(person,'/inventory')==[] and get(person,'/inventory_events')==[]
        blocked(person,'POST','/inventory',position("OTHER"))
    blocked(None,'GET','/inventory')
    blocked(None,'POST','/inventory',position("anon"))
    blocked(clerk,'PATCH',item(pack),{"organization_id":other,"revision":3})
    blocked(clerk,'DELETE',item(pack))
    blocked(owner,'POST','/inventory_events',dict(organization_id=shop,inventory_id=pack,actor_id=uid(1,clerk)))
    assert get(owner,item(pack))[0]['quantity']==4
    ok("Separate org, collector, editor, inactive dates, unverified, agent and anonymous scopes held. No reassignment or history editing.")
    for p in (2,5,6):
        blocked(clerk,'POST','/inventory',position('wrong',product_id=uid(3,p)),(409,))
    blocked(owner,'PATCH',item(pack),{"quantity":42},(409,))
    blocked(owner,'PATCH',item(pack),{"revision":3,"quantity":-1},(400,))
    with ThreadPoolExecutor(2) as pool:
        def race(n):
            return http.request("PATCH",item(pack),user=uid(1,n),data={"revision":3,"quantity":n+2},
                                headers={'Prefer':'return=representation'})[0]
        assert sorted(pool.map(race,[owner,clerk]))==[200,409]
    assert len(get(owner,'/inventory_events'))==3
    assert get(owner,item(pack))[0]['revision']==3
    ok("Two concurrent updates to the same revision produced one change and one HTTP 409. Invalid products and negative counts rejected.")
    sql("update public.organization_contributors set status='inactive' where user_id=fixture.id(1,2)")
    assert get(clerk,'/inventory')==[] and update(clerk,pack,4,7)==[]
    sql("update public.organization_contributors set status='active' where user_id=fixture.id(1,2)")
    assert get(clerk,item(pack))[0]['revision']==3
    ok("Membership revocation took effect with the same signed-in identity.")
    # A company unit and its proprietor's own unit have separate histories.
    corporate=dict(asset_id=uid(4,2),quantity=1,form='slab',product_id=uid(3,3))
    assert create(clerk,'company',**corporate)['basis']=='shop_stock'
    sql("insert into public.assets(id,asset_type,title,organization_id,attributes) "+
        "values(fixture.id(4,8),'memorabilia','Managed asset',fixture.id(2,1),jsonb_build_object('holding_projection',true))")
    blocked(owner,'POST','/inventory',position('managed',**dict(corporate,asset_id=uid(4,8))))
    private=uid(4,1)
    blocked(owner,"POST","/rpc/grant_access",issue(private,shop))
    blocked(11,"POST","/rpc/grant_access",issue(private,shop))
    blocked(collector,'POST','/rpc/grant_access',dict(issue(private,shop),p_basis="personal"))
    blocked(collector,'POST','/rpc/grant_access',dict(issue(private,shop),p_basis=None),(400,))
    grant=rpc(collector,'grant_access',**issue(private,shop))
    assert get(collector,'/rpc/my_releases')[0]['basis']=='consignment'
    candidates=get(clerk,"/rpc/inventory_permissions?p_organization_id="+shop)
    assert len(candidates)==1 and candidates[0]["asset_id"]==private
    assert get(editor,"/rpc/inventory_permissions?p_organization_id="+shop)==[]
    slab=dict(asset_id=private,form="slab",basis="consignment",product_id=uid(3,3),quantity=1,permission_id=grant)
    blocked(owner,"POST","/inventory",position("own",asset_id=private,quantity=1,form="slab",product_id=uid(3,3)))
    blocked(owner,"POST","/inventory",position("personal",**dict(slab,basis="personal")))
    blocked(owner,"POST","/inventory",position("other",**dict(slab,asset_id=uid(4,3))))
    blocked(owner,"POST","/inventory",position("double",**dict(slab,quantity=2)),(400,))
    sid=create(clerk,"S01",**slab)['id']
    blocked(clerk,"POST","/inventory",position("S02",**slab),(409,))
    assert get(collector,item(sid))==[] and get(editor,item(sid))==[]
    assert sql("select owner_id from public.assets where id=fixture.id(4,1)")==uid(1,collector)
    next_grant=rpc(collector,'grant_access',**issue(private,other))
    another=dict(slab,organization_id=other,permission_id=next_grant,product_id=None,product_name='Private unit')
    blocked(other_manager,'POST','/inventory',position("S01",**another),(409,))
    rpc(collector,'revoke_access',p_permission_id=grant)
    assert get(manager,item(sid))==[] and update(clerk,sid,2,0)==[]
    assert get(owner,'/inventory_events?inventory_id=eq.'+sid)==[]
    ok("Only a current holder could release a specific consignment. One serialized unit, no title transfer, revocation blocked further access.")

    other_id=create(other_manager,'S01',**another)['id']
    assert get(manager,item(other_id))==[]
    assert sql(f"select quantity from commerce.inventory where id='{sid}' and archived_at is not null")=='1'
    assert sql(f"select count(*) from commerce.inventory_events where inventory_id='{sid}'")=='1'
    rpc(collector,'revoke_access',p_permission_id=next_grant)
    # A receiving shop can register an empty bin before the handover.
    unit=uid(4,3)
    outgoing=rpc(14,'grant_access',**issue(unit,shop))
    incoming=rpc(14,'grant_access',**issue(unit,other))
    first_id=create(clerk,'S03',**dict(slab,asset_id=unit,permission_id=outgoing))['id']
    ready=create(other_manager,'S03',**dict(another,asset_id=unit,permission_id=incoming,quantity=0))['id']
    blocked(other_manager,'PATCH',item(ready),dict(revision=2,quantity=1),(409,))
    rpc(14,'revoke_access',p_permission_id=outgoing)
    assert update(other_manager,ready,2,1)[0]['quantity']==1
    assert sql(f"select quantity from commerce.inventory where id='{first_id}' and archived_at is not null")=='1'
    assert [r['quantity'] for r in get(other_manager,'/inventory_events?inventory_id=eq.'+ready+'&order=revision')]==[0,1]
    rpc(14,'revoke_access',p_permission_id=incoming)
    ok("A pre-registered zero position accepted the slab after the previous permission ended. Its prior positive count remained historical.")
    proprietor=uid(4,4)
    personal=rpc(owner,'grant_access',**dict(issue(proprietor,shop),p_basis='personal'))
    own=dict(slab,asset_id=proprietor,permission_id=personal,basis='personal')
    blocked(clerk,'POST','/inventory',position('per',**dict(own,basis='consignment')))
    assert create(clerk,'per',**own)['basis']=='personal'
    rpc(owner,'revoke_access',p_permission_id=personal)
    ok("Holder chose the basis. A re-consigned slab moved between authorized shop records without a sale or a synthetic zero count.")

def shopify_checks():
    connection=uid(5,1)
    def binding(i,mode="shopify",location=8001,**overrides):
        return dict(dict(organization_id=shop,connection_id=connection,inventory_id=i,authority=mode,
                         inventory_item_id=9001,variant_id=6001,location_id=location),**overrides)
    bound=binding(pack)
    blocked(clerk,'POST','/shopify_links',bound)
    blocked(manager,'POST','/shopify_links',dict(bound,connection_id=uid(5,2)))
    blocked(manager,'POST','/shopify_links',dict(bound,inventory_item_id=9002),(409,))
    public=create(owner,"catalog",product_id=uid(3,7))['id']
    blocked(manager,'POST','/shopify_links',binding(public),(409,))
    post(manager,'/shopify_links',bound)
    assert get(clerk,'/shopify_links')==[] and get(other_manager,'/shopify_links')==[]
    assert len(get(manager,'/shopify_links'))==1
    assert get(owner,'/shopify_links')[0]['created_by']==uid(1,manager)
    level=json.loads(subprocess.check_output(['node','example.mjs']))
    blocked(owner,'POST','/rpc/apply_shopify_level',level)
    blocked(worker,'POST','/rpc/apply_shopify_level',dict(level,p_connection_id=uid(5,2)))
    blocked(worker,'POST','/rpc/apply_shopify_level',dict(level,p_location_id=8888))
    def deliver(seq,qty,at,location="8001"):
        return rpc(worker,'apply_shopify_level',**dict(level,p_delivery_id=uid(7,seq),
              p_location_id=location,p_available=qty,p_observed_at='2026-12-01T'+at+'Z'))
    got=rpc(worker,"apply_shopify_level",**level)
    assert got==dict(result='applied',revision=4,replayed=False),got
    assert get(owner,item(pack))[0]['quantity']==7
    assert rpc(worker,"apply_shopify_level",**level)==dict(got,replayed=True)
    blocked(worker,'POST','/rpc/apply_shopify_level',dict(level,p_available=8),(409,))
    assert deliver(2,2,'08:59:30')['result']=='superseded'
    assert deliver(3,10,'09:00:00')['result']=='ambiguous'
    assert deliver(4,-2,'09:00:01')['result']=='oversold'
    assert deliver(5,7,'09:00:03')['result']=='unchanged'
    events=get(owner,"/inventory_events?inventory_id=eq."+pack+"&order=revision")
    assert len(events)==4 and events[-1]['source']=='shopify' and events[-1]['actor_id'] is None
    assert datetime.fromisoformat(events[-1]["observed_at"])==datetime.fromisoformat(level["p_observed_at"].replace("Z","+00:00")),events[-1]
    blocked(clerk,"PATCH",item(pack),dict(revision=5,quantity=5),(409,))
    assert get(owner,item(pack))[0]['quantity']==7 and get(owner,'/shopify_operations')==[]
    assert rpc(other_manager,'shopify_state',p_inventory_id=pack)==[]
    assert rpc(clerk,'shopify_state',p_inventory_id=pack)[0]['available']==7
    ok("Verified Shopify payload changed one mapped level. Replay, conflicting ID, unknown locations, stale, equal-clock conflict and oversold events did not alter it.")
    def read_at(seq,location,qty,at,started=None):
        return rpc(worker,'apply_shopify_level',**dict(level,p_delivery_id=uid(7,seq),
          p_location_id=location,p_available=qty,p_observed_at='2026-12-01T'+at+'Z',
          p_snapshot_started_at=started or datetime.now(timezone.utc).isoformat(),p_variant_id='6001'))['result']
    early=datetime.now(timezone.utc).isoformat()
    assert deliver(91,6,'09:00:03')['result']=='ambiguous'
    assert read_at(92,8001,6,'09:00:03',early)=='superseded'
    assert rpc(clerk,'shopify_state',p_inventory_id=pack)[0]['outcome']=='ambiguous'
    assert read_at(93,8001,6,'09:00:03')=='applied'
    assert get(clerk,item(pack))[0]['quantity']==6
    assert deliver(94,7,'09:00:04')['result']=='applied'
    ok("Only an Admin read started after a same-time conflict could resolve the conflicting Shopify-authoritative level.")
    huge=create(manager,'huge',quantity=1000000001)['id']
    blocked(manager,'POST','/shopify_links',binding(huge,'local',8002),(409,))
    exact_id='271878346596884015'
    third=create(manager,'third')['id']
    assert post(manager,'/shopify_links',binding(third,'shopify',exact_id))[0]['location_id']==exact_id
    local=create(manager,'aux',location='Auxiliary')['id']
    post(owner,'/shopify_links',binding(local,"local",8002))
    blocked(owner,"PATCH",item(local),dict(revision=2,quantity=4),(409,))
    assert deliver(6,5,'09:01:00','8002')['result']=='matched'
    blocked(owner,"PATCH",item(local),dict(revision=2,quantity=1000000001),(409,))
    assert update(clerk,local,2,4)[0]['quantity']==4
    def state():
        return rpc(clerk,'shopify_state',p_inventory_id=local)[0]
    assert state()['outcome']=='awaiting_confirmation',state()
    assert deliver(60,5,'09:01:00','8002')['result']=='superseded'
    assert state()['outcome']=='awaiting_confirmation'
    # A provider check during a queued write can confirm the expected
    # quantity, even though the newly requested quantity differs.
    assert read_at(97,8002,5,'09:01:00')=='baseline'
    assert state()['outcome']=='awaiting_confirmation'
    ops=get(owner,"/shopify_operations")
    assert len(ops)==1 and ops[0]['state']=='pending'
    assert get(other_manager,'/shopify_operations')==[]
    blocked(manager,'POST','/rpc/claim_shopify_operation',dict(p_connection_id=connection))
    blocked(owner,'PATCH',item(local),dict(revision=3,quantity=3),(409,))
    sql("update public.concierge_partner_connections set status='revoked' where id=fixture.id(5,1)")
    assert rpc(worker,'claim_shopify_operation',p_connection_id=connection) is None
    blocked(worker,'POST','/rpc/apply_shopify_level',level)
    sql("update public.concierge_partner_connections set status='connected' where id=fixture.id(5,1)")
    def lease(_):
        return rpc(worker,'claim_shopify_operation',p_connection_id=connection)
    sql("update public.concierge_products set is_superseded=true where id=fixture.id(3,1)")
    assert lease(1) is None and state()['outcome']=='blocked'
    blocked(worker,'POST','/rpc/apply_shopify_level',level,(409,))
    sql("update public.concierge_products set is_superseded=false where id=fixture.id(3,1)")
    ok("The same-time duplicate stayed historical. Retiring a mapped product blocked inbound and outbound counts. Large IDs survived API round-trip.")
    with ThreadPoolExecutor(2) as pool:
        jobs=list(pool.map(lease,range(2)))
        assert jobs.count(None)==1,jobs
    job=next(j for j in jobs if j)
    assert job['expected']==5 and job['quantity']==4 and job['attempt']==1
    assert job['operationId']==ops[0]['id'] and job['locationId']=='8002'
    sql("update commerce.shopify_operations set lease_until=now()-interval '1 second'")
    assert deliver(98,5,'09:01:01','8002')['result']=='baseline'
    retry=lease(1)
    assert retry==dict(job,attempt=2)
    ok("A fresh baseline observation preserved the queued adjustment and a retry reused its original expected count and operation ID.")
    receipt=dict(p_operation_id=job['operationId'],p_attempt=1,p_result='applied')
    blocked(worker,'POST','/rpc/finish_shopify_operation',receipt,(409,))
    # No external request. The adapter has to validate an exact matching
    # adjustment receipt before acknowledging a local operation.
    confirmed=json.loads(subprocess.check_output(['node','--input-type=module','-e',"""
      import {inventoryRequest,inventoryResult} from './shopify.mjs';
      const source=JSON.parse(process.argv[1]), request=inventoryRequest(source);
      const {referenceDocumentUri,quantities:[item]}=request.variables.input;
      if(item.changeFromQuantity!==5 || item.quantity!==4 || request.variables.key!==source.operationId)throw Error('wrong operation');
      const group={referenceDocumentUri,changes:[{name:'available',item:{id:item.inventoryItemId},
         location:{id:item.locationId},quantityAfterChange:item.quantity}]};
      console.log(JSON.stringify(inventoryResult(request,200,{data:{inventorySetQuantities:{
           userErrors:[],inventoryAdjustmentGroup:group}}})));
    """,json.dumps(retry)]))
    assert confirmed['operationId']==retry['operationId'] and confirmed['state']=='applied'
    rpc(worker,'finish_shopify_operation',**dict(receipt,p_attempt=2,p_result=confirmed['state']))
    assert get(manager,'/shopify_operations')[0]['state']=='applied'
    assert deliver(7,4,'09:02:00','8002')['result']=='matched'
    assert update(clerk,local,3,2)[0]['quantity']==2
    assert deliver(8,3,'09:02:01','8002')['result']=='disputed'
    assert get(owner,item(local))[0]['quantity']==2
    assert get(owner,item(pack))[0]['quantity']==7
    ok("Local stock produced a scoped 5→4 operation. Revoked connection paused it. Concurrent workers claimed it once, retry reused its key, stale attempt refused, matching receipt confirmed.")
    assert state()['outcome']=='disputed' and lease(1) is None
    resolve='/rpc/reconcile_shopify_level'
    review=dict(p_inventory_id=local,p_revision=3,p_delivery_id=uid(7,8))
    blocked(clerk,'POST',resolve,review)
    blocked(other_manager,'POST',resolve,review)
    blocked(manager,'POST',resolve,dict(review,p_revision=2),(409,))
    blocked(manager,'POST',resolve,dict(review,p_delivery_id=uid(7,7)),(409,))
    assert post(manager,resolve,review)==4 and get(owner,item(local))[0]['quantity']==3
    assert state()['outcome']=='matched' and lease(1) is None
    assert get(manager,'/shopify_operations?revision=eq.3')[0]['state']=='cancelled'
    blocked(manager,'POST',resolve,review,(409,))
    ok("A newer disagreement paused an outgoing change. A manager accepted the precise observed count once without queuing a duplicate.")
    rev=4
    for n,(outcome,qty,reported) in enumerate([('ambiguous',4,4),('stale',5,3),('rejected',2,3)]):
        assert update(clerk,local,rev+1,qty)[0]['revision']==rev+1
        attempt=lease(1)
        assert attempt['quantity']==qty
        args=dict(p_inventory_id=local,p_revision=rev+1,p_delivery_id=uid(7,20+n))
        deliver(20+n,reported,f'09:03:{2*n:02d}','8002')
        blocked(manager,'POST',resolve,args,(409,))
        rpc(worker,'finish_shopify_operation',p_operation_id=attempt['operationId'],p_attempt=1,p_result=outcome)
        assert state()['outcome']=='review'
        blocked(manager,'POST',resolve,args,(409,))
        # No change on the provider. A fresh read can agree with an earlier
        # report at exactly the same provider timestamp, unlike a duplicate.
        snapshot=json.loads(subprocess.check_output(['node','--input-type=module','-e',"""
            import {inventorySync} from './shopify.mjs';
            const [connectionId,quantity,updatedAt]=process.argv.slice(1);
            const id=(kind,number)=>'gid://shopify/'+kind+'/'+number;
            const productVariant={id:id('ProductVariant',6001),product:{id:id('Product',31)},displayName:'Pack',
              inventoryItem:{id:id('InventoryItem',9001),tracked:true,inventoryLevel:{updatedAt,
                location:{id:id('Location',8002)},quantities:[{name:'available',quantity:Number(quantity)}]}}};
            const sync=inventorySync({connectionId,shopDomain:'fixture.myshopify.com',
              admin:async ()=>({status:200,body:{data:{productVariant}}}),rpc:(_,args)=>args});
            console.log(JSON.stringify(await sync.refresh({variantId:'6001',inventoryItemId:'9001',locationId:'8002'})));
        """,connection,str(reported),f'2026-12-01T09:03:{2*n:02d}Z']))
        blocked(worker,'POST','/rpc/apply_shopify_level',dict(snapshot,p_variant_id='6002'),(409,))
        assert rpc(worker,'apply_shopify_level',**snapshot)['result'] in ('matched','disputed')
        assert state()['snapshot_started_at'] is not None
        args['p_delivery_id']=snapshot['p_delivery_id']
        assert post(owner,resolve,args)==rev+2
        assert state()['outcome']=='matched' and get(manager,item(local))[0]['quantity']==reported
        assert get(manager,'/shopify_operations?id=eq.'+attempt['operationId'])[0]['state']==outcome
        assert lease(1) is None
        rev+=2
    assert deliver(95,7,'09:03:04','8002')['result']=='ambiguous'
    assert read_at(96,8002,6,'09:03:04')=='disputed'
    assert post(manager,resolve,dict(p_inventory_id=local,p_revision=rev,p_delivery_id=uid(7,96)))==rev+1
    assert get(manager,item(local))[0]['quantity']==6 and state()['outcome']=='matched'
    assert lease(1) is None
    ok("A fresh Admin read at the same provider timestamp allowed explicit local reconciliation without an outgoing adjustment.")
    assert sql("select count(*) from pg_stat_activity where wait_event_type='Lock'")=='0'
    ok("Timeout, stale and rejected attempts each required a fresh observation. Recounts resumed and the original worker outcomes survived.")

def content_checks():
    asset=uid(4,1)
    args=issue(asset,channel,'caption','An illustration rare pulled aboard a boat.')
    blocked(editor,'POST','/rpc/grant_access',args)
    blocked(collector,'POST','/rpc/grant_access',dict(args,p_terms=" "),(400,))
    grant=rpc(collector,'grant_access',**args)
    permissions=get(editor,'/permissions')
    assert len(permissions)==1,permissions
    assert set(permissions[0])=={'id','organization_id','purpose','basis','brief','terms','granted_at','expires_at'}
    assert permissions[0]['brief']==args['p_brief'] and asset not in json.dumps(permissions)
    for person in (manager,owner,12,11,other_manager):
        assert get(person,'/permissions')==[]
    fields=dict(organization_id=channel,permission_id=grant,revision=1,channel="instagram",caption="Our first pull on deck.")
    blocked(clerk,'POST','/content_versions',fields)
    blocked(12,'POST','/content_versions',fields)
    blocked(editor,'POST','/content_versions',dict(fields,organization_id=shop))
    v1=post(editor,'/content_versions',fields)[0]['id']
    blocked(editor,"PATCH","/content_versions?id=eq."+v1,{"caption":"Different copy"})
    blocked(editor,"POST","/content_approvals",dict(version_id=v1))
    blocked(owner,"POST","/content_approvals",dict(version_id=v1))
    post(collector,'/content_approvals',dict(version_id=v1))
    v2=post(editor,'/content_versions',dict(fields,revision=2,caption="The first card we pulled on deck."))[0]['id']
    assert len(get(collector,'/content_versions'))==2 and get(manager,'/content_versions')==[]
    assert get(editor,'/content_approvals?version_id=eq.'+v2)==[]
    blocked(collector,"POST","/content_approvals",dict(version_id=v1),(409,))
    blocked(editor,"POST","/content_versions",dict(fields,revision=4),(409,))
    ok("Only released copy and terms reached the editor. Edits append versions, and a previous approval cannot cover revised text.")
    def post_args(ver,pid):
        return dict(p_version_id=ver,p_connection_id=uid(5,3),p_post_id=uid(8,pid))
    def observe(ver,pid,wrong=False):
        sql(f"""insert into public.social_posts(id,platform,post_id,posted_at,content,metadata)
          select fixture.id(8,{pid}),'instagram','external-{pid}',clock_timestamp(),
          {'caption || chr(33)' if wrong else 'caption'},jsonb_build_object('connection_id',fixture.id(5,3))
          from commerce.content_versions where id='{ver}'""")
    observe(v1,1)
    blocked(worker,'POST','/rpc/record_publication',post_args(v1,1),(409,))
    observe(v2,2)
    blocked(worker,'POST','/rpc/record_publication',post_args(v2,2),(409,))
    post(collector,'/content_approvals',dict(version_id=v2))
    blocked(worker,'POST','/rpc/record_publication',post_args(v2,2),(409,))
    observe(v2,3,True)
    blocked(worker,'POST','/rpc/record_publication',post_args(v2,3),(409,))
    observe(v2,4)
    blocked(editor,'POST','/rpc/record_publication',post_args(v2,4))
    blocked(worker,'POST','/rpc/record_publication',dict(post_args(v2,4),p_connection_id=uid(5,1)))
    rpc(worker,'record_publication',**post_args(v2,4))
    rpc(worker,'record_publication',**post_args(v2,4))
    assert len(get(editor,'/publications'))==1
    assert get(collector,'/publications')[0]['version_id']==v2
    blocked(editor,"POST","/content_versions",dict(fields,revision=3),(409,))
    blocked(editor,'POST','/rpc/revoke_access',dict(p_permission_id=grant))
    rpc(collector,'revoke_access',p_permission_id=grant)
    for table in ('permissions','content_versions','content_approvals','publications'):
        assert get(editor,'/'+table)==[]
    blocked(editor,"POST","/content_versions",dict(fields,revision=3))
    events=json.loads(sql(f"select events from public.asset_grants where id='{grant}'"))
    assert [e['event'] for e in events]==['granted','caption_submitted','caption_approved','caption_submitted','caption_approved','published','revoked']
    assert events[1]['by']==uid(1,editor) and events[2]['by']==uid(1,collector)
    ok("Matching observed post linked once after approval. Wrong content, time, channel and unapproved version refused. Revocation hid the release and retained the event history.")
    timeline=rpc(collector,'my_asset_events',p_asset_id=asset)
    assert [r['event'] for r in timeline].count("stock_observed")==2 and [r["event"] for r in timeline].count("published")==1
    assert {r['organization_id'] for r in timeline}=={shop,other,channel}
    assert sum(r['event']=='position_archived' for r in timeline)==1
    assert all(not {'actor_id','caption','terms','price','owner_id'}.intersection(r) for r in timeline)
    assert rpc(editor,'my_asset_events',p_asset_id=asset)==[] and rpc(owner,'my_asset_events',p_asset_id=asset)==[]
    ok("Holder timeline joined the private asset’s consignment and publication events across three organizations. Neither organization could read the holder timeline.")
    if os.environ.get('COMMERCE_TEST_OUTPUT'):
        with open(os.path.join(os.environ['COMMERCE_TEST_OUTPUT'],'holder.json'),'w') as stream:
            json.dump(timeline,stream,indent=2)
    temporary=rpc(collector,'grant_access',**args)
    sql(f"update public.asset_grants set expires_at=now()-interval '1 second' where id='{temporary}'")
    assert get(editor,'/permissions')==[]
    new_grant=rpc(collector,'grant_access',**args)
    assert len(get(editor,'/permissions'))==1
    sql("update public.assets set owner_id=fixture.id(1,14) where id=fixture.id(4,1)")
    assert get(editor,'/permissions')==[]
    blocked(editor,'POST','/content_versions',dict(fields,permission_id=new_grant))
    ok("Expired permission or a changed qualified holder stopped further editorial use.")

def discovery_checks():
    scopes=get(clerk,"/rpc/my_organizations")
    assert scopes==[dict(organization_id=shop,name='Shop A',can_count=True,can_connect=False,can_edit_content=False)],scopes
    assert get(collector,"/rpc/my_organizations")==[]
    assert get(editor,"/rpc/my_organizations")==[dict(organization_id=channel,name='Publisher',can_count=False,can_connect=False,can_edit_content=True)]
    assert get(6,"/rpc/my_organizations")==[]
    assert get(owner,"/rpc/my_organizations")[0]['can_connect'] is True
    assert get(editor,"/rpc/stock_catalog?p_organization_id="+shop)==[]
    assert get(clerk,"/rpc/stock_catalog?p_organization_id="+other)==[]
    catalog=get(clerk,"/rpc/stock_catalog?p_organization_id="+shop)
    assert {p["product_id"] for p in catalog}=={uid(3,k) for k in (1,3,4,7)}
    assert get(clerk,"/rpc/shopify_variants?p_organization_id="+shop)==[]
    variants=get(manager,"/rpc/shopify_variants?p_organization_id="+shop)
    assert variants==[dict(connection_id=uid(5,1),product_id=uid(3,1),variant_id="6001",inventory_item_id="9001",can_send=True)]
    assert get(other_manager,"/rpc/shopify_variants?p_organization_id="+other)[0]['can_send'] is False
    assert get(owner,"/rpc/inventory_permissions?p_organization_id="+shop)==[]
    assert get(collector,"/rpc/my_releases")[0]["status"]=="revoked"
    ok("User-only discovery returned each permitted organization, restricted catalog and approved variant mapping without credentials.")
    unlisted=create(clerk,'bin-A',product_id=None,product_name='Local count',quantity=3,form='sealed_box')['id']
    change=dict(product_id=uid(3,4),revision=2,reason='Catalog association')
    blocked(clerk,'PATCH',item(unlisted),change)
    blocked(manager,'PATCH',item(unlisted),dict(change,quantity=4),(409,))
    blocked(manager,'PATCH',item(unlisted),dict(change,product_id=uid(3,2)),(409,))
    blocked(manager,'PATCH',item(unlisted),dict(change,product_id=uid(3,1)),(409,))
    bound=call(manager,'PATCH',item(unlisted),change)[0]
    assert bound['product_name']=='Sealed box' and bound['quantity']==3
    blocked(owner,'PATCH',item(unlisted),dict(change,revision=3,product_id=uid(3,1)))
    trail=get(clerk,"/inventory_events?inventory_id=eq."+unlisted+"&order=revision")
    assert [(r["product_name"],r["quantity"]) for r in trail]==[("Local count",3),("Sealed box",3)]
    ok("Unlisted stock could be counted before catalog onboarding, then linked by a manager without changing the quantity or rewriting the first count.")

if __name__=="__main__":
    with serve() as http:
        docs={}
        for role,identity in [('anonymous',None),('signed_in',uid(1,clerk)),('worker',worker)]:
            status,spec=http.request("GET","/",user=identity)
            assert status==200 and "paths" in spec
            docs[role]={p:sorted(v) for p,v in spec['paths'].items()}
        assert '/rpc/claim_shopify_operation' not in docs['signed_in']
        assert '/rpc/claim_shopify_operation' in docs['worker']
        assert '/inventory' in docs['signed_in'] and '/inventory' not in docs['anonymous']
        # OpenAPI is a route inventory. Role-specific behavior is checked over HTTP below.
        assert 'patch' in docs['signed_in']['/inventory']
        if os.environ.get('COMMERCE_TEST_OUTPUT'):
            with open(os.path.join(os.environ['COMMERCE_TEST_OUTPUT'],'api.json'),'w') as stream:
                json.dump(docs,stream,indent=2)
        ok("PostgREST generated separate anonymous, user and worker API descriptions from database grants.")
        stock_checks()
        discovery_checks()
        shopify_checks()
        content_checks()
