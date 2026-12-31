#!/bin/bash
# WRITES PROD (merge_proposals rows, through record_ebay_relist_reading and record_held_vin_reading): one bounded read of eBay
# relistings, then of held-VIN pairs, for launchd (scripts/data/ag.nuke.ebay-relist-read.plist, every 15 minutes). It never
# merges: pg_cron jobs fold-ebay-relists and fold-held-vin-pairs fold the approved pairs. The short-serial and deleted-holder
# sets are not scheduled. The held-VIN read walks every filed pair, keeps its place in held-vin-place.txt and starts a new
# lap six hours after one ends; pg_cron job held-vin-walk-watch fails when no lap has ended for 36 hours.
# Skips a fire while auctions close, when the database host stays short of room for ten minutes, for an hour after a failed run (a failed
# read leaves its 20 pairs leased for a day, so a spent subscription must not walk the queue), and while HALT exists.
# Logs the tally only: the runner prints the model's reasoning, which stays out of the log.
#   usage: ebay-relist-read-tick.sh [batches=5] [size=20]
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN
HERE="$(cd "$(dirname "$0")" && pwd)"
LOGDIR="$HOME/nuke-logs/ebay-relist-read"; HOLD="$LOGDIR/hold"; mkdir -p "$LOGDIR" || exit 1
say() { echo "$(date -u +%FT%TZ) $*"; }

[ -e "$LOGDIR/HALT" ] && exit 0
[ -n "$(find "$HOLD" -mmin -60 2>/dev/null)" ] && exit 0
# Asks for up to ten minutes, so one busy moment does not cost the fire.
# HOST_OK_SHARED: this reads 20 pairs at a time, so it does not wait for the one-at-a-time lock of the heavy catch-up jobs.
HOST_OK="$HOME/nuke-logs/host-ok.py"
why=""
for try in $(seq 1 "${RELIST_TRIES:-20}"); do
  [ "$try" -eq 1 ] || sleep 30
  # only an explicit false opens the window: an error or a timeout does not
  answer="$("$HERE/q.sh" "select public.auction_close_yield('fold-ebay-relists') y" 2>&1)"
  if grep -q '"y": *true' <<<"$answer"; then why="auctions closing"; break; fi
  if ! grep -q '"y": *false' <<<"$answer"; then why="no answer from the auction check"; continue; fi
  if [ -f "$HOST_OK" ] && ! room="$(HOST_OK_SHARED=1 python3 "$HOST_OK" 2>&1)"; then why="host busy: $(tail -1 <<<"$room" | cut -c1-120)"; continue; fi
  why=""; break
done
[ -z "$why" ] || { say "skipped: $why"; exit 0; }

cd "$HOME/nuke" || exit 1
err="$(mktemp)"; trap 'rm -f "$err"' EXIT
# read_set <name> <time cap> <reader arguments...>
read_set() {
  local name="$1" cap="$2" tally rc; shift 2
  tally="$(gtimeout -k 60 "$cap" dotenvx run -q -f "$HOME/nuke/.env" -- node "$HERE/fold-ebay-relists.mjs" read "$@" --apply 2>"$err" | grep '^{' | tail -1)"
  rc=$?
  say "$name exit=$rc ${tally:-no tally}"
  [ "$rc" -eq 0 ] && return 0
  touch "$HOLD"; say "holding for an hour: $(tail -1 "$err" | cut -c1-160)"; exit 1
}
read_set relists 25m --batches "${1:-5}" --size "${2:-20}"

PLACE="$LOGDIR/held-vin-place.txt"
if grep -qx done "$PLACE" 2>/dev/null; then
  [ -n "$(find "$PLACE" -mmin +360)" ] || { rm -f "$HOLD"; exit 0; }
  rm -f "$PLACE"
fi
# measured 2026-12-24: 25 pairs in 14 s, so 800 a fire is about 8 minutes and a lap of 32,800 pairs about 10 hours
read_set held-vin 15m --held-vin --batches "${HELD_VIN_BATCHES:-32}" --size 25 --after-file "$PLACE"
rm -f "$HOLD"
