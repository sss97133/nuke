import os, json, time, urllib.request, urllib.parse, urllib.error
URL="https://qkgaybvrernstplzjaam.supabase.co"
K=os.environ["SUPABASE_SECRET_KEY"]
H={"apikey":K}
def get(path, params=None, timeout=60, tries=3):
    q=("?"+urllib.parse.urlencode(params, safe=",.*()")) if params else ""
    for i in range(tries):
        try:
            req=urllib.request.Request(f"{URL}/rest/v1/{path}{q}", headers=H)
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code in (500,502,503,504,408,429) and i<tries-1: time.sleep(3*(i+1)); continue
            raise RuntimeError(f"{e.code} {e.read()[:300]}")
        except Exception:
            if i<tries-1: time.sleep(3); continue
            raise
def rpc(fn, args, timeout=60):
    req=urllib.request.Request(f"{URL}/rest/v1/rpc/{fn}", data=json.dumps(args).encode(), headers={**H,"Content-Type":"application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{e.code} {e.read()[:300]}")
def post(table, rows, timeout=60):
    req=urllib.request.Request(f"{URL}/rest/v1/{table}", data=json.dumps(rows).encode(), headers={**H,"Content-Type":"application/json","Prefer":"return=representation"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r: return json.loads(r.read())
    except urllib.error.HTTPError as e: raise RuntimeError(f"{e.code} {e.read()[:400]}")
