"""Synthetic SiBarth records only. Run locally without credentials or network access."""
import csv
import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from sibarth_schedule import compare_schedule, extract_rates, inspect_snapshot

URL = 'https://sibarth.com/all-villas/sample-house/'
NOW = datetime(2026, 12, 24, 9, 0, 0, tzinfo=timezone.utc)
SUMMER = dict(id=100, label='Summer*', bedrooms='_3', minimum_stay=5,
              start_date='2027-04-15T00:00:00.000Z', end_date='2027-12-15T00:00:00.000Z',
              holiday=False, promotion=False, promotion_text=None, rate_dollar=12500, rate_euro=10112.54)
HOLIDAY = dict(SUMMER, id=200, label='Holiday', bedrooms='_4', minimum_stay=14,
               start_date='2027-12-18T00:00:00.000Z', end_date='2027-12-31T00:00:00.000Z',
               holiday=True, rate_dollar=20000, rate_euro=19111)


def page(*terms, slug='sample-house', canonical=URL, duplicate=False):
    nodes = []

    def store(value):
        nodes.append(value)
        return len(nodes) - 1

    rates = [store({key: store(value) for key, value in term.items()}) for term in terms]
    villa = dict(slug=store(slug), id=store(81), _status=store('published'),
                 rates=store(dict(docs=store(rates))), availabilities=store([]))
    store(villa)
    if duplicate:
        store(villa)
    return (f'<link rel="canonical" href="{canonical}">'
            f'<script id="__NUXT_DATA__">{json.dumps(nodes)}</script>').encode()


def csv_row(line, rate, at=NOW):
    return line, dict(url=URL, kind='rate', fetched_at=at.replace(tzinfo=None).isoformat(),
                      label=rate['label'], start=rate['start_date'][:10], end=rate['end_date'][:10],
                      rate_usd_week=str(rate['rate_dollar']))


class Schedules(unittest.TestCase):
    def test_one_complete_schedule_preserves_native_terms_and_distinct_clocks(self):
        later = NOW + timedelta(seconds=1)
        rows = [csv_row(8, HOLIDAY, later), csv_row(5, SUMMER, later)]
        result = compare_schedule(page(SUMMER, HOLIDAY), URL, NOW, later, rows)
        self.assertEqual(result['problems'], [])
        self.assertEqual(result['native_listing_id'], 81)
        self.assertNotEqual(result['body_at'], result['csv_at'])
        self.assertEqual([x['matched_row'] for x in result['rates']], [5, 8])
        self.assertEqual(result['rates'][0]['native'], dict(SUMMER, rate_dollar='12500', rate_euro='10112.54'))
        self.assertEqual(result['rates'][1]['native']['minimum_stay'], 14)

    def test_changed_end_date_survives_unchanged_weekly_amount(self):
        changed = dict(SUMMER, end_date='2027-11-15T00:00:00.000Z')
        pair = [compare_schedule(page(r, HOLIDAY), URL, NOW, NOW,
                                 [csv_row(3, r), csv_row(7, HOLIDAY)]) for r in (SUMMER, changed)]
        self.assertTrue(all(not p['problems'] for p in pair))
        self.assertNotEqual(pair[0]['body_sha256'], pair[1]['body_sha256'])
        self.assertEqual(pair[0]['rates'][1]['native'], pair[1]['rates'][1]['native'])
        a, b = [p['rates'][0]['native'] for p in pair]
        self.assertEqual([key for key in a if a[key] != b[key]], ['end_date'])

    def test_equal_csv_projections_block_every_match_even_if_one_term_is_unique(self):
        other = dict(SUMMER, id=101, bedrooms='_4')
        rows = [csv_row(7, SUMMER), csv_row(8, other), csv_row(10, HOLIDAY)]
        result = compare_schedule(page(other, SUMMER, HOLIDAY), URL, NOW, NOW, rows)
        self.assertEqual(result['problems'], ['competing CSV rows'])
        self.assertEqual([x['candidate_rows'] for x in result['rates']], [[7, 8], [7, 8], [10]])
        self.assertEqual([x['native']['bedrooms'] for x in result['rates']], ['_4', '_3', '_4'])
        self.assertTrue(all(x['matched_row'] is None for x in result['rates']))

    def test_partial_or_mismatched_extract_never_links_the_surviving_season(self):
        for rows in ([csv_row(3, SUMMER)], [csv_row(3, SUMMER), csv_row(8, dict(HOLIDAY, rate_dollar=1))]):
            result = compare_schedule(page(SUMMER, HOLIDAY), URL, NOW, NOW, rows)
            self.assertIn('incomplete or different schedule', result['problems'])
            self.assertEqual([x['matched_row'] for x in result['rates']], [None, None])

    def test_different_page_slug_or_canonical_blocks_link(self):
        for options in (dict(slug='other'), dict(canonical=URL+'other/')):
            result = compare_schedule(page(SUMMER, **options), URL, NOW, NOW, [csv_row(8, SUMMER)])
            self.assertEqual(result['problems'], ['listing URL disagreement'])
            self.assertIsNone(result['rates'][0]['matched_row'])

    def test_distinct_clocks_remain_distinct(self):
        for seconds in (-1, 60, 3600):
            later = NOW + timedelta(seconds=seconds)
            result = compare_schedule(page(SUMMER), URL, NOW, later, [csv_row(8, SUMMER, later)])
            self.assertEqual(result['problems'], ['distinct capture clocks'])
            self.assertIsNone(result['rates'][0]['matched_row'])

    def test_unreliable_sources_fail_closed(self):
        for body in (page(), page(SUMMER, SUMMER), page(SUMMER, duplicate=True), page(SUMMER) * 2,
                     page(SUMMER, dict(HOLIDAY, minimum_stay=None)), page(dict(SUMMER, bedrooms=3)),
                     page(dict(SUMMER, end_date=SUMMER['start_date'])), page(dict(SUMMER, rate_euro=None)),
                     page(dict(SUMMER, extra='unknown field'))):
            with self.assertRaises(ValueError):
                extract_rates(body, URL)
        for rows in ([csv_row(4, SUMMER), csv_row(4, HOLIDAY)],
                     [csv_row(4, SUMMER, NOW + timedelta(seconds=1))],
                     [(3, dict(csv_row(3, SUMMER)[1], url=URL+'other/'))]):
            with self.assertRaises(ValueError):
                compare_schedule(page(SUMMER), URL, NOW, NOW, rows)


