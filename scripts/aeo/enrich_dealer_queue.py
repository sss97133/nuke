#!/usr/bin/env python3
"""Enrich aeo_new_dealers_weekly CSV rows from public sources only.

Sources, and only these:

  * Exact organizations / bat_seller_monitors values already on the input
    row (copied by aeo_new_dealers_weekly). The match method is taken from
    contact_match_via. This script does not query or write the database.
  * The dealer's public BaT member page,
    https://bringatrailer.com/member/<handle>/, for labeled fields the
    dealer published (Location, Website, Email, Phone).

Rules: no login, no outreach, no production writes, no invented or
pattern-guessed emails or phones. Comments, listings, and page chrome are
not sources. Every filled field carries provenance (source URL, fetched_at,
match method, confidence).

Usage:
  python3 scripts/aeo/enrich_dealer_queue.py \\
    --input dealer-queue.csv --output dealer-queue-enriched.csv

  # Re-parse already-fetched pages (polite when a directory of HTML exists):
  python3 scripts/aeo/enrich_dealer_queue.py \\
    --input dealer-queue.csv --output out.csv --html-dir ./bat-members
"""

from __future__ import annotations

import argparse
import csv
import json
import random
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from html import unescape
from pathlib import Path
from typing import Any
from urllib.parse import quote, urljoin, urlparse

BAT_MEMBER = "https://bringatrailer.com/member/{handle}/"
DEFAULT_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)
DEFAULT_DELAY = 2.5
LABEL_ALIASES = {
    "location": "location",
    "website": "website",
    "url": "website",
    "web site": "website",
    "email": "email",
    "e-mail": "email",
    "phone": "phone",
    "telephone": "phone",
    "tel": "phone",
}
BAT_HOSTS = {"bringatrailer.com", "www.bringatrailer.com"}
FIELD_KEYS = ("website", "email", "phone", "location")
# A row is outreach-reachable only with a published website, email, or phone.
# Location alone is cited but not a send address.
REACHABLE_KEYS = ("website", "email", "phone")
PROVENANCE_SUFFIXES = ("source_url", "fetched_at", "match_method", "confidence")
ORG_METHODS = {
    "organizations": "organizations_exact_name",
    "bat_seller_monitors": "bat_seller_monitors",
}
HIGH = "high"
LABEL_METHOD = "bat_member_page_labeled_field"

EMAIL_RE = re.compile(r"^[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}$", re.I)
HTTP_URL_RE = re.compile(r"https?://[^\s<>\"']+", re.I)
WWW_HOST_RE = re.compile(r"^(www\.[A-Z0-9.\-]+\.[A-Z]{2,})(/\S*)?$", re.I)

PROFILE_RE = re.compile(
    r'(?is)<div class="profile-container">(.*?)'
    r'(?:<div class="profile-sections-container">|\Z)'
)
LOGIN_RE = re.compile(r'data-user-login="([^"]+)"')
H1_RE = re.compile(r'(?is)<h1\b[^>]*>(.*?)</h1>')
TITLE_RE = re.compile(r"(?is)<title\b[^>]*>(.*?)</title>")
LABELED_RE = re.compile(
    r"(?is)<strong>\s*([^:<]{1,40}):\s*</strong>\s*(?:<br\s*/?>)?\s*"
    r"(?:<p\b[^>]*>)?(.*?)(?:</p>|(?=</div>))"
)
HREF_RE = re.compile(r'(?is)<a\b[^>]*href="([^"]+)"')
TAG_RE = re.compile(r"<[^>]+>")
HTTP_STATUS_RE = re.compile(r"^HTTP/\S+\s+(\d+)", re.M)
DATE_RE = re.compile(r"(?im)^date:\s*(.+)$")


def utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def iso_utc(dt: datetime) -> str:
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def strip_tags(html: str) -> str:
    text = unescape(TAG_RE.sub(" ", html or ""))
    return re.sub(r"\s+", " ", text).strip()


