#!/usr/bin/env python3
"""Land St Barth bookable units beyond villas, stays that flipped booked/released, and island facts through the
sanctioned public.island_land_* writers (migration 20261210203000).

  dotenvx run -q -- python3 -I scripts/island/land_stbarth_units.py <data_dir> [--date YYYY-MM-DD ...]      # land
  dotenvx run -q -- python3 -I scripts/island/land_stbarth_units.py <data_dir> --dry-run                    # parse, count
  ISLAND_PSQL=<db> python3 -I scripts/island/land_stbarth_units.py <data_dir> --psql                        # local test DB

<data_dir> is the private download folder (nothing from it is committed). Inputs, relative to it:
  bookings/booking_events.csv (booking_diff.py), bookings/value_events.csv, value_units.csv, value_nights.csv
  (booking_value.py); happenings/counter_2026-12-31.csv
  restaurants/venues.csv + restaurants/snapshots/<date>/summary_venue_night.csv, sevenrooms.csv, zenchef.csv
  mobility/operators.csv + mobility/snapshots/<date>/turbe.csv, toploc.csv, summary_week.csv
--date limits the restaurant and car snapshots to those days (default: every snapshot day present).

Units need an owner: a venue joins public.organizations (project lofficiel-concierge) by exact folded name, then by
its core name (articles, 'St Barth', trailing 'club'/'de' removed) when that is unique, then by its hotel's name.
A venue with no organisation is reported and not landed. Idempotent: every writer is insert-only or upserts on its
key, so a rerun lands only what is new.
"""
import collections
import csv
import glob
import json
import os
import re
import sys
import unicodedata
import urllib.parse
import urllib.request
from datetime import date, datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from land_stbarth_island import Docs, Psql, Rest, batches  # noqa: E402

VALUE_METHOD = ('booked nights x median published agency rate for those dates; Airbnb quote x season curve fallback; '
                'EUR->USD at ECB 1.0880')
VENUE_STATE = {'open': 'free', 'full': 'taken', 'closed': 'blocked', 'no_shift': 'unknown', 'no_times': 'unknown'}
CAR_STATE = {'offered': 'free', 'on_request': 'request_only', 'missing': 'taken', 'stop_sale': 'blocked',
             'online_closed': 'blocked'}
RENTERS = {'turbe': 'Turbe', 'toploc': 'Top Loc'}
PEOPLE_KEYS = [  # counter component -> subject_key (the header reads total_extended_headline)
    (r'^TOTAL extended .*headline range', 'total_extended_headline'),
    (r'^TOTAL extended .*bounds summed', 'total_extended_bounds'),
    (r'^TOTAL lead terms .*headline range', 'total_lead_headline'),
    (r'^TOTAL lead terms', 'total_lead_bounds'),
    (r'^visitors only, headline range', 'visitors_headline'),
    (r'^visitors only', 'visitors_bounds'),
    (r'^daytime peak', 'daytime_peak'),
]


def fold(s):
    s = unicodedata.normalize('NFKD', s or '').encode('ascii', 'ignore').decode().lower()
    return re.sub(r'[^a-z0-9]+', ' ', s).strip()


def core(s):
    f = fold(re.split(r' - | / |\(', s or '')[0])
    f = re.sub(r'\b(saint|st) ?(barth(s|elemy)?|barts)\b', ' ', f)
    f = re.sub(r'^(le|la|les|l) ', '', f.strip())
    f = re.sub(r' (club|de|st|saint)$', '', f.strip())
    return re.sub(r'\s+', ' ', f).strip()


def slug(s):
    return re.sub(r'[^a-z0-9]+', '-', fold(s)).strip('-')


def mtime(path):
    return datetime.fromtimestamp(os.path.getmtime(path), timezone.utc).isoformat()


def rows(path):
    with open(path, newline='', encoding='utf-8') as f:
        return list(csv.DictReader(f))


def num(s):
    s = (s or '').strip()
    return float(s) if s not in ('', '-') else None


