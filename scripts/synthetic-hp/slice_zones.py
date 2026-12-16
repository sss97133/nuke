import sys,json,time,collections; import rest
lo="80000000-0000-0000-0000-000000000000"; hi="84000000-0000-0000-0000-000000000000"   # 1/64 of the id space
r=rest.get("vehicle_images",{"select":"id,vehicle_id,vehicle_zone,zone_source","vehicle_zone":"not.is.null","and":f"(id.gte.{lo},id.lt.{hi})","limit":"20000"},timeout=120)
print('zone-labelled images in slice',len(r),flush=True)
zc=collections.Counter(x['vehicle_zone'] for x in r); print(zc.most_common(40),flush=True)
json.dump(r,open('zone_slice.json','w'))
vz=collections.defaultdict(set)
for x in r:
    if x['vehicle_id']: vz[x['vehicle_zone']].add(x['vehicle_id'])
print({z:len(v) for z,v in vz.items()},flush=True)
# parse text for vehicles in interior-dash/console & exterior zones & engine bay (sample up to 700 vehicles total)
want=set()
for z in ('int_dashboard','int_console','int_center_console','int_front_seats','mech_engine_bay','ext_front_driver','ext_driver_side','ext_front','ext_rear'):
    want|=set(list(vz.get(z,()))[:120])
want=sorted(want); print('vehicles to parse',len(want),flush=True)
out={}
for k in range(0,len(want),40):
    b=want[k:k+40]
    vs=rest.get("vehicles",{"select":"id,description,color,transmission","id":"in.("+",".join(b)+")"},timeout=90)
    for v in vs:
        d=v.get('description') or ''
        if len(d)>=40:
            s=rest.rpc('card_listing_specs',{"p_text":d},timeout=30); hp=rest.rpc('card_listing_horsepower',{"p_text":d},timeout=30)
        else: s,hp={},None
        out[v['id']]={'spec':s,'hp':hp,'color':v.get('color'),'trans_col':v.get('transmission'),'dlen':len(d)}
        time.sleep(0.02)
    json.dump(out,open('zone_slice_labels.json','w')); print(k,flush=True)
print('done',flush=True)
