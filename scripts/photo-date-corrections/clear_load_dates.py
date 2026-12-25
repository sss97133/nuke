#!/usr/bin/env python3
"""Clear taken_at on Facebook Marketplace photos where it holds the day we loaded the listing, not the photo's day.

  clear_load_dates.py                                   dry run: counts per day, writes nothing
  clear_load_dates.py --day 2026-12-10                  dry run of one day
  clear_load_dates.py --day 2026-12-10 --write          ONE batch (400 photos at most), checked before and after
  clear_load_dates.py --from 2026-12-06 --write --max-batches 50
  clear_load_dates.py --day 2026-12-10 --undo [--write] put the old values back (a dry run without --write)

Rule A, the default: the photo's date is the day it was imported. Rule B (--rule B or --rule both): 1 to 3 days before
the import, and Nuke captured that car's listing on that same UTC day, no later than the photo was loaded. A rule B photo
without such a capture is left alone; the dry run counts it as b_no_capture.
"""
import argparse
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
GAUGES = os.path.expanduser("~/nuke-logs/db-uptime")
RUNS = os.path.expanduser("~/nuke-logs/photo-date-corrections")
FIRST_DAY = dt.date(2026, 10, 18)
WRITER = "public.correct_image_provenance(uuid[],text,text,jsonb,text,text,text,text)"
WRITER_MD5 = "7e5996fceb104fcd44950faf6f3d8476"
LEFT = "b_no_capture"  # counted, never written
BY = "photo-load-date-correction-v1"
BY_UNDO = "photo-load-date-correction-v1-undo"
SOURCE = {
    "type": "import_rule",
    "ref": "extract-facebook-marketplace sent its seen-on day as listed_date (#2124); backfill-images stored it as taken_at",
    "reason": "the date is the day the listing was loaded or last seen; the listing gave no date for the photo",
}
UNDO_SOURCE = {"type": "undo", "ref": BY, "reason": "restores the value recorded by the correction"}

# The rule, on vi (vehicle_images) joined to v (vehicles). Every condition must hold; NULL fails.
IMPORT_DAY = ("(CASE WHEN vi.exif_data->>'imported_at' ~ '^\\d{4}-\\d{2}-\\d{2}' "
              "THEN left(vi.exif_data->>'imported_at', 10)::date END)")
TAKEN_DAY = "(vi.taken_at AT TIME ZONE 'UTC')::date"
RULE = f"""vi.user_id IS NULL AND vi.source = 'external_import'
     AND (vi.taken_at AT TIME ZONE 'UTC')::time = '00:00'
     AND vi.image_identity_id IS NULL
     AND vi.exif_data->>'import_source' = 'facebook_marketplace'
     AND vi.exif_data->>'original_url' IS NOT NULL
     AND NOT vi.exif_data ?| ARRAY['Make','Model','camera_make','camera_model','DateTimeOriginal','CreateDate',
                                   'dateTaken','lens_model','LensModel','date_source']
     AND {IMPORT_DAY} - {TAKEN_DAY} BETWEEN 0 AND 3
     AND nullif(v.origin_metadata->>'listed_date', '') IS NULL
     AND NOT coalesce(vi.ai_scan_metadata->'provenance_corrections' @> '[{{"field":"taken_at"}}]', false)"""
WHICH = f"CASE WHEN {IMPORT_DAY} = {TAKEN_DAY} THEN 'A' ELSE 'B' END"
# Rule B's proof: a capture of the car's own listing on the photo's day, made before the photo was loaded.
CAPTURED = f"""EXISTS (SELECT 1 FROM public.marketplace_listings ml
       CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(ml.raw_scrape_data->'browser_captures') = 'array'
                                               THEN ml.raw_scrape_data->'browser_captures' ELSE '[]' END) x(c)
       CROSS JOIN LATERAL (SELECT CASE WHEN pg_input_is_valid(x.c->>'observed_at', 'timestamptz')
                                       THEN (x.c->>'observed_at')::timestamptz END) o(at)
      WHERE ml.vehicle_id = vi.vehicle_id AND (o.at AT TIME ZONE 'UTC')::date = {TAKEN_DAY} AND o.at <= vi.created_at)"""