def member_url(handle: str) -> str:
    return BAT_MEMBER.format(handle=quote(handle.strip(), safe=""))


def is_bat_host(url: str) -> bool:
    host = (urlparse(url).hostname or "").lower().lstrip(".")
    return host in BAT_HOSTS or host.endswith(".bringatrailer.com")


def allowed_member_redirect(url: str) -> bool:
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        return False
    if not is_bat_host(url):
        return False
    path = parsed.path or "/"
    return path.startswith("/member/")


def extract_profile_info_html(page_html: str) -> str | None:
    match = PROFILE_RE.search(page_html or "")
    return match.group(1) if match else None


def parse_labeled_fields(profile_html: str) -> dict[str, dict[str, Any]]:
    """Return the first occurrence of each known labeled field in the profile chrome."""
    found: dict[str, dict[str, Any]] = {}
    for raw_label, raw_value in LABELED_RE.findall(profile_html or ""):
        key = LABEL_ALIASES.get(re.sub(r"\s+", " ", raw_label).strip().lower())
        if not key or key in found:
            continue
        hrefs = [unescape(h) for h in HREF_RE.findall(raw_value)]
        found[key] = {"text": strip_tags(raw_value), "hrefs": hrefs}
    return found


def clean_website(fields: dict[str, dict[str, Any]]) -> str | None:
    data = fields.get("website")
    if not data:
        return None
    candidates: list[str] = []
    for href in data.get("hrefs") or []:
        candidates.append(href.strip())
    text = (data.get("text") or "").strip()
    if text:
        http = HTTP_URL_RE.search(text)
        if http:
            candidates.append(http.group(0).rstrip(".,);"))
        elif WWW_HOST_RE.match(text):
            candidates.append("https://" + text)
    for raw in candidates:
        if raw.lower().startswith("mailto:"):
            continue
        if raw.lower().startswith("tel:"):
            continue
        if not raw.lower().startswith("http://") and not raw.lower().startswith("https://"):
            continue
        parsed = urlparse(raw)
        if parsed.scheme not in ("http", "https"):
            continue
        if not parsed.netloc:
            continue
        if is_bat_host(raw):
            continue
        return raw
    return None


def clean_email(fields: dict[str, dict[str, Any]], profile_html: str) -> str | None:
    data = fields.get("email")
    candidates: list[str] = []
    if data:
        for href in data.get("hrefs") or []:
            if href.lower().startswith("mailto:"):
                candidates.append(href.split(":", 1)[1].split("?", 1)[0])
        if data.get("text"):
            candidates.append(data["text"])
    # mailto in the profile chrome only, never in comments or listings.
    for href in HREF_RE.findall(profile_html or ""):
        href = unescape(href)
        if href.lower().startswith("mailto:"):
            candidates.append(href.split(":", 1)[1].split("?", 1)[0])
    for raw in candidates:
        email = unescape(raw).strip().strip(".,;<>")
        if not EMAIL_RE.match(email):
            continue
        host = email.rsplit("@", 1)[-1].lower()
        if host in BAT_HOSTS or host.endswith(".bringatrailer.com"):
            continue
        return email
    return None


def clean_phone(fields: dict[str, dict[str, Any]], profile_html: str) -> str | None:
    data = fields.get("phone")
    candidates: list[str] = []
    if data:
        for href in data.get("hrefs") or []:
            if href.lower().startswith("tel:"):
                candidates.append(href.split(":", 1)[1])
        if data.get("text"):
            candidates.append(data["text"])
    for href in HREF_RE.findall(profile_html or ""):
        href = unescape(href)
        if href.lower().startswith("tel:"):
            candidates.append(href.split(":", 1)[1])
    for raw in candidates:
        phone = unescape(raw).strip()
        phone = re.sub(r"^tel:\s*", "", phone, flags=re.I).strip()
        # Keep the published text if it contains at least six digits; never invent a number.
        digits = re.sub(r"\D", "", phone)
        if len(digits) >= 6 and phone:
            return phone
    return None


