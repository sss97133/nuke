#!/usr/bin/env python3
"""Land the St Barth island data (agency listings, calendars, rates, villas, cadastre, buildings, DVF, hotels,
organisation edges) through the sanctioned public.island_* writers.

  dotenvx run -q -- python3 -I scripts/island/land_stbarth_island.py <data_dir>             # land (service role RPC)
  python3 -I scripts/island/land_stbarth_island.py <data_dir> --dry-run                     # parse and count only
  ISLAND_PSQL=<db> python3 -I scripts/island/land_stbarth_island.py <data_dir> --psql       # land into a local test DB
  dotenvx run -q -- python3 -I scripts/island/land_stbarth_island.py <data_dir> --snapshot 2026-12-10   # one daily snapshot
  python3 -I scripts/island/land_stbarth_island.py <data_dir> --dry-run --snapshot <date> --inspect-sibarth <url>

--inspect-sibarth compares one retained listing with its weekly extract and read ledger, offline.
It emits JSON for a complete match or a held comparison. Neither case can invoke a writer.

--snapshot <date> (repeatable) lands only calendar reads from availability/snapshots/<date>/: one island.calendar_read
per listing the snapshot's read ledger (_calendar_reads.csv) marks read_ok=true, with the spans of that listing's
rows (none = open). A listing the run failed to read lands nothing, so its previous read stays current. Listing keys
still come from availability/*_listings.csv. It then lands the photos on the villa pages the same run stored under
availability/raw_cal/<date>/, for the listings island_land_listing_photos asks for.

<data_dir> is the private download folder (nothing from it is committed). Inputs, relative to it:
  availability/*_listings.csv, *_sales.csv, *_unavailable.csv, sibarth_availability.csv, wimco_booked_days.csv,
  edenrock_unavailable.csv, missimmo_calendar_stale.csv, agency_registry.csv, hotels.csv
  villas/villas.csv, villas/villa_listings.csv (the concierge rows already in public.properties, by property id)
  houses/cadastre.js, houses/buildings.csv, houses/houses_by_parcel.csv; construction_private/permits.csv (destinations only)
  census/dvf/c97123_YYYY.csv (geo-DVF), census/dvf_history/sbh_YYYY.txt (DGFiP text, St Barthélemy lines only),
  census/buyers_dvf_x_owner.csv; enterprise_graph/club_sponsors.csv, existing_relationships.csv, prospects.csv

Idempotent: every writer upserts on its table key and leaves unchanged rows alone, so a rerun lands only what is new
(e.g. DVF history years that finished downloading). The loader refuses unknown file stems, calendar rows that join no
listing and calendar kinds with no alias rule (the writer refuses those too).
"""
import collections
import csv
import glob
import hashlib
import html
import json
import os
import re
import subprocess
import sys
import tempfile
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta, timezone

csv.field_size_limit(1 << 28)
BATCH_BYTES = 1_500_000

HOSTS = {  # seeded in island.host by the migration; file stems must be one of these
    'sibarth', 'wimco', 'edenrock', 'lebarth', 'elan', 'barnes', 'bookingfwi', 'bucketlistvilla', 'corcoran', 'hamaka',
    'icietla', 'lecollectionist', 'luxestbarts', 'marlavillas', 'myvilla', 'premier', 'stbarthdreamvilla',
    'stbarthvillarentals', 'uniquevillastbarth', 'villasofdistinction', 'elliman', 'stbarth', 'missimmo', 'idealstbarth',
    'terredestbarth', 'sbhrealty', 'luxuryhomes-stbarth', 'realstbarth', 'remax', 'bluewindow', 'luxurylivingstbarts',
    'sunbeachhouse', 'bordjel', 'coldwellbanker', 'elanimmo', 'sbre', 'sibarthrealestate', 'sothebys', 'stbarthimmo',
    'stbarthinvest', 'airbnb'}
CONCIERGE_HOST = {'wimco.com': 'wimco', 'sibarth.com': 'sibarth', 'edenrockvillarental.com': 'edenrock',
                  'lebarthvillas.com': 'lebarth', 'elanvillarental.com': 'elan'}
TAG_HOST = {'barnes-stbarth': 'barnes', 'corcoranstbarth': 'corcoran', 'icietlavillas': 'icietla', 'myvillainstbarth': 'myvilla',
            'premierproperties': 'premier', 'remax-stbarths': 'remax', 'elanvillarental': 'elan'}  # registry tag -> host
LOCAL_TIME_HOSTS = {'bookingfwi': '-04:00'}  # its parser wrote fetched_at in local AST; every other parser wrote UTC
OPEN_MARKERS = {'open': 'open', '': 'open', 'open_all_15_months': 'open',
                'calendar_empty_unmaintained': 'empty_unmaintained', 'open_stale': 'stale',
                'completely_blocked': 'blocked_all'}
METHOD = [  # agent match_method / match_how -> island.identity_method (first pattern that matches)
    (r'^url_join', 'url_join'),
    (r'^(no_name_match|unmatched)$', None),
    (r'^(ambiguous|title_substring_unresolved)', 'ambiguous'),
    (r'^name_area_mismatch$', 'name_area_mismatch'),
    (r'^(name\+area\+bedrooms|name_area_bedrooms|variant_name_area_bedrooms)$', 'name_area_bedrooms'),
    (r'^name\+bedrooms\+400m$', 'name_area_bedrooms'),  # airbnb: name in title, same bedrooms, point within 400 m
    (r'^name\+400m$', 'name_near'),  # airbnb: name and point, bedrooms <= the villa's (may be part of it)
    (r'^villa_name\+bedrooms\+(1200m|no_villa_point)$', 'name_bedrooms'),  # airbnb: 'Villa <name>' + bedrooms
    (r'^(name\+adjacent-area\+bedrooms|name\+bedrooms\+adjacent_area|name_bedrooms_adjacent_area_nopoint)$',
     'name_adjacent_area_bedrooms'),
    (r'^(name\+area|name_area)', 'name_area'),
    (r'^(name_near|name_bedrooms_within_1\.5km)', 'name_near'),
    (r'^(name\+bedrooms|name_unique_bedrooms|name_bedrooms_)', 'name_bedrooms'),
    (r'^(name_only_unique|name\(villas\.csv area (blank|empty)\))', 'name_only_unique'),
    (r'^name_in_title', 'name_in_title'),
]
LISTING_CORE = {'host', 'slug', 'url', 'name', 'area', 'bedrooms', 'lat', 'lon', 'rate_periods', 'fetched_at',
                'villa_key', 'match_method', 'match_how'}


# ------------------------------------------------------------------------------------------------ helpers
def rows(path):
    with open(path, newline='', encoding='utf-8') as f:
        return list(csv.DictReader(f))


def clean(s):
    s = (s or '').strip()
    return s or None


def num(s):
    s = clean(str(s) if s is not None else None)
    if s is None:
        return None
    try:
        return float(s.replace(',', '.').replace(' ', ''))
    except ValueError:
        return None


def intval(s):
    v = num(s)
    return int(round(v)) if v is not None else None


def isodate(s):
    s = clean(s)
    if s and re.match(r'^\d{4}-\d{2}-\d{2}', s):
        try:
            return date.fromisoformat(s[:10]).isoformat()
        except ValueError:
            return None
    return None


def ts(s, host=None):
    s = clean(s)
    if not s:
        return None
    if re.search(r'(Z|[+-]\d{2}:?\d{2})$', s):
        return s
    return s + LOCAL_TIME_HOSTS.get(host, 'Z')


def norm_url(u):
    u = (u or '').strip().split('#')[0].rstrip('/')
    u = re.sub(r'^https?://(www\.)?', '', u, flags=re.I)
    return u.lower()


