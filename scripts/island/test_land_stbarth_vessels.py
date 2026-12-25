"""What counts as a fix, which fixes of a track land, and what a day was."""
import unittest

from land_stbarth_vessels import day_rows, merge_days, poll_rows, track_fixes, track_rows, true_heading

BAY, AWAY = [-62.86, 17.90], [-63.10, 18.03]


class Polls(unittest.TestCase):
    def feature(self, **kw):
        return dict(geometry=dict(coordinates=BAY), properties=dict(
            dict(mmsi=1, type=37, seen='2026-12-24T00:00:00Z', source='station:ed25519:abc'), **kw))

    def test_only_yachts_with_a_time_land_and_the_credit_follows_the_feed(self):
        body = dict(attribution=dict(station='Credit S'),
                    features=[self.feature(), self.feature(mmsi=2, type=60), self.feature(mmsi=3, seen=None)])
        vessels, positions = poll_rows(body, 'doc')
        self.assertEqual([v['mmsi'] for v in vessels], [1])
        self.assertEqual((positions[0]['source'], positions[0]['credit']), ('station', 'Credit S'))
        self.assertEqual((positions[0]['lat'], positions[0]['lon']), (17.90, -62.86))

    def test_a_heading_lands_and_the_not_available_code_does_not(self):
        body = dict(features=[self.feature(heading=274), self.feature(mmsi=2, heading=511), self.feature(mmsi=3)])
        self.assertEqual([p['heading'] for p in poll_rows(body, 'doc')[1]], [274, None, None])
        self.assertEqual([true_heading(h) for h in (0, 360, -1)], [0, 0, None])


class Tracks(unittest.TestCase):
    def test_a_run_near_the_island_keeps_one_fix_on_each_side(self):
        places = [AWAY, AWAY, BAY, BAY, AWAY, AWAY]
        body = dict(id=1, geometry=dict(coordinates=places), attribution=dict(a='A', b='B'),
                    properties=dict(times=[f'2026-12-0{i}T00:00:00Z' for i in range(1, 7)]))
        rows = track_rows(body, 'doc')
        self.assertEqual([r['seen'][8:10] for r in rows], ['02', '03', '04', '05'])
        self.assertIsNone(rows[0]['source'])  # two feeds in the archive: which one heard it is unknown

    def test_a_track_that_never_came_lands_nothing(self):
        body = dict(id=1, geometry=dict(coordinates=[AWAY]), properties=dict(times=['2026-12-01T00:00:00Z']))
        self.assertEqual(track_rows(body, 'doc'), [])


class Days(unittest.TestCase):
    def test_one_fix_here_makes_the_island_day_and_no_place_is_kept(self):
        body = dict(id=1, geometry=dict(coordinates=[AWAY, BAY, AWAY, AWAY]), properties=dict(times=[
            '2026-12-02T03:00:00Z', '2026-12-02T03:59:00Z', '2026-12-02T04:00:00Z', '2026-12-03T12:00:00Z']))
        days = day_rows(track_fixes(body), 'doc')
        self.assertEqual({k[1]: d['state'] for k, d in days.items()},
                         {'2026-12-01': 'here', '2026-12-02': 'elsewhere', '2026-12-03': 'elsewhere'})
        self.assertEqual(set(days[1, '2026-12-02']), {'mmsi', 'day', 'state', 'document_id'})

    def test_another_file_can_add_a_day_here_but_never_take_one_back(self):
        here, away = [(1, '2026-12-01T12:00:00Z', BAY[1], BAY[0])], [(1, '2026-12-01T13:00:00Z', AWAY[1], AWAY[0])]
        for order in ((here, away), (away, here)):
            days = {}
            for fixes in order:
                merge_days(days, day_rows(fixes, 'doc'))
            self.assertEqual(days[1, '2026-12-01']['state'], 'here')


if __name__ == '__main__':
    unittest.main()
