import json,hashlib,collections,re,warnings,sys
import numpy as np
from sklearn.linear_model import LogisticRegression
from common import engine_class
from ocr_tokens import extract
warnings.filterwarnings('ignore')
TAG=sys.argv[1]; MINC=10
V=json.load(open('engine_bay_vehicles.json')); L=json.load(open('labels.json'))
D=json.load(open('holdout_vin.json')); Q,VIN=D['Q'],D['VIN']; R=json.load(open('vin_decode_hits.json'))
def vin(v): return (VIN.get(v) or (Q.get(v) or {}).get('vin_normalized') or '').strip().upper()
def vd(v):
    d=R['vin_decoded_data'].get(vin(v)) or {}
    return d.get('engine_displacement_liters'), d.get('engine_cylinders')
hold=lambda v:int(hashlib.md5(v.encode()).hexdigest(),16)%4==0
norm=lambda s: re.sub(r'[^a-z0-9 ]','',(s or '').lower())
lab={}
for vid,l in L.items():
    e=(l.get('spec') or {}).get('engine'); e=engine_class(e) if e else None
    if e: lab[vid]=dict(eng=e,make=(V[vid]['make'] or '').lower(),model=norm(V[vid]['model']),year=V[vid]['year'] or 0)
E=np.load(f'emb_{TAG}.npy').astype(np.float32); Z=np.load(f'zs_{TAG}.npy').astype(np.float32); M=json.load(open(f'meta_{TAG}.json')); n=min(len(E),len(M)); E,Z,M=E[:n],Z[:n],M[:n]
keep=(Z[:,0]+Z[:,8])>=0.5
vimg=collections.defaultdict(list)
for i,m in enumerate(M):
    if keep[i] and m['veh'] in lab: vimg[m['veh']].append(i)
C=set(json.load(open('common_vehicles.json')))
stated=[v for v in lab if v in vimg and v in C]
tr=[v for v in stated if not hold(v)]; te0=[v for v in stated if hold(v)]
cnt=collections.defaultdict(set)
for v in tr: cnt[lab[v]['eng']].add(v)
classes=sorted(c for c,s in cnt.items() if len(s)>=MINC); cl={c:i for i,c in enumerate(classes)}; K=len(classes)
trc=[v for v in tr if lab[v]['eng'] in cl]; te=[v for v in te0 if lab[v]['eng'] in cl]
idx=[i for v in trc for i in vimg[v]]; y=[cl[lab[v]['eng']] for v in trc for _ in vimg[v]]
clf=LogisticRegression(C=2.0,max_iter=500,n_jobs=4).fit(E[idx],y)
def pimg(v):
    P=clf.predict_proba(E[vimg[v]]); full=np.zeros((len(P),K)); full[:,clf.classes_]=P
    a=np.exp(np.log(np.clip(full,1e-6,1)).mean(0)); return a/a.sum()
def pprior(v):
    d=lab[v]; p=np.zeros(K)
    for t in trc:
        x=lab[t]
        if x['make']==d['make']:
            w=0.15
            if abs(x['year']-d['year'])<=5: w=0.5
            if x['model'].split()[:2]==d['model'].split()[:2] and abs(x['year']-d['year'])<=5: w=3.0
            if x['model'].split()[:1]==d['model'].split()[:1] and abs(x['year']-d['year'])<=2: w=4.0
            p[cl[x['eng']]]+=w
    p+=0.05; return p/p.sum()
RG=[json.loads(l) for pat in ['ocr_ocr_set_*.jsonl'] for f in __import__('glob').glob(pat) for l in open(f)]
byv=collections.defaultdict(list)
for r in RG:
    if 't' in r: byv[r['v']].append(r)
clL=np.array([float(c.split('L')[0]) for c in classes]); clC=np.array([c.split()[1] for c in classes])
def tokens(v):
    best={}
    for r in byv.get(v,[]):
        for tier,k,val in extract([x for x,c in r['t']]):
            if k=='L' and (val not in best or tier<best[val]): best[val]=tier
    return best
tp=collections.defaultdict(lambda:[0,0])
for v in byv:
    if v in lab and not hold(v) and 'L' in lab[v]['eng']:
        t=float(lab[v]['eng'].split('L')[0])
        for val,tier in tokens(v).items(): tp[tier][1]+=1; tp[tier][0]+=abs(val-t)<=0.11
prec={t:(a+1)/(b+2) for t,(a,b) in tp.items()}
def pocr(v):
    tk=tokens(v)
    if not tk: return None
    lik=np.full(K,1e-3)
    for val,tier in tk.items():
        pr=prec.get(tier,0.5); m=(np.abs(clL-val)<=0.11)
        lik=np.maximum(lik,np.where(m,pr,(1-pr)/max(1,(~m).sum())*3))
    return lik
# VIN likelihood: train-estimated precision of decoded displacement
a=b=0
for v in trc:
    dl,cy=vd(v)
    if dl: b+=1; a+=abs(float(dl)-float(lab[v]['eng'].split('L')[0]))<=0.11
pvin_prec=(a+1)/(b+2)
print('train VIN-decode displacement precision',a,'/',b)
def pvin(v):
    dl,cy=vd(v)
    if not dl: return None
    m=(np.abs(clL-float(dl))<=0.11)
    if cy and clC[m].size:
        cmap={'4':'4','6':'6','8':'8','10':'10','12':'12'}
        try:
            mc=m&np.array([c.endswith(str(int(cy))) if str(int(cy)) in cmap else True for c in clC])
            if mc.any(): m=mc
        except: pass
    lik=np.where(m,pvin_prec,(1-pvin_prec)/max(1,(~m).sum())*3)
    return lik+1e-4
res=[]
for v in te:
    pp=pprior(v); pi=pimg(v); lo=pocr(v); lv=pvin(v)
    def nz(p,l):
        q=p*(l if l is not None else 1); return q/q.sum()
    res.append(dict(t=cl[lab[v]['eng']],prior=pp,ocr=nz(pp,lo),vin=nz(pp,lv),ocrvin=nz(nz(pp,lo),lv),ocrvinimg=nz(nz(nz(pp,lo),lv),pi*0+pi**0.5),hasvin=lv is not None,pre=(V[v]['year'] or 0)<1981))
top=lambda k:np.array([r[k].argmax()==r['t'] for r in res]); conf=lambda k:np.array([r[k].max() for r in res])
ks=('prior','ocr','vin','ocrvin','ocrvinimg')
print(TAG,'n holdout',len(res),'top-1',{k:round(float(top(k).mean()),3) for k in ks})
hv=np.array([r['hasvin'] for r in res]); print('VIN-decoded vehicles in holdout',hv.sum(),' top-1 on them',{k:round(float(top(k)[hv].mean()),3) for k in ks})
pre=np.array([r['pre'] for r in res]); print('pre-1981 holdout',pre.sum(),'top-1',{k:round(float(top(k)[pre].mean()),3) for k in ks},'| 1981+',(~pre).sum(),{k:round(float(top(k)[~pre].mean()),3) for k in ks})
print('gate table')
for th in (0.5,0.6,0.7,0.8,0.9,0.95,0.98):
    for k in ks:
        s=conf(k)>=th; m=int(s.sum())
        if m: print('%-9s conf>=%.2f n=%3d acc=%.3f prior-on-same=%.3f coverage=%.0f%%'%(k,th,m,top(k)[s].mean(),top('prior')[s].mean(),100*m/len(res)))