def netloc(u):
    m = re.match(r'^https?://(?:www\.)?([^/:?#]+)', (u or '').strip(), flags=re.I)
    return m.group(1).lower() if m else None


def slugify(s):
    s = unicodedata.normalize('NFKD', s or '').encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', '-', s).strip('-')


def method_of(raw):
    raw = (raw or '').strip()
    if not raw:
        return 'unstated'
    for pat, m in METHOD:
        if re.search(pat, raw):
            return m
    raise SystemExit(f'unmapped match method: {raw!r}')


def sha1_file(path):
    h = hashlib.sha1()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


class Docs:
    def __init__(self, data):
        self.data = data
        self.by_path = collections.OrderedDict()

    def key(self, rel, title, origin_url=None):
        if rel not in self.by_path:
            p = os.path.join(self.data, rel)
            self.by_path[rel] = dict(path=rel, sha1=sha1_file(p), byte_size=os.path.getsize(p),
                                     file_mtime=datetime.fromtimestamp(os.path.getmtime(p), timezone.utc).isoformat(),
                                     origin_url=origin_url, title=title)
        return rel


# ------------------------------------------------------------------------------------------------ parse
def parse(data, snapshot=None):
    A = os.path.join(data, 'availability')
    C = os.path.join(A, 'snapshots', snapshot) if snapshot else A  # calendar inputs
    docs = Docs(data)
    out = collections.OrderedDict()
    problems = []

    villas = rows(os.path.join(data, 'villas/villas.csv'))
    villa_keys = {v['villa_key'] for v in villas}
    vdoc = docs.key('villas/villas.csv', 'Villa entities built from the agency listings')
    vrows = []
    for v in villas:
        detail = {k: v[k] for k in ('n_agencies', 'agencies', 'min_weekly_rate', 'max_weekly_rate', 'rate_currency',
                                    'n_permits', 'latest_permit_date', 'sibarth_org_id', 'db_villa_key') if clean(v.get(k))}
        ids = [x for x in (v['db_villa_key'] or '').split(';') if re.match(r'^[0-9a-f-]{36}$', x.strip())]
        vrows.append(dict(villa_key=v['villa_key'], canonical_name=v['canonical_name'], area=v['area'],
                          bedrooms=intval(v['bedrooms']), bedrooms_source=v['bedrooms_source'], lat=num(v['lat']),
                          lon=num(v['lon']), point_precision=v['precise_point'], point_source=v['point_source'],
                          parcel_raw=v['parcel'], parcel_confidence=v['parcel_confidence'], parcel_flags=v['parcel_flags'],
                          owner_siren=v['owner_siren'] if re.match(r'^\d{9}$', v['owner_siren'] or '') else None,
                          owner_company=v['owner_company'], identity_flag=v['identity_flag'],
                          legacy_property_id=ids[0] if len(ids) == 1 else None, build_detail=detail, document_id=vdoc))
    out['villas'] = vrows

    # Listing keys per host: norm(url) -> listing_key. Concierge rows keep their stored source_url as key.
    keymap = collections.defaultdict(dict)
    listings = collections.OrderedDict()   # (host, key) -> payload
    identity = {}                          # (host, key) -> identity (one assertion per listing per run)

    vl_doc = docs.key('villas/villa_listings.csv', 'Concierge listings already in public.properties, with villa keys')
    for r in rows(os.path.join(data, 'villas/villa_listings.csv')):
        host = CONCIERGE_HOST[r['host']]
        key = r['source_url'].strip()
        keymap[host][norm_url(key)] = key
        listings[(host, key)] = dict(host=host, listing_key=key, claim_property_id=r['property_id'], document_id=vl_doc)
        if r['villa_key'] in villa_keys:
            identity[(host, key)] = dict(villa_key=r['villa_key'], method='villa_entity_build', method_raw='villa_listings.csv',
                                         asserted_by='villas/villa_listings.csv', document_id=vl_doc)

    domains = collections.defaultdict(collections.Counter)
    n_rates = 0
    rate_skips = collections.Counter()
    listing_files = sorted(glob.glob(os.path.join(A, '*_listings.csv')))
    marla_horizon = {}
    for f in listing_files:
        host = os.path.basename(f)[:-len('_listings.csv')]
        if host not in HOSTS:
            raise SystemExit(f'unknown host file stem: {host}')
        rel = os.path.relpath(f, data)
        doc = docs.key(rel, f'{host} rental listings')
        seen = set()
        for r in rows(f):
            url = clean(r.get('url'))
            key = url or clean(r.get('slug'))
            if not key:
                problems.append(f'{rel}: listing with neither url nor slug: {r.get("name")}')
                continue
            if url:
                key = keymap[host].get(norm_url(url), url)
                domains[host][netloc(url)] += 1
            if key in seen:
                raise SystemExit(f'{rel}: duplicate listing key {key}')
            seen.add(key)
            for alt in (url, clean(r.get('ics_url'))):
                if alt:
                    keymap[host].setdefault(norm_url(alt), key)
            if not url:
                keymap[host].setdefault('slug:' + r['slug'], key)
            fetched = ts(r.get('fetched_at'), host)
            rates = []
            try:
                periods = json.loads(r.get('rate_periods') or '[]')
            except json.JSONDecodeError:
                periods = []
                problems.append(f'{rel}: unreadable rate_periods for {key}')
            for i, x in enumerate(periods, 1):
                amount = num(x.get('amount'))
                cur = (x.get('currency') or '').strip().upper()
                if amount is None or not re.match(r'^[A-Z]{3}$', cur):
                    rate_skips[host] += 1
                    continue
                unit = (x.get('per') or x.get('unit') or '').strip().lower()
                label = (x.get('label') or '').strip()
                per = {'week': 'week', 'weekly': 'week', 'per week': 'week', 'night': 'night', 'nightly': 'night',
                       'per night': 'night', 'month': 'month', 'monthly': 'month', 'stay': 'stay'}.get(unit)
                if per is None and not unit:
                    per = {'nightly': 'night', 'weekly': 'week'}.get(label.lower())
                detail = {k: v for k, v in x.items() if k not in ('label', 'start', 'end', 'amount', 'currency', 'per',
                                                                 'bedrooms', 'min_nights') and v not in (None, '')}
                if unit and per is None:
                    detail['unit_raw'] = unit
                for k in ('start', 'end'):
                    if clean(x.get(k)) and not isodate(x.get(k)):
                        detail[k + '_raw'] = x.get(k)
                rates.append(dict(source='listing_rate_json', fetched_at=fetched, ordinal=i, label=label,
                                  start_on=isodate(x.get('start')), end_on=isodate(x.get('end')), amount=amount,
                                  currency=cur, per=per, bedrooms=intval(x.get('bedrooms')),
                                  min_nights=intval(x.get('min_nights')), detail=detail or None))
            if rates and not fetched:
                raise SystemExit(f'{rel}: rates without fetched_at for {key}')
            n_rates += len(rates)
            extra = {k: v for k, v in r.items() if k not in LISTING_CORE and clean(v)}
            specs = {k: intval(r[k]) for k in ('bedrooms', 'bathrooms', 'capacity', 'guests', 'sleeps', 'max_occupancy', 'max_guests')
                     if intval(r.get(k)) is not None}
            ext = next((clean(r.get(k)) for k in ('property_id', 'villa_id', 'house_id', 'site_id', 'post_id', 'vod_villa_id', 'listing_id')
                        if clean(r.get(k))), None)
            listings[(host, key)] = dict(
                host=host, listing_key=key, url=url, name=clean(r.get('name') or r.get('title')), area=clean(r.get('area') or r.get('lieu_dit')),
                lat=num(r.get('lat')), lon=num(r.get('lon')), listing_type='rental', specs=dict(specs, property_type_raw='villa'),
                external_id=f'{host}:{ext}' if ext else None, island=dict(extra, file=rel, fetched_at=fetched, villa_key=clean(r.get('villa_key')),
                                             match=clean(r.get('match_method') or r.get('match_how'))),
                rates=rates, document_id=doc,
                claim_property_id=listings.get((host, key), {}).get('claim_property_id'))
            if listings[(host, key)]['claim_property_id'] is None:
                listings[(host, key)].pop('claim_property_id')
            else:
                # a concierge row keeps its fields; only its key, identity and rates land
                claim = listings[(host, key)].pop('claim_property_id')
                listings[(host, key)] = dict(host=host, listing_key=key, claim_property_id=claim, rates=rates, document_id=doc)
            raw_m = clean(r.get('match_method') or r.get('match_how'))
            vk = clean(r.get('villa_key'))
            m = method_of(raw_m)
            if vk in villa_keys and m is not None:
                identity[(host, key)] = dict(villa_key=vk, method=m, method_raw=raw_m, asserted_by=rel, document_id=doc)
            elif (host, key) in identity and identity[(host, key)]['asserted_by'] != 'villas/villa_listings.csv':
                pass
            else:
                identity.setdefault((host, key), dict(villa_key=None, method='unmatched', method_raw=raw_m or 'no villa_key',
                                                      asserted_by=rel, document_id=doc))
            if host == 'marlavillas':
                marla_horizon[key] = (isodate(r.get('calendar_from')), isodate(r.get('calendar_to')))

    # Sales listings (same properties table, listing_type sale).
    for f in sorted(glob.glob(os.path.join(A, '*_sales.csv'))):
        host = os.path.basename(f)[:-len('_sales.csv')]
        if host not in HOSTS:
            raise SystemExit(f'unknown host file stem: {host}')
        rel = os.path.relpath(f, data)
        doc = docs.key(rel, f'{host} sales listings')
        seen = collections.Counter()
        for r in rows(f):
            url = clean(r.get('url'))
            if not url:
                problems.append(f'{rel}: sale without url: {r.get("name") or r.get("name_ref")}')
                continue
            seen[url] += 1
            key = url if seen[url] == 1 else f'{url}#{seen[url]}'
            domains[host][netloc(url)] += 1
            fetched = ts(r.get('fetched_at'), host)
            specs = {k: num(r[k]) for k in ('bedrooms', 'bathrooms', 'living_m2', 'land_m2', 'surface_m2',
                                            'surface_m2_as_listed', 'm2_unlabeled') if num(r.get(k)) is not None}
            ptype = clean(r.get('property_type') or r.get('category'))
            listings[(host, key)] = dict(
                host=host, listing_key=key, url=url, name=clean(r.get('name') or r.get('name_ref') or r.get('title')),
                area=clean(r.get('area') or r.get('area_lieu_dit')), lat=num(r.get('lat')), lon=num(r.get('lon')),
                listing_type='sale', specs=dict(specs, property_type_raw=(ptype or 'real_estate').lower()[:60]),
                sale_price=num(r.get('price')), sale_currency=(clean(r.get('currency')) or 'EUR').upper()[:3],
                external_id=(lambda e: f'{host}:{e}' if e else None)(clean(r.get('ref') or r.get('apimo_ref') or r.get('property_id'))),
                island=dict({k: v for k, v in r.items() if clean(v)}, file=rel, fetched_at=fetched),
                rates=[], document_id=doc)
            vk = clean(r.get('villa_key'))
            if vk in villa_keys:
                raw_m = clean(r.get('match_how') or r.get('match_method'))
                m = method_of(raw_m)
                if m is not None:
                    identity[(host, key)] = dict(villa_key=vk, method=m, method_raw=raw_m, asserted_by=rel, document_id=doc)

    # Calendars.
    reads = collections.OrderedDict()   # (host, key, fetched) -> read payload
    unjoined = collections.Counter()
    unread = collections.Counter()  # snapshot rows of listings the ledger does not mark read

    ledger = {}  # snapshot mode: (host, norm url) -> fetched_at of the run's successful read
    if snapshot:
        rel = os.path.relpath(os.path.join(C, '_calendar_reads.csv'), data)
        ldoc = docs.key(rel, f'Calendar read ledger, snapshot {snapshot}')
        failed = collections.Counter()
        for r in rows(os.path.join(data, rel)):
            host = r['source']
            if host not in HOSTS:
                raise SystemExit(f'{rel}: unknown source {host}')
            if r['read_ok'] != 'true' or not clean(r.get('fetched_at')):
                failed[host] += 1
                continue
            k = (host, norm_url(r['url']))
            f = ts(r['fetched_at'], host)
            if k not in ledger or f > ledger[k][0]:
                ledger[k] = (f, r['url'])
        for host, n in sorted(failed.items()):
            problems.append(f'{rel}: {host}: {n} listings not read this run; their previous read stays current')

    def read_for(host, url, fetched, doc):
        if snapshot:
            hit = ledger.get((host, norm_url(url)))
            if hit is None:
                unread[host] += 1
                return None
            fetched = hit[0]
        key = keymap[host].get(norm_url(url))
        if key is None:
            unjoined[host] += 1
            return None
        rk = (host, key, fetched)
        if rk not in reads:
            rd = dict(host=host, listing_key=key, fetched_at=fetched, status='open', status_raw=None, document_id=doc,
                      horizon_start=None, horizon_end=None, spans=[])
            if host == 'marlavillas' and key in marla_horizon:
                a, b = marla_horizon[key]
                rd['horizon_start'] = a
                rd['horizon_end'] = (date.fromisoformat(b) + timedelta(days=1)).isoformat() if b else None
            reads[rk] = rd
        return reads[rk]

    def add_span(rd, start, end, kind_raw, label=None, detail=None):
        s, e = isodate(start), isodate(end)
        if not s or not e:
            problems.append(f'{rd["host"]}: span with unreadable dates {start!r} {end!r}')
            return
        rd['spans'].append(dict(start_on=s, end_raw=e, kind_raw=kind_raw, label=label, detail=detail))

    for f in sorted(glob.glob(os.path.join(C, '*_unavailable.csv'))):
        host = os.path.basename(f)[:-len('_unavailable.csv')]
        if host == 'sibarth' and os.path.exists(os.path.join(C, 'sibarth_availability.csv')):
            continue  # sibarth lands from sibarth_availability.csv (ranges and rates)
        if host not in HOSTS:
            raise SystemExit(f'unknown host file stem: {host}')
        rel = os.path.relpath(f, data)
        doc = docs.key(rel, f'{host} calendar')
        clockless = collections.Counter()
        for r in rows(f):
            if not clean(r.get('fetched_at')):  # a read with no clock cannot be placed in time: not landed
                clockless[r['url']] += 1
                continue
            rd = read_for(host, r['url'], ts(r['fetched_at'], host), doc)
            if rd is None:
                continue
            if host == 'edenrock':
                add_span(rd, r['start'], r['end'], 'edenrock_unavailable')
            elif clean(r['start']):
                add_span(rd, r['start'], r['end'], r['kind'])
            else:
                marker = (r.get('kind') or '').strip()
                if marker not in OPEN_MARKERS:
                    raise SystemExit(f'{rel}: unknown open-calendar marker {marker!r}')
                rd['status_raw'] = marker
                rd['status'] = OPEN_MARKERS[marker]
        for u, n in clockless.items():
            problems.append(f'{rel}: {n} rows for {u} have no fetched_at; not landed')
    for rel, host in ((os.path.relpath(os.path.join(C, 'missimmo_calendar_stale.csv'), data), 'missimmo'),):
        if not os.path.exists(os.path.join(data, rel)):
            continue
        doc = docs.key(rel, 'Miss Immo calendars that end before the fetch')
        for r in rows(os.path.join(data, rel)):
            rd = read_for(host, r['url'], ts(r['fetched_at'], host), doc)
            if rd is not None:
                rd['status'], rd['status_raw'] = 'stale', r['kind']
                le = isodate(r.get('calendar_last_entry'))
                if le:
                    rd['horizon_end'] = (date.fromisoformat(le) + timedelta(days=1)).isoformat()

    rel = os.path.relpath(os.path.join(C, 'sibarth_availability.csv'), data)
    sib_rows = rows(os.path.join(data, rel)) if os.path.exists(os.path.join(data, rel)) else []
    doc = docs.key(rel, 'Sibarth booked ranges and rate periods') if sib_rows else None
    sib_rates = collections.defaultdict(list)
    for r in sib_rows:
        fetched = ts(r['fetched_at'], 'sibarth')
        rd = read_for('sibarth', r['url'], fetched, doc)
        if rd is None:
            continue
        if r['kind'] == 'booked':
            add_span(rd, r['start'], r['end'], 'booked', clean(r['label']))
        elif r['kind'] == 'rate':
            lst = sib_rates[(rd['listing_key'], fetched)]
            amount = num(r['rate_usd_week'])
            if amount is not None:
                lst.append(dict(source='sibarth_rate_row', fetched_at=fetched, ordinal=len(lst) + 1, label=clean(r['label']),
                                start_on=isodate(r['start']), end_on=isodate(r['end']), amount=amount, currency='USD',
                                per='week', bedrooms=None, min_nights=None, detail=None))
        else:
            raise SystemExit(f'{rel}: unknown kind {r["kind"]!r}')
    for (key, fetched), rs in sib_rates.items():
        lp = listings[('sibarth', key)]
        lp.setdefault('rates', []).extend(rs)
        lp['document_id'] = lp.get('document_id') or doc
        n_rates += len(rs)

    rel = os.path.relpath(os.path.join(C, 'wimco_booked_days.csv'), data)
    wim_rows = rows(os.path.join(data, rel)) if os.path.exists(os.path.join(data, rel)) else []
    doc = docs.key(rel, 'WIMCO booked days') if wim_rows else None
    days = collections.defaultdict(list)
    for r in wim_rows:
        d = (r['day'] or '').strip()
        if not d:  # a read with no booked day: the calendar is open
            days.setdefault((r['url'], ts(r['fetched_at'], 'wimco')), [])
            continue
        days[(r['url'], ts(r['fetched_at'], 'wimco'))].append((date(int(d[:4]), int(d[4:6]), int(d[6:])), r['departure_okay'] == '1'))
    for (url, fetched), ds in days.items():
        rd = read_for('wimco', url, fetched, doc)
        if rd is None:
            continue
        run = []
        for d, dep in sorted(set(ds)) + [(None, False)]:
            if run and (d is None or d != run[-1][0] + timedelta(days=1)):
                dep_days = [x.isoformat() for x, ok in run if ok]
                add_span(rd, run[0][0].isoformat(), run[-1][0].isoformat(), 'wimco_booked_day',
                         detail={'departure_okay_days': dep_days} if dep_days else None)
                run = []
            if d is not None:
                run.append((d, dep))

    if snapshot:  # a listing read OK with no row in any calendar file: an open calendar
        for (host, nu), (fetched, url) in ledger.items():
            key = keymap[host].get(nu)
            if key is None:
                unjoined[host] += 1
                continue
            if (host, key, fetched) not in reads:
                read_for(host, url, fetched, ldoc)
        for host, n in sorted(unread.items()):
            problems.append(f'snapshot {snapshot}: {host}: {n} calendar rows of listings not read OK this run; not landed')
    for rd in reads.values():
        seen = set()
        uniq = []
        for s in rd['spans']:
            k = (s['start_on'], s['end_raw'], s['kind_raw'])
            if k not in seen:
                seen.add(k)
                uniq.append(s)
        rd['spans'] = uniq
        if uniq and rd['status'] in ('open', 'empty_unmaintained'):
            rd['status'] = 'spans'  # stale and blocked_all flags outrank the ranges they carry
    if unjoined and snapshot:
        problems.append(f'snapshot {snapshot}: reads that join no listing (not landed): {dict(unjoined)}')
    elif unjoined:
        raise SystemExit(f'calendar rows that join no listing: {dict(unjoined)}')
    out['calendar'] = list(reads.values())

    # Identity onto listings, then listings.
    for k, ident in identity.items():
        if k in listings:
            listings[k]['identity'] = {x: ident[x] for x in ('villa_key', 'method', 'method_raw', 'asserted_by')}
    out['listings'] = list(listings.values())

    # Host links: domain from listing URLs; SIREN from the agency registry by website domain.
    registry = rows(os.path.join(A, 'agency_registry.csv'))
    hosts = []
    for code in sorted(HOSTS):
        dom = domains[code].most_common(1)[0][0] if domains[code] else None
        if dom is None:
            dom = {'wimco': 'wimco.com', 'sibarth': 'sibarth.com', 'edenrock': 'edenrockvillarental.com',
                   'stbarth': 'stbarth.com'}.get(code)
        reg = [g for g in registry if dom and netloc('https://' + (g['website'] or '').strip().split('/')[0]) == dom
               and re.match(r'^\d{9}$', g['siren'] or '')]
        if not reg:  # the registry's [stem] tag names the file stems it covers
            reg = [g for g in registry if re.match(r'^\d{9}$', g['siren'] or '')
                   and code in {TAG_HOST.get(t, t) for m in [re.search(r'\[([^\]]+)\]\s*$', g['name'] or '')] if m
                                for t in m.group(1).split('+')}]
        sirens = {g['siren'] for g in reg}
        hosts.append(dict(code=code, domain=dom, siren=reg[0]['siren'] if len(sirens) == 1 else None,
                          registry_name=reg[0]['name'] if len(sirens) == 1 else None))
    out['hosts'] = hosts
    print('hosts with a registry siren: %d of %d' % (sum(1 for h in hosts if h['siren']), len(hosts)), file=sys.stderr)
    docs.key('availability/agency_registry.csv', 'Agency registry (Sirene) with websites')

    # Cadastre parcels.
    rel = 'houses/cadastre.js'
    doc = docs.key(rel, 'Collectivité cadastre layer (carte d\'urbanisme, Dec 2023)')
    txt = open(os.path.join(data, rel), encoding='utf-8').read()
    gj = json.loads(txt[txt.index('{'):].rstrip().rstrip(';'))
    layer = gj.get('name') or 'cadastre'
    out['parcels'] = [dict(parcel_raw=ft['properties']['parcelle'], layer=layer, geometry=ft['geometry'], document_id=doc)
                      for ft in gj['features']]

    rel = 'houses/buildings.csv'
    doc = docs.key(rel, 'IGN BD TOPO buildings with parcel')
    out['buildings'] = [dict(building_id=r['building_id'], lon=num(r['lon']), lat=num(r['lat']),
                             footprint_m2=intval(r['footprint_m2']), height_m=num(r['height_m']), usage=r['usage'],
                             nature=r['nature'], light=r['light'] == 'True', parcel_raw=clean(r['parcel']), document_id=doc)
                        for r in rows(os.path.join(data, rel))]

    dest = collections.defaultdict(set)
    erp = set()
    pp = os.path.join(data, 'construction_private/permits.csv')
    if os.path.exists(pp):
        for r in rows(pp):
            d = unicodedata.normalize('NFKD', r.get('destination') or '').encode('ascii', 'ignore').decode().lower()
            tags = set()
            if 'habit' in d:
                tags.add('habitation')
            if 'commerc' in d:
                tags.add('commerce')
            if 'restaur' in d:
                tags.add('restauration')
            if 'bureau' in d:
                tags.add('bureaux')
            if 'hotel' in d or 'heberg' in d:
                tags.add('hebergement_hotelier')
            for part in re.split(r'[,;/&]| et ', r.get('parcel') or ''):
                m = re.match(r'^\s*([A-Za-z]{1,2})\s*0*(\d{1,4})\s*$', part)
                if not m:
                    continue
                pk = m.group(1).upper() + str(int(m.group(2)))
                dest[pk] |= tags
                if (r.get('erp_flag') or '').strip() == '1':
                    erp.add(pk)
    rel = 'houses/houses_by_parcel.csv'
    doc = docs.key(rel, 'Parcels with a non-light building of 40 m2 or more')
    hrows = []
    for r in rows(os.path.join(data, rel)):
        pk = re.sub(r'\s', '', r['parcel']).upper()
        m = re.match(r'^([A-Z]{1,2})0*(\d+)$', pk)
        pk = m.group(1) + str(int(m.group(2))) if m else pk
        hrows.append(dict(parcel_raw=r['parcel'], parcel_m2=intval(r['parcel_m2']), n_buildings=intval(r['n_buildings']) or 0,
                          main_building_m2=intval(r['main_building_m2']), total_built_m2=intval(r['total_built_m2']),
                          max_height_m=num(r['max_height_m']), lon=num(r['lon']), lat=num(r['lat']),
                          ban_addresses=r['ban_addresses'], n_permits=intval(r['n_permits']),
                          latest_permit_on=isodate(r['latest_permit']), agency_villas=r['agency_villas'],
                          company_owner=r['company_owner'], permit_destinations=sorted(dest.get(pk, ())),
                          permit_erp=pk in erp, document_id=doc))
    out['houses'] = hrows

    # DVF.
    dvf = []
    for f in sorted(glob.glob(os.path.join(data, 'census/dvf/c97123_*.csv'))):
        with open(f, encoding='utf-8') as fh:
            head = fh.readline()
            if not head.startswith('id_mutation,'):
                problems.append(f'{os.path.relpath(f, data)}: not a DVF CSV (skipped)')
                continue
        year = int(re.search(r'_(\d{4})\.csv$', f).group(1))
        rel = os.path.relpath(f, data)
        doc = docs.key(rel, f'geo-DVF {year}, commune 97123',
                       f'https://files.data.gouv.fr/geo-dvf/latest/csv/{year}/communes/971/97123.csv')
        occ = collections.Counter()
        with open(f, encoding='utf-8') as fh:
            lines = fh.read().splitlines()
        hdr = next(csv.reader([lines[0]]))
        for line in lines[1:]:
            if not line.strip():
                continue
            h = hashlib.sha1(line.encode()).hexdigest()
            occ[h] += 1
            r = dict(zip(hdr, next(csv.reader([line]))))
            dvf.append(dict(row_key=f'geo_dvf_csv:{h}:{occ[h]}', source='geo_dvf_csv', file_year=year,
                            id_mutation=r['id_mutation'], date_mutation=r['date_mutation'],
                            numero_disposition=r['numero_disposition'], nature_mutation=r['nature_mutation'],
                            valeur_fonciere=num(r['valeur_fonciere']), id_parcelle_raw=r['id_parcelle'],
                            type_local=r['type_local'], surface_reelle_bati=intval(r['surface_reelle_bati']),
                            nombre_pieces=intval(r['nombre_pieces_principales']), nature_culture=r['nature_culture'],
                            surface_terrain=intval(r['surface_terrain']), nombre_lots=intval(r['nombre_lots']),
                            lon=num(r['longitude']), lat=num(r['latitude']), raw=r, document_id=doc))
    hist_lines = hist_kept = 0
    DG = ['code_service_ch', 'reference_document', 'article_cgi_1', 'article_cgi_2', 'article_cgi_3', 'article_cgi_4',
          'article_cgi_5', 'no_disposition', 'date_mutation', 'nature_mutation', 'valeur_fonciere', 'no_voie', 'btq',
          'type_de_voie', 'code_voie', 'voie', 'code_postal', 'commune', 'code_departement', 'code_commune',
          'prefixe_de_section', 'section', 'no_plan', 'no_volume', 'lot1', 'carrez1', 'lot2', 'carrez2', 'lot3', 'carrez3',
          'lot4', 'carrez4', 'lot5', 'carrez5', 'nombre_de_lots', 'code_type_local', 'type_local', 'identifiant_local',
          'surface_reelle_bati', 'nombre_pieces_principales', 'nature_culture', 'nature_culture_speciale', 'surface_terrain']
    for f in sorted(glob.glob(os.path.join(data, 'census/dvf_history/sbh_*.txt'))):
        year = int(re.search(r'sbh_(\d{4})\.txt$', f).group(1))
        rel = os.path.relpath(f, data)
        occ = collections.Counter()
        kept = []
        with open(f, encoding='utf-8', errors='replace') as fh:
            for line in fh:
                if not line.endswith('\n'):  # a file still downloading: its last line may be cut, and dvf rows are insert-only
                    problems.append(f'{rel}: last line has no newline; skipped until the file is complete')
                    continue
                line = line.rstrip('\n').rstrip('\r')
                hist_lines += 1
                p = line.split('|')
                if len(p) < len(DG) or p[0].startswith('Code service'):
                    continue
                commune = unicodedata.normalize('NFKD', p[17]).encode('ascii', 'ignore').decode().upper().strip()
                # DGFiP 2014-2020 files carry St Barthelemy as dept 971, commune code 23 (or 123), name "SAINT BARTHELEMY (ILE)".
                # The street name "Saint Barthelemy" in metropolitan communes sits in another column and never matches.
                if not ((p[18] == '971' and p[19].lstrip('0') in ('23', '123'))
                        or (p[18] in ('971', '977') and commune.startswith('SAINT BARTHELEMY (ILE)'))
                        or (p[18] == '977' and p[19].lstrip('0') == '701')):
                    continue
                r = dict(zip(DG, p))
                try:
                    dm = datetime.strptime(r['date_mutation'], '%d/%m/%Y').date().isoformat()
                except ValueError:
                    problems.append(f'{rel}: unreadable date {r["date_mutation"]!r}')
                    continue
                h = hashlib.sha1(line.encode()).hexdigest()
                occ[h] += 1
                kept.append(dict(row_key=f'dgfip_txt:{h}:{occ[h]}', source='dgfip_txt', file_year=year,
                                 id_mutation=f'{dm}|{r["no_disposition"]}|{r["valeur_fonciere"]}', date_mutation=dm,
                                 numero_disposition=r['no_disposition'], nature_mutation=r['nature_mutation'],
                                 valeur_fonciere=num(r['valeur_fonciere']),
                                 id_parcelle_raw=(r['section'].strip() + r['no_plan'].strip()) or None,
                                 type_local=r['type_local'], surface_reelle_bati=intval(r['surface_reelle_bati']),
                                 nombre_pieces=intval(r['nombre_pieces_principales']), nature_culture=r['nature_culture'],
                                 surface_terrain=intval(r['surface_terrain']), nombre_lots=intval(r['nombre_de_lots']),
                                 lon=None, lat=None, raw=r))
        if kept:
            doc = docs.key(rel, f'DGFiP DVF {year} (St Barthélemy lines)')
            for k in kept:
                k['document_id'] = doc
            dvf.extend(kept)
            hist_kept += len(kept)
    out['dvf'] = dvf

    rel = 'census/buyers_dvf_x_owner.csv'
    doc = docs.key(rel, 'DVF sales x current DGFiP legal-person owner')
    out['sale_owner_links'] = [dict(sale_on=r['sale_date'], nature=r['nature'], value_eur=num(r['value_eur']),
                                    parcels_raw=r['parcels'], owner_id_raw=r['current_owner_siren'], owner_name=r['current_owner'],
                                    legal_form=r['form'], owner_created_on=isodate(r['owner_created']), owner_naf=r['owner_naf'],
                                    owner_created_within_6m_before_sale={'True': True, 'False': False}.get(
                                        r['owner_created_within_6m_before_sale']),
                                    note=r['note'], document_id=doc)
                               for r in rows(os.path.join(data, rel))]

    rel = 'availability/hotels.csv'
    doc = docs.key(rel, 'Hotels with Atout France classification and capacity')
    hotels, edges = [], []
    for r in rows(os.path.join(data, rel)):
        hk = slugify(r['name'])
        siren = r['siren'] if re.match(r'^\d{9}$', r['siren'] or '') else None
        hotels.append(dict(hotel_key=hk, name=r['name'], operator_brand=r['operator_brand'], siren=siren, lieu_dit=r['lieu_dit'],
                           lat=num(r['lat']), lon=num(r['lon']), stars=intval(r['stars']), classified=r['classified'] == 'y',
                           rooms=intval(r['rooms']), capacity_persons=intval(r['capacity_persons']),
                           villas_or_suites=r['villas_or_suites_count'], source_of_capacity=r['source_of_capacity'],
                           booking_engine=r['booking_engine'], notes=r['notes'], document_id=doc))
        edges.append(dict(relation='operates_hotel', from_name=clean(r['operator_brand']) or r['name'], from_siren=siren,
                          to_name=r['name'], to_siren=None, to_hotel_key=hk, kind='', evidence_url=None, evidence_date=None,
                          evidence_quote=None, confidence='sirene_siren_at_hotel_address' if siren else None,
                          detail=dict(source_of_capacity=r['source_of_capacity'], notes=r['notes']), document_id=doc))
    out['hotels'] = hotels

    rel = 'enterprise_graph/club_sponsors.csv'
    doc = docs.key(rel, 'Club sponsors with evidence')
    seen = set()
    for r in rows(os.path.join(data, rel)):
        m = re.search(r'\((\d{9})\)', r['club'])
        k = (r['sponsor_name'], r['club'], r['sponsor_kind'] or '')
        if k in seen:
            problems.append(f'{rel}: duplicate sponsor edge {k} (first kept)')
            continue
        seen.add(k)
        edges.append(dict(relation='sponsors_club', from_name=r['sponsor_name'],
                          from_siren=r['sponsor_siren'] if re.match(r'^\d{9}$', r['sponsor_siren'] or '') else None,
                          to_name=r['club'], to_siren=m.group(1) if m else None, to_hotel_key=None, kind=r['sponsor_kind'] or '',
                          evidence_url=clean(r['evidence_url']) if re.match(r'^https?://', r['evidence_url'] or '') else None,
                          evidence_date=isodate(r['evidence_date']), evidence_quote=clean(r['evidence_quote']),
                          confidence=clean(r['confidence']),
                          detail={k2: v for k2, v in r.items() if k2 not in ('club', 'sponsor_name', 'sponsor_siren', 'sponsor_kind',
                                                                             'evidence_url', 'evidence_date', 'evidence_quote',
                                                                             'confidence') and clean(v)},
                          document_id=doc))
    out['org_edges'] = edges

    notes = []
    rel = 'enterprise_graph/existing_relationships.csv'
    doc = docs.key(rel, 'Owner: existing relationships')
    for r in rows(os.path.join(data, rel)):
        notes.append(dict(kind='existing_relationship', subject=r['entity'], siren=r['siren'], body=r,
                          recorded_on=isodate(r['recorded']), document_id=doc))
    rel = 'enterprise_graph/prospects.csv'
    doc = docs.key(rel, 'Owner: prospects')
    with open(os.path.join(data, rel), newline='', encoding='utf-8') as fh:
        for cells in csv.reader(fh):
            if len(cells) >= 2 and clean(cells[1]):
                notes.append(dict(kind='prospect', subject=cells[1].strip(), siren=None, body={'cells': cells},
                                  recorded_on=None, document_id=doc))
    out['private_notes'] = notes

    stats = dict(rates=n_rates, rate_skips=dict(rate_skips), dvf_history_lines=hist_lines, dvf_history_kept=hist_kept,
                 spans=sum(len(r['spans']) for r in reads.values()),
                 reads_by_status=dict(collections.Counter(r['status'] for r in reads.values())),
                 identity_by_method=dict(collections.Counter(i['method'] for i in identity.values())))
    return docs, out, problems, stats


