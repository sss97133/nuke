#!/usr/bin/env python3
"""Apply strict public business-listing matches to an enriched dealer queue.

This script does not search the web, call Places, or write to the database.
Feed it the BaT-enriched weekly CSV plus a JSON file of research hits (one
object per handle). It classifies each hit as match, candidate, or no_match,
copies only published contacts onto confirmed matches, and writes a v2 CSV
plus a rate summary.

Accept a match only when all of these hold:

  * The business name clearly corresponds to the BaT handle, or the official
    site's registered domain (minus www and TLD) equals the compact handle.
  * The city/state (or province/country) matches the published BaT location.
  * The hit is not marked ambiguous (several similar businesses, state-only
    location with no official site, and the like).

Ambiguous or incomplete hits stay candidates. Candidate contacts are recorded
in listing_candidate_* columns and are not copied onto website, email, or
phone, so they do not count as reachable. Emails and phones are taken only
when the research record says they were published on the dealer's own site
or listing; nothing is invented or pattern-guessed.

No outreach. No production writes.

Usage:
  python3 scripts/aeo/match_business_listings.py \\
    --input dealer-queue-2026-11-30-enriched.csv \\
    --listings business-listings-2026-11-30.json \\
    --output dealer-queue-2026-11-30-enriched-v2.csv
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

# Reuse reachable / provenance helpers from the BaT enricher.
from enrich_dealer_queue import FIELD_KEYS, PROVENANCE_SUFFIXES, REACHABLE_KEYS

STATUS_MATCH = "match"
STATUS_CANDIDATE = "candidate"
STATUS_NO_MATCH = "no_match"

EXACT = "exact"
RELATED = "related"
UNRELATED = "unrelated"

METHOD_LISTING = "public_business_listing_exact_name"
METHOD_CONTACT = "dealer_own_site_contact_page"
HIGH = "high"
MEDIUM = "medium"
LOW = "low"

GENERIC_TOKENS = {
    "auto",
    "autos",
    "automotive",
    "motors",
    "motor",
    "sales",
    "store",
    "truck",
    "trucks",
    "car",
    "cars",
    "dealer",
    "dealership",
    "for",
    "sale",
    "the",
    "and",
    "of",
    "inc",
    "llc",
    "ltd",
    "co",
    "company",
    "group",
    "south",
    "north",
    "east",
    "west",
    "center",
    "centre",
}

# A shared token that is only a vehicle brand is not enough to correspond
# (McLaren Philadelphia does not clearly correspond to MclarensForSale).
BRAND_TOKENS = {
    "mclaren",
    "mclarens",
    "ferrari",
    "porsche",
    "bmw",
    "mercedes",
    "mercedesbenz",
    "bentley",
    "lamborghini",
    "jaguar",
    "landrover",
    "rangerover",
    "maserati",
    "aston",
    "astonmartin",
    "audi",
    "volkswagen",
    "volvo",
    "toyota",
    "honda",
    "nissan",
    "ford",
    "chevrolet",
    "chevy",
    "dodge",
    "ram",
    "jeep",
    "harley",
    "harleydavidson",
    "unimog",
    "camaro",
    "corvette",
    "delorean",
    "rover",  # brand; "rovera" is a different token
}

US_STATES = {
    "al": "alabama",
    "ak": "alaska",
    "az": "arizona",
    "ar": "arkansas",
    "ca": "california",
    "co": "colorado",
    "ct": "connecticut",
    "de": "delaware",
    "fl": "florida",
    "ga": "georgia",
    "hi": "hawaii",
    "id": "idaho",
    "il": "illinois",
    "in": "indiana",
    "ia": "iowa",
    "ks": "kansas",
    "ky": "kentucky",
    "la": "louisiana",
    "me": "maine",
    "md": "maryland",
    "ma": "massachusetts",
    "mi": "michigan",
    "mn": "minnesota",
    "ms": "mississippi",
    "mo": "missouri",
    "mt": "montana",
    "ne": "nebraska",
    "nv": "nevada",
    "nh": "new hampshire",
    "nj": "new jersey",
    "nm": "new mexico",
    "ny": "new york",
    "nc": "north carolina",
    "nd": "north dakota",
    "oh": "ohio",
    "ok": "oklahoma",
    "or": "oregon",
    "pa": "pennsylvania",
    "ri": "rhode island",
    "sc": "south carolina",
    "sd": "south dakota",
    "tn": "tennessee",
    "tx": "texas",
    "ut": "utah",
    "vt": "vermont",
    "va": "virginia",
    "wa": "washington",
    "wv": "west virginia",
    "wi": "wisconsin",
    "wy": "wyoming",
    "dc": "district of columbia",
}

CA_PROVINCES = {
    "ab": "alberta",
    "bc": "britishcolumbia",
    "mb": "manitoba",
    "nb": "newbrunswick",
    "nl": "newfoundland and labrador",
    "ns": "nova scotia",
    "nt": "northwest territories",
    "nu": "nunavut",
    "on": "ontario",
    "pe": "prince edward island",
    "qc": "quebec",
    "sk": "saskatchewan",
    "yt": "yukon",
}

# ISO-like region codes that are not US/Canada, keyed by country name.
OTHER_REGIONS = {
    "italy": {"cn": "cuneo"},
}

COUNTRY_ALIASES = {
    "united states": "us",
    "united states of america": "us",
    "usa": "us",
    "us": "us",
    "america": "us",
    "canada": "ca",
    "ca": "ca",
    "italy": "italy",
    "italia": "italy",
    "it": "italy",
}

TLDS = (
    ".co.uk",
    ".com",
    ".ca",
    ".org",
    ".net",
    ".it",
    ".us",
    ".biz",
    ".co",
    ".info",
    ".io",
)

LISTING_COLUMNS = (
    "listing_status",
    "listing_matched_name",
    "listing_matched_location",
    "listing_source_url",
    "listing_official_site",
    "listing_confidence",
    "listing_why",
    "listing_notes",
    "listing_candidate_website",
    "listing_candidate_phone",
    "listing_candidate_email",
    "listing_candidate_contact_source_url",
    "listing_fetched_at",
)

TOKEN_RE = re.compile(r"[a-z0-9]+")
NON_ALNUM_RE = re.compile(r"[^a-z0-9]")


def compact(value: str | None) -> str:
    return NON_ALNUM_RE.sub("", (value or "").lower())


def tokens(value: str | None) -> list[str]:
    return TOKEN_RE.findall((value or "").lower())


def host_core(url_or_host: str | None) -> str:
    raw = (url_or_host or "").strip()
    if not raw:
        return ""
    if "://" not in raw:
        raw = "http://" + raw
    host = (urlparse(raw).hostname or "").lower()
    if host.startswith("www."):
        host = host[4:]
    for tld in sorted(TLDS, key=len, reverse=True):
        if host.endswith(tld):
            return compact(host[: -len(tld)])
    return compact(host)


def _country_key(text: str) -> str | None:
    compact_text = compact(text)
    lowered = " ".join(tokens(text))
    for name, key in COUNTRY_ALIASES.items():
        if compact(name) == compact_text or name == lowered:
            return key
    return None


def parse_bat_location(location: str | None) -> dict[str, str]:
    """Parse a BaT labeled location such as 'VA, United States' or 'CN, Italy'."""
    parts = [p.strip() for p in (location or "").split(",") if p.strip()]
    out: dict[str, str] = {"raw": (location or "").strip(), "country": "", "region": "", "region_name": ""}
    if not parts:
        return out
    if len(parts) == 1:
        country = _country_key(parts[0])
        if country:
            out["country"] = country
        else:
            out["region"] = compact(parts[0])
        return out
    country = _country_key(parts[-1])
    region_raw = parts[0]
    out["country"] = country or compact(parts[-1])
    region = compact(region_raw)
    out["region"] = region
    if out["country"] == "us":
        out["region_name"] = US_STATES.get(region, "")
    elif out["country"] == "ca":
        out["region_name"] = CA_PROVINCES.get(region, "")
    elif out["country"] in OTHER_REGIONS:
        out["region_name"] = OTHER_REGIONS[out["country"]].get(region, "")
    return out


def _has_token(text: str, token: str) -> bool:
    if not token:
        return False
    return token in set(tokens(text))


def _has_name_tokens(text: str, name: str) -> bool:
    name_tokens = tokens(name)
    if not name_tokens:
        return False
    listing_tokens = set(tokens(text))
    return all(t in listing_tokens for t in name_tokens)


# Two-letter region codes are accepted only in address-like positions so
# words such as "in" or "or" are not treated as Indiana or Oregon.
_REGION_ABBR_RE = re.compile(
    r"(?:^|[,;|/\-]|\s)([A-Za-z]{2})(?:\s+\d{4,6}(?:-\d{4})?|(?:\s*[,;|/\-])|\s*$)",
    re.M,
)


def region_abbrevs_in_listing(listing: str) -> set[str]:
    found: set[str] = set()
    for match in _REGION_ABBR_RE.finditer(listing or ""):
        found.add(match.group(1).lower())
    return found


def location_matches(bat_location: str | None, listing_location: str | None) -> bool:
    """True when the listing city/state (or province/country) fits the BaT location."""
    parsed = parse_bat_location(bat_location)
    listing = (listing_location or "").strip()
    if not listing or not parsed["raw"]:
        return False
    listing_l = listing.lower()
    region = parsed["region"]
    region_name = parsed["region_name"]
    country = parsed["country"]
    listing_abbrevs = region_abbrevs_in_listing(listing)

    # A different US state in the listing address is a conflict.
    listing_us = {abbr for abbr in listing_abbrevs if abbr in US_STATES}
    if listing_us and (country != "us" or (region and region not in listing_us)):
        # Allow the listing to mention the matching state plus no others.
        if country == "us" and region in listing_us and listing_us <= {region}:
            pass
        else:
            return False

    region_ok = False
    if region and (region in listing_abbrevs or _has_token(listing_l, region)):
        region_ok = True
    if region_name and _has_name_tokens(listing_l, region_name):
        region_ok = True

    country_ok = True
    if country == "us":
        country_ok = True
    elif country == "ca":
        if region_ok and region in CA_PROVINCES:
            country_ok = True
        else:
            country_ok = _has_token(listing_l, "canada") or any(
                abbr in listing_abbrevs or _has_name_tokens(listing_l, name)
                for abbr, name in CA_PROVINCES.items()
            )
    elif country:
        aliases = [name for name, key in COUNTRY_ALIASES.items() if key == country]
        country_ok = any(_has_token(listing_l, a) or _has_name_tokens(listing_l, a) for a in aliases)
        if not country_ok and region_ok:
            # Province/region codes like "Cn" / "Cuneo" are enough when BaT already named the country.
            country_ok = True

    if region:
        return region_ok and country_ok
    if country:
        return country_ok
    return False


def name_correspondence(
    handle: str,
    business_name: str,
    official_site: str | None = None,
    also_known_domains: list[str] | None = None,
) -> str:
    """Return exact, related, or unrelated for a handle vs a business name/domain."""
    handle_c = compact(handle)
    name_c = compact(business_name)
    if not handle_c:
        return UNRELATED
    if name_c and handle_c == name_c:
        return EXACT
    if official_site and host_core(official_site) == handle_c:
        return EXACT

    alt_domain_hit = False
    for domain in also_known_domains or []:
        if host_core(domain) == handle_c:
            alt_domain_hit = True
            break

    # Distinctive overlap: a non-generic, non-brand token of the business
    # name appears inside the compact handle (e.g. rovera in roverauto), or
    # the joined non-generic tokens do (e.g. deltoro in 68camarodeltoro).
    # A shared vehicle-brand token alone is not enough.
    non_generic = [t for t in tokens(business_name) if t not in GENERIC_TOKENS]
    distinctive = [t for t in non_generic if t not in BRAND_TOKENS]
    overlapped = [t for t in distinctive if len(t) >= 5 and t in handle_c]
    joined = compact("".join(distinctive))
    if joined and len(joined) >= 6 and joined in handle_c:
        overlapped = overlapped or [joined]
    if alt_domain_hit:
        return RELATED
    if overlapped:
        return RELATED
    return UNRELATED


def classify_hit(handle: str, bat_location: str | None, hit: dict[str, Any]) -> dict[str, Any]:
    name = (hit.get("business_name") or "").strip()
    loc = (hit.get("listing_location") or "").strip()
    site = (hit.get("official_site") or "").strip()
    also = [d for d in (hit.get("also_known_domains") or []) if d]
    correspondence = name_correspondence(handle, name, official_site=site, also_known_domains=also)
    loc_ok = location_matches(bat_location, loc)
    ambiguous = bool(hit.get("ambiguous"))
    official = bool(site)

    if correspondence == EXACT and loc_ok and official and not ambiguous:
        status = STATUS_MATCH
        confidence = HIGH
    elif correspondence in {EXACT, RELATED} and loc_ok:
        status = STATUS_CANDIDATE
        confidence = MEDIUM if (official or correspondence == EXACT) else LOW
    elif correspondence != UNRELATED or loc_ok:
        status = STATUS_NO_MATCH
        confidence = LOW
    else:
        status = STATUS_NO_MATCH
        confidence = LOW

    why_parts = [
        f"name correspondence is {correspondence}",
        "location matches" if loc_ok else "location does not match",
    ]
    if official:
        why_parts.append(f"official site {site}")
    else:
        why_parts.append("no official site confirmed")
    if ambiguous:
        why_parts.append("marked ambiguous")
    if also:
        why_parts.append("also-known domain " + ", ".join(also))

    return {
        "status": status,
        "correspondence": correspondence,
        "location_match": loc_ok,
        "confidence": confidence,
        "why": "; ".join(why_parts),
        "business_name": name,
        "listing_location": loc,
        "official_site": site,
    }


def _published(hit: dict[str, Any], key: str) -> str:
    value = hit.get(key)
    if value is None:
        return ""
    return str(value).strip()


def apply_hit_to_row(row: dict[str, str], handle: str, hit: dict[str, Any], classified: dict[str, Any]) -> dict[str, str]:
    out = dict(row)
    status = classified["status"]
    source = _published(hit, "source_url") or _published(hit, "contact_page") or classified["official_site"]
    contact_src = _published(hit, "contact_page") or source
    fetched_at = _published(hit, "fetched_at")
    notes = _published(hit, "notes")
    website = _published(hit, "published_website") or classified["official_site"]
    phone = _published(hit, "published_phone")
    email = _published(hit, "published_email")

    out["listing_status"] = status
    out["listing_matched_name"] = classified["business_name"]
    out["listing_matched_location"] = classified["listing_location"]
    out["listing_source_url"] = source
    out["listing_official_site"] = classified["official_site"]
    out["listing_confidence"] = classified["confidence"]
    out["listing_why"] = classified["why"]
    out["listing_notes"] = notes
    out["listing_fetched_at"] = fetched_at
    out["listing_candidate_website"] = ""
    out["listing_candidate_phone"] = ""
    out["listing_candidate_email"] = ""
    out["listing_candidate_contact_source_url"] = ""

    if status == STATUS_MATCH:
        if website:
            out["website"] = website
            out["website_source_url"] = source or website
            out["website_fetched_at"] = fetched_at
            out["website_match_method"] = METHOD_LISTING
            out["website_confidence"] = HIGH
        if phone:
            out["phone"] = phone
            out["phone_source_url"] = contact_src
            out["phone_fetched_at"] = fetched_at
            out["phone_match_method"] = METHOD_CONTACT if contact_src else METHOD_LISTING
            out["phone_confidence"] = HIGH
        if email:
            out["email"] = email
            out["email_source_url"] = contact_src
            out["email_fetched_at"] = fetched_at
            out["email_match_method"] = METHOD_CONTACT if contact_src else METHOD_LISTING
            out["email_confidence"] = HIGH
    elif status == STATUS_CANDIDATE:
        out["listing_candidate_website"] = website
        out["listing_candidate_phone"] = phone
        out["listing_candidate_email"] = email
        if website or phone or email:
            out["listing_candidate_contact_source_url"] = contact_src

    reachable = any((out.get(k) or "").strip() for k in REACHABLE_KEYS)
    out["reachable"] = "true" if reachable else "false"
    methods: list[str] = []
    for key in FIELD_KEYS:
        method = (out.get(f"{key}_match_method") or "").strip()
        if method and method not in methods:
            methods.append(method)
    if methods:
        out["contact_match_via"] = ";".join(methods)
    if reachable:
        out["contact_status"] = "matched"
    elif (out.get("location") or "").strip():
        out["contact_status"] = "location_only"
    return out


def empty_listing_fields(row: dict[str, str], why: str) -> dict[str, str]:
    out = dict(row)
    for col in LISTING_COLUMNS:
        out[col] = ""
    out["listing_status"] = STATUS_NO_MATCH
    out["listing_why"] = why
    out["listing_confidence"] = ""
    if not (out.get("reachable") or "").strip():
        out["reachable"] = "true" if any((out.get(k) or "").strip() for k in REACHABLE_KEYS) else "false"
    return out


def record_for_handle(listings: dict[str, Any], handle: str) -> dict[str, Any] | None:
    dealers = listings.get("dealers")
    if isinstance(dealers, list):
        for rec in dealers:
            if compact(str(rec.get("handle") or "")) == compact(handle):
                return rec
        return None
    if isinstance(dealers, dict):
        if handle in dealers:
            return dealers[handle]
        for key, rec in dealers.items():
            if compact(key) == compact(handle):
                return rec
    return None


def apply_record(row: dict[str, str], record: dict[str, Any] | None) -> dict[str, str]:
    handle = (row.get("handle") or "").strip()
    bat_location = (row.get("location") or "").strip()
    if not record:
        return empty_listing_fields(
            row,
            "no public business was found whose name clearly corresponds to the handle in the published location",
        )

    hits = list(record.get("hits") or [])
    rejected = list(record.get("rejected_hits") or [])
    extra_notes = (record.get("notes") or "").strip()

    classified_hits = [(hit, classify_hit(handle, bat_location, hit)) for hit in hits]
    match_hits = [(h, c) for h, c in classified_hits if c["status"] == STATUS_MATCH]
    cand_hits = [(h, c) for h, c in classified_hits if c["status"] == STATUS_CANDIDATE]

    if len(match_hits) > 1:
        # Two exact matches would be ambiguous; keep them as candidates.
        out = apply_hit_to_row(row, handle, match_hits[0][0], {**match_hits[0][1], "status": STATUS_CANDIDATE, "confidence": MEDIUM})
        out["listing_status"] = STATUS_CANDIDATE
        out["listing_why"] = "multiple exact public matches; kept as candidates, not a match"
        # Do not promote contacts when demoted.
        for key in REACHABLE_KEYS:
            # Restore original values from the input row for main contact fields.
            out[key] = row.get(key) or ""
            for suffix in PROVENANCE_SUFFIXES:
                out[f"{key}_{suffix}"] = row.get(f"{key}_{suffix}") or ""
        out["listing_candidate_website"] = _published(match_hits[0][0], "published_website") or (match_hits[0][1]["official_site"])
        out["listing_candidate_phone"] = _published(match_hits[0][0], "published_phone")
        out["listing_candidate_email"] = _published(match_hits[0][0], "published_email")
        out["listing_candidate_contact_source_url"] = _published(match_hits[0][0], "contact_page") or _published(match_hits[0][0], "source_url")
        out["reachable"] = "true" if any((out.get(k) or "").strip() for k in REACHABLE_KEYS) else "false"
        out["contact_status"] = "matched" if out["reachable"] == "true" else ("location_only" if (out.get("location") or "").strip() else out.get("contact_status") or "")
        if extra_notes:
            out["listing_notes"] = (out.get("listing_notes") or "" + "; " + extra_notes).strip("; ")
        return out

    if match_hits:
        out = apply_hit_to_row(row, handle, match_hits[0][0], match_hits[0][1])
        if extra_notes:
            out["listing_notes"] = " ".join(p for p in (out.get("listing_notes"), extra_notes) if p)
        return out

    if cand_hits:
        out = apply_hit_to_row(row, handle, cand_hits[0][0], cand_hits[0][1])
        if extra_notes:
            out["listing_notes"] = " ".join(p for p in (out.get("listing_notes"), extra_notes) if p)
        return out

    why = (record.get("notes") or "").strip()
    if rejected:
        bits = []
        for item in rejected:
            name = (item.get("business_name") or "").strip()
            reason = (item.get("reason") or "").strip()
            bits.append(f"{name}: {reason}" if name and reason else (name or reason))
        why = (why + "; rejected: " + "; ".join(bits)).strip("; ")
    if not why:
        why = "no public business was found whose name clearly corresponds to the handle in the published location"
    return empty_listing_fields(row, why)


def fieldnames_for(rows: list[dict[str, str]], original: list[str]) -> list[str]:
    extras = [col for col in LISTING_COLUMNS if col not in original]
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
        "listing_match": count(lambda r: (r.get("listing_status") or "") == STATUS_MATCH),
        "listing_candidate": count(lambda r: (r.get("listing_status") or "") == STATUS_CANDIDATE),
        "listing_no_match": count(lambda r: (r.get("listing_status") or "") == STATUS_NO_MATCH),
    }
    for key in ("website", "email", "phone", "location", "reachable"):
        rates[f"{key}_rate"] = (rates[key] / n) if n else 0.0
    rates["listing_match_rate"] = (rates["listing_match"] / n) if n else 0.0
    return rates


def format_rates(rates: dict[str, Any]) -> str:
    n = rates["rows"]

    def line(name: str, k: str, rk: str) -> str:
        return f"  {name:12} {rates[k]}/{n} ({rates[rk] * 100:.1f}%)"

    return "\n".join(
        [
            f"business-listing enrichment rates on {n} rows:",
            line("website", "website", "website_rate"),
            line("email", "email", "email_rate"),
            line("phone", "phone", "phone_rate"),
            line("location", "location", "location_rate"),
            line("reachable", "reachable", "reachable_rate"),
            f"  matches      {rates['listing_match']}/{n} ({rates['listing_match_rate'] * 100:.1f}%)",
            f"  candidates   {rates['listing_candidate']}/{n}",
            f"  no_match     {rates['listing_no_match']}/{n}",
        ]
    )


def load_listings(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError("listings JSON must be an object")
    if "dealers" not in data:
        raise ValueError("listings JSON must have a 'dealers' list or object")
    return data


def run(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--input", "-i", required=True, help="CSV from enrich_dealer_queue.py")
    parser.add_argument("--listings", "-l", required=True, help="JSON research hits, one record per handle")
    parser.add_argument("--output", "-o", required=True, help="v2 enriched CSV path")
    parser.add_argument("--rates-json", help="Optional path to write the match-rate summary")
    args = parser.parse_args(argv)

    in_path = Path(args.input)
    listings = load_listings(Path(args.listings))

    with in_path.open(newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh)
        if not reader.fieldnames:
            print("error: input CSV has no header", file=sys.stderr)
            return 2
        original = list(reader.fieldnames)
        source_rows = list(reader)

    enriched: list[dict[str, str]] = []
    for row in source_rows:
        handle = (row.get("handle") or "").strip()
        out = apply_record(row, record_for_handle(listings, handle))
        enriched.append(out)
        print(
            f"{handle or '(no handle)':22} {out.get('listing_status', ''):10} "
            f"name={out.get('listing_matched_name') or '-'!r} "
            f"reachable={out.get('reachable')}"
        )

    names = fieldnames_for(enriched, original)
    out_path = Path(args.output)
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
