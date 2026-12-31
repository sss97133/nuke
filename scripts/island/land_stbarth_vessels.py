#!/usr/bin/env python3
"""Land vessels heard around St Barth, their fixes and what is reported about them through the sanctioned
public.island_land_vessel* writers (migrations 20261224180000, 20261224200000 and 20261224235100).

  dotenvx run -q -- python3 -I scripts/island/land_stbarth_vessels.py <data_dir>              # new polls and tracks
  dotenvx run -q -- python3 -I scripts/island/land_stbarth_vessels.py <data_dir> --dry-run    # parse, count
  ISLAND_PSQL=<db> python3 -I scripts/island/land_stbarth_vessels.py <data_dir> --psql        # local test DB
  --all relands files already marked landed (every writer is idempotent).

<data_dir> is the private download folder (nothing from it is committed). Inputs, relative to it:
  sea/ais/polls.jsonl + sea/ais/raw/<box>_<stamp>.json.gz   hourly reads (ais_poll.py)
  sea/ais/tracks/<mmsi>_{recent,prior}.json.gz              archive of one vessel (ais_tracks.py)
  yacht_owners/vessel_claims.csv                            imo or vessel_key, kind, value, wording, source_*, retracted_reason
  yacht_owners/vessel_profiles.json                         one object per profile page, keys as island.vessel_profile
  yacht_owners/vessel_seasons.json                          one object per vessel, seasons and source, keys as island.vessel_season
Landed files are remembered in sea/ais/landed.txt, and those whose days are folded in sea/ais/days_landed.txt (neither is
used with --psql).

From a track only the fixes near the island land, plus the one fix on each side of a run: that is what proves a
departure. Of the rest of the year only the bare fact lands: heard that day, not here. Where it was is not ours to keep.
"""
import collections
import csv
import datetime
import glob
import gzip
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from land_stbarth_island import Docs, Psql, Rest, batches  # noqa: E402

YACHT = (36, 37)
ISLAND_TIME = datetime.timezone(datetime.timedelta(hours=-4))  # America/St_Barthelemy, no summer time
BAY = (17.84, -62.95, 17.98, -62.77)  # island.vessel_position.near_island


def near(lat, lon):
    return BAY[0] <= lat <= BAY[2] and BAY[1] <= lon <= BAY[3]


def source_code(raw):
    return raw.split(':')[0] if raw else None


def load(path):
    with gzip.open(path) as f:
        return json.load(f)


def true_heading(h):
    """Degrees from true north, or None: 511 is the broadcast code for not available, and 360 is north."""
    return None if h is None or not 0 <= h <= 360 else h % 360


def load_reviewed():
    # The AIS code is a claim made by the transmitter. Even a yacht can
    # appear as "other" (90), 99, 89 or null. A positive identification
    # requires the independent ship particulars and the same two IDs.
    with open(os.path.join(os.path.dirname(__file__), 'reviewed_yacht_types.json')) as f:
        rows = json.load(f)
    result = {}
    for r in rows:
        key = (r['source_imo'], r['mmsi'])
        if (key in result or r['ship_type'] != 'Yacht' or not 24 <= r['source_length_m'] <= 200 or
                r['rig'] not in ('motor', 'sail') or not r['source_url'].startswith('https://')):
            raise ValueError(f'Check yacht profile {key}')
        result[key] = r
    return result


REVIEWED = load_reviewed()


def reviewed(imo, mmsi):
    return REVIEWED.get((imo, mmsi))


def position_fields(p):
    """Only fields from this fix. The last radio message may be much later than the position."""
    out = {}
    if p.get('position_at'):
        try:
            fix, heard = (datetime.datetime.fromisoformat(p[k].replace('Z', '+00:00')) for k in ('position_at', 'seen'))
            if fix.utcoffset() is not None and heard.utcoffset() is not None and fix <= heard:
                out['position_at'] = p['position_at']
        except (ValueError, TypeError, AttributeError):
            pass
    fields = ('to_bow', 'to_stern', 'to_port', 'to_starboard')
    a, b, c, d = (p.get(k) for k in fields)
    # A and C both zero is the AIS convention for dimensions without a
    # position reference. 511 and 63 can denote dimensions beyond the field.
    if (all(type(v) is int and 0 <= v < limit for v, limit in zip((a, b, c, d), (511, 511, 63, 63)))
            and (a or c) and a + b == p.get('length') and c + d == p.get('beam')
            and 0 < c + d < a + b):
        out.update({k: p[k] for k in fields})
    return out


