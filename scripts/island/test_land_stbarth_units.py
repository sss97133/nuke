"""Restaurant snapshots are independent, including when a provider fails mid-run."""
import collections
import csv
import tempfile
import unittest
from pathlib import Path

from land_stbarth_units import Docs, add_restaurants


class RestaurantReadings(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.day = '2026-12-16'
        self.folder = self.root / 'restaurants' / 'snapshots' / self.day
        self.folder.mkdir(parents=True)
        (self.root / 'restaurants' / 'venues.csv').write_text('name,area\nEast,Port\nWest,Hill\n')
        (self.folder / 'sevenrooms.csv').write_text(
            'platform,venue,run_ts\nSevenRooms,East,2026-12-16T20:01:00Z\nSevenRooms,West,2026-12-16T20:01:00Z\n')
        self.docs = Docs(str(self.root))
        self.out = dict(units=[], observations=[])
        self.notes, self.stats = [], collections.Counter()

    def read(self, *nights):
        with (self.folder / 'summary_venue_night.csv').open('w', newline='') as f:
            writer = csv.writer(f)
            writer.writerow('platform venue venue_class window date shift status slots_open slots_total '
                            'slots_request_only covers_remaining covers_limit covers_fill'.split())
            for name, day, status, shift, kind in nights:
                writer.writerow(['SevenRooms', name, kind, 'near', day, shift, status, '', '', '', '', '', ''])
        orgs = [dict(id='1', name='East'), dict(id='2', name='West')]
        add_restaurants(str(self.root), {self.day}, orgs, self.docs, self.out, self.notes, self.stats)

    def test_bad_read_does_not_create_unit_or_invalidate_other_venue(self):
        self.read(('East', self.day, 'error http 502', '', 'request_only'),
                  ('West', self.day, 'open', 'DINNER', 'inventory'))
        self.assertEqual([u['name'] for u in self.out['units']], ['West'])
        obs, = self.out['observations']
        self.assertEqual((obs['state'], obs['observed_at']), ('free', '2026-12-16T20:01:00Z'))
        self.assertIn(obs['document_id'], self.docs.by_path)
        self.assertEqual(self.stats['venue_read_errors'], 1)
        self.assertIn("'East' (SevenRooms) on 2026-12-16: error http 502", self.notes[0])

    def test_first_success_defines_service_and_failed_dates_do_not_become_unknown(self):
        self.read(('East', self.day, 'error TimeoutError', '', 'request_only'),
                  ('East', '2026-12-17', 'full', 'DINNER', 'inventory'),
                  ('East', '2026-12-18', 'error_missing_date (beyond booking horizon)', '', 'inventory'),
                  ('East', '2026-12-19', 'no_shift', '', 'inventory'),
                  ('East', '2026-12-20', 'full (beyond booking horizon)', 'DINNER', 'inventory'),
                  ('West', self.day, 'full', 'LUNCH', 'request_only'))
        self.assertEqual(self.out['units'][0]['attrs']['shift'], 'DINNER')
        self.assertEqual([o['state'] for o in self.out['observations']], ['taken', 'unknown', 'unknown', 'request_only'])
        self.assertEqual(self.stats['venue_read_errors'], 2)

    def test_service_with_no_times_is_unknown_not_full(self):
        self.read(('West', self.day, 'no_times', 'DINNER', 'request_only'))
        obs, = self.out['observations']
        self.assertEqual(obs['state'], 'unknown')
        self.assertEqual(obs['detail']['status_raw'], 'no_times')
        self.assertEqual(obs['detail']['shift'], 'DINNER')
        self.assertFalse(self.notes)

    def test_unrecognised_values_still_stop_the_import(self):
        for value in ('unexpected', 'error http', 'unknown (beyond booking horizon)'):
            with self.subTest(value=value), self.assertRaisesRegex(SystemExit, 'unknown status'):
                self.read(('East', self.day, value, 'LUNCH', 'inventory'))


if __name__ == '__main__':
    unittest.main()
