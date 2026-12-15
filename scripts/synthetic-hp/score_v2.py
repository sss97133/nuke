import sys,json,glob,hashlib,collections,re,warnings
import numpy as np
from sklearn.linear_model import LogisticRegression
from common import engine_class
from ocr_tokens import extract
warnings.filterwarnings('ignore')
TAG=sys.argv.pop(1) if sys.argv[1].startswith('ViT') else 'ViT-B-32_laion2b_s34b_b79k'
MINC=10
V=json.load(open('engine_bay_vehicles.json')); L=json.load(open('labels.json'))
def hold(v): return int(hashlib.md5(v.encode()).hexdigest(),16)%4==0
def dec(y): return (y//10)*10 if y else 0
def norm(s): return re.sub(r'[^a-z0-9 ]','',(s or '').lower())
lab={}
for vid,l in L.items():
    e=(l.get('spec') or {}).get('engine'); e=engine_class(e) if e else None
    if e: lab[vid]=dict(eng=e,make=(V[vid]['make'] or '').lower(),model=norm(V[vid]['model']),year=V[vid]['year'] or 0)
E=np.load(f'emb_{TAG}.npy').astype(np.float32); Z=np.load(f'zs_{TAG}.npy').astype(np.float32); M=json.load(open(f'meta_{TAG}.json')); n=min(len(E),len(M)); E,Z,M=E[:n],Z[:n],M[:n]
keep=(Z[:,0]+Z[:,8])>=0.5
vimg=collections.defaultdict(list)
for i,m in enumerate(M):
    if keep[i] and m['veh'] in lab: vimg[m['veh']].append(i)
stated=[v for v in lab if v in vimg]
if __import__('os').path.exists('common_vehicles.json'):
    _c=set(json.load(open('common_vehicles.json'))); stated=[v for v in stated if v in _c]
tr=[v for v in stated if not hold(v)]; te0=[v for v in stated if hold(v)]
cnt=collections.defaultdict(set)
for v in tr: cnt[lab[v]['eng']].add(v)
classes=sorted(c for c,s in cnt.items() if len(s)>=MINC); cl={c:i for i,c in enumerate(classes)}; K=len(classes)
trc=[v for v in tr if lab[v]['eng'] in cl]; te=[v for v in te0 if lab[v]['eng'] in cl]
print('train',len(trc),'holdout',len(te),'classes',K)
# image model
idx=[i for v in trc for i in vimg[v]]; y=[cl[lab[v]['eng']] for v in trc for _ in vimg[v]]
clf=LogisticRegression(C=2.0,max_iter=500,n_jobs=4).fit(E[idx],y)
def pimg(v):
    P=clf.predict_proba(E[vimg[v]]); full=np.zeros((len(P),K)); full[:,clf.classes_]=P
    a=np.exp(np.log(np.clip(full,1e-6,1)).mean(0)); return a/a.sum()
# prior: model+year window counts + make-decade smoothing
def pprior(v):
    d=lab[v]; p=np.zeros(K)
    for t in trc:
        if t==v: continue
        x=lab[t]
        if x['make']==d['make']:
            w=0.15
            if abs(x['year']-d['year'])<=5: w=0.5
            if x['model'].split()[:2]==d['model'].split()[:2] and abs(x['year']-d['year'])<=5: w=3.0
            if x['model'].split()[:1]==d['model'].split()[:1] and abs(x['year']-d['year'])<=2: w=4.0
            p[cl[x['eng']]]+=w
    p+=0.05; return p/p.sum()
# OCR
R=[json.loads(l) for pat in (sys.argv[1:] or ['ocr_ocr_set_engine_bay_*.jsonl']) for f in glob.glob(pat) for l in open(f)]
byv=collections.defaultdict(list)
for r in R:
    if 't' in r: byv[r['v']].append(r)
clL=np.array([float(c.split('L')[0]) for c in classes])
def tokens(v):
    """returns dict L-> best tier, over all images"""
    best={}
    for r in byv.get(v,[]):
        for tier,k,val in extract([x for x,c in r['t']]):
            if k=='L' and (val not in best or tier<best[val]): best[val]=tier
    return best
# train OCR precision per tier (vehicle-level, train split, all labelled vehicles with OCR)
tp=collections.defaultdict(lambda:[0,0])
for v in byv:
    if v in lab and not hold(v):
        t=float(lab[v]['eng'].split('L')[0]) if 'L' in lab[v]['eng'] else None
        if t is None: continue
        for val,tier in tokens(v).items():
            tp[tier][1]+=1; tp[tier][0]+=abs(val-t)<=0.11
prec={t:(a+1)/(b+2) for t,(a,b) in tp.items()}
print('train OCR tier precision (hits,total)',{t:tuple(x) for t,x in tp.items()})
def pocr(v):
    tk=tokens(v)
    if not tk: return None
    lik=np.full(K,0.0)+1e-3
    for val,tier in tk.items():
        pr=prec.get(tier,0.5); m=(np.abs(clL-val)<=0.11)
        lik=np.maximum(lik,np.where(m,pr,(1-pr)/max(1,(~m).sum())*3))
    return lik
res=[]
for v in te:
    pi=pimg(v); pp=pprior(v); lo=pocr(v); t=cl[lab[v]['eng']]
    pf=pi*pp; pf/=pf.sum()
    po=pp*(lo if lo is not None else 1); po/=po.sum()
    pall=pi*pp*(lo if lo is not None else 1); pall/=pall.sum()
    res.append(dict(v=v,t=t,img=pi,prior=pp,imgprior=pf,ocrprior=po,all=pall,has_ocr=lo is not None,lo=lo))
def top(k): return np.array([r[k].argmax()==r['t'] for r in res]); 
def conf(k): return np.array([r[k].max() for r in res])
print('\n== all holdout vehicles (n=%d) top-1 =='%len(res),{k:round(float(top(k).mean()),3) for k in ('img','prior','imgprior','ocrprior','all')})
ho=np.array([r['has_ocr'] for r in res]); print('OCR coverage: %d/%d = %.1f%% of holdout vehicles have any displacement token'%(ho.sum(),len(res),100*ho.mean()))
print('on OCR-covered vehicles (n=%d):'%ho.sum(),{k:round(float(top(k)[ho].mean()),3) for k in ('img','prior','imgprior','ocrprior','all')})
# OCR alone: displacement-level
dl=[]
for r in res:
    if r['has_ocr']:
        lo=r['lo']; pick=clL[lo.argmax()]; dl.append(abs(pick-clL[r['t']])<=0.11)
print('OCR alone displacement correct on covered:',round(float(np.mean(dl)),3) if dl else None,len(dl))
print('\nthreshold table (confidence of fused "all"; compare with prior on SAME vehicles)')
rows=[]
for th in (0.5,0.6,0.7,0.8,0.9,0.95):
    for k in ('prior','imgprior','ocrprior','all'):
        s=conf(k)>=th; m=int(s.sum())
        if m: rows.append((k,th,m,round(float(top(k)[s].mean()),3),round(float(top('prior')[s].mean()),3)))
for r in rows: print('%-9s conf>=%.2f n=%3d acc=%.3f  prior-on-same=%.3f'%r)
json.dump([(a,b,c,d,e) for a,b,c,d,e in rows],open('score_v2_rows.json','w'))