def intval(s):
    v = num(s)
    return int(round(v)) if v is not None else None


def fetch_orgs(api):
    if isinstance(api, Psql):
        import subprocess
        out = subprocess.run(['psql', '-X', '-At', '-d', api.db, '-c',
                              "select coalesce(json_agg(json_build_object('id', id, 'name', name, 'city', city)), '[]') from public.organizations"
                              " where metadata->>'project' = 'lofficiel-concierge'"], capture_output=True, text=True, check=True)
        return json.loads(out.stdout)
    got, off = [], 0
    while True:
        q = urllib.parse.urlencode({'select': 'id,name,city', 'metadata->>project': 'eq.lofficiel-concierge',
                                    'order': 'id', 'limit': 1000, 'offset': off})
        req = urllib.request.Request(f'{api.origin}/rest/v1/organizations?{q}',
                                     headers={'apikey': api.key, 'Authorization': f'Bearer {api.key}'})
        with urllib.request.urlopen(req, timeout=60) as r:
            page = json.loads(r.read())
        got += page
        if len(page) < 1000:
            return got
        off += 1000


def same_place(a, b):
    """Loose quartier agreement: a shared word once plural s is dropped (Grande Saline ~ Salines). Unknown agrees."""
    ta = {w.rstrip('s') for w in fold(a).split() if w not in ('saint', 'st', 'de', 'la', 'le', 'anse')}
    tb = {w.rstrip('s') for w in fold(b).split() if w not in ('saint', 'st', 'de', 'la', 'le', 'anse')}
    return not ta or not tb or bool(ta & tb)


class OrgIndex:
    def __init__(self, orgs):
        self.exact, self.core = collections.defaultdict(set), collections.defaultdict(set)
        self.city = {o['id']: o.get('city') for o in orgs}
        for o in orgs:
            self.exact[fold(o['name'])].add(o['id'])
            self.core[core(o['name'])].add(o['id'])

    def match(self, name, prefix=False, area=None):
        for idx, k, how in ((self.exact, fold(name), 'exact_name'), (self.core, core(name), 'core_name')):
            ids = idx.get(k) or set()
            if how == 'core_name':  # a looser name must also agree on the quartier
                ids = {i for i in ids if same_place(area, self.city.get(i))}
            if len(ids) == 1:
                return next(iter(ids)), how
        if prefix:  # a hotel named longer than its organisation: the one org whose core (2+ words) starts the name
            c = core(name)
            hits = {i for k, ids in self.core.items() if len(k.split()) >= 2 and (c + ' ').startswith(k + ' ') for i in ids
                    if same_place(area, self.city.get(i))}
            if len(hits) == 1:
                return next(iter(hits)), 'core_prefix'
        return None, None


# ------------------------------------------------------------------------------------------------ parse
def norm_url(u):
    return re.sub(r'[?#].*$', '', re.sub(r'^https?://(www\d?\.)?', '', (u or '').strip().lower())).rstrip('/')


