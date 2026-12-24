#!/bin/bash
# WRITES PROD (merge_proposals rows, through record_ebay_relist_reading): one bounded read of eBay relistings for launchd
# (scripts/data/ag.nuke.ebay-relist-read.plist, every 15 minutes). It never merges: pg_cron job fold-ebay-relists folds
# the approved pairs. Default set only; the held-VIN, short-serial and deleted-holder sets are not scheduled.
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
# Asks for up to ten minutes: one look per fire lost every fire of 2026-12-24 (22 of 22) to a busy moment.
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
tally="$(gtimeout -k 60 25m dotenvx run -q -f "$HOME/nuke/.env" -- node "$HERE/fold-ebay-relists.mjs" read --batches "${1:-5}" --size "${2:-20}" --apply 2>"$err" | grep '^{' | tail -1)"
rc=$?
say "exit=$rc ${tally:-no tally}"
if [ "$rc" -ne 0 ]; then
  touch "$HOLD"; say "holding for an hour: $(tail -1 "$err" | cut -c1-160)"; exit 1
fi
rm -f "$HOLD"
