import sys,json,time; import rest
out=[]
for i in range(64):
    lo=f"{i*4:02x}000000-0000-0000-0000-000000000000"
    hi=f"{i*4+4:02x}000000-0000-0000-0000-000000000000" if i<63 else "ffffffff-ffff-ffff-ffff-ffffffffffff"
    r=rest.get("vehicle_images",{"select":"id,vehicle_id,image_url,zone_source,zone_confidence,is_duplicate,people_present,is_superseded","vehicle_zone":"eq.mech_engine_bay","and":f"(id.gte.{lo},id.lt.{hi})","limit":"3000"},timeout=90)
    out+=r; print(i,len(r),len(out),flush=True); time.sleep(0.2)
json.dump(out,open('engine_bay_images.json','w'))
