#!/usr/bin/env python3
"""Revert ACC listing fields that a VIN-matched re-run of extract-vehicle-data-ai wrote onto another source's vehicle.

2026-12-16: re-running 25 allcollectorcars.com (ACC) lots matched each lot by VIN to an older vehicle of the same car
from another source (eBay, Mecum, BaT, ...) and gap-filled it from the ACC page. Spec fields (drivetrain, engine, trim)
are the same physical car and stay. Listing fields do not belong there. Fixed in the extractor by PR #5094
(vehicleWrite.LISTING_FIELDS); this script reverts what was already written.

Evidence, per target vehicle:
  - the ACC listing observation written onto it in the window (vehicle_observations, source_url on allcollectorcars.com)
    gives the ACC values;
  - high_bid is reverted only when it equals the ACC current_bid AND the vehicle has its own pre-window price evidence
    (observations or vehicle_price_history) and none of it carries that amount. A vehicle with no own price evidence is
    inconclusive and only listed;
  - discovery_source = 'allcollectorcars' is only listed: 26 non-ACC vehicles carry it, 7 of them untouched by the
    re-run and set before it (ACC alert e-mails link out to eBay/classiccars lots), so the value alone does not show
    the re-run wrote it;
  - asking_price is reverted only when it equals the ACC ask and no own pre-window evidence carries it (else listed).
Pending field_evidence rows from source_type allcollectorcars written in the window are marked rejected when the table
accepts that status; otherwise left.

Every write is signed in vehicles.provenance_metadata.repairs with this script, the repo commit and the before value.
Backs up every target row (vehicles, field_evidence) to --backup before any write. Dry run unless --apply.

usage: SUPABASE_SECRET_KEY=... scripts/revert-acc-vin-holder-listing-fields.py --pairs pairs.json --backup out.json [--apply]
  pairs.json: [{"acc_url": "...", "other_id": "<vehicle uuid>"}, ...]
"""
import argparse, json, os, subprocess, sys, urllib.parse, urllib.request
from datetime import datetime, timezone

BASE = "https://qkgaybvrernstplzjaam.supabase.co/rest/v1/"
WINDOW_START, WINDOW_END = "2026-12-16T12:40:00Z", "2026-12-16T13:00:00Z"
SCRIPT = "scripts/revert-acc-vin-holder-listing-fields.py"


def rest(method, path, body=None, prefer=None):
    key = os.environ["SUPABASE_SECRET_KEY"]
    req = urllib.request.Request(BASE + path, method=method, data=json.dumps(body).encode() if body is not None else None)
    req.add_header("apikey", key); req.add_header("Authorization", "Bearer " + key)
    req.add_header("Content-Type", "application/json")
    if prefer: req.add_header("Prefer", prefer)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            t = r.read().decode()
            return r.status, (json.loads(t) if t else None)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:300]


def get(path):
    st, b = rest("GET", path)
    if st != 200: raise SystemExit(f"GET {path[:80]} -> {st} {b}")
    return b


def is_acc(url):
    host = (urllib.parse.urlsplit(url or "").hostname or "").lower()
    return host == "allcollectorcars.com" or host.endswith(".allcollectorcars.com")


def num(v):
    try: return float(v) if v not in (None, "") else None
    except (TypeError, ValueError): return None


