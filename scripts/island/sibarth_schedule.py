"""Offline inspection of one retained SiBarth page and its weekly rate extract.

Keep native terms and both timestamps. A match establishes agreement with the
weekly extract. A booking or contractual quote needs independent evidence.
"""
import argparse
import csv
import hashlib
import io
import json
import re
from collections import Counter, defaultdict
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from html.parser import HTMLParser
from pathlib import Path

LISTING_LINK = re.compile(r'https://sibarth[.]com/all-villas/[A-Za-z0-9_-]+/')
FIELDS = set('id label start_date end_date bedrooms minimum_stay rate_dollar rate_euro '
             'holiday promotion promotion_text'.split())


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, 'duplicate JSON key')
        result[key] = value
    return result


def observed_at(text):
    # The source's raw index and CSV producer both write UTC seconds without a zone.
    require(isinstance(text, str) and re.fullmatch(
        r'[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]+)?(?:Z|[+-][0-9]{2}:[0-9]{2})?', text),
        'invalid capture clock')
    value = datetime.fromisoformat(text.replace('Z', '+00:00'))
    return value if value.tzinfo else value.replace(tzinfo=timezone.utc)


def price(value):
    text = str(value)
    require(re.fullmatch(r'[0-9]+(?:\.[0-9]+)?', text) and Decimal(text) > 0, 'unresolved price')
    return text


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.canonicals = []
        self.scripts = []
        self.inside = False

    def handle_starttag(self, tag, attrs):
        if tag == 'script' and ('id', '__NUXT_DATA__') in attrs:
            self.scripts.append('')
            self.inside = True
        if tag == 'link' and ('rel', 'canonical') in attrs:
            self.canonicals.append(dict(attrs).get('href'))

    def handle_endtag(self, tag):
        if tag == 'script':
            self.inside = False

    def handle_data(self, data):
        if self.inside:
            self.scripts[-1] += data


def extract_rates(body, url):
    """Keep every native rate in order. Never silently omit a malformed season."""
    require(isinstance(body, bytes), 'supply the raw page bytes')
    page = Page()
    page.feed(body.decode('utf-8'))
    page.close()
    require(not page.inside and len(page.scripts) == 1, 'expected one Nuxt script')
    nodes = json.loads(page.scripts[0], object_pairs_hook=unique, parse_float=Decimal)
    require(isinstance(nodes, list), 'expected a Nuxt array')

    def at(i):
        require(type(i) is int and 0 <= i < len(nodes), 'invalid Nuxt index')
        return nodes[i]

    villas = [i for i, v in enumerate(nodes)
              if isinstance(v, dict) and 'availabilities' in v and 'rates' in v]
    require(len(villas) == 1, 'listing identity unresolved')
    villa = nodes[villas[0]]
    slug = at(villa.get('slug'))
    require(isinstance(slug, str) and re.fullmatch('[a-zA-Z0-9_-]+', slug), 'invalid native slug')
    native_url = f'https://sibarth.com/all-villas/{slug}/'
    require(isinstance(url, str) and LISTING_LINK.fullmatch(url),
            'invalid request URL')
    native = at(villa.get('id'))
    require(type(native) is int and native > 0 and at(villa.get('_status')) == 'published',
            'listing identity or status unresolved')
    collection = at(villa['rates'])
    if isinstance(collection, dict):
        require(set(collection) == {'docs'}, 'check rate pagination')
        collection = at(collection['docs'])
    require(isinstance(collection, list) and collection, 'no schedule')
    ids, terms = set(), []
    for index in collection:
        doc = at(index)
        require(isinstance(doc, dict) and set(doc) == FIELDS, 'rate schema changed')
        term = {k: at(v) for k, v in doc.items()}
        key = term['id']
        require(type(key) is int and key > 0 and key not in ids, 'missing or repeated native rate ID')
        ids.add(key)
        require(isinstance(term['label'], str) and term['label'].strip(), 'missing season')
        token = term['bedrooms']
        require(isinstance(token, str) and re.fullmatch('_[1-9][0-9]*', token), 'bedroom token')
        require(type(term['minimum_stay']) is int and term['minimum_stay'] > 0, 'minimum stay')
        require(type(term['holiday']) is bool and type(term['promotion']) is bool
                and (term['promotion_text'] is None or isinstance(term['promotion_text'], str)), 'season flags')
        for field in ('start_date', 'end_date'):
            text = term[field]
            require(isinstance(text, str) and re.fullmatch(r'\d{4}-\d{2}-\d{2}T00:00:00(?:\.0+)?Z', text),
                    'unrecognized date convention')
            datetime.fromisoformat(text.replace('Z', '+00:00'))
        require(term['start_date'][:10] < term['end_date'][:10], 'invalid period')
        for field in ('rate_dollar', 'rate_euro'):
            term[field] = price(term[field])
        terms.append(dict(node=index, native=term))
    return dict(url=url, body_sha256=hashlib.sha256(body).hexdigest(), listing_node=villas[0],
                native_listing_id=native, native_url=native_url, canonicals=page.canonicals, rates=terms)