# The undo: still empty, and the newest taken_at correction is ours.
LAST = """(SELECT e.c FROM jsonb_array_elements(vi.ai_scan_metadata->'provenance_corrections') WITH ORDINALITY e(c, n)
             WHERE e.c->>'field' = 'taken_at' ORDER BY e.n DESC LIMIT 1)"""
UNDO_RULE = f"""vi.user_id IS NULL AND vi.source = 'external_import' AND vi.taken_at IS NULL
     AND vi.image_identity_id IS NULL
     AND vi.ai_scan_metadata->'provenance_corrections' @> '[{{"asserted_by":"{BY}"}}]'
     AND {LAST}->>'asserted_by' = '{BY}' AND {LAST}->>'original' IS NOT NULL"""


def matching(counts):
    """How many of the counted photos a write would take."""
    return sum(n for k, n in counts.items() if k != LEFT)


def lit(value):
    return "'" + value.replace("'", "''") + "'"


def window(start, end):
    return f"vi.created_at >= '{start:%Y-%m-%d %H:%M}+00' AND vi.created_at < '{end:%Y-%m-%d %H:%M}+00'"


def only(rule, undo=False):
    """The --rule filter; rule B also needs its capture. The undo reads the rule the correction recorded on the photo."""
    if undo:
        return "" if rule == "both" else f"\n     AND {LAST}->'source'->>'rule' = '{rule}'"
    return {"A": f"\n     AND {WHICH} = 'A'", "B": f"\n     AND {WHICH} = 'B' AND {CAPTURED}",
            "both": f"\n     AND ({WHICH} = 'A' OR {CAPTURED})"}[rule]


def count_sql(start, end, undo=False, rule="A"):
    if undo:
        return (f"SELECT count(*) AS undo FROM public.vehicle_images vi\n   WHERE {window(start, end)}\n"
                f"     AND {UNDO_RULE}{only(rule, undo)}")
    kinds = {"A": ["a"], "B": ["b", LEFT], "both": ["a", "b", LEFT]}[rule]
    shown = ", ".join(f"count(*) FILTER (WHERE q.kind = '{k}') AS {k}" for k in kinds)
    kind = "'a'" if rule == "A" else f"CASE WHEN {WHICH} = 'A' THEN 'a' WHEN {CAPTURED} THEN 'b' ELSE '{LEFT}' END"
    of_rule = "" if rule == "both" else f"\n     AND {WHICH} = '{rule}'"
    return (f"SELECT {shown} FROM (\n"
            f"  SELECT {kind} AS kind FROM public.vehicle_images vi JOIN public.vehicles v ON v.id = vi.vehicle_id\n"
            f"   WHERE {window(start, end)}\n     AND {RULE}{of_rule}) q")


