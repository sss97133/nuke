import sys,json,io,time,os,threading,hashlib
import numpy as np, requests, torch, open_clip
from PIL import Image
from concurrent.futures import ThreadPoolExecutor
torch.set_num_threads(6)
MODEL=sys.argv[1] if len(sys.argv)>1 else 'ViT-B-32'; PRE=sys.argv[2] if len(sys.argv)>2 else 'laion2b_s34b_b79k'
CAP=100
tag=f"{MODEL}_{PRE}"
imgs=json.load(open("engine_bay_images.json")); SEL=set(json.load(open("sel_labelled.json")))
by={}
for i in imgs:
    if not i['vehicle_id'] or i.get('is_duplicate') or i.get('people_present') or i.get('is_superseded'): continue
    if 'fbcdn' in i['image_url'] or i['id'] not in SEL: continue
    by.setdefault(i['vehicle_id'],[]).append(i)
sel=[]
for v,l in by.items():
    l.sort(key=lambda x:x['id']); step=max(1,len(l)//CAP)
    sel+=l[::step][:CAP]
print(len(sel),'images selected from',len(by),'vehicles',flush=True)
model,_,pre=open_clip.create_model_and_transforms(MODEL,pretrained=PRE); model.eval()
tok=open_clip.get_tokenizer(MODEL)
prompts=["a photo of an open car hood showing the engine bay","a photo of the exterior of a car","a photo of a car interior, dashboard or seats","a photo of a wheel and tire","a photo of the underside of a car","a close-up photo of a badge or emblem","a photo of a document or text","a photo of a person","a photo of an engine close-up detail","a photo of the trunk or cargo area"]
with torch.no_grad():
    T=model.encode_text(tok(prompts)); T=T/T.norm(dim=-1,keepdim=True)
def fetch(i):
    try:
        r=requests.get(i['image_url'],timeout=20,headers={"User-Agent":"Mozilla/5.0"})
        if r.status_code!=200: return None
        im=Image.open(io.BytesIO(r.content)).convert('RGB')
        im.thumbnail((640,640))
        return im
    except Exception: return None
os.makedirs('thumbs',exist_ok=True)
E=[];M=[];Z=[];fail=0;t0=time.time()
B=16
with ThreadPoolExecutor(12) as ex:
    for k in range(0,len(sel),B):
        chunk=sel[k:k+B]; ims=list(ex.map(fetch,chunk))
        ok=[(c,im) for c,im in zip(chunk,ims) if im is not None]; fail+=len(chunk)-len(ok)
        if not ok: continue
        x=torch.stack([pre(im) for _,im in ok])
        with torch.no_grad():
            f=model.encode_image(x); f=f/f.norm(dim=-1,keepdim=True)
            z=(100*f@T.T).softmax(-1)
        E.append(f.numpy().astype(np.float16)); Z.append(z.numpy().astype(np.float16)); M+= [{'img':c['id'],'veh':c['vehicle_id']} for c,_ in ok]
        for (c,im) in ok:
            t=im.copy(); t.thumbnail((200,200)); t.save(f"thumbs/{c['id'][:8]}.jpg",quality=70)
        if (k//B)%25==0:
            print(k,len(M),'fail',fail,round(time.time()-t0),'s',flush=True)
            np.save(f'emb_{tag}.npy',np.concatenate(E)); np.save(f'zs_{tag}.npy',np.concatenate(Z)); json.dump(M,open(f'meta_{tag}.json','w'))
np.save(f'emb_{tag}.npy',np.concatenate(E)); np.save(f'zs_{tag}.npy',np.concatenate(Z)); json.dump(M,open(f'meta_{tag}.json','w'))
json.dump(prompts,open('prompts.json','w'))
print('done',len(M),'fail',fail,round(time.time()-t0),'s',flush=True)
