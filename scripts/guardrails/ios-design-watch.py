#!/usr/bin/env python3
"""Weekly / beta-cycle iOS design watch.

Fetches public RSS (no paid services) and prints a checklist of new Apple
design/SDK items to diff against apps/nuke-capture-ios.

Sources (see docs/design/NATIVE_FIRST.md):
  - Apple Developer YouTube: https://www.youtube.com/feeds/videos.xml?channel_id=UCwrVwiJllwhJUKXKmjLcckQ
  - Apple Developer News:    https://developer.apple.com/news/rss/news.rss
  - Apple platform releases: https://developer.apple.com/news/releases/rss/releases.rss
  - SwiftUI updates page:    https://developer.apple.com/documentation/Updates/SwiftUI
    (HTML; listed here as a manual check — this script does not scrape it)

Usage:
  scripts/guardrails/ios-design-watch.py
  scripts/guardrails/ios-design-watch.py --days 10

Output is markdown to stdout. Spends nothing. Does not open issues or PRs.
"""
from __future__ import annotations

import argparse
import datetime as dt
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET

FEEDS = [
    ("Apple Developer YouTube", "https://www.youtube.com/feeds/videos.xml?channel_id=UCwrVwiJllwhJUKXKmjLcckQ"),
    ("Apple Developer News", "https://developer.apple.com/news/rss/news.rss"),
    ("Apple platform releases", "https://developer.apple.com/news/releases/rss/releases.rss"),
]

KEYWORDS = re.compile(
    r"liquid\s*glass|swiftui|human interface|hig|design system|sf symbols|"
    r"ios\s*\d+|ipados|sdk|xcode|glass effect|tab bar|toolbar|dynamic type|"
    r"accessibility|material",
    re.I,
)

NS = {
    "atom": "http://www.w3.org/2005/Atom",
    "yt": "http://www.youtube.com/xml/schemas/2015",
    "dc": "http://purl.org/dc/elements/1.1/",
}

# Apple RSS uses zone abbreviations (PST/PDT) that datetime.strptime %Z rejects.
_ZONES = {
    "UTC": "+0000", "GMT": "+0000",
    "PST": "-0800", "PDT": "-0700",
    "MST": "-0700", "MDT": "-0600",
    "CST": "-0600", "CDT": "-0500",
    "EST": "-0500", "EDT": "-0400",
}


def fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "NukeIOSDesignWatch/1.0"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read()


def parse_date(text: str | None) -> dt.datetime | None:
    if not text:
        return None
    text = text.strip()
    if text.endswith("Z") and "T" in text and not text.endswith("+0000"):
        text = text[:-1] + "+0000"
    for name, off in _ZONES.items():
        if text.endswith(" " + name):
            text = text[: -len(name)] + off
            break
    # drop fractional seconds in atom timestamps: 2026-11-19T13:00:00.000+0000
    text = re.sub(r"(\d{2}:\d{2}:\d{2})\.\d+", r"\1", text)
    for fmt in (
        "%Y-%m-%dT%H:%M:%S%z",
        "%a, %d %b %Y %H:%M:%S %z",
        "%a, %d %b %Y %H:%M:%S%z",
        "%Y-%m-%dT%H:%M:%S",
    ):
        try:
            d = dt.datetime.strptime(text, fmt)
            if d.tzinfo is None:
                d = d.replace(tzinfo=dt.timezone.utc)
            return d
        except ValueError:
            continue
    return None


def entries(xml_bytes: bytes):
    root = ET.fromstring(xml_bytes)
    for item in root.findall("./channel/item"):
        title = (item.findtext("title") or "").strip()
        link = (item.findtext("link") or "").strip()
        date = parse_date(item.findtext("pubDate") or item.findtext("dc:date", default="", namespaces=NS))
        yield title, link, date
    for item in root.findall("atom:entry", NS):
        title = (item.findtext("atom:title", default="", namespaces=NS) or "").strip()
        link = ""
        for el in item.findall("atom:link", NS):
            href = el.attrib.get("href") or ""
            if href and (el.attrib.get("rel") in (None, "alternate") or not link):
                link = href
        date = parse_date(
            item.findtext("atom:published", default="", namespaces=NS)
            or item.findtext("atom:updated", default="", namespaces=NS)
        )
        yield title, link, date


def main(argv=None):
    p = argparse.ArgumentParser()
    p.add_argument("--days", type=int, default=10, help="Look back this many days (default 10).")
    args = p.parse_args(argv)
    cutoff = dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=args.days)
    today = dt.date.today().isoformat()
    print(f"# iOS design watch — {today}")
    print()
    print(
        f"Lookback: {args.days} days. Manual companion: "
        "[SwiftUI updates](https://developer.apple.com/documentation/Updates/SwiftUI) "
        "and the [HIG](https://developer.apple.com/design/human-interface-guidelines)."
    )
    print()
    print(
        "For each hit: does Nuke already use the system API? If yes, no work. "
        "If we reimplemented it, add a checklist item and a lint exception only if we must keep the custom path."
    )
    print()
    for name, url in FEEDS:
        print(f"## {name}")
        print()
        try:
            items = list(entries(fetch(url)))
        except Exception as e:
            print(f"_Failed to fetch {url}: {e}_")
            print()
            continue
        hits = []
        for title, link, date in items:
            if date and date < cutoff:
                continue
            if not date:
                continue
            blob = f"{title} {link}"
            if not KEYWORDS.search(blob):
                continue
            hits.append((date, title, link))
        if not hits:
            print("_No keyword-matching items in the lookback window._")
            print()
            continue
        hits.sort(key=lambda x: x[0], reverse=True)
        for date, title, link in hits:
            when = date.date().isoformat()
            print(f"- [ ] {when} — [{title}]({link})")
            print(
                "      Check: system component first? glass on the control layer only? "
                "Dynamic Type / semantic color / accessibility still free?"
            )
        print()
    print("## Always (every cycle)")
    print()
    print("- [ ] Build with the latest stable Xcode (`ios-build.yml` already selects `latest-stable`) on the latest iOS simulator and screenshot Library, Garage, Explore (card), Profile, Work.")
    print("- [ ] Compare system tab bar, sheets, toggles, sliders, and toolbars against Apple's latest HIG Materials / Liquid Glass examples — custom overlays should not be covering them.")
    print("- [ ] Run `scripts/guardrails/ios-native-first.py` and burn down at least one baseline count if any new system API retires a custom path.")
    print("- [ ] If a new iOS / Xcode beta shipped, fill the per-release checklist in `docs/design/NATIVE_FIRST.md`.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