def poll_rows(body, doc):
    """One raw read -> (vessels, positions). Pleasure craft only; a feature with no time or place is no fix."""
    credit = body.get('attribution') or {}
    vessels, positions = [], []
    for f in body['features']:
        p, xy = f['properties'], (f.get('geometry') or {}).get('coordinates')
        if not p.get('seen') or not xy:
            continue
        if p.get('type') not in YACHT and not reviewed(p.get('imo'), p.get('mmsi')):
            continue
        flag = p.get('flag')
        vessels.append(dict(mmsi=p['mmsi'], imo=p.get('imo'), name=p.get('name'), ais_type=p.get('type'),
                            length_m=p.get('length'), beam_m=p.get('beam'),
                            flag=flag if flag and len(flag) == 2 else None, heard_at=p['seen'], document_id=doc))
        src = source_code(p.get('source'))
        positions.append(dict(mmsi=p['mmsi'], seen=p['seen'], lat=xy[1], lon=xy[0], speed_kn=p.get('sog'),
                              nav_status=p.get('nav_status'), destination=p.get('destination'), source=src,
                              credit=credit.get(src), method='poll', document_id=doc, heading=true_heading(p.get('heading')),
                              **position_fields(p)))
    return vessels, positions


def track_rows(body, doc):
    """Fixes near the island and the one on each side of every run of them."""
    p = body.get('properties') or {}
    times, xy = p.get('times') or [], (body.get('geometry') or {}).get('coordinates') or []
    if len(times) != len(xy):
        raise ValueError(f'track {body.get("id")}: {len(times)} times for {len(xy)} places')
    here = [near(c[1], c[0]) for c in xy]
    credit = body.get('attribution') or {}
    only = next(iter(credit)) if len(credit) == 1 else None  # the archive names a feed per fix only when it has one
    out = []
    for i, t in enumerate(times):
        if any(here[max(0, i - 1):i + 2]):
            out.append(dict(mmsi=body['id'], seen=t, lat=xy[i][1], lon=xy[i][0], speed_kn=(p.get('sog') or [None] * len(xy))[i],
                            nav_status=(p.get('nav_status') or [None] * len(xy))[i], source=only,
                            credit=credit.get(only), method='track', document_id=doc))
    return out


def day_rows(fixes, doc):
    """(mmsi, seen, lat, lon) -> {(mmsi, island day): row}. One fix near the island makes the day 'here'."""
    out = {}
    for mmsi, seen, lat, lon in fixes:
        day = datetime.datetime.fromisoformat(seen.replace('Z', '+00:00')).astimezone(ISLAND_TIME).date().isoformat()
        state = 'here' if near(lat, lon) else 'elsewhere'
        if (mmsi, day) not in out or state == 'here':
            out[mmsi, day] = dict(mmsi=mmsi, day=day, state=state, document_id=doc)
    return out


def track_fixes(body):
    p, xy = body.get('properties') or {}, (body.get('geometry') or {}).get('coordinates') or []
    return [(body['id'], t, c[1], c[0]) for t, c in zip(p.get('times') or [], xy)]


def merge_days(into, days):
    for k, d in days.items():
        if k not in into or (d['state'] == 'here' and into[k]['state'] != 'here'):
            into[k] = d


