import sys,json,time; import rest
V=json.load(open('engine_bay_vehicles.json'))
out={}
n=0
for vid,v in V.items():
    d=v.get('description') or ''
    r={"hp":None,"spec":{}}
    if len(d)>=40 and not v.get('deleted_at'):
        try:
            r["hp"]=rest.rpc('card_listing_horsepower',{"p_text":d},timeout=30)
            r["spec"]=rest.rpc('card_listing_specs',{"p_text":d},timeout=30)
        except Exception as e:
            r["err"]=str(e)[:120]
        time.sleep(0.03)
    out[vid]=r; n+=1
    if n%300==0: print(n,flush=True); json.dump(out,open('labels.json','w'))
json.dump(out,open('labels.json','w')); print('done',n,flush=True)
