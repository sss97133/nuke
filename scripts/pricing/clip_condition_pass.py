#!/usr/bin/env python3
"""On-device CLIP condition pass for pricing layer 2 (owner-approved 2026-12-02; $0, no paid API).

Reads a JSONL of {vehicle_id, image_id, image_url} (one line per photo), downloads each photo, scores it zero-shot with
open_clip ViT-B-32 (laion2b_s34b_b79k) on CPU against paired "bad"/"good" prompts per condition key, and writes:
  <out>.jsonl  one finding per photo (scores = P(bad prompt) per key, 0..1)
  <out>.sqlNN  INSERT batches into public.condition_findings (append-only; ON CONFLICT (run_id, image_url) DO NOTHING)
It never writes to the database itself; the SQL files are applied in small batches by the operator.

  python clip_condition_pass.py --in photos.jsonl --out out/run --run clip-20261202 [--threads 8] [--batch-rows 1500]
"""
import argparse, hashlib, io, json, sys, time
from concurrent.futures import ThreadPoolExecutor

import requests
import torch
import open_clip
from PIL import Image

RUBRIC = "img-cond-clip-v1"
MODEL_NAME, PRETRAINED = "ViT-B-32", "laion2b_s34b_b79k"
MODEL_DESC = f"open_clip {MODEL_NAME} {PRETRAINED}, zero-shot, CPU"
PROMPTS = {
    "rust": (["a photo of a car with heavy rust and corrosion", "rusted through body panels on an old car"],
             ["a photo of a car with clean rust-free body panels", "a car with solid straight metal and no rust"]),
    "body_damage": (["a photo of a car with dents and collision damage", "a wrecked car with crumpled body panels"],
                    ["a photo of a car with straight undamaged body panels", "a car with perfect straight bodywork"]),
    "paint_wear": (["a car with faded, peeling, oxidized paint", "a car in primer with mismatched paint"],
                   ["a car with shiny glossy paint", "a freshly polished car with deep gloss paint"]),
    "project_state": (["an abandoned project car missing parts", "a disassembled car with no engine and no interior"],
                      ["a complete, well maintained car ready to drive", "a clean running car in good condition"]),
    "interior_wear": (["a torn, worn-out, dirty car interior", "ripped seats and a cracked dashboard"],
                      ["a clean car interior in excellent condition", "a restored car interior with new upholstery"]),
}
PROMPT_SHA = hashlib.sha256(json.dumps(PROMPTS, sort_keys=True).encode()).hexdigest()[:16]
UA = {"User-Agent": "Mozilla/5.0 (X11; Linux x86_64) nuke-condition-pass/1"}


def fetch(row):
    try:
        r = requests.get(row["image_url"], headers=UA, timeout=12, stream=True)
        if r.status_code != 200:
            return row, None, f"http_{r.status_code}"
        data = r.raw.read(8_000_000 + 1, decode_content=True)
        if len(data) > 8_000_000:
            return row, None, "too_large"
        img = Image.open(io.BytesIO(data)).convert("RGB")
        img.thumbnail((448, 448))
        return row, (img, hashlib.sha256(data).hexdigest()), None
    except Exception as e:  # network or decode
        return row, None, type(e).__name__