# ------------------------------------------------------------------------------------------------ listing photos
# The photos an agency's own villa page shows, in its order, read from the page the calendar run already stored. Only the
# villa's own gallery: every site also shows other villas further down.
def _nuxt(page):
    """The data block of a Nuxt page: a flat list whose integers point at other slots."""
    m = re.search(r'<script[^>]*id="__NUXT_DATA__"[^>]*>(.*?)</script>', page, re.S)
    if not m:
        return None
    slots, memo = json.loads(m.group(1)), {}

    def at(i, depth=0):
        if not isinstance(i, int) or i < 0 or depth > 60:
            return None
        if i in memo:
            return memo[i]
        v = slots[i]
        if isinstance(v, list):
            if v and v[0] in ('Reactive', 'ShallowReactive', 'Ref', 'ShallowRef') and len(v) > 1:
                memo[i] = None
                memo[i] = at(v[1], depth + 1)
                return memo[i]
            memo[i] = out = []
            out.extend(at(x, depth + 1) if isinstance(x, int) else x for x in v)
            return out
        if isinstance(v, dict):
            memo[i] = out = {}
            out.update((k, at(x, depth + 1) if isinstance(x, int) else x) for k, x in v.items())
            return out
        memo[i] = v
        return v
    return at(0)


def _sibarth_photos(page):
    for v in ((_nuxt(page) or {}).get('data') or {}).values():
        docs = (((v.get('data') or {}).get('Villas') or {}).get('docs') or []) if isinstance(v, dict) else []
        for villa in docs[:1]:
            for x, room in ([(villa.get('cover'), None)] + [(x, None) for x in villa.get('photos') or []]
                            + [(x, r.get('name')) for r in villa.get('rooms') or [] for x in r.get('photos') or []]):
                if isinstance(x, dict) and x.get('url'):
                    yield x['url'], room, x.get('width'), x.get('height')


