#!/usr/bin/env python3
"""Land St Barth quartiers as island.zone rows and link utility outage notices to their zones, through the sanctioned
writers public.island_land_zones and public.island_land_pulse_zones (migration 20261211005000).

  dotenvx run -q -- python3 -I scripts/island/land_stbarth_zones.py <data_dir>             # land
  dotenvx run -q -- python3 -I scripts/island/land_stbarth_zones.py <data_dir> --dry-run   # parse, print counts
  ISLAND_PSQL=<db> python3 -I scripts/island/land_stbarth_zones.py <data_dir> --psql       # local test DB

<data_dir> is the private download folder (nothing from it is committed). Inputs, relative to it:
  utilities/quartiers.csv   quartier, aliases, sections, x_m, y_m, sources ('parent:<quartier>' names a parent)
  utilities/outages.csv     one row per outage notice: event_key (= concierge_pulse.event_key), zone_keys
x_m / y_m are metres east / north of lon0 -62.87, lat0 17.90 (kx = 111320 cos(lat0), ky = 110540), the same frame as
houses/map/parcels.json. A quartier with no x_m / y_m takes the median of the villa pins of its name or aliases
(public.v_island_pin, kind villa), and says so in centroid_source; with neither it lands without a centroid.

zone_key contract: sbh:island, sbh:quartier:<slug>, sbh:section:<AA>; slug() below is the rule. The island and the
cadastral sections are kept by the fold from island.parcel, not landed here.
"""
import csv
import json
import math
import os
import re
import statistics
import sys
import unicodedata
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from land_stbarth_island import Docs, Psql, Rest, batches  # noqa: E402

LON0, LAT0 = -62.87, 17.90
KX, KY = 111320 * math.cos(math.radians(LAT0)), 110540


def slug(name):
    s = unicodedata.normalize('NFKD', name).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', '-', s).strip('-')


def rows(path):
    with open(path, newline='', encoding='utf-8') as f:
        return list(csv.DictReader(f))


def villa_pins(api):
    """Villa pins by folded area name, from the public reader (anon-readable; no owner fields)."""
    origin = os.environ.get('VITE_SUPABASE_URL', '').rstrip('/')
    key = os.environ.get('VITE_SUPABASE_ANON_KEY', '')
    if isinstance(api, Psql) or not origin or not key:
        return {}
    q = urllib.parse.urlencode({'select': 'area,lat,lon', 'kind': 'eq.villa', 'limit': '5000'})
    req = urllib.request.Request(f'{origin}/rest/v1/v_island_pin?{q}', headers={'apikey': key, 'Authorization': f'Bearer {key}'})
    with urllib.request.urlopen(req, timeout=60) as r:
        pins = json.loads(r.read())
    out = {}
    for p in pins:
        if p.get('area') and p.get('lat') is not None:
            out.setdefault(slug(p['area']), []).append((p['lat'], p['lon']))
    return out


def parse(data, pins):
    docs = Docs(data)
    rel_q, rel_o = 'utilities/quartiers.csv', 'utilities/outages.csv'
    doc_q = docs.key(rel_q, 'St Barth quartiers: names, aliases, cadastral sections, centroids (permits, Wikidata)')
    zones, notes = [], []
    for r in rows(os.path.join(data, rel_q)):
        name = r['quartier'].strip()
        aliases = [a.strip() for a in r['aliases'].split('|') if a.strip()]
        lat = lon = src = None
        if r['x_m'] and r['y_m']:
            lon = round(LON0 + float(r['x_m']) / KX, 6)
            lat = round(LAT0 + float(r['y_m']) / KY, 6)
            src = 'quartiers.csv x_m/y_m (' + ', '.join(s for s in r['sources'].split('|') if not s.startswith('parent:')) + ')'
        else:
            pts = []
            for k in [slug(name)] + [slug(a) for a in aliases]:
                pts += pins.get(k, [])
            if pts:
                lat = round(statistics.median(p[0] for p in pts), 6)
                lon = round(statistics.median(p[1] for p in pts), 6)
                src = f'median of {len(pts)} villa pins (v_island_pin) named {name}'
            else:
                notes.append(f'{name}: no centroid (no x_m/y_m, no villa pins)')
        parent = next((s[len('parent:'):] for s in r['sources'].split('|') if s.startswith('parent:')), None)
        zones.append(dict(zone_key=f'sbh:quartier:{slug(name)}', kind='quartier', name=name,
                          parent_key=f'sbh:quartier:{slug(parent)}' if parent else None, aliases=aliases,
                          sections=[s for s in r['sections'].split('|') if s], lat=lat, lon=lon,
                          centroid_source=src, document_id=doc_q))
    known = {z['zone_key'] for z in zones} | {'sbh:island'}
    links = []
    for r in rows(os.path.join(data, rel_o)):
        keys = [k for k in r['zone_keys'].split('|') if k]
        bad = [k for k in keys if k not in known and not k.startswith('sbh:section:')]
        if bad:
            notes.append(f"{r['event_key']}: zone_keys not in quartiers.csv {bad}, skipped")
            continue
        links.append(dict(event_key=r['event_key'], zone_keys=keys, asserted_by='utilities lander: outages.csv zone_keys'))
    docs.key(rel_o, 'St Barth utility outage notices (water, power) with their zones')
    return docs, zones, links, notes


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        raise SystemExit(__doc__)
    data = os.path.abspath(args[0])
    api = Psql() if '--psql' in args else (None if '--dry-run' in args and 'VITE_SUPABASE_URL' not in os.environ else Rest())
    docs, zones, links, notes = parse(data, villa_pins(api) if api else {})
    print(f'parsed: quartiers={len(zones)} with_centroid={sum(z["lat"] is not None for z in zones)} '
          f'outage_links={len(links)} with_zones={sum(bool(l["zone_keys"]) for l in links)}')
    for n in notes:
        print('  note:', n)
    if '--dry-run' in args:
        print(json.dumps(zones, ensure_ascii=False, indent=None)[:400])
        return
    ids = {k: api.call('island_land_document', v) for k, v in docs.by_path.items()}
    for z in zones:
        z['document_id'] = ids[z['document_id']]
    print('landed zones:', json.dumps(api.call('island_land_zones', zones)))
    tot = {}
    for b in batches(links, max_n=500):
        for k, v in (api.call('island_land_pulse_zones', b) or {}).items():
            tot[k] = tot.get(k, 0) + v
    print('landed pulse zones:', json.dumps(tot))


if __name__ == '__main__':
    main()
