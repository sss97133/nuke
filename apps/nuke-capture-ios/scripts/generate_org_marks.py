#!/usr/bin/env python3
"""Bundle every organization's logo set (nuke_frontend/public/org-marks) as one image per house, light and dark.

The system picks the version for the colour scheme it is drawn in. Tiles (own_ground) are left out: a tile is already a
button-shaped picture and organization_mark_placements keeps it out of controls, rows and photos, so the app prints the name.
Run with --check to compare without writing.
"""
import json, shutil, sys, tempfile
from filecmp import dircmp
from pathlib import Path

APP = Path(__file__).resolve().parents[1]
WEB = APP.parents[1] / "nuke_frontend/public/org-marks"
OUT = APP / "Sources/Assets.xcassets/OrgMarks"
DARK = [{"appearance": "luminosity", "value": "dark"}]


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")


def build(root):
    houses = {}
    for row in json.loads((WEB / "org-marks.json").read_text()):
        if not row["own_ground"]:
            houses.setdefault(row["mark_key"], {})[row["ground"]] = Path(row["file_path"]).name
    root.mkdir(parents=True)
    write_json(root / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    for mark, files in houses.items():
        folder = root / f"OrgMark-{mark}.imageset"
        folder.mkdir()
        images = [{"idiom": "universal", "filename": files.get("light") or files["any"]}]
        if "dark" in files:
            images.append({"idiom": "universal", "filename": files["dark"], "appearances": DARK})
        for image in images:
            shutil.copyfile(WEB / image["filename"], folder / image["filename"])
        write_json(folder / "Contents.json", {
            "images": images, "info": {"author": "xcode", "version": 1},
            "properties": {"template-rendering-intent": "original",
                           **({"preserves-vector-representation": True} if images[0]["filename"].endswith(".svg") else {})}})
    return len(houses)


def differs(a, b):
    c = dircmp(a, b)
    return bool(c.left_only or c.right_only or c.diff_files or c.funny_files) or any(differs(a / d, b / d) for d in c.common_dirs)


with tempfile.TemporaryDirectory() as tmp:
    fresh = Path(tmp) / "OrgMarks"
    count = build(fresh)
    if "--check" in sys.argv:
        if not OUT.is_dir() or differs(fresh, OUT):
            sys.exit("OrgMarks is out of date: run scripts/generate_org_marks.py")
    else:
        shutil.rmtree(OUT, ignore_errors=True)
        shutil.copytree(fresh, OUT)
print(f"OrgMarks: {count} houses")
