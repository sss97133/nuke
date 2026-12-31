"""Does the local BaT archive hold every day's closes? Each UTC day of the last 60 against the database.

  dotenvx run -q -- python3 scripts/market/check-archive-days.py <bat-archive.duckdb> [--days 60]

The last step of bat-archive-append.sh. Read only on both sides: the archive's sales, and a count per day of the settled
BaT closes in auction_events_canonical (one HEAD request a day, no rows). Prints one line per short day and exits 1:
  SHORT DAY 2026-11-25: archive 0 of 192 closes in the database
A day is short under 90% of the database's closes. On the seven whole days read on 2026-12-30 the two agreed within one
lot (56/56, 220/220, 279/279, 226/227, 91/91). Days with under 10 closes are not judged, nor is the running day.
A day the database cannot answer for is an error too, exit 2: an unread check is not a pass.
"""
import datetime as dt
import os
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

SHARE, SMALL = 0.90, 10
SETTLED = "(sold,reserve_not_met,bid_to,no_sale,cancelled)"


def short_days(archive, database):
    """[(day, in archive, in database)] for the days the archive falls short on, oldest first."""
    return [(day, archive.get(day, 0), n) for day, n in sorted(database.items())
            if n >= SMALL and archive.get(day, 0) < SHARE * n]


def archive_days(path, since):
    sql = ("SET TimeZone='UTC'; SELECT to_timestamp(try_cast(timestamp_end AS BIGINT))::DATE, count(*) FROM sales "
           f"WHERE try_cast(timestamp_end AS BIGINT) >= {int(since.timestamp())} GROUP BY 1")
    out = subprocess.run(["duckdb", "-bail", "-readonly", "-noheader", "-csv", path, sql],
                         check=True, capture_output=True, text=True).stdout
    return {day: int(n) for day, n in (line.split(",") for line in out.split())}


def database_days(url, key, first, last):
    days, day = {}, first
    while day <= last:
        query = urllib.parse.urlencode([("select", "id"), ("source", "eq.bat"), ("duplicate_of", "is.null"),
                                        ("outcome", f"in.{SETTLED}"), ("auction_end_date", f"gte.{day}T00:00:00Z"),
                                        ("auction_end_date", f"lt.{day + dt.timedelta(1)}T00:00:00Z")])
        request = urllib.request.Request(f"{url}/rest/v1/auction_events_canonical?{query}", method="HEAD",
                                         headers={"apikey": key, "Authorization": f"Bearer {key}", "Prefer": "count=exact"})
        with urllib.request.urlopen(request, timeout=20) as answer:
            days[str(day)] = int(answer.headers["Content-Range"].rsplit("/", 1)[1])
        day += dt.timedelta(1)
    return days


def main(argv):
    path = argv[0]
    back = int(argv[argv.index("--days") + 1]) if "--days" in argv else 60
    today = dt.datetime.now(dt.timezone.utc).date()
    first, last = today - dt.timedelta(back), today - dt.timedelta(1)
    try:
        database = database_days(os.environ["VITE_SUPABASE_URL"], os.environ["VITE_SUPABASE_ANON_KEY"], first, last)
    except (KeyError, ValueError, TypeError, OSError) as error:   # URLError and timeouts are OSErrors
        print(f"NOT CHECKED: the database did not answer for the days since {first} ({type(error).__name__}: {error})")
        return 2
    if not any(database.values()):
        print(f"NOT CHECKED: the database counts no settled BaT close since {first}")
        return 2
    archive = archive_days(path, dt.datetime.combine(first, dt.time(), dt.timezone.utc))
    short = short_days(archive, database)
    for day, have, want in short:
        print(f"SHORT DAY {day}: archive {have} of {want} closes in the database")
    print(f"archive days checked: {len(database)}, short {len(short)}, "
          f"closes {sum(archive.get(d, 0) for d in database)} of {sum(database.values())}")
    return 1 if short else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
