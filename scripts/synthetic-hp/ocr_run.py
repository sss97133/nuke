import json,io,time,sys,os,requests,numpy as np
from PIL import Image
from rapidocr_onnxruntime import RapidOCR
W,N=int(sys.argv[1]),int(sys.argv[2]); src=sys.argv[3]; outf=f"ocr_{os.path.basename(src)[:-5]}_{W}.jsonl"
ocr=RapidOCR()
todo=json.load(open(src))[W::N]
done=set()
if os.path.exists(outf):
    for l in open(outf):
        try: done.add(json.loads(l)['id'])
        except: pass
f=open(outf,'a')
for i in todo:
    if i['id'] in done: continue
    try:
        r=requests.get(i['image_url'],timeout=20,headers={"User-Agent":"Mozilla/5.0"})
        im=Image.open(io.BytesIO(r.content)).convert('RGB'); im.thumbnail((1600,1600))
        res,_=ocr(np.array(im)[:,:,::-1])
        t=[(x[1],round(float(x[2]),2)) for x in (res or []) if float(x[2])>=0.4]
        f.write(json.dumps({'id':i['id'],'v':i['vehicle_id'],'t':t})+'\n'); f.flush()
    except Exception as e:
        f.write(json.dumps({'id':i['id'],'v':i['vehicle_id'],'err':str(e)[:60]})+'\n'); f.flush()
