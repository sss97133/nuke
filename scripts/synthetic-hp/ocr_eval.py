import json,glob,collections,sys
from common import engine_class
from ocr_tokens import extract
lb=json.load(open('labels.json'))
pat=sys.argv[1] if len(sys.argv)>1 else 'ocr_ocr_set_*'
R=[json.loads(l) for f in glob.glob(pat+'*.jsonl') for l in open(f)]
R=[r for r in R if 't' in r]
byv=collections.defaultdict(list)
for r in R: byv[r['v']].append(r)
def truthL(v):
    e=engine_class(lb[v]['spec'].get('engine')); 
    return float(e.split('L')[0]) if e else None
stat=collections.defaultdict(lambda:[0,0]); vstat=collections.defaultdict(lambda:[0,0])
for v,rs in byv.items():
    t=truthL(v)
    if t is None: continue
    votes=collections.defaultdict(set)
    for r in rs:
        for tier,k,val in extract([x for x,c in r['t']]):
            if k=='L':
                ok=abs(val-t)<=0.11; stat[tier][0]+=ok; stat[tier][1]+=1; votes[tier].add(val)
    for tier,vals in votes.items():
        # vehicle-level: unique value
        if len(vals)==1:
            vstat[tier][1]+=1; vstat[tier][0]+=abs(list(vals)[0]-t)<=0.11
print(len(byv),'vehicles; token-level (hits,total) by tier',dict(stat)); print('vehicle-level unique-value (hits,total)',dict(vstat))
