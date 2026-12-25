#!/bin/bash
# Daily: append the BaT lots that settled since the last run to the local BaT archive, so the model 31 band and the
# model 32 and 33 finish estimates (scripts/market/live-bands.mjs, live-finish.mjs, live-finish-33.py) price from current sales.
#
# BaT is the only site read (bat-keep-fresh runs --no-db). The one production write is the page save: each new lot
# page goes to the database through extract-bat-core's own page writer (load_archive_pages.ts). Run from a
# checkout of origin/main (the lot-page parser imports the production parsers by relative path) against the data
# folder of the shared checkout (gitignored, about 10 GB): NUKE_DATA, default /Users/skylar/nuke/scripts/data.
# Launchd ag.nuke.bat-archive-append runs at 16:10 local. Check its actual clock
# against close times and the hourly :40 / :45 readers when diagnosing coverage.
#
# Measured 2026-10-15 (plan by the finish-estimate backtest): BaT completed 169 lots a day (151 cars) over the 30 days
# to 09-27; a day is about 8 feed pages and ~170 lot pages: ~180 requests, ~8 minutes. --catch-up pulls 70 feed pages
# and every missing lot page (the first run after 09-27: ~3,100 pages, ~85 minutes at 2 workers, 2 s apart).
set -euo pipefail
RUNNER="$(cd "$(dirname "$0")/../.." && pwd)"
DATA="${NUKE_DATA:-/Users/skylar/nuke/scripts/data}"
PAGES=8; [ "${1:-}" = "--catch-up" ] && PAGES=70
# Only the fresh catalog and the last archive's parsed keys are needed to queue
# pages. Leave the 10 GB archive untouched until the fetch has finished.
# bat-lots-local also checks done.txt for work saved after the last rebuild.
queue_urls() (
  cd "$DATA/../.."
  {
    echo "SET TimeZone='UTC'; SET threads=2; CREATE TEMP TABLE pending_sales AS"
    awk '/^-- BEGIN catalog query/ { inside=1; next }
         /^-- END catalog query/ { inside=0; found++; next }
         inside { print }
         END { if (inside || found != 1) exit 1 }' "$RUNNER/scripts/bat-archive.sql"
    echo "SELECT url FROM pending_sales WHERE slug NOT IN (SELECT slug FROM lots) ORDER BY end_ts DESC, url;"
  } | duckdb -bail -readonly -noheader -list scripts/data/bat-archive.duckdb
)
# Offline diagnostic. No fetching, database rebuild, cache or queue file changes.
if [ "${1:-}" = "--queue-only" ]; then queue_urls; exit; fi

# Use the estimator's interpreter under launchd too. Fail before any feed or archive
# changes if this host lacks the cache dependencies.
PY="${NUKE_MARKET_PYTHON:-$HOME/.local/nuke-py/bin/python3}"
if [ -z "${NUKE_MARKET_PYTHON:-}" ] && [ ! -x "$PY" ]; then PY=python3; fi
LOCK="$DATA/.bat-archive-append.lock"
if [ -d "$LOCK" ]; then
  echo "Legacy append lock directory: $LOCK. Check for an active legacy job before moving it." >&2
  exit 1
fi
# flock belongs to the open file description, shared with the shell on fd 9.
# Keep the inode in place. The kernel releases it when the last holder exits,
# even after a crash. Never retire someone else's lock on a timer.
exec 9>>"$LOCK"
"$PY" - <<'PYLOCK'
import fcntl
import sys
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit("Another BaT append holds the archive lock. No update performed.")
PYLOCK
"$PY" -c 'import numpy, pandas'
stamp() { echo "[$(date -u +%FT%TZ)] $*"; }
rebuild() { (cd "$DATA/../.." && duckdb -bail scripts/data/bat-archive.duckdb < "$RUNNER/scripts/bat-archive.sql"); }

stamp "feed: $PAGES pages"
node "$RUNNER/scripts/bat-keep-fresh.mjs" --no-db --require-pages --save-dir "$DATA/bat-catalog" --max-pages "$PAGES" --caught-up 99 --delay-ms 1500 | tail -1
# First run on a new installation still needs a baseline.
if [ ! -s "$DATA/bat-archive.duckdb" ]; then rebuild; fi
queue_urls > "$DATA/bat-lots/queue-append.txt"
stamp "lot pages to fetch: $(wc -l < "$DATA/bat-lots/queue-append.txt" | tr -d ' ')"
deno run -A "$RUNNER/scripts/bat-lots-local.ts" --urls "$DATA/bat-lots/queue-append.txt" --out "$DATA/bat-lots" --workers 2 --delay-ms 2000 | tail -1
# Pages belong in the database, not only on this Mac. The log is the resume point, so a page that fails today is sent
# tomorrow; a failure is logged, not fatal to the price models below.
PAGE_LOG="${BAT_PAGE_LOG:-$HOME/nuke-logs/bat-pages-load/pages.jsonl}"
mkdir -p "$(dirname "$PAGE_LOG")"
(cd "$DATA/../.." && BAT_HTML_DIR="$DATA/bat-lots/html" dotenvx run -q -- deno run -A "$RUNNER/scripts/bat-corrections/load_archive_pages.ts" "$PAGE_LOG" --write --workers 2) 2>&1 | tail -1 \
  || echo "page save to the database failed"
rebuild
stamp "archive last close: $(duckdb -readonly -noheader -list "$DATA/bat-archive.duckdb" -c "SELECT max(end_ts)::date FROM sales")"
"$PY" "$RUNNER/scripts/market/live-finish.py" --build-cache --archive "$DATA/bat-archive.duckdb" \
  --cache "${LIVE_FINISH_CACHE:-$HOME/Library/Caches/nuke-market-live-finish}" | tail -1
# Model 33's archive history (its fitted artifacts stay in ~/Library/Caches/nuke-finish-33); a failure is logged, not fatal.
BAT_ARCHIVE="$DATA/bat-archive.duckdb" "$PY" "$RUNNER/scripts/market/live-finish-33.py" --build-cache 2>&1 | tail -1 \
  || echo "model 33 history rebuild failed"
stamp "done"