def _found(pattern):
    """Reads (address, width, height) out of a page; a pattern without sizes gives none."""
    def read(page):
        for m in re.finditer(pattern, page):
            g = m.groupdict()
            yield html.unescape(g['url']), None, intval(g.get('w')), intval(g.get('h'))
    return read


def _ld_images(prefix):
    """The image list of the villa's own JSON-LD block."""
    def read(page):
        m = re.search(r'"image"\s*:\s*\[\s*"' + prefix + r'[^\]]*\]', page)
        for u in json.loads(m.group(0).split(':', 1)[1]) if m else ():
            yield html.unescape(u).split('?')[0], None, None, None
    return read


def _myvilla_photos(page):
    """Every picture under the villa's own number, which is the one its list block names first."""
    m = re.search(r'"image"\s*:\s*\[\s*"https://cdn2?\.myvillainstbarth\.com/(\d+)/', page)
    for u in re.findall(r'https://cdn2?\.myvillainstbarth\.com/' + m.group(1) + r'/[^"\s?<>]+(?=\?class=)', page) if m else ():
        yield html.unescape(u), None, None, None


def _lebarth_photos(page):
    m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', page, re.S)
    images = json.loads(m.group(1))['props']['pageProps']['currentVilla']['images'] if m else []
    shown = [i for i in images if (i.get('image') or {}).get('url')]
    # its opening slider, then its gallery; most pages repeat order numbers and list the ties differently each day, so the id decides
    for i in sorted(shown, key=lambda i: (not i.get('isMainImage'), i.get('order') or 0, i.get('id') or 0)):
        yield i['image']['url'], (i.get('galleryCategory') or {}).get('name'), i['image'].get('width'), i['image'].get('height'), bool(i.get('isMainImage'))


