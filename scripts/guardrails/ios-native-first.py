#!/usr/bin/env python3
"""Ratcheting lint for iOS 'native first' design rules.

Scans apps/nuke-capture-ios/Sources for patterns that freeze a custom look
and stop the app from picking up iOS SDK updates (Liquid Glass, Dynamic Type,
semantic colors, system materials).

Usage:
  scripts/guardrails/ios-native-first.py              # table + ratchet check
  scripts/guardrails/ios-native-first.py --json       # counts only
  scripts/guardrails/ios-native-first.py --list RULE  # file:line for one rule
  scripts/guardrails/ios-native-first.py --write-baseline

Exit 1 when any rule count exceeds scripts/ci/ios-native-first-baseline.json.
A PR may lower a count, never raise it. See docs/design/NATIVE_FIRST.md.

An end-of-line comment `// native-first-allow: reason` exempts that line
(for earned data color such as the heat ramp, or a documented exception).
"""
from __future__ import annotations

import argparse, json, re, sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "apps/nuke-capture-ios/Sources"
BASE = ROOT / "scripts/ci/ios-native-first-baseline.json"
ALLOW = re.compile(r"native-first-allow:")
# A glass effect names the button or bar it draws. Everything unnamed is counted, and the floor is 0.
GLASS_CONTROL = re.compile(r"//\s*glass-control:\s*\S")

# rule -> compiled regex (applied to a code line with comments stripped for
# trailing // comments only; block comments left as-is to stay simple).
RULES = {
    "no-color-hex": re.compile(
        r"""Color\s*\(\s*hex\s*:|UIColor\s*\(\s*hex\s*:|init\s*\(\s*hex\s*:"""
    ),
    "no-rgb-literal": re.compile(
        r"""(?:Color|UIColor)\s*\(\s*(?:red|white|hue)\s*:"""
    ),
    "no-fixed-font-size": re.compile(
        r"""(?:Font\s*\.)?system\s*\(\s*size\s*:"""
    ),
    "no-custom-shadow": re.compile(r"""\.shadow\s*\("""),
    "no-custom-blur": re.compile(
        r"""\.blur\s*\(\s*radius|UIBlurEffect|UIVisualEffectView"""
    ),
    "glass-only-on-controls": re.compile(r"""\.glassEffect\s*\("""),
    "no-hand-rolled-tab-bar": re.compile(
        r"""UITabBarAppearance|UITabBar\.appearance|struct\s+\w*TabBar\b"""
    ),
}

RULE_NOTES = {
    "no-color-hex": "Use semantic colors (Color.primary, Color(.label), asset colors). Heat-ramp data color needs // native-first-allow.",
    "no-rgb-literal": "Same as no-color-hex: no Color(red:)/Color(white:)/Color(hue:) outside an allowed line.",
    "no-fixed-font-size": "Use Dynamic Type text styles (.headline, .body, .caption, Font.nuke*) not Font.system(size:).",
    "no-custom-shadow": "System materials and .glassEffect provide depth. Do not attach a hand-rolled .shadow().",
    "no-custom-blur": "Use .glassEffect / system materials, not .blur(radius:) or UIVisualEffectView.",
    "glass-only-on-controls": "Glass is for buttons and bars; content is solid (nukeSurface, nukePlate). Name the control: // glass-control: what it is.",
    "no-hand-rolled-tab-bar": "Use SwiftUI TabView. Do not reimplement a tab bar or skin UITabBarAppearance.",
}


def strip_trailing_comment(line: str) -> str:
    # Keep "http://" and #hex in strings; only strip a Swift // comment.
    in_str = False
    q = None
    i = 0
    while i < len(line):
        c = line[i]
        if not in_str and line[i:i+2] == "//":
            return line[:i]
        if not in_str and c in ('"', "'"):
            in_str, q = True, c
        elif in_str and c == "\\" and i + 1 < len(line):
            i += 2
            continue
        elif in_str and c == q:
            in_str = False
        i += 1
    return line


def iter_swift():
    if not SRC.is_dir():
        return
    for path in sorted(SRC.rglob("*.swift")):
        yield path


def collect():
    counts = {k: 0 for k in RULES}
    sites = {k: [] for k in RULES}
    for path in iter_swift():
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        for lineno, raw in enumerate(text.splitlines(), 1):
            if ALLOW.search(raw):
                continue
            code = strip_trailing_comment(raw)
            for rule, rx in RULES.items():
                if rule == "glass-only-on-controls" and GLASS_CONTROL.search(raw):
                    continue
                if rx.search(code):
                    counts[rule] += 1
                    sites[rule].append(f"{rel}:{lineno}")
    return counts, sites


def load_baseline():
    if not BASE.exists():
        return None
    data = json.loads(BASE.read_text())
    return data.get("rules") or data


def write_baseline(counts):
    payload = {
        "generated": __import__("datetime").date.today().isoformat(),
        "note": (
            "Ratchet floor for scripts/guardrails/ios-native-first.py. "
            "The gate fails only when a count EXCEEDS these. Burn down, then lower the floor. Never raise."
        ),
        "rules": counts,
    }
    BASE.parent.mkdir(parents=True, exist_ok=True)
    BASE.write_text(json.dumps(payload, indent=2) + "\n")


def main(argv=None):
    p = argparse.ArgumentParser()
    p.add_argument("--json", action="store_true")
    p.add_argument("--list", metavar="RULE")
    p.add_argument("--write-baseline", action="store_true")
    args = p.parse_args(argv)
    counts, sites = collect()

    if args.write_baseline:
        write_baseline(counts)
        print(f"Wrote {BASE} {counts}")
        return 0

    if args.json:
        print(json.dumps(counts, indent=2, sort_keys=True))
        return 0

    if args.list:
        rule = args.list
        if rule not in RULES:
            print(f"unknown rule {rule}; choose from: {', '.join(RULES)}", file=sys.stderr)
            return 2
        for site in sites[rule]:
            print(site)
        return 0

    width = max(len(k) for k in RULES)
    print("iOS native-first lint (apps/nuke-capture-ios/Sources)")
    for rule, n in counts.items():
        print(f"  {n:5d}  {rule:<{width}}  {RULE_NOTES[rule]}")
    print(f"  {sum(counts.values()):5d}  total")

    base = load_baseline()
    if not base:
        print(f"No baseline at {BASE}; run with --write-baseline.", file=sys.stderr)
        return 1
    failed = False
    for rule, n in counts.items():
        floor = int(base.get(rule, 0))
        if n > floor:
            print(f"REGRESSED {rule}: {n} > baseline {floor} (added {n - floor})", file=sys.stderr)
            failed = True
        elif n < floor:
            print(f"improved {rule}: {n} < baseline {floor} — lower the floor in {BASE.name}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
