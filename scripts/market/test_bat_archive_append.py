"""Run with python3 -m unittest scripts/market/test_bat_archive_append.py.

Use the actual shell wrapper. All data, external commands and model calls are local fixtures.
"""
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest


SCRIPT = Path(__file__).with_name("bat-archive-append.sh")


class AppendTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        home = Path(tmp.name)
        data = home / "scripts/data"
        (data / "bat-lots").mkdir(parents=True)
        self.lock = data / ".bat-archive-append.lock"
        self.calls = home / "calls"
        self.calls.touch()
        self.env = {
            "HOME": str(home), "PATH": f"{home}:/usr/bin:/bin",
            "NUKE_DATA": str(data), "LOG": str(self.calls),
        }
        interpreter = home / ".local/nuke-py/bin/python3"
        interpreter.parent.mkdir(parents=True)
        interpreter.write_text(f"""#!/bin/bash
if [[ "$1" == "-" ]]; then exec "{sys.executable}" -; fi
if [[ "$1" == "-c" ]]; then exit "${{DEPS:-0}}"; fi
if [[ "${{1##*/}}" == "report-append-run.py" ]]; then echo "exit $2" >> "$LOG.report"; cat >> "$LOG.report"; exit 0; fi
echo "${{1##*/}}" >> "$LOG"
if [[ "${{1##*/}}" == "check-archive-days.py" ]]; then exit "${{SHORT:-0}}"; fi
""")
        interpreter.chmod(0o755)
        for command in ["node", "duckdb", "deno"]:
            exe = home / command
            exe.write_text("""#!/bin/bash
echo "${0##*/}" >> "$LOG"
if [[ "${0##*/}" == "node" ]]; then
    echo "$*" >> "$LOG.feed"
    if [[ "$SUSPEND" == 1 ]]; then exec sleep 15; fi
    exit "${FEED:-0}"
fi
if [[ "${0##*/}" == "duckdb" ]]; then
    # Match the CLI's read of the complete query before returning a status.
    if [[ "$*" != *" -c "* ]]; then cat >/dev/null; fi
    if [[ "$FAIL_SQL" == 1 ]]; then exit 12; fi
    if [[ "$*" == *"max(try_cast(timestamp_end"* ]]; then echo "${NEWEST-1795500000}"; fi
fi
""")
            exe.chmod(0o755)
        run = home / "dotenvx"
        run.write_text('#!/bin/bash\nshift 3\nexec "$@"\n')
        run.chmod(0o755)
        self.command = ["/bin/bash", str(SCRIPT)]

    def invoke(self, **env):
        return subprocess.run(self.command, env={**self.env, **env}, timeout=6,
                              capture_output=True, text=True)

    def test_contention_and_interrupted_run(self):
        first = subprocess.Popen(self.command, env={**self.env, "SUSPEND": "1"},
                                 start_new_session=True, stdout=subprocess.DEVNULL)
        try:
            until = time.monotonic() + 4
            while self.calls.read_text() == "" and time.monotonic() < until:
                time.sleep(0.02)
            self.assertEqual(self.calls.read_text(), "node\n")
            other = self.invoke()
            self.assertNotEqual(other.returncode, 0)
            self.assertIn("holds the archive lock", other.stderr)
            self.assertEqual(self.calls.read_text(), "node\n")
        finally:
            os.killpg(first.pid, signal.SIGKILL)
            first.wait()
        inode = self.lock.stat().st_ino
        retry = self.invoke()
        self.assertEqual(retry.returncode, 0, retry.stderr)
        self.assertEqual(inode, self.lock.stat().st_ino)
        self.assertEqual(self.calls.read_text().splitlines()[-3:], ["live-finish.py", "live-finish-33.py", "check-archive-days.py"])
        self.assertTrue(Path(f"{self.calls}.report").read_text().rstrip().endswith("done"))

    def test_feed_is_read_back_to_the_newest_stored_close(self):
        (Path(self.env["NUKE_DATA"]) / "bat-archive.duckdb").write_text("stored")
        done = self.invoke(NEWEST="1795500000")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("--until 1795413600 --min-pages 8 --max-pages 200", Path(f"{self.calls}.feed").read_text())
        self.assertIn("back to a day before 2026-11-24T06:00:00Z", done.stdout)
        self.assertTrue(done.stdout.rstrip().endswith("done"))

    def test_feed_that_falls_short_fails_before_the_archive_changes(self):
        (Path(self.env["NUKE_DATA"]) / "bat-archive.duckdb").write_text("stored")
        self.calls.write_text("")
        short = self.invoke(FEED="1")
        self.assertEqual(short.returncode, 1)
        self.assertIn("FAILED: the feed did not reach the newest stored close", short.stdout)
        self.assertEqual(self.calls.read_text().splitlines(), ["duckdb", "node"])

    def test_archive_without_a_newest_close_fails(self):
        (Path(self.env["NUKE_DATA"]) / "bat-archive.duckdb").write_text("stored")
        blank = self.invoke(NEWEST="")
        self.assertEqual(blank.returncode, 1)
        self.assertIn("FAILED: the archive has no newest close", blank.stdout)

    def test_a_short_day_fails_the_run_after_the_models_are_built(self):
        short = self.invoke(SHORT="1")
        self.assertEqual(short.returncode, 1)
        self.assertIn("FAILED: days are missing from the archive", short.stdout)
        self.assertNotIn("] done", short.stdout)
        self.assertEqual(self.calls.read_text().splitlines()[-2:], ["live-finish-33.py", "check-archive-days.py"])
        report = Path(f"{self.calls}.report").read_text()
        self.assertTrue(report.startswith("exit 1\n"), report)
        self.assertIn("FAILED: days are missing from the archive", report)

    def test_run_is_reported_and_the_last_good_date_is_kept(self):
        import http.server
        import threading
        rows, posted = [{"reading": {"last_good_at": "2026-11-20T20:20:00Z"}}], []

        class Database(http.server.BaseHTTPRequestHandler):
            def answer(self, code, body):
                self.send_response(code)
                self.end_headers()
                self.wfile.write(json.dumps(body).encode())

            def do_GET(self):
                self.answer(200 if rows is not None else 500, rows)

            def do_POST(self):
                posted.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
                self.answer(200, {})

            def log_message(self, *_):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Database)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        env = {**os.environ, "VITE_SUPABASE_URL": f"http://127.0.0.1:{server.server_port}", "SUPABASE_SERVICE_ROLE_KEY": "k"}
        run = lambda code, text: subprocess.run([sys.executable, str(SCRIPT.with_name("report-append-run.py")), str(code), "61"], input=text,
                                                env=env, capture_output=True, text=True, timeout=20)
        failed = run(1, "feed: ok\nSHORT DAY 2026-11-25: archive 0 of 192\nclosing\n[z] FAILED: days are missing\n")
        self.assertEqual(failed.returncode, 0, failed.stderr)
        self.assertEqual(posted[0], {"p_jobname": "bat-archive-append", "p_elapsed_ms": 61000, "p_reading": {
            "ok": False, "exit": 1, "last_good_at": "2026-11-20T20:20:00Z",
            "message": "SHORT DAY 2026-11-25: archive 0 of 192; [z] FAILED: days are missing"}})
        run(0, "feed: ok\n[z] done\n")
        self.assertEqual((posted[1]["p_reading"]["ok"], posted[1]["p_reading"]["message"]), (True, "[z] done"))
        self.assertGreater(posted[1]["p_reading"]["last_good_at"], "2026-12-30")
        rows = None   # the row before cannot be read: say nothing rather than lose the date
        self.assertEqual(run(1, "x").returncode, 1)
        self.assertEqual(len(posted), 2)

    def test_feed_stops_at_the_moment_or_fails(self):
        home = Path(self.env["HOME"])
        setup = home / "offline.cjs"
        setup.write_text("""Date.prototype.toISOString = () => '2026-11-21T20:10:00.000Z';
global.fetch = () => { throw Object.assign(new Error('offline'), {status: 403}); };
""")
        folder = home / "feed-2026-11-21T20"
        folder.mkdir()
        # Newest first, two to a page. Page 2 holds one close on each side of 600, page 3 only older ones.
        for page, ends in enumerate([(900, 800), (700, 500), (400, 300), (200, 100)], 1):
            (folder / f"p{page}.json").write_text(json.dumps({"items": [{"url": f"lot-{e}", "timestamp_end": e} for e in ends]}))
        for until, least, pages, code in [(600, 1, 4, 0), (600, 4, 4, 0), (600, 1, 2, 1), (900, 1, 4, 0)]:
            job = subprocess.run(["node", "--require", str(setup), str(SCRIPT.parent.parent / "bat-keep-fresh.mjs"), "--no-db",
                                  "--require-pages", "--save-dir", str(home), "--until", str(until), "--min-pages", str(least),
                                  "--max-pages", str(pages), "--caught-up", "999"], capture_output=True, text=True, timeout=8)
            self.assertEqual(job.returncode, code, job.stderr)
            read = job.stdout.count("items, ")
            self.assertEqual(read, {(600, 1, 4): 3, (600, 4, 4): 4, (600, 1, 2): 2, (900, 1, 4): 1}[until, least, pages])
            if code:
                self.assertIn("closes are missing, archive unchanged", job.stderr)

    def test_day_check_against_a_database(self):
        import datetime as dt
        import http.server
        import shutil
        import threading
        if not shutil.which("duckdb"):
            self.skipTest("local archive needs DuckDB")
        today = dt.datetime.now(dt.timezone.utc).date()
        day = [str(today - dt.timedelta(n)) for n in range(4)]
        database = {day[3]: 192, day[2]: 100, day[1]: 9}
        archive = Path(self.env["HOME"]) / "days.duckdb"
        values = ",".join(f"(epoch(TIMESTAMPTZ '{d} 12:00:00+00')::BIGINT)" for d, n in [(day[2], 90), (day[3], 10)] for _ in range(n))
        subprocess.run(["duckdb", str(archive), f"CREATE TABLE sales AS SELECT * FROM (VALUES {values}) v(timestamp_end)"], check=True)

        class Database(http.server.BaseHTTPRequestHandler):
            def do_HEAD(self):
                known = next((n for d, n in database.items() if f"gte.{d}T" in self.path.replace("%3A", ":")), 0)
                self.send_response(200 if database else 500)
                self.send_header("Content-Range", f"*/{known}")
                self.end_headers()

            def log_message(self, *_):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Database)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        env = {**os.environ, "VITE_SUPABASE_URL": f"http://127.0.0.1:{server.server_port}", "VITE_SUPABASE_ANON_KEY": "k"}
        check = lambda **e: subprocess.run([sys.executable, str(SCRIPT.with_name("check-archive-days.py")), str(archive), "--days", "3"],
                                           env={**env, **e}, capture_output=True, text=True, timeout=20)
        short = check()
        self.assertEqual(short.returncode, 1, short.stderr)
        self.assertEqual(short.stdout.splitlines(), [f"SHORT DAY {day[3]}: archive 10 of 192 closes in the database",
                                                     "archive days checked: 3, short 1, closes 100 of 301"])
        database[day[3]] = 11
        self.assertEqual(check().returncode, 0)
        database.clear()
        unread = check()
        self.assertEqual(unread.returncode, 2)
        self.assertIn("NOT CHECKED", unread.stdout)

    def test_missing_dependencies_stop_before_any_feed_work(self):
        self.assertEqual(self.invoke(DEPS="2").returncode, 2)
        self.assertEqual(self.calls.read_text(), "")

    def test_legacy_owner_is_never_evicted(self):
        self.lock.mkdir()
        attempt = self.invoke()
        self.assertNotEqual(attempt.returncode, 0)
        self.assertIn("Legacy append lock directory", attempt.stderr)
        self.assertTrue(self.lock.is_dir())
        self.assertEqual(self.calls.read_text(), "")

    def test_archive_failure_stops_and_releases(self):
        self.assertEqual(self.invoke(FAIL_SQL="1").returncode, 12)
        self.assertEqual(self.calls.read_text(), "node\nduckdb\n")   # no archive file yet: the first run
        self.assertEqual(self.invoke().returncode, 0)

    def test_strict_archive_input_rejects_bad_or_empty_cache_offline(self):
        # Keep network disabled even if the feed's cache naming changes.
        home = Path(self.env["HOME"])
        setup = home / "offline.cjs"
        setup.write_text("""Date.prototype.toISOString = () => '2026-11-21T20:10:00.000Z';
global.fetch = () => { throw Object.assign(new Error('offline'), {status: 403}); };
""")
        path = home / "feed-2026-11-21T20/p1.json"
        path.parent.mkdir()
        script = SCRIPT.parent.parent / "bat-keep-fresh.mjs"
        for data, code in [('{"items": []}', 1), ('{', 1), ('{"items":[{"url":"fixture"}]}', 0)]:
            path.write_text(data)
            job = subprocess.run(["node", "--require", str(setup), str(script), "--no-db",
                                  "--require-pages", "--save-dir", str(home), "--max-pages", "1"],
                                 capture_output=True, text=True, timeout=6)
            self.assertEqual(job.returncode, code, job.stderr)
            if code == 0:
                self.assertIn("page 1: 1 items", job.stdout)

    def test_queue_only_uses_latest_catalog_and_preserves_archive(self):
        import shutil
        if not shutil.which("duckdb"):
            self.skipTest("local archive needs DuckDB")
        data = Path(self.env["NUKE_DATA"])
        db = data / "bat-archive.duckdb"
        subprocess.run(["duckdb", str(db), "-c", "CREATE TABLE lots AS SELECT 'seen' AS slug;"],
                       check=True)
        before = db.read_bytes()
        for seq, (key, slug) in enumerate([("y1", "seen"), ("cat-1", "old"), ("feed-1", "new")]):
            folder = data / "bat-catalog" / key
            folder.mkdir(parents=True)
            item = dict(url=f"https://example.org/listing/{slug}/", id=seq, title=slug, current_bid=42,
                        sold_text="Sold for $42", sold_text_timestamp=seq+1, timestamp_end=seq+1,
                        noreserve=True, premium=False, country_code="US")
            (folder / "p1.json").write_text(json.dumps({"fetched_at": seq, "items": [item]}))
        job = subprocess.run([*self.command, "--queue-only"], env={**os.environ, "NUKE_DATA": str(data)},
                             capture_output=True, text=True, timeout=8)
        self.assertEqual(job.returncode, 0, job.stderr)
        self.assertEqual(job.stdout.splitlines(), ["https://example.org/listing/new/",
                                                   "https://example.org/listing/old/"])
        self.assertEqual(db.read_bytes(), before)
        self.assertFalse(self.lock.exists())
