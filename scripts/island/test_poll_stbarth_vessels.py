"""A read that failed is an error row, never an empty bay; a full read may be missing vessels."""
import json
import os
import tempfile
import unittest

from poll_stbarth_vessels import CAP, read

BOX = (1, 2, 3, 4)


class Reads(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.ais = tmp.name
        os.makedirs(os.path.join(self.ais, 'raw'))

    def body(self, n):
        return lambda url: json.dumps(dict(features=[dict(properties=dict(seen=f'2026-12-24T00:00:0{i % 10}Z'))
                                                     for i in range(n)])).encode()

    def test_a_failed_read_is_an_error_with_no_count_and_no_file(self):
        def down(url):
            raise OSError('down')
        row = read(self.ais, 'bay', BOX, down, lambda s: None)
        self.assertEqual((row['status'], row.get('n'), row.get('file')), ('error', None, None))

    def test_a_good_read_is_kept_and_a_full_one_is_marked(self):
        row = read(self.ais, 'bay', BOX, self.body(3))
        self.assertEqual((row['status'], row['n'], row['newest_seen']), ('ok', 3, '2026-12-24T00:00:02Z'))
        self.assertTrue(os.path.exists(os.path.join(self.ais, 'raw', row['file'])))
        self.assertEqual(read(self.ais, 'sxm', BOX, self.body(CAP))['status'], 'capped')


if __name__ == '__main__':
    unittest.main()
