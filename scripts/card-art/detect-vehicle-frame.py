#!/usr/bin/env python3
"""Card art frame geometry: where the vehicle sits in each photo, whether people are in it, what kind of shot it is
and its pixel size, written to vehicle_images (bbox, pixel_width, pixel_height, people_present, view_class,
shot_type, frame_read_by, frame_read_run, frame_read_at; migration 20261208215000).

Why: the trading card crops its art from the vehicle box (iOS CardArtGate). Without a box the card guessed and cut
cars in half. Owner request 2026-12-08. Runs on the box or any CPU: one open model, YOLOv8n exported to ONNX (12.8 MB,
COCO classes), through onnxruntime. No API key, no metered call, never the BYOK image-analysis loop.

Input: JSON lines {"id", "image_url", "angle"?} on stdin or --in. Output: SQL (--out-sql, batched UPDATEs that only
fill rows still unmeasured) and, with SUPABASE_DB_URL set and --apply, the same SQL through psql in batches. Each
UPDATE touches at most --batch rows, so every statement is well under 55 s.

  python3 scripts/card-art/detect-vehicle-frame.py --in rows.jsonl --out-sql out.sql [--apply] [--workers 8]

Selecting rows (live cards first): see scripts/card-art/live-card-photos.sql.
"""
import argparse, concurrent.futures as cf, hashlib, io, json, os, re, sys, time, urllib.request, uuid
import numpy as np
from PIL import Image, ImageOps

MODEL_URL = "https://huggingface.co/Kalray/yolov8/resolve/main/yolov8n.onnx"
MODEL_SHA256 = "65158dad735be799c2466fa15e260c09558080bd530b42a8d0c3d1b419afd8b5"
READER = "yolov8n-onnx@detect-vehicle-frame/1"
VEHICLE = {2: "car", 3: "motorcycle", 5: "bus", 7: "truck"}  # COCO ids
PERSON = 0
VEHICLE_CONF = 0.30
PERSON_CONF = 0.30          # errs toward true: a missed person is a privacy leak, a false one only loses a candidate
PERSON_MIN_AREA = 0.0015    # a person smaller than this share of the frame is a speck (a reflection, a far pedestrian)
EDGE = 0.01                 # a box within 1% of an edge touches it
SIDE = 640

# The existing angle vocabularies (vehicle_images.angle / ai_detected_angle) mapped to view_class.
ANGLE_TO_VIEW = {
    "exterior_front": "front", "front": "front", "front_center": "front",
    "front_3quarter_driver": "front_three_quarter", "front_3quarter_passenger": "front_three_quarter",
    "front_three_quarter": "front_three_quarter", "exterior_front_three_quarter": "front_three_quarter",
    "exterior_side": "side", "driver_side": "side", "passenger_side": "side", "side": "side", "profile": "side",
    "rear_3quarter_driver": "rear_three_quarter", "rear_3quarter_passenger": "rear_three_quarter",
    "rear_three_quarter": "rear_three_quarter", "exterior_rear_three_quarter": "rear_three_quarter",
    "exterior_rear": "rear", "rear": "rear", "rear_center": "rear",
}


def model_path():
    d = os.environ.get("CARD_ART_MODEL_DIR", os.path.expanduser("~/.cache/nuke-card-art"))
    p = os.path.join(d, "yolov8n.onnx")
    if not os.path.exists(p):
        os.makedirs(d, exist_ok=True)
        urllib.request.urlretrieve(MODEL_URL, p + ".part")
        os.replace(p + ".part", p)
    if hashlib.sha256(open(p, "rb").read()).hexdigest() != MODEL_SHA256:
        sys.exit(f"model checksum mismatch at {p}")
    return p