def stay_key_urls(data):
    """listing key -> {(host, url)}: the read ledgers and unavailable files of every snapshot, the listing files
    (<domain>:<slug>), and Airbnb room ids (airbnb:<id> is https://www.airbnb.fr/rooms/<id>). Also URL -> rate key:
    the villa_key a listing file (or sibarth's rate table) files the listing's rate periods under."""
    m = collections.defaultdict(set)
    rate_key = {}
    av = os.path.join(data, 'availability')
    for f in glob.glob(os.path.join(av, 'snapshots', '*', '_calendar_reads.csv')):
        for r in rows(f):
            if r.get('villa_key') and r.get('url'):
                m[r['villa_key']].add((r['source'], r['url'].strip()))
    for f in glob.glob(os.path.join(av, '*_unavailable.csv')) + glob.glob(os.path.join(av, 'snapshots', '*', '*_unavailable.csv')):
        host = os.path.basename(f)[:-len('_unavailable.csv')]
        for r in rows(f):
            if r.get('villa_key') and r.get('url'):
                m[r['villa_key']].add((host, r['url'].strip()))
    for f in glob.glob(os.path.join(av, '*_listings.csv')):
        host = os.path.basename(f)[:-len('_listings.csv')]
        for r in rows(f):
            url = (r.get('url') or '').strip()
            if not url:
                continue
            if r.get('slug'):
                dom = re.sub(r'^https?://(www\d?\.)?', '', url).split('/')[0]
                m[f"{dom}:{r['slug']}"].add((host, url))
            if r.get('villa_key'):
                m[r['villa_key']].add((host, url))
                rate_key.setdefault(norm_url(url), r['villa_key'])
    for f in sorted(glob.glob(os.path.join(av, 'snapshots', '*', 'sibarth_availability.csv'))):
        for r in rows(f):
            if r.get('kind') == 'rate' and r.get('villa_key') and r.get('url'):
                rate_key.setdefault(norm_url(r['url']), r['villa_key'])

    class Keys(dict):
        rate_keys = rate_key

        def get(self, k, default=None):
            if k.startswith('airbnb:') and k[7:].isdigit():
                return {('airbnb', f'https://www.airbnb.fr/rooms/{k[7:]}')}
            return m.get(k, default)
    return Keys()


def add_restaurants(data, dates, orgs, docs, out, notes, stats):
    """One unit per primary service and one observation per successful venue-night read."""
    idx = OrgIndex(orgs)
    venues = {r['name']: r for r in rows(os.path.join(data, 'restaurants/venues.csv'))}
    snap_root = os.path.join(data, 'restaurants/snapshots')
    units = {}
    for d in sorted(os.listdir(snap_root)) if os.path.isdir(snap_root) else []:
        if dates and d not in dates or not os.path.exists(os.path.join(snap_root, d, 'summary_venue_night.csv')):
            continue
        rel = f'restaurants/snapshots/{d}/summary_venue_night.csv'
        doc = docs.key(rel, f'Restaurant primary service per night, read {d} (party of 4)')
        run_ts = {}
        for plat in ('sevenrooms', 'zenchef'):
            p = os.path.join(snap_root, d, f'{plat}.csv')
            if os.path.exists(p):
                for r in rows(p):
                    k = (r['platform'], r['venue'])
                    run_ts[k] = max(run_ts.get(k, ''), r['run_ts'])
        for r in rows(os.path.join(data, rel)):
            plat, name = r['platform'], r['venue']
            # A failed probe carries blank service fields. Keep its source and diagnosis,
            # but never let it define a unit, overwrite its shift or imply availability.
            raw = r['status']
            status = raw.removesuffix(' (beyond booking horizon)')
            if status == 'error_missing_date' or re.fullmatch(r'error (?:http [0-9]{3}|[A-Z]\w*)', status):
                stats['venue_read_errors'] += 1
                notes.append(f"{rel}: {name!r} ({plat}) on {r['date']}: {raw}; no observation")
                continue
            uk = f'table_shift:{slug(plat)}:{slug(name)}'
            if uk not in units:
                v = venues.get(name) or {}
                org, how = idx.match(name, area=v.get('area'))
                if org is None and v.get('hotel'):
                    org, how = idx.match(v['hotel'], prefix=True, area=v.get('area'))
                    how = how and f'hotel_{how}'
                if org is None:
                    units[uk] = None
                    notes.append(f'venue {name!r} ({plat}): no organisation; not landed')
                    continue
                units[uk] = dict(unit_key=uk, kind='table_shift', org_id=org, person_id=None, name=name,
                                 area=v.get('area') or None, lat=num(v.get('lat')), lon=num(v.get('lon')), parcel=None,
                                 capacity=None, capacity_unit=None,
                                 attrs=dict(platform=plat, shift=r['shift'] or None, venue_class=r['venue_class'],
                                            venue_kind=v.get('kind') or None, booking_url=v.get('booking_url') or None,
                                            org_match=how),
                                 document_id=doc)
                stats[f'venue_org_{how}'] += 1
            if units[uk] is None:
                continue
            if status not in VENUE_STATE:
                raise SystemExit(f'{rel}: unknown status {raw!r}')
            state = 'unknown' if status != raw else VENUE_STATE[status]
            if state == 'free' and r['venue_class'] == 'request_only':
                state = 'request_only'
            if state == 'taken' and r['venue_class'] == 'request_only':
                state = 'request_only'  # every slot request-only: 'full' is policy, not demand
            obs = run_ts.get((plat, name)) or mtime(os.path.join(data, rel))
            nd = date.fromisoformat(r['date'])
            out['observations'].append(dict(
                unit_key=uk, observed_at=obs, span_start=r['date'], span_end=date.fromordinal(nd.toordinal() + 1).isoformat(),
                state=state, remaining=intval(r['covers_remaining']), cap=intval(r['covers_limit']), fill=num(r['covers_fill']),
                price=None, currency=None, witness_class='public_calendar', channel=slug(plat),
                detail=dict(window='near' if r['window'] == 'near' else 'baseline', window_raw=r['window'], status_raw=raw,
                            shift=r['shift'] or None, slots_open=intval(r['slots_open']), slots_total=intval(r['slots_total']),
                            slots_request_only=intval(r['slots_request_only']), party=4),
                document_id=doc))
    out['units'] += [u for u in units.values() if u]
    stats['venues_seen'] = len(units)
    stats['venues_landed'] = sum(1 for u in units.values() if u)