def compare_schedule(body, url, body_at, csv_at, rows):
    """Compare one listing read. Pass aware clocks and its numbered CSV rate records.

    The one-minute window is a local comparison rule, not evidence that the two
    observations came from a common request. Clocks survive independently.
    """
    result = extract_rates(body, url)
    require(body_at.utcoffset() is not None and csv_at.utcoffset() is not None, 'timezone required')
    lines, seen = defaultdict(list), set()
    for line, row in rows:
        require(type(line) is int and line >= 2 and line not in seen, 'invalid CSV row locator')
        seen.add(line)
        require(row.get('url') == url and row.get('kind') == 'rate', 'unexpected CSV source')
        require(observed_at(row.get('fetched_at')) == csv_at, 'mixed CSV clocks')
        key = (row.get('label'), row.get('start'), row.get('end'), Decimal(price(row.get('rate_usd_week'))))
        lines[key].append(line)
    counts = Counter()
    for item in result['rates']:
        t = item['native']
        key = (t['label'], t['start_date'][:10], t['end_date'][:10], Decimal(t['rate_dollar']))
        counts[key] += 1
        item['candidate_rows'] = sorted(lines.get(key, ()))
    problems = []
    if result['native_url'] != url or result['canonicals'] not in ([url], [url[:-1]]):
        problems.append('listing URL disagreement')
    if counts != Counter({k: len(v) for k, v in lines.items()}):
        problems.append('incomplete or different schedule')
    if any(n > 1 for n in counts.values()) or any(len(v) > 1 for v in lines.values()):
        problems.append('competing CSV rows')
    if not timedelta() <= csv_at - body_at < timedelta(minutes=1):
        problems.append('distinct capture clocks')
    for item in result['rates']:
        item['matched_row'] = None if problems else item['candidate_rows'][0]
    return dict(result, body_at=body_at.isoformat(), csv_at=csv_at.isoformat(), problems=problems)


