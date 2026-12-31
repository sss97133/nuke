import sys,json,time; import rest
lb=json.load(open('labels.json')); vs=[v for v in sorted(lb) if lb[v]['spec'].get('engine')]
out=[]
for k in range(0,len(vs),25):
    b=vs[k:k+25]
    r=rest.get("vehicle_images",{"select":"id,vehicle_id,image_url,is_duplicate,people_present,is_superseded","vehicle_id":"in.("+",".join(b)+")","vehicle_zone":"eq.detail_badge","is_duplicate":"eq.false","limit":"1000"},timeout=50)
    out+=[x for x in r if not x.get('people_present') and not x.get('is_superseded') and 'fbcdn' not in x['image_url']]
    time.sleep(0.15)
json.dump(out,open('ocr_set_badge.json','w')); print(len(out),len({x['vehicle_id'] for x in out}))
