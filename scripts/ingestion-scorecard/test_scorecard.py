import datetime as dt, unittest
import scorecard as s

class Fake:
    def __init__(self, limit_days): self.limit, self.calls = limit_days, 0
    def call(self, fn, args):
        self.calls += 1
        a = dt.datetime.fromisoformat(args["p_from"].replace("Z", "+00:00")); b = dt.datetime.fromisoformat(args["p_to"].replace("Z", "+00:00"))
        if (b - a).total_seconds() / 86400 > self.limit:
            raise s.RpcError(500, '{"code":"57014","message":"canceling statement due to statement timeout"}')
        h = int((b - a).total_seconds() // 3600)
        return {k: h for k in s.SUMS}

class T(unittest.TestCase):
    def test_split_sums_match(self):
        start = dt.datetime(2026, 1, 1, tzinfo=dt.timezone.utc); end = start + dt.timedelta(days=100)
        t, st = s.sum_windows(Fake(5), "u", start, end)
        self.assertEqual(t["rows"], 2400); self.assertGreater(st["timeouts"], 0); self.assertEqual(st["failed"], [])
    def test_unmeasurable_is_reported(self):
        start = dt.datetime(2026, 1, 1, tzinfo=dt.timezone.utc)
        t, st = s.sum_windows(Fake(0), "u", start, start + dt.timedelta(days=3), min_days=1)
        self.assertTrue(st["failed"])
    def test_build(self):
        m = s.build({k: 10 for k in s.SUMS}, {"last_auto_filing_at": "2026-11-10T17:05:00Z"}, 100, dt.datetime(2026, 12, 9, 17, 5, tzinfo=dt.timezone.utc))
        self.assertEqual(m["days_since_last_auto_filing"], 29.0); self.assertEqual(m["unique_photo_coverage_pct"], 10.0)
        self.assertIsNone(m["overwrite_bug_rows_needing_phone"])
if __name__ == "__main__": unittest.main()
