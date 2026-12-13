"""Run with python3 -m unittest scripts/market/test_bat_archive_append.py.

Use the actual shell wrapper. All data, external commands and model calls are local fixtures.
"""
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
echo "${{1##*/}}" >> "$LOG"
""")
        interpreter.chmod(0o755)
        for command in ["node", "duckdb", "deno"]:
            exe = home / command
            exe.write_text("""#!/bin/bash
echo "${0##*/}" >> "$LOG"
if [[ "${0##*/}" == "node" && "$SUSPEND" == 1 ]]; then exec sleep 15; fi
if [[ "${0##*/}" == "duckdb" ]]; then
    # Match the CLI's read of the complete query before returning a status.
    if [[ "$*" != *" -c "* ]]; then cat >/dev/null; fi
    if [[ "$FAIL_SQL" == 1 ]]; then exit 12; fi
fi
""")
            exe.chmod(0o755)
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
        self.assertEqual(self.calls.read_text().splitlines()[-2:], ["live-finish.py", "live-finish-33.py"])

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
        self.assertEqual(self.calls.read_text(), "node\nduckdb\n")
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
        import json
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