def clean_location(fields: dict[str, dict[str, Any]]) -> str | None:
    data = fields.get("location")
    text = (data or {}).get("text") or ""
    text = text.strip()
    return text or None


def handle_matches(profile_html: str, handle: str) -> bool:
    expected = (handle or "").strip().lower()
    if not expected:
        return False
    login = LOGIN_RE.search(profile_html or "")
    if login and login.group(1).strip().lower() == expected:
        return True
    heading = strip_tags(H1_RE.search(profile_html or "").group(1) if H1_RE.search(profile_html or "") else "")
    return heading.lower() == expected


def parse_bat_member_html(page_html: str, handle: str, source_url: str, fetched_at: str) -> dict[str, Any]:
    """Parse a public member page. Returns fetch_status and any labeled fields."""
    title = strip_tags(TITLE_RE.search(page_html or "").group(1) if TITLE_RE.search(page_html or "") else "")
    profile = extract_profile_info_html(page_html or "")
    result: dict[str, Any] = {
        "fetch_status": "ok",
        "member_page_url": source_url,
        "fetched_at": fetched_at,
        "fields": {},
    }
    if not profile:
        result["fetch_status"] = "not_found"
        result["error"] = "no profile-container"
        return result
    if not handle_matches(profile, handle):
        result["fetch_status"] = "handle_mismatch"
        result["error"] = f"page login/title did not match handle {handle!r} (title={title!r})"
        return result
    labeled = parse_labeled_fields(profile)
    values = {
        "location": clean_location(labeled),
        "website": clean_website(labeled),
        "email": clean_email(labeled, profile),
        "phone": clean_phone(labeled, profile),
    }
    fields = {}
    for key, value in values.items():
        if not value:
            continue
        fields[key] = {
            "value": value,
            "source_url": source_url,
            "fetched_at": fetched_at,
            "match_method": LABEL_METHOD,
            "confidence": HIGH,
        }
    result["fields"] = fields
    return result


class MemberRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urljoin(req.full_url, newurl)
        if not allowed_member_redirect(resolved):
            raise urllib.error.HTTPError(
                resolved, code, f"refusing redirect off member pages: {resolved}", headers, fp
            )
        return super().redirect_request(req, fp, code, msg, headers, resolved)


def fetch_member_page(handle: str, user_agent: str, timeout: int = 30) -> dict[str, Any]:
    url = member_url(handle)
    request = urllib.request.Request(
        url,
        headers={
            "User-Agent": user_agent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9",
        },
        method="GET",
    )
    opener = urllib.request.build_opener(MemberRedirectHandler())
    try:
        with opener.open(request, timeout=timeout) as response:
            body = response.read()
            charset = response.headers.get_content_charset() or "utf-8"
            html = body.decode(charset, errors="replace")
            final_url = response.geturl()
            status = getattr(response, "status", None) or response.getcode()
            date_hdr = response.headers.get("Date")
            try:
                fetched_at = iso_utc(parsedate_to_datetime(date_hdr)) if date_hdr else utc_now()
            except (TypeError, ValueError):
                fetched_at = utc_now()
            if not allowed_member_redirect(final_url):
                return {
                    "ok": False,
                    "status": status,
                    "url": final_url,
                    "fetched_at": fetched_at,
                    "fetch_status": "unexpected_url",
                    "html": "",
                    "error": f"final URL was not a member page: {final_url}",
                }
            return {
                "ok": True,
                "status": int(status),
                "url": final_url,
                "fetched_at": fetched_at,
                "fetch_status": "ok",
                "html": html,
                "error": None,
            }
    except urllib.error.HTTPError as exc:
        status = int(exc.code)
        if status in (401, 403, 429):
            fetch_status = "blocked"
        elif status == 404:
            fetch_status = "not_found"
        else:
            fetch_status = "error"
        return {
            "ok": False,
            "status": status,
            "url": url,
            "fetched_at": utc_now(),
            "fetch_status": fetch_status,
            "html": "",
            "error": str(exc.reason or exc),
        }
    except Exception as exc:  # noqa: BLE001 — record and continue the queue
        return {
            "ok": False,
            "status": None,
            "url": url,
            "fetched_at": utc_now(),
            "fetch_status": "error",
            "html": "",
            "error": f"{type(exc).__name__}: {exc}",
        }