def amounts(obj):
    """Every number under a price/bid-like key, recursively."""
    out = set()
    if isinstance(obj, dict):
        for k, v in obj.items():
            if isinstance(v, (dict, list)): out |= amounts(v)
            elif any(w in k for w in ("price", "bid", "amount", "sold")):
                n = num(v)
                if n: out.add(n)
    elif isinstance(obj, list):
        for v in obj: out |= amounts(v)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pairs", required=True); ap.add_argument("--backup", required=True)
    ap.add_argument("--apply", action="store_true")
    a = ap.parse_args()
    commit = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    if a.apply and subprocess.run(["git", "status", "--porcelain", "--", SCRIPT], capture_output=True, text=True).stdout.strip():
        raise SystemExit("commit the script before --apply: writes are signed with the commit")
    pairs = json.load(open(a.pairs))
    ids = ",".join(p["other_id"] for p in pairs)
    vehicles = {v["id"]: v for v in get(f"vehicles?id=in.({ids})&select=*")}
    fe = get(f"field_evidence?vehicle_id=in.({ids})&source_type=eq.allcollectorcars&status=eq.pending"
             f"&extracted_at=gte.{WINDOW_START}&extracted_at=lt.{WINDOW_END}&select=*")
    json.dump({"at": datetime.now(timezone.utc).isoformat(), "commit": commit, "vehicles": list(vehicles.values()),
               "field_evidence": fe}, open(a.backup, "w"))
    report = []
    for p in pairs:
        vid, v = p["other_id"], vehicles.get(p["other_id"])
        if not v: report.append({"vehicle": vid, "skip": "not found"}); continue
        if is_acc(v.get("listing_url")) or is_acc(v.get("discovery_url")):
            report.append({"vehicle": vid, "skip": "vehicle is itself the ACC listing"}); continue
        obs = get(f"vehicle_observations?vehicle_id=eq.{vid}&order=ingested_at.asc&select=source_id,source_url,ingested_at,structured_data,extraction_metadata&limit=1000")
        acc = [o for o in obs if is_acc(o.get("source_url")) and WINDOW_START[:16] <= o["ingested_at"][:16] < WINDOW_END[:16]]
        own = [o for o in obs if not is_acc(o.get("source_url")) and o["ingested_at"] < WINDOW_START.replace("Z", "")]
        if not acc: report.append({"vehicle": vid, "skip": "no ACC observation in the window"}); continue
        sd = acc[-1].get("structured_data") or {}
        hist = get(f"vehicle_price_history?vehicle_id=eq.{vid}&as_of=lt.{WINDOW_START}&select=value,price_type")
        own_amounts = set()
        for o in own: own_amounts |= amounts(o.get("structured_data") or {}) | amounts(o.get("extraction_metadata") or {})
        own_amounts |= {num(h["value"]) for h in hist if num(h["value"])}
        changes, listed = {}, []
        for col, accv in (("high_bid", sd.get("current_bid")), ("asking_price", sd.get("asking_price"))):
            cur = num(v.get(col)); accn = num(accv)
            if cur is None or accn is None or cur != accn: continue
            if not own_amounts: listed.append(f"{col}={v.get(col)} equals ACC; no own price evidence (inconclusive)")
            elif cur in own_amounts: listed.append(f"{col}={v.get(col)} equals ACC but the vehicle's own evidence also carries it (kept)")
            else: changes[col] = None
        if v.get("discovery_source") == "allcollectorcars" and v.get("source") not in ("allcollectorcars", "acc"):
            listed.append("discovery_source=allcollectorcars on a non-ACC vehicle; not shown to be written by the re-run (kept)")
        row = {"vehicle": vid, "acc_url": p["acc_url"], "before": {k: v.get(k) for k in changes}, "after": changes, "listed": listed}
        if changes and a.apply:
            pm = v.get("provenance_metadata") or {}
            pm.setdefault("repairs", []).append({"script": SCRIPT, "commit": commit, "at": datetime.now(timezone.utc).isoformat(),
                                                 "reason": "ACC listing field written onto another source's vehicle by a VIN-matched re-run (2026-12-16)",
                                                 "acc_url": p["acc_url"], "before": row["before"], "after": changes})
            st, b = rest("PATCH", f"vehicles?id=eq.{vid}", {**changes, "provenance_metadata": pm}, "return=minimal")
            row["write"] = st
        report.append(row)
    fe_ids = [f["id"] for f in fe]
    fe_result = None
    if fe_ids and a.apply:
        st, b = rest("PATCH", f"field_evidence?id=in.({','.join(fe_ids)})&status=eq.pending", {"status": "rejected"}, "return=minimal")
        fe_result = {"status_code": st, "detail": b if st >= 300 else None, "rows": len(fe_ids)}
    print(json.dumps({"commit": commit, "apply": a.apply, "vehicles": report, "field_evidence": fe_result or {"pending_rows": len(fe_ids)}}, indent=1))


if __name__ == "__main__":
    main()
