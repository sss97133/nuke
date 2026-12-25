#!/usr/bin/env python3
"""Read vessels around St Barth from Open Waters AIS: one gzip per box, plus a line in polls.jsonl.

  python3 -I scripts/island/poll_stbarth_vessels.py <data_dir>            # files only
  python3 -I scripts/island/poll_stbarth_vessels.py <data_dir> --store    # also keep each raw read in private storage

Then land_stbarth_vessels.py <data_dir>. With --store each file goes to listing-snapshots at island/<island.document.path>.
A failed or capped read is logged as such: no data is unknown, never an empty bay. Exits 1 when no box could be read
or a raw read could not be kept.
Terms: the free tier covers a product until it earns (https://openwaters.io/terms/commercial-use/).
"""
import datetime
import gzip
import json
import os
import sys
import time
import urllib.request

CAP = 500
FEED = 'https://ais.openwaters.io/v1/vessels'
# minLat,minLon,maxLat,maxLon. bay = the island; the rest tile the approaches
BOXES = {'bay': (17.84, -62.95, 17.98, -62.77), 'sxm': (17.98, -63.25, 18.32, -62.77),
         'west': (17.40, -63.25, 17.98, -62.95), 'south': (17.40, -62.95, 17.84, -62.40),
         'east': (17.84, -62.77, 18.32, -62.40)}


def fetch(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers={'User-Agent': 'island-map/0.1'}), timeout=40) as r:
        return r.read()


def read(ais, name, box, get=fetch, wait=time.sleep):
    now = datetime.datetime.now(datetime.timezone.utc)
    row = dict(fetched_at=now.isoformat(timespec='seconds'), box=name, bbox=box)
    for i in range(3):
        try:
            body = get(f'{FEED}?bbox=' + ','.join(map(str, box)))
            features = json.loads(body)['features']
            break
        except Exception as e:  # any failure is a read that did not happen
            row['error'] = f'{type(e).__name__}: {e}'[:200]
            wait(3 * (i + 1))
    else:
        return dict(row, status='error')
    row.pop('error', None)
    file = f'{name}_{now:%Y%m%dT%H%M%SZ}.json.gz'
    with gzip.open(os.path.join(ais, 'raw', file), 'wb') as g:
        g.write(body)
    seen = [f['properties']['seen'] for f in features if f['properties'].get('seen')]
    return dict(row, status='capped' if len(features) >= CAP else 'ok', n=len(features),
                newest_seen=max(seen, default=None), file=file)


def store(ais, file):
    origin, key = os.environ['VITE_SUPABASE_URL'].rstrip('/'), os.environ['SUPABASE_SERVICE_ROLE_KEY']
    with open(os.path.join(ais, 'raw', file), 'rb') as f:
        req = urllib.request.Request(f'{origin}/storage/v1/object/listing-snapshots/island/sea/ais/raw/{file}', data=f.read(),
                                     method='POST', headers={'apikey': key, 'Authorization': f'Bearer {key}',
                                                             'Content-Type': 'application/gzip'})
    with urllib.request.urlopen(req, timeout=60):
        pass


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith('-'):
        raise SystemExit(__doc__)
    ais = os.path.join(os.path.abspath(args[0]), 'sea/ais')
    os.makedirs(os.path.join(ais, 'raw'), exist_ok=True)
    read_ok = kept = 0
    for name, box in BOXES.items():
        row = read(ais, name, box)
        print(json.dumps(row))
        with open(os.path.join(ais, 'polls.jsonl'), 'a') as f:
            f.write(json.dumps(row) + '\n')
        if row.get('file'):
            read_ok += 1
            if '--store' in args:
                try:
                    store(ais, row['file'])
                    kept += 1
                except Exception as e:
                    print(f'not stored {row["file"]}: {type(e).__name__} {getattr(e, "code", "")}')
        time.sleep(1)
    print(f'read {read_ok} of {len(BOXES)} boxes' + (f', stored {kept}' if '--store' in args else ''))
    return 0 if read_ok and ('--store' not in args or kept == read_ok) else 1


if __name__ == '__main__':
    raise SystemExit(main())
