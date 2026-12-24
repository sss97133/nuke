"""What counts as a fix, and which fixes of a track land."""
import unittest

from land_stbarth_vessels import poll_rows, track_rows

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


if __name__ == '__main__':
    unittest.main()