def write_sql(start, end, batch, undo=False, rule="A"):
    """One statement: lock and judge the rows, then hand those ids to the writer, one call per rule or old value."""
    if undo:
        pick = (f"SELECT vi.id, 'undo'::text AS rule, {LAST}->>'original' AS original\n"
                f"    FROM public.vehicle_images vi\n   WHERE {window(start, end)}\n     AND {UNDO_RULE}{only(rule, undo)}")
        value, source, by = "r.original", UNDO_SOURCE, BY_UNDO
    else:
        pick = (f"SELECT vi.id, {WHICH} AS rule, vi.taken_at::text AS original\n"
                f"    FROM public.vehicle_images vi JOIN public.vehicles v ON v.id = vi.vehicle_id\n"
                f"   WHERE {window(start, end)}\n     AND {RULE}{only(rule)}")
        value, source, by = "NULL", SOURCE, BY
    group = "r.rule, r.original" if undo else "r.rule"
    return f"""SET LOCAL lock_timeout = '2s';
WITH r AS MATERIALIZED (
  {pick}
   LIMIT {int(batch)} FOR UPDATE OF vi SKIP LOCKED
), w AS MATERIALIZED (
  SELECT public.correct_image_provenance(array_agg(r.id), 'taken_at', {value},
           {lit(json.dumps(source))}::jsonb || jsonb_build_object('rule', r.rule), '{by}') AS done
    FROM r GROUP BY {group}
)
SELECT (SELECT coalesce(sum((done->>'images_corrected')::int), 0) FROM w) AS corrected,
       (SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]') FROM r) AS photos,
       (extract(epoch FROM clock_timestamp() - statement_timestamp()) * 1000)::int AS ms"""


def check_sql(photos, undo=False):
    """How many of these photos now read as they should: value set, old value and our name in the newest correction."""
    by = BY_UNDO if undo else BY
    good = "vi.taken_at = p.original::timestamptz" if undo else f"vi.taken_at IS NULL AND {LAST}->>'original' = p.original"
    return (f"SELECT count(*) FILTER (WHERE {good} AND {LAST}->>'asserted_by' = '{by}') AS good, count(*) AS n\n"
            f"  FROM jsonb_to_recordset({lit(json.dumps(photos))}::jsonb) AS p(id uuid, original text)\n"
            f"  JOIN public.vehicle_images vi ON vi.id = p.id")


def stop(why, code=1):
    print(f"STOPPED: {why}", flush=True)
    sys.exit(code)


