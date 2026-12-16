import json,hashlib,collections,re,sys
import numpy as np
from common import engine_class
# Pre-1981 VIN engine-code fusion. Same population, classes, prior and holdout as vin_fusion.py; adds the decode from
# vin_engine_decode_v1() (pre81/decodes.json: the function's output for every labelled 1960-80 VIN). No image model.
TAG=sys.argv[1] if len(sys.argv)>1 else 'ViT-L-14_laion2b_s32b_b82k'; MINC=10
V=json.load(open('engine_bay_vehicles.json')); L=json.load(open('labels.json'))
D=json.load(open('holdout_vin.json')); Q,VIN=D['Q'],D['VIN']; R=json.load(open('vin_decode_hits.json'))
P81=json.load(open('pre81/decodes.json'))
def vin(v): return (VIN.get(v) or (Q.get(v) or {}).get('vin_normalized') or '').strip().upper()
def vd(v):
    d=R['vin_decoded_data'].get(vin(v)) or {}
    return d.get('engine_displacement_liters'), d.get('engine_cylinders')
def vp(v):
    d=P81.get(v)
    if not d or d.get('conf') or d.get('ci') is None: return None,None
    return d['ci']*0.016387, d.get('cyl')
fold=lambda v:int(hashlib.md5(v.encode()).hexdigest(),16)%4
norm=lambda s: re.sub(r'[^a-z0-9 ]','',(s or '').lower())
lab={}
for vid,l in L.items():
    e=(l.get('spec') or {}).get('engine'); e=engine_class(e) if e else None
    if e: lab[vid]=dict(eng=e,make=(V[vid]['make'] or '').lower(),model=norm(V[vid]['model']),year=V[vid]['year'] or 0)
Z=np.load(f'zs_{TAG}.npy').astype(np.float32); M=json.load(open(f'meta_{TAG}.json')); n=min(len(Z),len(M)); Z,M=Z[:n],M[:n]
keep=(Z[:,0]+Z[:,8])>=0.5
hasimg=set(m['veh'] for i,m in enumerate(M) if keep[i] and m['veh'] in lab)
C=set(json.load(open('common_vehicles.json')))
stated=[v for v in lab if v in hasimg and v in C]
def run(k):
    tr=[v for v in stated if fold(v)!=k]; te0=[v for v in stated if fold(v)==k]
    cnt=collections.defaultdict(set)
    for v in tr: cnt[lab[v]['eng']].add(v)
    classes=sorted(c for c,s in cnt.items() if len(s)>=MINC); cl={c:i for i,c in enumerate(classes)}; K=len(classes)
    trc=[v for v in tr if lab[v]['eng'] in cl]; te=[v for v in te0 if lab[v]['eng'] in cl]
    clL=np.array([float(c.split('L')[0]) for c in classes]); clC=np.array([c.split()[1] for c in classes])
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
    def prec(f):
        a=b=0
        for v in trc:
            dl,cy=f(v)
            if dl: b+=1; a+=abs(float(dl)-float(lab[v]['eng'].split('L')[0]))<=0.11
        return (a+1)/(b+2),a,b
    p17,a17,b17=prec(vd); p81,a81,b81=prec(vp)
    def lik(dl,cy,pr):
        if not dl: return None
        m=(np.abs(clL-float(dl))<=0.11)
        if cy:
            mc=m&np.array([c.endswith(str(int(cy))) for c in clC])
            if mc.any(): m=mc
        return np.where(m,pr,(1-pr)/max(1,(~m).sum())*3)+1e-4
    def nz(p,l):
        q=p*(l if l is not None else 1); return q/q.sum()
    out=[]
    for v in te:
        pp=pprior(v); l17=lik(*vd(v),p17); l81=lik(*vp(v),p81)
        out.append(dict(v=v,t=cl[lab[v]['eng']],prior=pp,vin17=nz(pp,l17),vin=nz(nz(pp,l17),l81),has81=l81 is not None,pre=lab[v]['year']<1981))
    return out,dict(fold=k,n=len(te),K=K,train_prec_17=[a17,b17],train_prec_pre81=[a81,b81])
def table(res,mask,label,ks=('prior','vin17','vin')):
    rs=[r for r,m in zip(res,mask) if m]
    top=lambda k:np.array([r[k].argmax()==r['t'] for r in rs]); conf=lambda k:np.array([r[k].max() for r in rs])
    o=dict(n=len(rs),top1={k:round(float(top(k).mean()),3) for k in ks},thr={})
    for th in (0.5,0.6,0.7,0.8,0.9):
        s=conf('vin')>=th; m=int(s.sum())
        o['thr'][str(th)]=dict(n=m,acc=round(float(top('vin')[s].mean()),3) if m else None,prior_same=round(float(top('prior')[s].mean()),3) if m else None)
    print(label,json.dumps(o)); return o
std,info=run(0); print('standard holdout (fold 0)',info)
A={}
A['std_all']=table(std,[True]*len(std),'STD all')
A['std_pre81']=table(std,[r['pre'] for r in std],'STD pre-1981')
A['std_pre81_decoded']=table(std,[r['pre'] and r['has81'] for r in std],'STD pre-1981 with a decode')
pool=[];infos=[]
for k in range(4):
    r,i=run(k); pool+=r; infos.append(i)
print('folds',infos)
A['cv_all']=table(pool,[True]*len(pool),'CV4 all')
A['cv_pre81']=table(pool,[r['pre'] for r in pool],'CV4 pre-1981')
A['cv_pre81_decoded']=table(pool,[r['pre'] and r['has81'] for r in pool],'CV4 pre-1981 with a decode')
A['folds']=infos
json.dump(A,open('pre81/measure.json','w'),indent=1)