LISTING_PHOTOS = {
    'sibarth': _sibarth_photos,
    'lebarth': _lebarth_photos,
    'myvilla': _myvilla_photos,
    'elan': _ld_images(r'https://media\.elanvillarental\.com/'),
    'corcoran': _found(r'data-image-src="(?P<url>/uploads/villa/pictures/[^"]+)"'),
    'marlavillas': _found(r'data-type="image"\s+href=\s*"(?P<url>https://static\.marlavillas\.com/icache/size/1340c767/[^"]+)"'),
    'bucketlistvilla': _found(r'<a\s+href="(?P<url>https://www\.booking\.bucketlistvilla\.com/vacation/fotos/[^"]+)"\s+id="ft_\d+"\s+data-size="(?P<w>\d+)x(?P<h>\d+)"'),
    'terredestbarth': _found(r'<meta property="og:image" content="(?P<url>https://terredestbarth\.com/wp-content/uploads/[^"]+)" />\s*'
                             r'<meta property="og:image:width" content="(?P<w>\d+)" />\s*<meta property="og:image:height" content="(?P<h>\d+)" />'),
}
PHOTO_ORIGIN = {'corcoran': 'https://www.corcoranstbarth.com', 'lebarth': 'https://backend.lebarthvillas.com'}
MAX_LISTING_PHOTOS = 60  # as the first Le Barth loader took; the app shows 12