def parse(data, done, done_days=frozenset()):
    ais = os.path.join(data, 'sea/ais')
    docs, out = Docs(data), collections.OrderedDict(reads=[], vessels=[], positions=[], claims=[], profiles=[],
                                                     days=[], seasons=[], models=[])
    files, day_files, newest, last_fix, days = [], [], {}, {}, {}
    with open(os.path.join(ais, 'polls.jsonl')) as f:
        polls = [json.loads(line) for line in f if line.strip()]
    for r in polls:
        mark = r.get('file') or f'error_{r["box"]}_{r["fetched_at"]}'
        if mark in done and (mark in done_days or not r.get('file')):
            continue
        doc = None
        if r.get('file'):
            rel = f'sea/ais/raw/{r["file"]}'
            doc = docs.key(rel, 'Open Waters AIS read', 'https://ais.openwaters.io/v1/vessels')
            vessels, positions = poll_rows(load(os.path.join(data, rel)), doc)
            merge_days(days, day_rows([(p['mmsi'], p['seen'], p['lat'], p['lon']) for p in positions], doc))
            day_files.append(mark)
            if mark in done:
                continue
            for v in vessels:  # the newest message per MMSI and distinct fixes: hourly reads repeat most of both
                if v['mmsi'] not in newest or v['heard_at'] > newest[v['mmsi']]['heard_at']:
                    newest[v['mmsi']] = v
            for p in positions:
                last_fix.setdefault((p['mmsi'], p['seen']), p)
        out['reads'].append(dict(box=r['box'], fetched_at=r['fetched_at'], bbox=r['bbox'], status=r['status'],
                                 vessels=r.get('n'), newest_seen=r.get('newest_seen'), error=r.get('error'), document_id=doc))
        files.append(mark)
    out['vessels'] = list(newest.values())
    for path in sorted(glob.glob(os.path.join(ais, 'tracks/*.json.gz'))):
        mark = os.path.basename(path)
        if mark in done and mark in done_days:
            continue
        doc, body = docs.key(os.path.relpath(path, data), 'Open Waters AIS track archive', 'https://ais.openwaters.io/v1/vessels'), load(path)
        merge_days(days, day_rows(track_fixes(body), doc))
        day_files.append(mark)
        if mark in done:
            continue
        for p in track_rows(body, doc):
            last_fix.setdefault((p['mmsi'], p['seen']), p)
        files.append(mark)
    out['positions'] = list(last_fix.values())
    out['days'] = list(days.values())
    claims = os.path.join(data, 'yacht_owners/vessel_claims.csv')
    if os.path.exists(claims):
        doc = docs.key('yacht_owners/vessel_claims.csv', 'Published claims about vessels, by hull number')
        with open(claims, newline='') as f:
            for r in csv.DictReader(f):
                out['claims'].append(dict({k: v or None for k, v in r.items()}, document_id=doc))
    profiles = os.path.join(data, 'yacht_owners/vessel_profiles.json')
    if os.path.exists(profiles):
        doc = docs.key('yacht_owners/vessel_profiles.json', 'Facts read from published yacht profile pages')
        with open(profiles) as f:
            out['profiles'] = [dict(r, document_id=doc) for r in json.load(f)]
    # Keep the radio report and the independent profile as separate documents.
    # The latter has a stable, replayable path in this checkout. Only write
    # profiles for hulls in this intake. Never bind by name or by MMSI alone.
    matches = {v['imo']: r for v in out['vessels'] if (r := reviewed(v['imo'], v['mmsi']))}
    if matches:
        repo = Docs(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
        doc = repo.key('scripts/island/reviewed_yacht_types.json', 'Ship type in yacht particulars, by IMO and MMSI')
        docs.by_path.update(repo.by_path)
        supplied = {(p['vessel_key'], p['source_url']) for p in out['profiles']}
        for imo, r in sorted(matches.items()):
            key = f'imo:{imo}'
            if (key, r['source_url']) not in supplied:
                profile = {k: v for k, v in r.items() if k not in ('ship_type', 'name', 'mmsi')}
                out['profiles'].append(dict(profile, vessel_key=key, document_id=doc))
    seasons = os.path.join(data, 'yacht_owners/vessel_seasons.json')
    if os.path.exists(seasons):
        doc = docs.key('yacht_owners/vessel_seasons.json', 'Seasons at St Barth that publications report, by hull number')
        with open(seasons) as f:
            out['seasons'] = [dict(r, document_id=doc) for r in json.load(f)]
    models = os.path.join(data, 'yacht_owners/vessel_models.json')
    if os.path.exists(models):
        doc = docs.key('yacht_owners/vessel_models.json', '3D models of vessels made from published photos, by hull number')
        with open(models) as f:
            out['models'] = [dict(r, document_id=doc) for r in json.load(f)]
    return docs, out, files, day_files


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        raise SystemExit(__doc__)
    data = os.path.abspath(args[0])
    local = '--psql' in args
    marks, day_marks = (os.path.join(data, 'sea/ais', n) for n in ('landed.txt', 'days_landed.txt'))
    done, done_days = set(), set()
    for path, into in ((marks, done), (day_marks, done_days)):
        if not local and '--all' not in args and os.path.exists(path):
            with open(path) as f:
                into.update(f.read().split('\n'))
    docs, out, files, day_files = parse(data, done, done_days)
    print('parsed: ' + ', '.join(f'{k}={len(v)}' for k, v in out.items()) + f'; new files={len(files)}')
    if '--dry-run' in args or not any(out.values()):  # claims and profiles land even with no new poll
        return
    api = Psql() if local else Rest()
    used = {o['document_id'] for v in out.values() for o in v if o['document_id']}
    ids = {k: api.call('island_land_document', docs.by_path[k]) for k in used}
    for v in out.values():
        for o in v:
            o['document_id'] = ids.get(o['document_id'])
    for name, fn in (('reads', 'island_land_vessel_reads'), ('vessels', 'island_land_vessels'),
                     ('positions', 'island_land_vessel_positions'), ('claims', 'island_land_vessel_claims'),
                     ('profiles', 'island_land_vessel_profiles'), ('days', 'island_land_vessel_days'),
                     ('seasons', 'island_land_vessel_seasons'), ('models', 'island_land_vessel_models')):  # a season is checked against days and profiles
        tot = collections.Counter()
        for b in batches(out[name], max_n=1000):
            tot.update(api.call(fn, b) or {})
        print(f'landed {name}: ' + ', '.join(f'{k}={v}' for k, v in sorted(tot.items())))
    if not local:
        for path, new, old in ((marks, files, done), (day_marks, day_files, done_days)):
            with open(path, 'a') as f:
                f.write(''.join(m + '\n' for m in new if m not in old))


if __name__ == '__main__':
    main()