def fetch(url, timeout=30):
    req = urllib.request.Request(url, headers={"User-Agent": "nuke-card-art/1"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def letterbox(img):
    w, h = img.size
    s = SIDE / max(w, h)
    nw, nh = round(w * s), round(h * s)
    canvas = Image.new("RGB", (SIDE, SIDE), (114, 114, 114))
    px, py = (SIDE - nw) // 2, (SIDE - nh) // 2
    canvas.paste(img.resize((nw, nh), Image.BILINEAR), (px, py))
    x = np.asarray(canvas, dtype=np.float32).transpose(2, 0, 1)[None] / 255.0
    return x, s, px, py


def nms(boxes, scores, iou=0.5):
    order = scores.argsort()[::-1]
    keep = []
    while order.size:
        i = order[0]; keep.append(i)
        xx1 = np.maximum(boxes[i, 0], boxes[order[1:], 0]); yy1 = np.maximum(boxes[i, 1], boxes[order[1:], 1])
        xx2 = np.minimum(boxes[i, 2], boxes[order[1:], 2]); yy2 = np.minimum(boxes[i, 3], boxes[order[1:], 3])
        inter = np.clip(xx2 - xx1, 0, None) * np.clip(yy2 - yy1, 0, None)
        a = (boxes[:, 2] - boxes[:, 0]) * (boxes[:, 3] - boxes[:, 1])
        order = order[1:][inter / (a[i] + a[order[1:]] - inter + 1e-9) < iou]
    return keep


def detect(session, img):
    """Detections as (class_id, conf, x1, y1, x2, y2) normalised to the image."""
    w, h = img.size
    x, s, px, py = letterbox(img)
    p = session.run(None, {session.get_inputs()[0].name: x})[0][0].T  # (8400, 84)
    cls = p[:, 4:].argmax(1); conf = p[:, 4:].max(1)
    m = conf >= min(VEHICLE_CONF, PERSON_CONF)
    p, cls, conf = p[m], cls[m], conf[m]
    if not len(p):
        return []
    cx, cy, bw, bh = p[:, 0], p[:, 1], p[:, 2], p[:, 3]
    b = np.stack([(cx - bw / 2 - px) / s / w, (cy - bh / 2 - py) / s / h, (cx + bw / 2 - px) / s / w, (cy + bh / 2 - py) / s / h], 1)
    b = np.clip(b, 0, 1)
    out = []
    for c in set(cls.tolist()):
        idx = np.where(cls == c)[0]
        for k in nms(b[idx], conf[idx]):
            j = idx[k]
            out.append((int(c), float(conf[j]), *map(float, b[j])))
    return out


def judge(dets, angle):
    """The row's frame geometry from detections. Pure: tested in detect_vehicle_frame_test.py."""
    people = any(c == PERSON and f >= PERSON_CONF and (x2 - x1) * (y2 - y1) >= PERSON_MIN_AREA for c, f, x1, y1, x2, y2 in dets)
    vs = [d for d in dets if d[0] in VEHICLE and d[1] >= VEHICLE_CONF]
    view = ANGLE_TO_VIEW.get((angle or "").lower())
    if not vs:
        return dict(bbox=None, people_present=people, shot_type="no_vehicle", view_class=view or "unknown")
    # the subject: the largest vehicle, weighted by confidence
    c, f, x1, y1, x2, y2 = max(vs, key=lambda d: (d[4] - d[2]) * (d[5] - d[3]) * (0.5 + d[1]))
    touches = sum([x1 <= EDGE, y1 <= EDGE, x2 >= 1 - EDGE, y2 >= 1 - EDGE])
    area = (x2 - x1) * (y2 - y1)
    if touches >= 3 or area >= 0.85:
        shot = "detail"
    elif touches:
        shot = "partial_vehicle"
    else:
        shot = "whole_vehicle"
    bbox = {"x1": round(x1, 4), "y1": round(y1, 4), "x2": round(x2, 4), "y2": round(y2, 4), "conf": round(f, 3), "class": VEHICLE[c]}
    return dict(bbox=bbox, people_present=people, shot_type=shot, view_class=view or "unknown")


def q(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return str(v)
    return "'" + str(v).replace("'", "''") + "'"


def update_sql(results, run):
    vals = ",\n".join(
        f"({q(r['id'])}::uuid, {q(json.dumps(r['bbox']) if r['bbox'] else None)}::jsonb, {r['pixel_width']}, {r['pixel_height']}, "
        f"{q(r['people_present'])}, {q(r['view_class'])}, {q(r['shot_type'])})" for r in results)
    return (f"UPDATE public.vehicle_images vi SET bbox = v.bbox, pixel_width = v.w, pixel_height = v.h, people_present = v.p, "
            f"view_class = v.vc, shot_type = v.st, frame_read_by = {q(READER)}, frame_read_run = {q(run)}, frame_read_at = now()\n"
            f"FROM (VALUES\n{vals}) AS v(id, bbox, w, h, p, vc, st)\nWHERE vi.id = v.id AND vi.frame_read_at IS NULL AND vi.bbox IS NULL;\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp")
    ap.add_argument("--out-sql", required=True)
    ap.add_argument("--apply", action="store_true", help="run each batch through psql \"$SUPABASE_DB_URL\"")
    ap.add_argument("--batch", type=int, default=200)
    ap.add_argument("--workers", type=int, default=8)
    a = ap.parse_args()
    import onnxruntime as ort
    so = ort.SessionOptions(); so.intra_op_num_threads = max(1, (os.cpu_count() or 2) - 1)
    session = ort.InferenceSession(model_path(), so, providers=["CPUExecutionProvider"])
    rows = [json.loads(l) for l in (open(a.inp) if a.inp else sys.stdin) if l.strip()]
    if os.path.exists(a.out_sql):  # resume: rows already written to the output are not read again
        seen = set(re.findall(r"\('([0-9a-f-]{36})'::uuid", open(a.out_sql).read()))
        rows = [r for r in rows if r["id"] not in seen]
    run = f"frame-{time.strftime('%Y%m%dT%H%M%S', time.gmtime())}-{uuid.uuid4().hex[:6]}"
    print(f"run {run}: {len(rows)} photos", file=sys.stderr)
    done, failed, buf = 0, 0, []
    out = open(a.out_sql, "a")

    def flush():
        nonlocal buf
        if not buf:
            return
        sql = update_sql(buf, run)
        out.write(sql); out.flush()
        if a.apply:
            import subprocess
            subprocess.run(["psql", os.environ["SUPABASE_DB_URL"], "-v", "ON_ERROR_STOP=1", "-q", "-c", "SET statement_timeout = '50s'", "-c", sql], check=True)
        buf = []

    # downloads in threads, at most 2 x workers in flight (bounded memory); inference on this thread
    def handle(r, fu):
        nonlocal done, failed
        try:
            img = ImageOps.exif_transpose(Image.open(io.BytesIO(fu.result()))).convert("RGB")
            g = judge(detect(session, img), r.get("angle"))
            g.update(id=r["id"], pixel_width=img.size[0], pixel_height=img.size[1])
            buf.append(g); done += 1
        except Exception as e:  # an unreadable photo stays unmeasured (NULL), never guessed
            failed += 1
            print(f"skip {r['id']}: {type(e).__name__}: {e}", file=sys.stderr)
        if len(buf) >= a.batch:
            flush()
        if (done + failed) % 250 == 0:
            print(f"{done} measured, {failed} skipped", file=sys.stderr)

    with cf.ThreadPoolExecutor(a.workers) as ex:
        pending, it = {}, iter(rows)
        while True:
            while len(pending) < 2 * a.workers:
                r = next(it, None)
                if r is None:
                    break
                pending[ex.submit(fetch, r["image_url"])] = r
            if not pending:
                break
            finished, _ = cf.wait(pending, return_when=cf.FIRST_COMPLETED)
            for fu in finished:
                handle(pending.pop(fu), fu)
    flush()
    print(json.dumps({"run": run, "measured": done, "skipped": failed}))


if __name__ == "__main__":
    main()