def photos_of(host, page):
    """The villa's own photos on one stored page, in the page's order, each once: [{url, label, width, height, cover}].
    cover only where the page marks its covers; elsewhere the first photo is the cover."""
    out = {}
    for url, label, w, h, *cover in LISTING_PHOTOS[host](page):
        url = urllib.parse.quote(PHOTO_ORIGIN.get(host, '') + url, safe="%/:=&?~#+!$,;'@()*[]")  # some names hold spaces or accents
        p = out.setdefault(url, dict(url=url, label=None, width=w or None, height=h or None))
        p['label'] = p['label'] or clean(label)
        if cover:
            p['cover'] = cover[0]
    return list(out.values())[:MAX_LISTING_PHOTOS]


def stored_pages(folder):
    """The pages one day's calendar run stored of one agency: address -> file name."""
    out = {}
    if os.path.exists(os.path.join(folder, 'index.tsv')):
        with open(os.path.join(folder, 'index.tsv'), encoding='utf-8') as f:
            for line in f:  # time, method, status, bytes, n, url
                c = line.rstrip('\n').split('\t')
                if len(c) > 5 and c[1] == 'GET' and c[2] == '200':
                    out[norm_url(c[5])] = hashlib.sha1(f'GET {c[5]}'.encode()).hexdigest()[:20] + '.html'
    return out