def host_ok(min_mb):
    try:
        with open(os.path.join(GAUGES, "host-gauges.log")) as f:
            g = json.loads(f.readlines()[-1])
        at = dt.datetime.strptime(g["at"][:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=dt.timezone.utc)
        age = (dt.datetime.now(dt.timezone.utc) - at).total_seconds()
        avail = g["avail"]
    except (OSError, ValueError, KeyError, IndexError) as e:
        stop(f"no readable host gauge ({type(e).__name__})", 75)
    if avail is None or avail < min_mb or age > 90 or g.get("http") != 200:
        stop(f"host gauge says no: {avail} MB free, http {g.get('http')}, {age:.0f} s old", 75)


def query(sql, min_mb):
    """One call through heavy-q.sh, which holds the machine-wide lock on long statements. Rows, or stop."""
    host_ok(min_mb)
    env = dict(os.environ, Q=os.path.join(REPO, "scripts/data/q.sh"))
    p = subprocess.run([os.path.join(GAUGES, "heavy-q.sh"), sql], cwd=REPO, env=env, capture_output=True, text=True)
    if p.returncode == 75:
        stop("heavy-q.sh refused (memory, or another long statement is running)", 75)
    try:
        rows = json.loads(p.stdout)
    except ValueError:
        rows = None
    if p.returncode or not isinstance(rows, list):
        stop(f"the statement failed or gave no answer. A batch lands whole or not at all; run again without --write to count what is left. After a timeout, use a smaller --window-hours. {(p.stdout or p.stderr)[:300]}")
    return rows


def windows(day, hours):
    t = dt.datetime.combine(day, dt.time())
    end = t + dt.timedelta(days=1)
    while t < end:
        yield t, min(t + dt.timedelta(hours=hours), end)
        t += dt.timedelta(hours=hours)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--day", type=dt.date.fromisoformat, help="one load day (created_at, UTC)")
    ap.add_argument("--from", dest="first", type=dt.date.fromisoformat, default=FIRST_DAY)
    ap.add_argument("--to", dest="last", type=dt.date.fromisoformat, default=None, help="last day, included")
    ap.add_argument("--write", action="store_true", help="without it nothing is written")
    ap.add_argument("--undo", action="store_true")
    ap.add_argument("--rule", choices=["A", "B", "both"], default="A", help="which photos; also filters --undo")
    ap.add_argument("--max-batches", type=int, default=1)
    ap.add_argument("--batch", type=int, default=400)
    ap.add_argument("--window-hours", type=int, default=6, help="how much of a day one statement reads")
    ap.add_argument("--slow-ms", type=int, default=8000, help="stop after a batch slower than this")
    ap.add_argument("--min-mb", type=int, default=2500, help="host memory floor; cannot be set under 2500")
    ap.add_argument("--pause", type=float, default=2.0, help="seconds between batches")
    ap.add_argument("--print-sql", choices=["count", "write"], help="print the statement for one whole day and exit")
    a = ap.parse_args()
    if not (1 <= a.batch <= 400 and a.max_batches >= 1 and 1 <= a.window_hours <= 24 and a.min_mb >= 2500):
        ap.error("batch is 1 to 400, max-batches at least 1, window-hours 1 to 24, min-mb at least 2500")
    if a.day:
        a.first = a.last = a.day
    a.last = a.last or dt.datetime.now(dt.timezone.utc).date()
    if a.first < FIRST_DAY:
        ap.error(f"the rule holds from {FIRST_DAY}; earlier photos may carry a real listing date")
    if a.print_sql:
        start, end = next(windows(a.first, 24))
        print(count_sql(start, end, a.undo, a.rule) if a.print_sql == "count"
              else write_sql(start, end, a.batch, a.undo, a.rule))
        return

    if a.write:
        md5 = query(f"SELECT md5(prosrc) AS m FROM pg_proc WHERE oid = to_regprocedure('{WRITER}')", a.min_mb)
        if not md5 or md5[0]["m"] != WRITER_MD5:
            stop("correct_image_provenance is not the version this script was written against; read it again first")
        os.makedirs(RUNS, exist_ok=True)

    def count(start, end):
        return query(count_sql(start, end, a.undo, a.rule), a.min_mb)[0]

    batches = total = 0
    day = a.first
    while day <= a.last:
        found = {}
        for start, end in windows(day, a.window_hours):
            before = count(start, end)
            for k, n in before.items():
                found[k] = found.get(k, 0) + n
            left = matching(before)
            while a.write and left:
                if batches >= a.max_batches:
                    stop(f"{batches} batch(es) done, {total} photos; resume with --from {day}", 0)
                res = query(write_sql(start, end, a.batch, a.undo, a.rule), a.min_mb)[0]
                photos, n, ms = res["photos"], res["corrected"], res["ms"]  # ms on the server, without the wait for the lock
                batches, total = batches + 1, total + n
                with open(os.path.join(RUNS, f"{day}{'-undo' if a.undo else ''}.jsonl"), "a") as f:
                    f.write(json.dumps({"at": dt.datetime.now(dt.timezone.utc).isoformat(), "ms": ms, "photos": photos}) + "\n")
                if not photos:
                    stop(f"{day}: {left} photos match but are locked by other work; run again later")
                seen = query(check_sql(photos, a.undo), a.min_mb)[0]
                after = matching(count(start, end))
                print(f"{day} {start:%H}h batch {batches}: {n} written in {ms} ms, {seen['good']} of {len(photos)} "
                      f"check out, matching {left} -> {after}", flush=True)
                if not (n == len(photos) == seen["good"] == seen["n"]):
                    stop("the batch does not check out; look before going on")
                if ms > a.slow_ms:
                    stop(f"slow batch ({ms} ms, limit {a.slow_ms}); resume with --from {day}")
                left = after
                time.sleep(a.pause)
        if not a.write:
            print(day, " ".join(f"{k}={n}" for k, n in found.items()), flush=True)
        day += dt.timedelta(days=1)
    print(f"end: {batches} batches, {total} photos written" if a.write else "end of dry run: nothing written")


if __name__ == "__main__":
    main()
