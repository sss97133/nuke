"""Build the bundled brand index from an existing public magazine export.

Usage: python3 scripts/print_index.py EXPORT_FOLDER YYYY-MM-DD
Inputs are the hosted shelf with flattened year/season/hidden, one
<slug>-look.json (page_number, extracted_text, spatial_tags) per edition,
garment-rows.json and public-brands.json (the public fashion catalog with
name and brand_aliases(alias_name)). No raw captions, names of wearers or boxes are saved.
"""
import collections
import datetime
import json
from pathlib import Path
import re
import sys
import unicodedata


def key(text):
    flat = ''.join(c for c in unicodedata.normalize("NFD", (text or "").lower())
                   if unicodedata.category(c) != 'Mn')
    return ' '.join(re.findall(r'[^\W_]+', flat))


def build(root, date):
    def read(name):
        return json.loads((root / (name + '.json')).read_text())

    ignored = {'str', 'l officiel', 'lofficiel', 'lofficier stbarth', 'n a', 'unknown',
               'logo', 'hospitality', 'hotel', 'hotels', 'dining', 'restaurant', 'restaurants',
               'fashion', 'beauty', 'jewelry', 'jewellery', 'watches', 'spa', 'wellness',
               'nightlife', 'real estate', 'lifestyle', 'travel', 'art', 'culture', 'none', 'null',
               'of', 'st', 'the most', 'after the', 'other', 'own'}
    shelf = []
    indexed = collections.defaultdict(lambda: collections.defaultdict(set))
    printed = collections.defaultdict(lambda: collections.defaultdict(set))
    pages = []
    for row in sorted(read('issues'), key=lambda r: r['slug']):
        publisher = row.get('publisher_slug')
        if publisher not in ('lofficiel_stbarth', 'lofficiel_riviera'):
            continue
        if row['hidden'] not in (False, None, 'false') or not row.get('storage_cover_path') or not row.get('page_count'):
            continue
        slug = row['slug']
        if not re.fullmatch(r'lofficiel-(stbarth|riviera)-[0-9]+', slug):
            raise ValueError('Check new edition slug')
        book = dict(id=row['id'], slug=slug, publisher=publisher, title=row.get('title') or
                    ('St Barth' if publisher == 'lofficiel_stbarth' else 'Riviera'),
                    pageCount=row['page_count'], issueNumber=row['issue_number'], date=row['publication_date'],
                    year=int(row['year']) if row.get('year') else None, season=row['season'])
        source = read(slug + '-look')
        if sorted(p['page_number'] for p in source) != list(range(1, book['pageCount'] + 1)):
            raise ValueError('Missing or duplicated pages in ' + slug)
        shelf.append(book)
        for page in source:
            n = page['page_number']
            pages.append((slug, n, key(page.get('extracted_text')).split()))
            for tag in (page.get('spatial_tags') or {}).get('brands') or []:
                if not tag.get('suspect'):
                    indexed[key(tag.get('name'))][slug].add(n)

    books = {b['id']: b for b in shelf}
    for piece in read('garment-rows'):
        attrs = piece.get('attributes') or {}
        book = books.get(attrs.get('publication_id'))
        if not book or piece.get('suspect') or attrs.get('suspect'):
            continue
        n = int(attrs.get('page_number') or 0)
        if 1 <= n <= book['pageCount']:
            indexed[key(piece.get('brand_name'))][book['slug']].add(n)

    # Exclude placeholders and long strings of merged labels. Build a reverse
    # index only for existing makers. No unabridged page text ships with it.
    names = {name for name in indexed if 2 <= len(name.replace(' ', '')) <= 44 and
             name not in ignored and any(c.isalpha() for c in name) and len(name.split()) <= 7}
    lengths = collections.defaultdict(set)
    for name in names:
        lengths[name.split()[0]].add(len(name.split()))
    for slug, n, words in pages:
        for i, word in enumerate(words):
            for size in lengths.get(word, ()):
                name = ' '.join(words[i:i + size])
                if name in names:
                    printed[name][slug].add(n)
    def compact(data):
        return {name: {s: sorted(nn) for s, nn in data[name].items()} for name in names if name in data}
    # Only public names, never business memberships or owner identifiers.
    # Multiple catalog entries claiming a spelling are not a safe expansion.
    catalog = read('public-brands')
    if not catalog or len(catalog) >= 500:
        raise ValueError('Check for a missing or capped public fashion catalog')
    owners = collections.defaultdict(set)
    for i, row in enumerate(catalog):
        for name in [row['name']] + [a['alias_name'] for a in row['brand_aliases']]:
            owners[key(name)].add(i)
    aliases = {}
    for spelling, ids in sorted(owners.items()):
        targets = [key(catalog[i]['name']) for i in sorted(ids)]
        aliases[spelling] = targets[0] if len(ids) == 1 and len(owners[targets[0]]) == 1 else None
    return dict(date=datetime.date.fromisoformat(date).isoformat(), books=shelf, aliases=aliases,
                printed=compact(printed), indexed=compact(indexed))


if __name__ == '__main__':
    data = build(Path(sys.argv[1]), sys.argv[2])
    dest = Path(__file__).resolve().parents[1] / 'Resources/GuideFolio/BrandPages.json'
    blob = json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(',', ':'))
    dest.write_text(blob.replace('},"', '},\n"').replace('},{', '},\n{') + '\n')
    print(len(data['books']), 'edition files,', len(data['indexed']), 'names,', dest.stat().st_size, 'bytes')