def inspect_snapshot(root, day, url):
    """Reconcile the raw capture, read ledger and rate extract from a single snapshot."""
    require(isinstance(day, str) and datetime.strptime(day, '%Y-%m-%d').date().isoformat() == day,
            'expected a snapshot date in YYYY-MM-DD')
    require(isinstance(url, str) and LISTING_LINK.fullmatch(url),
            'expected a SiBarth listing URL')
    raw = Path(root) / 'availability' / 'raw_cal' / day / 'sibarth'
    snap = Path(root) / 'availability' / 'snapshots' / day
    evidence = {}

    def read(path):
        data = path.read_bytes()
        evidence[str(path.relative_to(root))] = hashlib.sha256(data).hexdigest()
        return io.StringIO(data.decode('utf-8-sig'), newline='')

    def records(path, columns):
        reader = csv.DictReader(read(path), strict=True)
        names = reader.fieldnames or []
        require(columns.issubset(names) and len(names) == len(set(names)), 'unexpected columns in ' + path.name)
        for line, row in enumerate(reader, 2):
            require(None not in row and None not in row.values(), 'malformed record in ' + path.name)
            yield line, row

    index = csv.reader(read(raw / 'index.tsv'), delimiter='\t', strict=True)
    found = [(n, row) for n, row in enumerate(index, 1)
             if len(row) == 6 and row[1:3] == ['GET', '200'] and row[-1] == url]
    require(len(found) == 1, 'expected one successful retained GET')
    index_record, fields = found[0]
    # Follow the retained archive's existing cache key. The index, page identity
    # and body digest all remain necessary even when this file exists.
    name = hashlib.sha1(('GET ' + url).encode()).hexdigest()[:20] + '.html'
    body = (raw / name).read_bytes()
    require(len(body.decode('utf-8')) == int(fields[3]), 'page length differs from index')
    # A key copied into both extracts still needs an independent source listing.
    # Treat a key shared by two SiBarth addresses as unresolved even if both files agree.
    registry = Path(root) / 'villas' / 'villa_listings.csv'
    listings = [(n, r) for n, r in records(registry, {'host', 'villa_key', 'source_url'})
                if r['host'] == 'sibarth.com']
    matching = [(n, r) for n, r in listings if r['source_url'] == url]
    require(len(matching) == 1, 'expected one source listing')
    listing_record, listing = matching[0]
    key = listing['villa_key']
    require(key.strip() and sum(r['villa_key'] == key for _, r in listings) == 1,
            'ambiguous source listing key')

    def scoped(filename, columns):
        for line, row in records(snap / filename, columns):
            if filename == '_calendar_reads.csv' and row['source'] != 'sibarth':
                continue
            require((row['url'] == url) == (row['villa_key'] == key), 'conflicting source key')
            if row['url'] == url:
                yield line, row

    reads = list(scoped('_calendar_reads.csv', {'source', 'villa_key', 'read_ok', 'url',
                                                 'fetched_at', 'horizon_end', 'n_ranges'}))
    require(len(reads) == 1 and reads[0][1]['read_ok'] == 'true', 'expected one successful calendar read')
    calendar_record, ledger = reads[0]
    require(not ledger.get('error', '').strip(), 'calendar read reports an error')
    columns = {'villa_key', 'url', 'kind', 'label', 'fetched_at', 'start', 'end', 'rate_usd_week'}
    rows = list(scoped('sibarth_availability.csv', columns))
    require(all(row['kind'] in ('booked', 'rate') for _, row in rows), 'unexpected extract record')
    rates = [(n, row) for n, row in rows if row['kind'] == 'rate']
    csv_at = observed_at(ledger['fetched_at'])
    require(all(observed_at(row['fetched_at']) == csv_at for _, row in rows), 'mixed CSV clocks')
    require(ledger['n_ranges'] == str(len(rows) - len(rates)), 'booked count differs from calendar read')
    result = compare_schedule(body, url, observed_at(fields[0]), csv_at, rates)
    require(ledger['horizon_end'] == max(r['native']['end_date'][:10] for r in result['rates']),
            'season horizon differs from calendar read')
    return dict(result, snapshot=day, body_file=name, index_record=index_record, calendar_record=calendar_record,
                sources=evidence, listing_record=listing_record, ledger_key=key, comparable=not result['problems'])


def inspect_cli(args):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('data')
    parser.add_argument('--dry-run', action='store_true', required=True)
    parser.add_argument('--snapshot', action='append', required=True)
    parser.add_argument('--inspect-sibarth', action='append', required=True, metavar='URL')
    opt = parser.parse_args(args)
    if len(opt.snapshot) != 1 or len(opt.inspect_sibarth) != 1:
        parser.error('specify one snapshot and one listing')
    try:
        result = inspect_snapshot(opt.data, opt.snapshot[0], opt.inspect_sibarth[0])
    except (ValueError, OSError, csv.Error) as exc:
        parser.error(str(exc))
    print(json.dumps(result, ensure_ascii=False, allow_nan=False, sort_keys=True))
    if not result['comparable']:
        raise SystemExit(1)