class RetainedSnapshot(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.day = NOW.date().isoformat()
        raw = self.root / 'availability' / 'raw_cal' / self.day / 'sibarth'
        raw.mkdir(parents=True)
        self.snap = self.root / 'availability' / 'snapshots' / self.day
        self.snap.mkdir(parents=True)
        self.body = raw / (hashlib.sha1(('GET ' + URL).encode()).hexdigest()[:20] + '.html')
        self.body.write_bytes(page(SUMMER, HOLIDAY))
        self.index = raw / 'index.tsv'
        self.index.write_text(f'{self.day}T09:00:00\tGET\t200\t{len(self.body.read_text())}\t0\t{URL}\n')
        (self.root / 'villas').mkdir()
        self.listing = self.root / 'villas' / 'villa_listings.csv'
        self.listing.write_text(f'host,villa_key,source_url\nsibarth.com,example,{URL}\n')
        self.record = dict(source='sibarth', villa_key='example', read_ok='true', url=URL,
                           horizon_end=HOLIDAY['end_date'][:10], n_ranges='0',
                           fetched_at=NOW.replace(tzinfo=None).isoformat())
        self.ledger = '_calendar_reads.csv'
        self.rates = 'sibarth_availability.csv'
        self.write(self.ledger, [self.record])
        self.rows = [dict(csv_row(i, rate)[1], villa_key='example')
                     for i, rate in enumerate([HOLIDAY, SUMMER], 2)]
        self.write(self.rates, self.rows)

    def write(self, name, rows):
        with (self.snap / name).open('w', newline='') as f:
            writer = csv.DictWriter(f, fieldnames=rows[0].keys())
            writer.writeheader()
            writer.writerows(rows)

    def run_cli(self, *args):
        path = Path(__file__).with_name('land_stbarth_island.py')
        return subprocess.run([sys.executable, '-I', '-B', str(path), str(self.root),
                               '--snapshot', self.day, '--inspect-sibarth', URL, *args],
                              env={}, capture_output=True, text=True, timeout=10)

    def test_isolated_loader_inspection_keeps_record_locations(self):
        out = self.run_cli('--dry-run')
        self.assertEqual(out.returncode, 0, out.stderr)
        result = json.loads(out.stdout)
        self.assertTrue(result['comparable'])
        self.assertEqual((result['index_record'], result['calendar_record']), (1, 2))
        self.assertEqual([x['matched_row'] for x in result['rates']], [3, 2])
        for rel, sha in result['sources'].items():
            self.assertEqual(sha, hashlib.sha256((self.root / rel).read_bytes()).hexdigest())
        self.assertEqual(len(result['sources']), 4)
        self.assertEqual(result['body_sha256'], hashlib.sha256(self.body.read_bytes()).hexdigest())

    def test_hold_reports_native_rows_without_emitting_any_attribution(self):
        self.write(self.rates, self.rows[:1])
        out = self.run_cli('--dry-run')
        self.assertEqual(out.returncode, 1, out.stderr)
        result = json.loads(out.stdout)
        self.assertFalse(result['comparable'])
        self.assertEqual([x['matched_row'] for x in result['rates']], [None, None])

    def test_inspection_requires_offline_arguments(self):
        for args in ([], ['--dry-run', '--psql'], ['--dry-run', '--hosts'],
                     ['--dry-run', '--snapshot', self.day]):
            self.assertEqual(self.run_cli(*args).returncode, 2)

    def test_conflicting_owner_clock_and_unsuccessful_read(self):
        for record in (dict(self.record, villa_key='other'), dict(self.record, read_ok='false'),
                       dict(self.record, error='capture failed'),
                       dict(self.record, fetched_at=self.day), dict(self.record, fetched_at=self.day+'T09:30:00')):
            self.write(self.ledger, [record])
            with self.assertRaises(ValueError):
                inspect_snapshot(self.root, self.day, URL)
        self.write(self.ledger, [self.record, self.record])
        with self.assertRaises(ValueError):
            inspect_snapshot(self.root, self.day, URL)

    def test_same_wrong_key_in_both_csvs_cannot_reassign_another_listing(self):
        self.write(self.ledger, [dict(self.record, villa_key='other')])
        self.write(self.rates, [dict(row, villa_key='other') for row in self.rows])
        with self.assertRaisesRegex(ValueError, 'conflicting source key'):
            inspect_snapshot(self.root, self.day, URL)

    def test_shared_key_or_url_requires_review(self):
        for name in (self.ledger, self.rates):
            current = [self.record] if name == self.ledger else self.rows
            self.write(name, current + [dict(current[0], url=URL+'alias/')])
            with self.assertRaisesRegex(ValueError, 'conflicting source key'):
                inspect_snapshot(self.root, self.day, URL)
            self.write(name, current)
        self.listing.write_text(self.listing.read_text()+'sibarth.com,example,https://example.test/other/\n')
        with self.assertRaisesRegex(ValueError, 'ambiguous'):
            inspect_snapshot(self.root, self.day, URL)

    def test_missing_booked_rows_inconsistent_clock_or_changed_horizon(self):
        self.write(self.ledger, [dict(self.record, n_ranges='1')])
        with self.assertRaisesRegex(ValueError, 'booked count'):
            inspect_snapshot(self.root, self.day, URL)
        booked = dict(self.rows[0], kind='booked', fetched_at='2026-12-23T09:00:00')
        self.write(self.rates, self.rows + [booked])
        with self.assertRaisesRegex(ValueError, 'mixed CSV clocks'):
            inspect_snapshot(self.root, self.day, URL)
        self.write(self.rates, self.rows)
        self.write(self.ledger, [dict(self.record, horizon_end='2027-01-01')])
        with self.assertRaisesRegex(ValueError, 'horizon'):
            inspect_snapshot(self.root, self.day, URL)

    def test_repeated_get_and_changed_file_length(self):
        index = self.index.read_text()
        self.index.write_text(index * 2)
        with self.assertRaisesRegex(ValueError, 'one successful'):
            inspect_snapshot(self.root, self.day, URL)
        self.index.write_text(index)
        self.body.write_bytes(page(SUMMER))
        with self.assertRaisesRegex(ValueError, 'length differs'):
            inspect_snapshot(self.root, self.day, URL)


if __name__ == '__main__':
    unittest.main()
