#!/usr/bin/env python3
"""Writes supabase/migrations/<version>_vehicle_visual_assets_resolver.sql from the committed web
catalogues, so Postgres can choose a vehicle's art from make + model + year + body + trim instead of
the app keying on make alone.

Inputs (repo-relative, committed, every file already served under nuke.ag/stacks/makes/):
  nuke_frontend/public/stacks/makes/vehicle-identities.json  dated, evidence-checked lettering/emblems
  nuke_frontend/public/stacks/makes/wordmarks.json           Cardog brand wordmarks (no validity era)

Nothing is generated or redrawn: each row points at an existing file and carries its recorded source,
evidence, license and hash. Cardog marks carry no era; the only date the catalogue proves is the pinned
upstream commit (2026-06-24), so they are recorded as each brand's mark *current at that pin* and the
resolver applies them only to model years >= CURRENT_MARK_FROM_YEAR.

Usage: python3 generate_vehicle_visual_assets_migration.py <repo-root> <version>
"""
import json, os, sys

CURRENT_MARK_FROM_YEAR = 2025   # pin 2026-06-24: model years on sale then are 2025-2027
PIN = "2026-06-24"

def q(v):
    if v is None:
        return "NULL"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return str(v)
    return "'" + str(v).replace("'", "''") + "'"

def arr(xs):
    xs = [x for x in (xs or []) if x]
    if not xs:
        return "'{}'::text[]"
    return "ARRAY[" + ",".join(q(x) for x in xs) + "]::text[]"

def mime(f):
    ext = f.rsplit(".", 1)[-1].lower()
    return {"svg": "image/svg+xml", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp"}.get(ext)

def main(root, version):
    base = os.path.join(root, "nuke_frontend/public/stacks/makes")
    ids = json.load(open(os.path.join(base, "vehicle-identities.json")))
    wms = json.load(open(os.path.join(base, "wordmarks.json")))
    rows = []
    for e in ids:
        role = e.get("role")
        if role not in ("make", "model", "emblem", "variant", "year"):
            continue      # engine art is keyed by engine, not by the car's era
        ys = e.get("years") or [None, None]
        f = e["file"]
        if not os.path.exists(os.path.join(base, f)):
            continue
        rows.append(dict(
            catalogue="vehicle-identities", make=e["make"], models=e.get("models") or [],
            variants=e.get("variants") or [], role=role, year_start=ys[0], year_end=ys[1],
            era_basis="evidenced", file_path="/stacks/makes/" + f, mime=mime(f), tone=e.get("tone"),
            viewport=e.get("viewport"), source_width=e.get("sourceWidth"), source_height=e.get("sourceHeight"),
            headline=e.get("headline") != "library", label=e.get("label") or f.rsplit(".", 1)[0],
            source_url=e.get("source"), evidence_url=e.get("evidence") if isinstance(e.get("evidence"), str) else None,
            license=e.get("license"), sha256_base64=e.get("localSha256Base64") or e.get("sourceSha256Base64"),
            notes=e.get("notes")))
    for w in wms:
        f = w["file"]
        if "-dark" in f or w.get("role") != "wordmark" or not os.path.exists(os.path.join(base, f)):
            continue
        rows.append(dict(
            catalogue="cardog-wordmarks", make=w["brand"], models=[], variants=[], role="make",
            year_start=CURRENT_MARK_FROM_YEAR, year_end=None, era_basis="current_at_pin",
            file_path="/stacks/makes/" + f, mime=mime(f), tone="original", viewport=None,
            source_width=None, source_height=None, headline=True, label=w["brand"] + " wordmark",
            source_url=w.get("source"), evidence_url=None, license=w.get("license"),
            sha256_base64=w.get("localSha256Base64"),
            notes=f"Brand mark current at the pinned upstream commit ({PIN}); no earlier validity is recorded."))

    cols = ["catalogue", "make", "models", "variants", "role", "year_start", "year_end", "era_basis", "file_path",
            "mime", "tone", "viewport", "source_width", "source_height", "headline", "label", "source_url",
            "evidence_url", "license", "sha256_base64", "notes"]
    values = []
    for r in rows:
        values.append("  (" + ", ".join(arr(r[c]) if c in ("models", "variants") else q(r[c]) for c in cols) + ")")

    sql = open(os.path.join(os.path.dirname(__file__), "vehicle_visual_assets_resolver.sql.in")).read()
    sql = sql.replace("{{COLUMNS}}", ", ".join(cols)).replace("{{VALUES}}", ",\n".join(values))
    sql = sql.replace("{{ROWS}}", str(len(rows))).replace("{{PIN}}", PIN)
    out = os.path.join(root, f"supabase/migrations/{version}_vehicle_visual_assets_resolver.sql")
    open(out, "w").write(sql)
    print(out, len(rows), "rows")

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