def land_photos(api, data, snap):
    """The photos of the listings that want them, from the villa pages this day's calendar run stored. Asks no site anything.
    A listing whose page was stored again on a later day is passed over, so replaying an old day does not bring back its photos."""
    want = {(w['host'], norm_url(w['url'])): w['property_id'] for w in api.call('island_land_listing_photos', {})['wanted']}
    raw = os.path.join(data, 'availability', 'raw_cal')
    later = [d for d in (os.listdir(raw) if os.path.isdir(raw) else []) if re.fullmatch(r'\d{4}-\d\d-\d\d', d) and d > snap]
    found, changed_pages, again = [], [], 0
    for host in LISTING_PHOTOS:
        folder = os.path.join(raw, snap, host)
        pages, empty = {want[host, url]: name for url, name in stored_pages(folder).items() if (host, url) in want}, 0
        for day in later:
            for url in stored_pages(os.path.join(raw, day, host)):
                again += pages.pop(want.get((host, url)), None) is not None
        for property_id, name in pages.items():
            try:
                with open(os.path.join(folder, name), encoding='utf-8', errors='replace') as f:
                    photos = photos_of(host, f.read())
            except (OSError, ValueError, TypeError, AttributeError, LookupError):
                photos = []
            if photos:
                found.append(dict(property_id=property_id, photos=photos))
            else:
                empty += 1
        if empty and empty * 2 > len(pages):  # a few listings have no photo; most of them having none is a new page layout
            changed_pages.append(f'{host} {empty} of {len(pages)}')
    tot, refused = collections.Counter(), []
    for b in batches(found, max_n=100):
        res = api.call('island_land_listing_photos', {'listings': b})
        refused += res.pop('refused', [])
        tot.update(res)
    print(f'landed photos {snap}: wanted={len(want)} pages={len(found)} ' + (f'read again later={again} ' if again else '') + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())))
    if found:  # the daily job may have run before this
        print('folded photos:', api.call('island_fold_villa_photos', {}))
    if refused or changed_pages:
        raise SystemExit(f'photos: refused {len(refused)} listings {json.dumps(refused[:5])}; pages without a photo: {", ".join(changed_pages) or "none"}')



# ------------------------------------------------------------------------------------------------ landing
class Rest:
    def __init__(self):
        self.origin = os.environ.get('VITE_SUPABASE_URL', '').rstrip('/')
        self.key = os.environ.get('SUPABASE_SERVICE_ROLE_KEY', '')
        if not self.origin or not self.key:
            raise SystemExit('run under dotenvx: VITE_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are required')

    def call(self, fn, payload):
        return self.call_raw(fn, {'p': payload})

    def call_raw(self, fn, body):
        req = urllib.request.Request(f'{self.origin}/rest/v1/rpc/{fn}', data=json.dumps(body).encode(), method='POST',
                                     headers={'apikey': self.key, 'Authorization': f'Bearer {self.key}',
                                              'Content-Type': 'application/json', 'x-nuke-writer': 'island_land_stbarth'})
        try:
            with urllib.request.urlopen(req, timeout=180) as resp:
                return json.loads(resp.read() or b'null')
        except urllib.error.HTTPError as e:
            raise SystemExit(f'{fn} failed: HTTP {e.code} {e.read()[:800]!r}')


class Psql:
    """Local test database (superuser): payload through a temp file and pg_read_file."""

    def __init__(self):
        self.db = os.environ['ISLAND_PSQL']

    def call(self, fn, payload):
        with tempfile.NamedTemporaryFile('w', suffix='.json', delete=False) as t:
            json.dump(payload, t)
        try:
            res = subprocess.run(['psql', '-X', '-v', 'ON_ERROR_STOP=1', '-At', '-d', self.db, '-c',
                                  f"select public.{fn}(pg_read_file('{t.name}')::jsonb)"], capture_output=True, text=True)
            if res.returncode:
                raise SystemExit(f'{fn} failed: {res.stderr[:1500]}')
            out = res.stdout.strip()
            try:
                return json.loads(out or 'null')
            except json.JSONDecodeError:
                return out  # a bare uuid
        finally:
            os.unlink(t.name)