def sql_lit(s):
    return "NULL" if s is None else "'" + str(s).replace("'", "''") + "'"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--run", required=True)
    ap.add_argument("--threads", type=int, default=8)
    ap.add_argument("--torch-threads", type=int, default=3)
    ap.add_argument("--batch-rows", type=int, default=1500)
    ap.add_argument("--sleep", type=float, default=0.0, help="pause between download chunks (politeness)")
    a = ap.parse_args()
    torch.set_num_threads(a.torch_threads)
    model, _, preprocess = open_clip.create_model_and_transforms(MODEL_NAME, pretrained=PRETRAINED)
    model.eval()
    tok = open_clip.get_tokenizer(MODEL_NAME)
    keys = list(PROMPTS)
    with torch.no_grad():
        feats = {}
        for k in keys:
            bad, good = PROMPTS[k]
            fb = model.encode_text(tok(bad)); fb = fb / fb.norm(dim=-1, keepdim=True)
            fg = model.encode_text(tok(good)); fg = fg / fg.norm(dim=-1, keepdim=True)
            feats[k] = (fb.mean(0), fg.mean(0))
        text = torch.stack([torch.stack([feats[k][0] / feats[k][0].norm(), feats[k][1] / feats[k][1].norm()]) for k in keys])  # K x 2 x D
    rows = [json.loads(l) for l in open(a.inp) if l.strip()]
    done = set()
    try:
        for l in open(a.out + ".jsonl"):
            done.add(json.loads(l)["image_url"])
    except FileNotFoundError:
        pass
    rows = [r for r in rows if r["image_url"] not in done]
    out = open(a.out + ".jsonl", "a")
    err = open(a.out + ".errors.jsonl", "a")
    t0, n_ok, n_err = time.time(), 0, 0
    chunk = 64
    with ThreadPoolExecutor(a.threads) as ex:
        for i in range(0, len(rows), chunk):
            got = list(ex.map(fetch, rows[i:i + chunk]))
            ok = [(r, x) for r, x, e in got if x is not None]
            for r, x, e in got:
                if x is None:
                    n_err += 1
                    err.write(json.dumps({"image_url": r["image_url"], "vehicle_id": r["vehicle_id"], "error": e}) + "\n")
            if ok:
                with torch.no_grad():
                    imgs = torch.stack([preprocess(x[0]) for _, x in ok])
                    f = model.encode_image(imgs); f = f / f.norm(dim=-1, keepdim=True)
                    logits = 100.0 * torch.einsum("nd,kcd->nkc", f, text)
                    p_bad = logits.softmax(-1)[..., 0]  # N x K
                for (r, x), pb in zip(ok, p_bad.tolist()):
                    scores = {k: round(v, 4) for k, v in zip(keys, pb)}
                    top = max(scores, key=scores.get)
                    out.write(json.dumps({"vehicle_id": r["vehicle_id"], "image_id": r.get("image_id"), "image_url": r["image_url"],
                                          "finding_key": top, "score": scores[top], "scores": scores,
                                          "provenance": {"prompt_sha": PROMPT_SHA, "image_sha256": x[1],
                                                         "fetched_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                                                         "set": r.get("set")}}) + "\n")
                    n_ok += 1
            out.flush(); err.flush()
            if (i // chunk) % 20 == 0:
                rate = n_ok / max(time.time() - t0, 1)
                print(json.dumps({"done": i + len(got), "of": len(rows), "ok": n_ok, "err": n_err, "img_per_s": round(rate, 2)}), flush=True)
            if a.sleep:
                time.sleep(a.sleep)
    print(json.dumps({"final": True, "ok": n_ok, "err": n_err, "secs": round(time.time() - t0)}), flush=True)


def write_sql(jsonl, prefix, run, batch_rows):
    """Turn a findings JSONL into INSERT batches: <prefix>.sql000, .sql001 ..."""
    lines = [json.loads(l) for l in open(jsonl) if l.strip()]
    for b in range(0, len(lines), batch_rows):
        vals = []
        for r in lines[b:b + batch_rows]:
            vals.append("(" + ",".join([sql_lit(run), sql_lit(r["vehicle_id"]) + "::uuid",
                                         (sql_lit(r["image_id"]) + "::uuid") if r.get("image_id") else "NULL",
                                         sql_lit(r["image_url"]), sql_lit(r["finding_key"]), str(r["score"]),
                                         sql_lit(json.dumps(r["scores"])) + "::jsonb", sql_lit(RUBRIC), sql_lit(MODEL_DESC),
                                         sql_lit(json.dumps(r["provenance"])) + "::jsonb"]) + ")")
        sql = ("set statement_timeout='60s';\nINSERT INTO public.condition_findings (run_id, vehicle_id, image_id, image_url, finding_key, score, scores, "
               "rubric_version, model, provenance)\nSELECT x.* FROM (VALUES\n" + ",\n".join(vals) +
               "\n) AS x(run_id, vehicle_id, image_id, image_url, finding_key, score, scores, rubric_version, model, provenance)\n"
               "WHERE EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id)\nON CONFLICT (run_id, image_url) DO NOTHING;\n")
        open(f"{prefix}.sql{b // batch_rows:03d}", "w").write(sql)
    return (len(lines) + batch_rows - 1) // batch_rows


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "sql":
        print(write_sql(sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]) if len(sys.argv) > 5 else 1500))
    else:
        main()
