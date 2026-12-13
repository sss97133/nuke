#!/usr/bin/env python3
"""Ingestion scorecard v1 (read-only against photo ingestion).

Replaces the lost /workspace/sortrun/loop/scorecard.py. Definitions: see README.md.
Needs the migration 20261209300000_ingestion_scorecard_v1.sql (RPCs + history table).

Env: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY (or SUPABASE_SERVICE_KEY). Secrets are never printed.
Usage: python3 scripts/ingestion-scorecard/scorecard.py [--user-id UUID] [--library-total 76000] [--dry-run]
Exit code: 0 ok, 1 partial (a window could not be measured), 2 failed. Every run writes one ingestion_scorecard_history
row (including failures, with stderr tail and exit code) unless --dry-run or the DB itself is unreachable.
"""
import argparse, datetime as dt, json, os, sys, traceback, urllib.request, urllib.error

VERSION = "v1"
DEFAULT_USER = "0b9f107a-d124-49de-9ded-94698f63c1c4"
HTTP_TIMEOUT = 15  # seconds per call; each RPC also has an 8 s statement_timeout server-side
SUMS = ["rows", "unique", "unique_original", "unique_camera_exif", "unique_device", "unique_origin_scored", "unique_on_vehicle"]


class Rpc:
    def __init__(self, url, key):
        self.url, self.key = url.rstrip("/"), key

    def call(self, fn, args):
        req = urllib.request.Request(
            f"{self.url}/rest/v1/rpc/{fn}", data=json.dumps(args).encode(), method="POST",
            headers={"apikey": self.key, "Authorization": f"Bearer {self.key}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=HTTP_TIMEOUT) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            body = e.read().decode("utf-8", "replace")[:300]
            raise RpcError(e.code, body)

    def insert(self, table, row):
        req = urllib.request.Request(
            f"{self.url}/rest/v1/{table}", data=json.dumps(row).encode(), method="POST",
            headers={"apikey": self.key, "Authorization": f"Bearer {self.key}", "Content-Type": "application/json", "Prefer": "return=minimal"})
        try:
            urllib.request.urlopen(req, timeout=HTTP_TIMEOUT).read()
        except urllib.error.HTTPError as e:
            raise RpcError(e.code, e.read().decode("utf-8", "replace")[:300])


class RpcError(Exception):
    def __init__(self, code, body):
        super().__init__(f"HTTP {code}: {body}")
        self.code, self.body = code, body

    @property
    def is_timeout(self):
        return self.code in (504, 408) or "statement timeout" in self.body or "57014" in self.body


def iso(d):
    return d.strftime("%Y-%m-%dT%H:%M:%SZ")


def sum_windows(rpc, uid, start, end, step_days=31, min_days=1, stats=None):
    """Sum the window RPC over [start, end); a window that times out is split in half until min_days, then counted as failed."""
    stats = stats if stats is not None else {"windows": 0, "timeouts": 0, "failed": []}
    totals = {k: 0 for k in SUMS}
    cur = start
    while cur < end:
        nxt = min(cur + dt.timedelta(days=step_days), end)
        sub = _one(rpc, uid, cur, nxt, min_days, stats)
        for k in SUMS:
            totals[k] += sub[k]
        cur = nxt
    return totals, stats


def _one(rpc, uid, a, b, min_days, stats):
    stats["windows"] += 1
    try:
        r = rpc.call("ingestion_scorecard_window_v1", {"p_uid": uid, "p_from": iso(a), "p_to": iso(b)})
        return {k: int(r.get(k, 0)) for k in SUMS}
    except RpcError as e:
        if not e.is_timeout:
            raise
        stats["timeouts"] += 1
        span = (b - a)
        if span <= dt.timedelta(days=min_days):
            stats["failed"].append(f"{iso(a)}..{iso(b)}")
            return {k: 0 for k in SUMS}
        mid = a + span / 2
        l, r2 = _one(rpc, uid, a, mid, min_days, stats), _one(rpc, uid, mid, b, min_days, stats)
        return {k: l[k] + r2[k] for k in SUMS}


def pct(n, d):
    return round(100.0 * n / d, 1) if d else None


def build(totals, misc, library_total, now):
    u = totals["unique"]
    last = misc.get("last_auto_filing_at")
    days = None
    if last:
        days = round((now - dt.datetime.fromisoformat(last.replace("Z", "+00:00"))).total_seconds() / 86400, 1)
    return {
        "unique_photos_in_nuke": u,
        "library_total_assumed": library_total,
        "unique_photo_coverage_pct": pct(u, library_total),
        "original_file_pct": pct(totals["unique_original"], u),
        "camera_exif_pct": pct(totals["unique_camera_exif"], u),
        "device_evidence_pct": pct(totals["unique_device"], u),
        "origin_scored_pct": pct(totals["unique_origin_scored"], u),  # proxy: ingest_kind is not null
        "landed_on_vehicle_pct": pct(totals["unique_on_vehicle"], u),
        "days_since_last_auto_filing": days,
        "new_uploads_7d": misc.get("new_7d"),
        "new_uploads_7d_on_vehicle": misc.get("new_7d_on_vehicle"),
        "overwrite_bug_rows_needing_phone": None,  # definition lost with LOOP.md; null rather than guessed
        "phone_library_by_drain_state": misc.get("library_by_drain_state"),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--user-id", default=DEFAULT_USER)
    ap.add_argument("--library-total", type=int, default=76000)
    ap.add_argument("--start", default="2025-09-01")  # first vehicle_images row for the owner is 2025-09-07
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    now = dt.datetime.now(dt.timezone.utc)
    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or os.environ.get("SUPABASE_SERVICE_KEY")
    if not url or not key:
        print("SCORECARD FAILED: SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY not set (exit 2)", file=sys.stderr)
        return 2
    rpc = Rpc(url, key)
    status, measures, stats, err, code = "ok", {}, {"windows": 0, "timeouts": 0, "failed": []}, None, 0
    try:
        start = dt.datetime.fromisoformat(a.start).replace(tzinfo=dt.timezone.utc)
        totals, stats = sum_windows(rpc, a.user_id, start, now + dt.timedelta(days=1))
        misc = rpc.call("ingestion_scorecard_misc_v1", {"p_uid": a.user_id})
        measures = build(totals, misc, a.library_total, now)
        if stats["failed"]:
            status, code = "partial", 1
            err = "windows not measured: " + ", ".join(stats["failed"])
            print("SCORECARD PARTIAL: " + err, file=sys.stderr)
    except Exception as e:  # always logged, never silent
        status, code = "failed", 2
        err = f"{type(e).__name__}: {e}\n{traceback.format_exc()[-800:]}\nexit_code=2"
        print("SCORECARD FAILED: " + err, file=sys.stderr)
    out = {"version": VERSION, "measured_at": iso(now), "status": status, "windows": stats["windows"], "timeouts": stats["timeouts"], "measures": measures}
    print(json.dumps(out, indent=2))
    if not a.dry_run:
        try:
            rpc.insert("ingestion_scorecard_history", {
                "user_id": a.user_id, "version": VERSION, "status": status, "measures": measures,
                "windows": stats["windows"], "timeouts": stats["timeouts"], "error": err, "git_ref": os.environ.get("GITHUB_SHA")})
        except Exception as e:
            print(f"SCORECARD HISTORY WRITE FAILED: {e}", file=sys.stderr)
            code = max(code, 2)
    return code


if __name__ == "__main__":
    sys.exit(main())