def load_cached_page(html_dir: Path, handle: str) -> dict[str, Any] | None:
    path = html_dir / f"{handle}.html"
    if not path.is_file():
        # also try the lowercase path BaT canonicalizes to
        alt = html_dir / f"{handle.lower()}.html"
        path = alt if alt.is_file() else path
    if not path.is_file():
        return None
    html = path.read_text(encoding="utf-8", errors="replace")
    hdr_path = path.with_suffix(".hdr")
    status = 200
    fetched_at = iso_utc(datetime.fromtimestamp(path.stat().st_mtime, tz=timezone.utc))
    final_url = member_url(handle.lower())
    if hdr_path.is_file():
        header_text = hdr_path.read_text(encoding="utf-8", errors="replace")
        codes = HTTP_STATUS_RE.findall(header_text)
        if codes:
            status = int(codes[-1])
        dates = DATE_RE.findall(header_text)
        if dates:
            try:
                fetched_at = iso_utc(parsedate_to_datetime(dates[-1].strip()))
            except (TypeError, ValueError):
                pass
        # last Location if curl followed a redirect (may be relative); prefer effective member URL
    return {
        "ok": 200 <= status < 400,
        "status": status,
        "url": final_url,
        "fetched_at": fetched_at,
        "fetch_status": "ok" if 200 <= status < 400 else ("blocked" if status in (401, 403, 429) else "error"),
        "html": html,
        "error": None if 200 <= status < 400 else f"cached HTTP {status}",
    }


def org_fields_from_row(row: dict[str, str]) -> dict[str, dict[str, Any]]:
    """Preserve exact organizations / bat_seller_monitors values already on the row."""
    via = (row.get("contact_match_via") or "").strip()
    method = ORG_METHODS.get(via)
    if not method:
        return {}
    fetched_at = (row.get("contact_matched_at") or "").strip() or None
    source_url = "nuke:organizations" if method == "organizations_exact_name" else "nuke:bat_seller_monitors"
    out = {}
    for key in REACHABLE_KEYS:
        value = (row.get(key) or "").strip()
        if not value:
            continue
        out[key] = {
            "value": value,
            "source_url": source_url,
            "fetched_at": fetched_at or "",
            "match_method": method,
            "confidence": HIGH,
        }
    return out