def parse(data, dates, orgs):
    docs = Docs(data)
    out = collections.OrderedDict((k, []) for k in ('units', 'unit_properties', 'observations', 'booking_events', 'facts'))
    notes, stats = [], collections.Counter()

    # Stays that flipped, with value where booking_value.py priced them.
    rel_be, rel_ve = 'bookings/booking_events.csv', 'bookings/value_events.csv'
    doc_be = docs.key(rel_be, 'Villa stays that turned booked or released between two daily calendar snapshots')
    doc_ve = docs.key(rel_ve, 'Value of the newest snapshot day\'s booking events')
    key = lambda r: (r['observed_at'], r['unit'], r['night_start'], r['night_end'], r['change'])
    values = {key(r): r for r in rows(os.path.join(data, rel_ve))}
    for r in rows(os.path.join(data, rel_be)):
        v = values.pop(key(r), None)
        out['booking_events'].append(dict(
            unit_key=r['unit'], unit_kind=r['kind'], area=r['area'] or None, bedrooms=intval(r['bedrooms']),
            night_start=r['night_start'], night_end=r['night_end'], nights=int(r['nights']), change=r['change'],
            seen_by=[s for s in r['sources'].split('|') if s], observed_on=r['observed_at'],
            value_usd=num(v['value_usd']) if v else None, value_method=VALUE_METHOD if v and num(v['value_usd']) is not None else None,
            value_rate_source=v['rate_source'] if v else None, unpriced_nights=intval(v['unpriced_nights']) if v else None,
            document_id=doc_be, value_document_id=doc_ve if v else None))
    for k in values:
        notes.append(f'{rel_ve}: value row with no booking event {k}')

    # Stay units (capacity/units.csv): a villa key, an Airbnb-only group (abg:) or an agency listing with no villa
    # (agency:). Hotels are rooms, not stays, and are not landed here. Names are never listing titles: a villa key
    # carries the villa's name, anything else a plain description.
    rel = 'capacity/units.csv'
    doc = docs.key(rel, 'Stay capacity units: villas, Airbnb-only groups and agency listings, with their listing keys')
    key_url = stay_key_urls(data)
    for r in rows(os.path.join(data, rel)):
        if r['kind'] == 'hotel' or not r['unit']:
            continue
        beds = intval(r['bedrooms'])
        is_villa = r['kind'] == 'agency villa'
        desc = f"{beds}-bedroom stay" if beds else 'stay'
        out['units'].append(dict(
            unit_key=r['unit'], kind='stay', org_id=None, person_id=None,
            name=(r['name'].strip() if is_villa and r['name'].strip() else f"{desc}, {r['area'] or 'St Barth'}"),
            area=r['area'] or None, lat=num(r['lat']), lon=num(r['lon']), parcel=r['plot'] or None,
            capacity=beds if beds else None, capacity_unit='bedrooms' if beds else None,
            attrs=dict(capacity_kind=r['kind'], guests=intval(r['guests']), sources=[x for x in r['sources'].split('|') if x]),
            document_id=doc))
        stats['stay_units'] += 1
        for k in sorted({x for x in r['keys'].split('|') if x}):
            hits = key_url.get(k)
            if not hits:
                stats['stay_keys_without_url'] += 1
                continue
            for host, url in sorted(hits):
                out['unit_properties'].append(dict(unit_key=r['unit'], host=host, url=url, document_id=doc,
                                                   listing_key=key_url.rate_keys.get(norm_url(url)) or k))

    # Facts: value per unit and per night, people on island.
    rel = 'bookings/value_units.csv'
    doc = docs.key(rel, 'Season value of taken nights per capacity unit')
    at = mtime(os.path.join(data, rel))
    for r in rows(os.path.join(data, rel)):
        if num(r['value_usd']) is None:
            continue
        out['facts'].append(dict(key='unit_taken_value_usd', subject_key=r['unit'], subject_date=None, value=num(r['value_usd']),
                                 low=None, high=None, unit='usd', is_estimate=True,
                                 method=f'{VALUE_METHOD}; summed over the unit\'s taken nights in the read horizon',
                                 sources=f"taken_nights={r['taken_nights']}; avg_night_usd={r['avg_night_usd']}; rate_source={r['rate_source']}",
                                 computed_at=at, document_id=doc))
    rel = 'bookings/value_nights.csv'
    doc = docs.key(rel, 'Booked villa value per night')
    at = mtime(os.path.join(data, rel))
    for r in rows(os.path.join(data, rel)):
        out['facts'].append(dict(key='villa_booked_value_usd', subject_key='', subject_date=r['night'],
                                 value=num(r['booked_value_usd']), low=None, high=None, unit='usd', is_estimate=True,
                                 method=f'{VALUE_METHOD}; summed over every taken unit that night',
                                 sources=f"taken_unpriced_units={r['taken_unpriced_units']}", computed_at=at, document_id=doc))
    rel = 'happenings/counter_2026-12-31.csv'
    doc = docs.key(rel, 'People on island, night of 2026-12-31: components with low / mid / high and sources')
    at = mtime(os.path.join(data, rel))
    for r in rows(os.path.join(data, rel)):
        comp = r['component']
        sk = next((k for p, k in PEOPLE_KEYS if re.search(p, comp)), slug(comp).replace('-', '_')[:60])
        out['facts'].append(dict(key='people_on_island', subject_key=sk, subject_date='2026-12-31', value=num(r['mid']),
                                 low=num(r['low']), high=num(r['high']), unit='persons', is_estimate=True, method=comp,
                                 sources=r['inputs_and_sources'] or None, computed_at=at, document_id=doc))

    add_restaurants(data, dates, orgs, docs, out, notes, stats)

    # Rental cars: renter x car group (Turbe) or model (Top Loc), one reading per 7-night pickup window.
    ops = {}
    for r in rows(os.path.join(data, 'mobility/operators.csv')):
        n = fold(r['name'])
        for code in RENTERS:
            if n.startswith(fold(RENTERS[code])) and r['org_id']:
                ops[code] = r['org_id'].split(';')[0].strip()
    mroot = os.path.join(data, 'mobility/snapshots')
    cars = {}
    for d in sorted(os.listdir(mroot)) if os.path.isdir(mroot) else []:
        if dates and d not in dates:
            continue
        sw = os.path.join(mroot, d, 'summary_week.csv')
        stop = {}
        if os.path.exists(sw):
            for r in rows(sw):
                stop[(r['renter'], r['pickup_week'])] = (r['station_stop_sale'] == '1', 'structural' in (r['notes'] or ''))
        for code, label in RENTERS.items():
            p = os.path.join(mroot, d, f'{code}.csv')
            if not os.path.exists(p):
                continue
            if code not in ops:
                raise SystemExit(f'mobility/operators.csv: no org_id for {label}')
            rel = os.path.relpath(p, data)
            doc = docs.key(rel, f'{label} car availability per pickup week, read {d}')
            obs = mtime(p)
            for r in rows(p):
                grp = r.get('group_code') or r['model']
                uk = f'car:{code}:{slug(grp)}'
                if uk not in cars:
                    cars[uk] = dict(unit_key=uk, kind='car', org_id=ops[code], person_id=None,
                                    name=f"{label} {grp}" + (f" ({r['category']})" if r.get('category') else ''),
                                    area=None, lat=None, lon=None, parcel=None, capacity=None, capacity_unit=None,
                                    attrs=dict(renter=code, group_code=grp, category=r.get('category') or None,
                                               sample_model=r.get('sample_model') or r.get('model')),
                                    document_id=doc)
                state = CAR_STATE.get(r['state'])
                if state is None:
                    raise SystemExit(f'{rel}: unknown state {r["state"]!r}')
                ss, structural = stop.get((code, r['pickup']), (False, False))
                out['observations'].append(dict(
                    unit_key=uk, observed_at=obs, span_start=r['pickup'], span_end=r['dropoff'], state=state,
                    remaining=None, cap=None, fill=None, price=num(r['price_eur']),
                    currency='EUR' if num(r['price_eur']) is not None else None, witness_class='public_calendar',
                    channel='wheelsys' if code == 'turbe' else 'toploc_book2',
                    detail=dict(state_raw=r['state'], station_stop_sale=ss or r['state'] == 'stop_sale',
                                structural_closure=r['state'] == 'online_closed' or structural),
                    document_id=doc))
    out['units'] += list(cars.values())
    stats['car_units'] = len(cars)
    return docs, out, notes, stats


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        raise SystemExit(__doc__)
    data = os.path.abspath(args[0])
    dates = {args[i + 1] for i, a in enumerate(args) if a == '--date' and i + 1 < len(args)}
    api = Psql() if '--psql' in args else Rest()
    docs, out, notes, stats = parse(data, dates, fetch_orgs(api))
    print('parsed: ' + ', '.join(f'{k}={len(v)}' for k, v in out.items()) + f'; documents={len(docs.by_path)}')
    print('stats:', json.dumps(dict(stats)))
    for n in notes:
        print('  note:', n)
    if '--dry-run' in args:
        return
    ids = {k: api.call('island_land_document', v) for k, v in docs.by_path.items()}
    for v in out.values():
        for o in v:
            for f in ('document_id', 'value_document_id'):
                if o.get(f) in ids:
                    o[f] = ids[o[f]]
    order = [('units', 'island_land_units'), ('unit_properties', 'island_land_unit_properties'),
             ('observations', 'island_land_unit_observations'),
             ('booking_events', 'island_land_booking_events'), ('facts', 'island_land_facts')]
    for name, fn in order:
        tot = collections.Counter()
        if name == 'booking_events':  # one call per snapshot day: the writer retires what a re-landed day dropped
            by_day = collections.defaultdict(list)
            for e in out[name]:
                by_day[e['observed_on']].append(e)
            chunks = [by_day[d] for d in sorted(by_day)]
        else:
            chunks = batches(out[name], max_n=1000)
        for b in chunks:
            for k, v in (api.call(fn, b) or {}).items():
                tot[k] += v
        print(f'landed {name}: ' + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())))
    print('folded stay values:', api.call('island_fold_booking_values', {}))
    print('folded stay weeks:', api.call('island_fold_stays', {}))
    print('folded stay sources:', api.call('island_fold_booking_sources', {}))
    print('folded header facts:', api.call('island_fold_header_facts', {}))


if __name__ == '__main__':
    main()