def batches(items, limit=BATCH_BYTES, max_n=2000):
    cur, size = [], 0
    for it in items:
        n = len(json.dumps(it, default=str))
        if cur and (size + n > limit or len(cur) >= max_n):
            yield cur
            cur, size = [], 0
        cur.append(it)
        size += n
    if cur:
        yield cur


def land_snapshot(data, snap, args):
    if not os.path.exists(os.path.join(data, 'availability', 'snapshots', snap, '_calendar_reads.csv')):
        raise SystemExit(f'snapshot {snap}: no _calendar_reads.csv (run not finished, or not a snapshot day)')
    docs, out, problems, stats = parse(data, snap)
    cal = out['calendar']
    print(f'snapshot {snap}: reads={len(cal)} spans={sum(len(r["spans"]) for r in cal)} '
          f'by_status={dict(collections.Counter(r["status"] for r in cal))} '
          f'by_host={dict(sorted(collections.Counter(r["host"] for r in cal).items()))}')
    for p in problems:
        if 'snapshot' in p or '_calendar_reads' in p:
            print('  note:', p)
    if '--dry-run' in args:
        return
    api = Psql() if '--psql' in args else Rest()
    used = {r['document_id'] for r in cal}
    ids = {k: api.call('island_land_document', v) for k, v in docs.by_path.items() if k in used}
    for r in cal:
        r['document_id'] = ids[r['document_id']]
    tot = collections.Counter()
    for b in batches(cal, max_n=200):
        for k, v in (api.call('island_land_calendar', b) or {}).items():
            if isinstance(v, (int, float)):
                tot[k] += v
    print(f'landed calendar {snap}: ' + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())))
    print('folded header facts:', api.call('island_fold_header_facts', {}))
    land_photos(api, data, snap)


HOST_COUNTRY = {'airbnb': 'US', 'lecollectionist': 'FR'}  # hosts with no SIREN whose seat is known; others are not created


def compact(name):
    f = unicodedata.normalize('NFKD', name or '').encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]', '', f)


def org_rows(api, **filters):
    q = urllib.parse.urlencode(dict({'select': 'id,business_name,website', 'limit': 500}, **filters))
    req = urllib.request.Request(f'{api.origin}/rest/v1/organizations?{q}',
                                 headers={'apikey': api.key, 'Authorization': f'Bearer {api.key}'})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.loads(r.read())


def resolve_host_orgs(api, hosts, write=True):
    """Pick each host's organisation: the one whose website is the domain root (a tie broken by the name matching the
    domain label), else the one whose name matches the domain label, else create it through
    create_organization_batch (registry name, or a host whose seat is known). Returns (hosts, report)."""
    report, taken = {}, {}
    for h in hosts:
        dom = h.get('domain')
        if not dom:
            report[h['code']] = 'no domain'
            continue
        root = re.sub(r'^(www2?|fr|booking)\.', '', dom)
        label = compact(root.split('.')[0])
        near = lambda o: len(label) >= 5 and (compact(o['business_name']).startswith(label) or
                                              (len(compact(o['business_name'])) >= 5 and label.startswith(compact(o['business_name']))))
        cands = [o for o in org_rows(api, website=f'ilike.*{root}*')
                 if re.sub(r'^https?://(www\.)?', '', (o['website'] or '').lower()).rstrip('/') == root]
        how = 'website_root'
        if len(cands) > 1:
            cands, how = [o for o in cands if near(o)], 'website_root+name'
        if not cands:
            cands = [o for o in org_rows(api, business_name=f'ilike.*{label[:5]}*') if near(o)]
            how = 'name_label'
            if len(cands) > 1 and h.get('siren'):
                cands = []  # a generic label (stbarth): the registry entity is its own organisation
        if not cands:
            name = re.sub(r'\s*\[[^\]]*\]\s*$', '', h.get('registry_name') or '').strip()
            country = 'BL' if h.get('siren') else HOST_COUNTRY.get(h['code'])
            if not country:
                report[h['code']] = 'unlinked: no organisation and no known seat'
                continue
            name = name or {'airbnb': 'Airbnb', 'lecollectionist': 'Le Collectionist'}.get(h['code'], h['code'])
            if not write:
                report[h['code']] = f'would create {name} https://{root} {country}'
                continue
            res = api.call_raw('create_organization_batch', {'p_orgs': [{'business_name': name, 'website': f'https://{root}',
                                                                          'country': country}],
                                                             'p_source_slug': 'island-hosts'})
            cands = [o for o in org_rows(api, website=f'eq.https://{root}')]
            how = f'created {res}'
        if len(cands) != 1:
            report[h['code']] = f'unlinked: {len(cands)} candidates ({how})'
            continue
        oid = cands[0]['id']
        if oid in taken:
            report[h['code']] = f'unlinked: {cands[0]["business_name"]} already linked to {taken[oid]}'
            continue
        taken[oid] = h['code']
        h['organization_id'] = oid
        report[h['code']] = f'{how}: {cands[0]["business_name"]}'
    return hosts, report


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    if any(arg.split('=', 1)[0] == '--inspect-sibarth' for arg in args):
        # The isolated interpreter omits the script directory. Import only in offline mode.
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from sibarth_schedule import inspect_cli
        return inspect_cli(args)
    data = os.path.abspath(args[0])
    if '--hosts' in args:  # host -> organisation links only
        docs, out, problems, stats = parse(data)
        api = Rest()
        hosts, report = resolve_host_orgs(api, out['hosts'], write='--dry-run' not in args)
        for code in sorted(report):
            print(f'  {code:22} {report[code]}')
        if '--dry-run' not in args:
            print('landed hosts:', api.call('island_link_hosts', hosts))
        return
    snapshots = [args[i + 1] for i, a in enumerate(args) if a == '--snapshot' and i + 1 < len(args)]
    if snapshots:
        for snap in snapshots:
            land_snapshot(data, snap, args)
        return
    docs, out, problems, stats = parse(data)
    print('parsed: ' + ', '.join(f'{k}={len(v)}' for k, v in out.items()) + f'; documents={len(docs.by_path)}')
    print('stats:', json.dumps(stats))
    for p in problems[:40]:
        print('  note:', p)
    if len(problems) > 40:
        print(f'  ... {len(problems) - 40} more notes')
    if '--dry-run' in args:
        return
    api = Psql() if '--psql' in args else Rest()
    ids = {k: api.call('island_land_document', v) for k, v in docs.by_path.items()}

    def resolve(obj):
        if isinstance(obj, dict):
            if 'document_id' in obj and obj['document_id'] in ids:
                obj['document_id'] = ids[obj['document_id']]
            for v in obj.values():
                if isinstance(v, (dict, list)):
                    resolve(v)
        elif isinstance(obj, list):
            for v in obj:
                resolve(v)
    for v in out.values():
        resolve(v)

    order = [('hosts', 'island_link_hosts'), ('villas', 'island_land_villas'), ('listings', 'island_land_listings'),
             ('calendar', 'island_land_calendar'), ('parcels', 'island_land_parcels'), ('buildings', 'island_land_buildings'),
             ('houses', 'island_land_houses'), ('dvf', 'island_land_dvf'), ('sale_owner_links', 'island_land_sale_owner_links'),
             ('hotels', 'island_land_hotels'), ('org_edges', 'island_land_org_edges'),
             ('private_notes', 'island_land_private_notes')]
    for name, fn in order:
        tot = collections.Counter()
        for b in batches(out[name], max_n=200 if name in ('listings', 'calendar') else 2000):
            res = api.call(fn, b)
            for k, v in (res or {}).items():
                if isinstance(v, (int, float)):
                    tot[k] = v if fn == 'island_link_hosts' else tot[k] + v
        print(f'landed {name}: ' + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())))


if __name__ == '__main__':
    main()
