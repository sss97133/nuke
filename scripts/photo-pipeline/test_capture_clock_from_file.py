#!/usr/bin/env python3
"""Unit tests for capture_clock_from_file clock parse (no network)."""
import datetime, importlib.util, os, unittest
from zoneinfo import ZoneInfo
spec = importlib.util.spec_from_file_location('cc', os.path.join(os.path.dirname(__file__), 'capture_clock_from_file.py'))
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)

LA = ZoneInfo('America/Los_Angeles')

class ClockParse(unittest.TestCase):
    def test_offset_pins_instant(self):
        t = m.parse_exif_clock('2026:03:12 08:47:06', '-07:00')
        self.assertEqual(t.astimezone(datetime.timezone.utc), datetime.datetime(2026, 3, 12, 15, 47, 6, tzinfo=datetime.timezone.utc))

    def test_naive_is_los_angeles_never_utc(self):
        t = m.parse_exif_clock('2026:03:12 08:47:06')
        self.assertEqual(t.tzinfo, LA)
        self.assertEqual(t.astimezone(datetime.timezone.utc).isoformat(), '2026-03-12T15:47:06+00:00')
        utc = m.parse_exif_clock('2026:03:12 08:47:06', '+00:00')
        self.assertNotEqual(t.utctimetuple(), utc.utctimetuple())

    def test_naive_utc_detector(self):
        dto = '2026:03:12 08:47:06'
        self.assertTrue(m.is_naive_utc(dto, '2026-03-12T08:47:06Z'))
        self.assertTrue(m.is_naive_utc(dto, '2026-03-12T08:47:06+00:00'))
        self.assertFalse(m.is_naive_utc(dto, '2026-03-12T15:47:06Z'))
        self.assertFalse(m.is_naive_utc(dto, None))
        self.assertFalse(m.is_naive_utc(None, '2026-03-12T08:47:06Z'))

    def test_pst_wall(self):
        t = m.parse_exif_clock('2026:01:15 08:47:06')
        self.assertEqual(t.astimezone(datetime.timezone.utc).isoformat(), '2026-01-15T16:47:06+00:00')

    def test_fraction_of_the_second(self):
        t = m.parse_exif_clock('2020:01:15 10:00:00', '-08:00')
        self.assertEqual([m.with_fraction(t, s).microsecond for s in ('25', '04', '250', '1234567', ' 5\x00', 7)], [250000, 40000, 250000, 123456, 500000, 700000])
        for none in (None, '', ' ', 'x', '-1'): self.assertEqual(m.with_fraction(t, none), t)

    def test_zone_is_an_offset(self):
        for good in ('-07:00', '+05:30'): self.assertTrue(m.ZONE_RE.match(good))
        for bad in ('', 'Z', '-7:00', 'PST', '-07:00:00'): self.assertFalse(m.ZONE_RE.match(bad))

    def test_the_first_bytes_of_a_file_state_time_zone_and_fraction(self):
        try: from PIL import Image
        except ImportError: self.skipTest('Pillow is not installed')
        from io import BytesIO
        ex = Image.Exif(); ex[271] = 'Maker'; ex[0x8769] = {36867: '2020:01:15 10:00:00', 36881: '-08:00', 37521: '25'}
        b = BytesIO(); Image.effect_noise((400, 400), 90).save(b, 'JPEG', exif=ex); head = b.getvalue()[:2000]
        self.assertGreater(len(b.getvalue()), 4000)
        t, src, keys = m.read_clock(head, fraction=True)
        self.assertEqual((t.astimezone(datetime.timezone.utc).isoformat(), src), ('2020-01-15T18:00:00.250000+00:00', 'file_exif'))
        self.assertEqual(keys, {'DateTimeOriginal': '2020:01:15 10:00:00', 'OffsetTimeOriginal': '-08:00', 'SubSecTimeOriginal': '25', 'Make': 'Maker'})
        t, src, keys = m.read_clock(head) # the other two modes keep the whole second and write no new key
        self.assertEqual(t.microsecond, 0); self.assertNotIn('SubSecTimeOriginal', keys)

if __name__ == '__main__':
    unittest.main()