def merge_fields(org: dict[str, dict[str, Any]], bat: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Prefer an exact database match for contact; fill remaining fields from the member page."""
    merged = dict(org)
    for key, payload in bat.items():
        if key not in merged:
            merged[key] = payload
    return merged


def enrich_row(
    row: dict[str, str],
    *,
    html_dir: Path | None,
    user_agent: str,
    fetch_live: bool,
    timeout: int,
) -> tuple[dict[str, str], dict[str, Any]]:
    handle = (row.get("handle") or row.get("display_name") or "").strip()
    org = org_fields_from_row(row)
    fetch_meta: dict[str, Any] = {
        "member_page_url": member_url(handle.lower()) if handle else "",
        "member_page_http_status": "",
        "member_page_fetch_status": "skipped",
        "member_page_fetched_at": "",
        "member_page_error": "",
    }
    bat_fields: dict[str, dict[str, Any]] = {}
    source = (row.get("source") or "").strip().lower()
    if handle and source in ("", "bat"):
        cached = load_cached_page(html_dir, handle) if html_dir else None
        fetched = cached if cached is not None else (
            fetch_member_page(handle, user_agent, timeout) if fetch_live else None
        )
        if fetched is None:
            fetch_meta["member_page_fetch_status"] = "not_fetched"
        else:
            fetch_meta["member_page_http_status"] = fetched.get("status") or ""
            fetch_meta["member_page_url"] = fetched.get("url") or fetch_meta["member_page_url"]
            fetch_meta["member_page_fetched_at"] = fetched.get("fetched_at") or ""
            fetch_meta["member_page_error"] = fetched.get("error") or ""
            if fetched.get("ok") and fetched.get("html"):
                parsed = parse_bat_member_html(
                    fetched["html"],
                    handle,
                    fetched.get("url") or fetch_meta["member_page_url"],
                    fetched.get("fetched_at") or utc_now(),
                )
                fetch_meta["member_page_fetch_status"] = parsed["fetch_status"]
                fetch_meta["member_page_error"] = parsed.get("error") or fetch_meta["member_page_error"]
                bat_fields = parsed.get("fields") or {}
            else:
                fetch_meta["member_page_fetch_status"] = fetched.get("fetch_status") or "error"
    elif handle and source and source != "bat":
        fetch_meta["member_page_fetch_status"] = "not_applicable"

    merged = merge_fields(org, bat_fields)
    out = dict(row)
    for key in FIELD_KEYS:
        payload = merged.get(key)
        out[key] = payload["value"] if payload else ""
        for suffix in PROVENANCE_SUFFIXES:
            out[f"{key}_{suffix}"] = (payload or {}).get(suffix, "") or ""
    out["member_page_url"] = fetch_meta["member_page_url"]
    out["member_page_http_status"] = str(fetch_meta["member_page_http_status"] or "")
    out["member_page_fetch_status"] = fetch_meta["member_page_fetch_status"]
    out["member_page_fetched_at"] = fetch_meta["member_page_fetched_at"]
    out["member_page_error"] = fetch_meta["member_page_error"]
    reachable = any(out[k] for k in REACHABLE_KEYS)
    out["reachable"] = "true" if reachable else "false"
    methods = []
    for key in FIELD_KEYS:
        method = out.get(f"{key}_match_method") or ""
        if method and method not in methods:
            methods.append(method)
    if methods:
        out["contact_match_via"] = ";".join(methods)
    if reachable:
        out["contact_status"] = "matched"
    elif out.get("location"):
        out["contact_status"] = "location_only"
    elif fetch_meta["member_page_fetch_status"] in {"blocked", "error", "unexpected_url", "handle_mismatch"}:
        out["contact_status"] = "fetch_failed"
    else:
        out["contact_status"] = (row.get("contact_status") or "needs_enrichment") or "needs_enrichment"
    return out, fetch_meta


def fieldnames_for(rows: list[dict[str, str]], original: list[str]) -> list[str]:
    extras: list[str] = []
    for key in FIELD_KEYS:
        if key not in original and key not in extras:
            extras.append(key)
        for suffix in PROVENANCE_SUFFIXES:
            col = f"{key}_{suffix}"
            if col not in original and col not in extras:
                extras.append(col)
    for col in (
        "member_page_url",
        "member_page_http_status",
        "member_page_fetch_status",
        "member_page_fetched_at",
        "member_page_error",
        "reachable",
    ):
        if col not in original and col not in extras:
            extras.append(col)
    # Keep original order; append new provenance columns. contact_status stays in place.
    return list(original) + extras


def match_rates(rows: list[dict[str, str]]) -> dict[str, Any]:
    n = len(rows) or 0
    def count(pred) -> int:
        return sum(1 for row in rows if pred(row))
    rates = {
        "rows": n,
        "website": count(lambda r: bool((r.get("website") or "").strip())),
        "email": count(lambda r: bool((r.get("email") or "").strip())),
        "phone": count(lambda r: bool((r.get("phone") or "").strip())),
        "location": count(lambda r: bool((r.get("location") or "").strip())),
        "reachable": count(lambda r: (r.get("reachable") or "").lower() == "true"),
        "member_page_ok": count(lambda r: (r.get("member_page_fetch_status") or "") == "ok"),
        "blocked": count(lambda r: (r.get("member_page_fetch_status") or "") == "blocked"),
    }
    rates["website_rate"] = (rates["website"] / n) if n else 0.0
    rates["email_rate"] = (rates["email"] / n) if n else 0.0
    rates["phone_rate"] = (rates["phone"] / n) if n else 0.0
    rates["location_rate"] = (rates["location"] / n) if n else 0.0
    rates["reachable_rate"] = (rates["reachable"] / n) if n else 0.0
    return rates


def format_rates(rates: dict[str, Any]) -> str:
    n = rates["rows"]
    def line(name: str, k: str, rk: str) -> str:
        return f"  {name:10} {rates[k]}/{n} ({rates[rk] * 100:.1f}%)"
    return "\n".join(
        [
            f"enrichment rates on {n} rows:",
            line("website", "website", "website_rate"),
            line("email", "email", "email_rate"),
            line("phone", "phone", "phone_rate"),
            line("location", "location", "location_rate"),
            line("reachable", "reachable", "reachable_rate"),
            f"  member_ok  {rates['member_page_ok']}/{n}",
            f"  blocked    {rates['blocked']}/{n}",
        ]
    )


def run(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", "-i", required=True, help="CSV from aeo_new_dealers_weekly")
    parser.add_argument("--output", "-o", required=True, help="Enriched CSV path")
    parser.add_argument("--html-dir", help="Directory of {handle}.html (+ optional .hdr) to avoid re-fetching")
    parser.add_argument("--offline", action="store_true", help="Never fetch; use --html-dir only")
    parser.add_argument("--delay", type=float, default=DEFAULT_DELAY, help="Seconds between live fetches (default 2.5)")
    parser.add_argument("--timeout", type=int, default=30)
    parser.add_argument("--user-agent", default=DEFAULT_UA)
    parser.add_argument("--rates-json", help="Optional path to write the match-rate summary")
    args = parser.parse_args(argv)

    in_path = Path(args.input)
    out_path = Path(args.output)
    html_dir = Path(args.html_dir) if args.html_dir else None
    if html_dir and not html_dir.is_dir():
        print(f"error: --html-dir is not a directory: {html_dir}", file=sys.stderr)
        return 2

    with in_path.open(newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        if not reader.fieldnames:
            print("error: input CSV has no header", file=sys.stderr)
            return 2
        original = list(reader.fieldnames)
        source_rows = list(reader)

    enriched: list[dict[str, str]] = []
    live_fetches = 0
    for i, row in enumerate(source_rows):
        handle = (row.get("handle") or "").strip()
        will_fetch = (
            (row.get("source") or "bat").strip().lower() in ("", "bat")
            and handle
            and not args.offline
            and not (html_dir and load_cached_page(html_dir, handle) is not None)
        )
        if will_fetch and live_fetches:
            time.sleep(max(0.0, args.delay) + random.uniform(0, 0.4))
        out, _meta = enrich_row(
            row,
            html_dir=html_dir,
            user_agent=args.user_agent,
            fetch_live=not args.offline,
            timeout=args.timeout,
        )
        if will_fetch:
            live_fetches += 1
        enriched.append(out)
        status = out.get("member_page_fetch_status")
        loc = out.get("location") or ""
        print(f"{handle or '(no handle)':22} {status:16} location={loc!r} reachable={out.get('reachable')}")

    names = fieldnames_for(enriched, original)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with out_path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, fieldnames=names, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(enriched)

    rates = match_rates(enriched)
    summary = format_rates(rates)
    print(summary)
    if args.rates_json:
        Path(args.rates_json).write_text(json.dumps(rates, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {out_path}")
    return 0


if __name__ == "__main__":
    sys.exit(run())
