#!/usr/bin/env python3
"""
perceptual-hash-images.py: compute the 64-bit pHash and dHash of a vehicle's photos and land them on vehicle_images
(phash, dhash) through
record_vehicle_image_phashes (fills only empty values; one image_near_duplicate_runs row per landing). The cron job
image-near-duplicate-link then groups cross-source copies with link_near_duplicate_vehicle_images.
See supabase/migrations/20261203004700_vehicle_image_near_duplicate_links.sql.

Algorithm (named on every run row and on the rule row): download the stored bytes, apply the EXIF orientation, then
imagehash.phash (8x8 from a 32x32 DCT) and imagehash.dhash (9x8 gradient), 16 hex each. They survive the re-encode and
resize a listing site applies; a file hash does not. A value already stored is never overwritten: the iOS relay fills
dhash itself, with a recipe within 3 bits of imagehash's on the rows measured 2026-12-02.

Usage (bounded):
  dotenvx run -- python3 scripts/images/perceptual-hash-images.py --vehicle-id <uuid> [--limit 1000]
  dotenvx run -- python3 scripts/images/perceptual-hash-images.py --due 3 [--limit 400]   # image_near_duplicate_due_vehicles
  add --dry-run to compute without landing, --out f.jsonl to keep what was computed.

Env: SUPABASE_URL (or VITE_SUPABASE_URL), SUPABASE_SERVICE_ROLE_KEY
Deps: pip install pillow pillow-heif imagehash requests
"""
import argparse, io, json, os, sys
from concurrent.futures import ThreadPoolExecutor

import imagehash, pillow_heif, requests
from PIL import Image, ImageOps

pillow_heif.register_heif_opener()
ALGO = f"imagehash-{imagehash.__version__}:phash8+dhash8:exif_transpose"

URL = os.environ.get("SUPABASE_URL") or os.environ.get("VITE_SUPABASE_URL")
KEY = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")

ap = argparse.ArgumentParser()
g = ap.add_mutually_exclusive_group(required=True)
g.add_argument("--vehicle-id")
g.add_argument("--due", type=int, help="visit this many vehicles from image_near_duplicate_due_vehicles")
ap.add_argument("--limit", type=int, default=1000, help="rows per vehicle (max 1000)")
ap.add_argument("--workers", type=int, default=12)
ap.add_argument("--dry-run", action="store_true")
ap.add_argument("--out")
ap.add_argument("--actor", default="scripts/images/perceptual-hash-images.py")
ap.add_argument("--counts-only", action="store_true", help="print no ids (public CI logs)")
a = ap.parse_args()
if not URL or not KEY:
    sys.exit("Missing SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY (run under dotenvx)")
H = {"apikey": KEY, "authorization": f"Bearer {KEY}", "content-type": "application/json"}
http = requests.Session()


def rpc(name, body):
    r = http.post(f"{URL}/rest/v1/rpc/{name}", headers=H, json=body, timeout=60)
    if not r.ok:
        sys.exit(f"{name}: HTTP {r.status_code} {r.text[:300]}")
    return r.json()


def one(row):
    try:
        resp = http.get(row["image_url"], timeout=(10, 60), headers={"user-agent": "nuke-image-hasher/1"})
        resp.raise_for_status()
        im = ImageOps.exif_transpose(Image.open(io.BytesIO(resp.content))).convert("RGB")
        return {"image_id": row["id"], "phash": str(imagehash.phash(im)), "dhash": str(imagehash.dhash(im))}
    except Exception as e:  # noqa: BLE001 (one bad file must not stop the batch; it is counted and printed)
        return {"image_id": row["id"], "error": str(e)[:200]}


vehicles = [a.vehicle_id] if a.vehicle_id else [v["vehicle_id"] for v in rpc("image_near_duplicate_due_vehicles", {"p_limit": a.due})]
summary = []
for vid in vehicles:
    rows = rpc("image_perceptual_hash_pending", {"p_vehicle_id": vid, "p_limit": a.limit})
    with ThreadPoolExecutor(a.workers) as ex:
        out = list(ex.map(one, rows))
    ok = [o for o in out if "error" not in o]
    bad = [o for o in out if "error" in o]
    for b in bad[:20]:
        print("ERR", "-" if a.counts_only else f"{vid[:8]} {b['image_id'][:8]}", b["error"][:100])
    if a.out:
        with open(a.out, "a") as f:
            for o in out:
                f.write(json.dumps({"vehicle_id": vid, **o}) + "\n")
    landed = 0
    if not a.dry_run and ok:
        res = rpc("record_vehicle_image_phashes", {"p_vehicle_id": vid, "p_rows": ok, "p_hash_algo": ALGO, "p_actor": a.actor})
        landed = res.get("upserted", 0)
    summary.append({"vehicle": len(summary) + 1 if a.counts_only else vid, "pending": len(rows), "hashed": len(ok), "errors": len(bad), "landed": landed})
    print(json.dumps(summary[-1]), flush=True)

# Success is rows landed, not exit 0: a run that computed hashes and landed none fails.
if not a.dry_run and sum(s["hashed"] for s in summary) > 0 and sum(s["landed"] for s in summary) == 0:
    sys.exit("hashed rows but landed none")
