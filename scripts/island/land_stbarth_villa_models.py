"""Verify one reviewed exterior at a time. Dry run by default.

python3 -I scripts/island/land_stbarth_villa_models.py DATA reviews/one.json [--apply]
All file references are relative to DATA. The private review supplies the villa
and listing keys, revision, status, model extents, initial angles, photograph
paths, and a path and sha256 for each of the three deliverables in FILES.
Only those three files are ever sent to the existing public media bucket.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import sys
import urllib.error
import urllib.request
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from land_stbarth_island import Docs, Rest  # noqa: E402

FILES = {'model': ('usdz', 'model/vnd.usdz+zip'), 'web': ('glb', 'model/gltf-binary'),
         'preview': ('webp', 'image/webp')}
FIELDS = ('villa_key', 'listing_key', 'revision', 'status', 'span_x_m', 'span_y_m',
          'span_z_m', 'yaw', 'elevation')


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def check_file(kind, path, digest):
    ext, _ = FILES[kind]
    data = path.read_bytes()
    if path.suffix != '.' + ext or not data or sha256(data) != digest:
        raise ValueError(f'{kind}: expected reviewed .{ext} bytes')
    if kind == 'model':
        with zipfile.ZipFile(path) as archive:
            if not archive.namelist()[0].endswith(('.usdc', '.usda', '.usd')) or archive.testzip():
                raise ValueError('invalid USDZ')
    if kind == 'web':
        if data[:12] != struct.pack('<4sII', b'glTF', 2, len(data)) or data[16:20] != b'JSON':
            raise ValueError('invalid GLB')
        meta = json.loads(data[20:20+struct.unpack_from('<I', data, 12)[0]])
        if not meta.get('meshes') or any('uri' in a for key in ('images', 'buffers') for a in meta.get(key, [])):
            raise ValueError('expected a self-contained scene')
    if kind == 'preview' and (data[:4] != b'RIFF' or data[8:12] != b'WEBP'):
        raise ValueError('invalid WebP')
    return len(data)


def prepare(root, manifest):
    root = root.resolve()

    def asset(rel):
        absolute = (root / rel).resolve()
        if not absolute.is_relative_to(root) or not absolute.is_file():
            raise ValueError('missing file or outside the collection')
        return absolute

    docs = Docs(str(root))
    review = json.loads(asset(manifest).read_bytes())
    row = {k: review[k] for k in FIELDS}
    if row['status'] not in ('attached', 'held') or (row['status'] == 'held' and not review.get('status_reason')):
        raise ValueError('expected attached or held with a reason')
    row['status_reason'] = review.get('status_reason')
    if row['status'] == 'held' and not str(row['status_reason']).strip():
        raise ValueError('expected a reason for a hold')
    if type(row['revision']) is not int or row['revision'] < 1:
        raise ValueError('expected a positive revision')
    for key in ('span_x_m', 'span_y_m', 'span_z_m', 'yaw', 'elevation'):
        value = row[key]
        if type(value) not in (int, float) or not math.isfinite(value):
            raise ValueError(f'{key}: expected a finite number')
        if key.startswith('span') and not 0 < round(value, 3) < 10000:
            raise ValueError(f'{key}: invalid mesh extent')
    if abs(row['yaw']) > 3.14160 or not 0 <= row['elevation'] <= 1.57080:
        raise ValueError('invalid camera angles')
    if not row['listing_key'].startswith('https://') or not row['villa_key'].startswith('sbh-'):
        raise ValueError('expected an island villa and source listing')
    docs.key(manifest, 'Villa exterior review', row['listing_key'])
    photos = []
    for photo in review['photos']:
        rel = photo['path']
        if sha256(asset(rel).read_bytes()) != photo['sha256']:
            raise ValueError('source photograph changed')
        photos.append(docs.key(rel, 'Exterior photograph checked against the model', row['listing_key']))
    if len(photos) < 2 or len({docs.by_path[p]['sha1'] for p in photos}) != len(photos):
        raise ValueError('need distinct photographic witnesses')
    files = {}
    for kind in FILES:
        ref = review[kind]
        path = asset(ref['path'])
        digest = ref['sha256']
        size = check_file(kind, path, digest)
        row[kind + '_sha256'] = digest
        if kind != 'preview':
            row[kind + '_bytes'] = size
        files[kind] = path
    return row, docs.by_path, files, photos


def publish(client, kind, path, digest):
    ext, mime = FILES[kind]
    data = path.read_bytes()
    if sha256(data) != digest:
        raise ValueError('delivery file changed after review')
    base = client.origin + '/storage/v1/object/'
    obj = f'concierge-media/villas/models/{digest}.{ext}'
    req = urllib.request.Request(base + obj, data=data, method='POST', headers={
        'Content-Type': mime, 'Cache-Control': 'max-age=31536000',
        'apikey': client.key, 'Authorization': 'Bearer ' + client.key})
    try:
        with urllib.request.urlopen(req, timeout=180) as resp:
            resp.read()
    except urllib.error.HTTPError as error:
        # Never overwrite: an existing object must pass the same public read.
        if error.code not in (400, 409) or b'duplicate' not in error.read(512).lower():
            raise
    with urllib.request.urlopen(base + 'public/' + obj, timeout=180) as resp:
        if resp.headers.get_content_type() != mime or sha256(resp.read()) != digest:
            raise ValueError(f'{kind}: public copy differs from the reviewed file')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data', type=Path)
    parser.add_argument('manifest')
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    row, docs, files, photos = prepare(args.data, args.manifest)
    print(row['villa_key'], 'revision', row['revision'], row['status'], len(photos), 'photos,',
          row['model_bytes'], 'USDZ bytes,', row['web_bytes'], 'GLB bytes', flush=True)
    if not args.apply:
        return
    client = Rest()
    ids = {key: client.call('island_land_document', doc) for key, doc in docs.items()}
    row['photo_ids'] = [ids[k] for k in photos]
    row['document_id'] = ids[args.manifest]
    check = client.call('island_land_villa_model', dict(row, check_only=True))
    if check.get('written') is False:
        print(check)
        return
    if check.get('checked') is not True:
        raise ValueError('review preflight failed')
    if row['status'] == 'attached':
        for kind, path in files.items():
            publish(client, kind, path, row[kind + '_sha256'])
            print(kind, 'verified', flush=True)
    print(client.call('island_land_villa_model', row))


if __name__ == '__main__':
    main()
