import sys,json,time; import rest
imgs=json.load(open('engine_bay_images.json'))
vids=sorted({i['vehicle_id'] for i in imgs if i['vehicle_id']})
print(len(imgs),len(vids),flush=True)
out={}
B=40
for k in range(0,len(vids),B):
    b=vids[k:k+B]
    r=rest.get("vehicles",{"select":"id,year,make,model,trim,horsepower,engine_size,engine_type,engine_liters,transmission,description,deleted_at,sale_status","id":"in.("+",".join(b)+")"},timeout=90)
    for v in r: out[v['id']]=v
    if (k//B)%25==0: print(k,len(out),flush=True)
    time.sleep(0.15)
json.dump(out,open('engine_bay_vehicles.json','w'))
print("done",len(out),flush=True)
