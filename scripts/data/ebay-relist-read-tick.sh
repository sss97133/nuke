#!/bin/bash
# WRITES PROD (merge_proposals rows, through record_ebay_relist_reading): one bounded read of eBay relistings for launchd
# (scripts/data/ag.nuke.ebay-relist-read.plist, every 15 minutes). It never merges: pg_cron job fold-ebay-relists folds
# the approved pairs. Default set only; the held-VIN, short-serial and deleted-holder sets are not scheduled.
# Skips a fire while auctions close, while the database host is short of room, for an hour after a failed run (a failed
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
# only an explicit false opens the window: an error or a timeout skips the fire
"$HERE/q.sh" "select public.auction_close_yield('fold-ebay-relists') y" | grep -q '"y": *false' || { say "skipped: auctions closing, or the check did not answer"; exit 0; }
HOST_OK="$HOME/nuke-logs/host-ok.py"
[ ! -f "$HOST_OK" ] || python3 "$HOST_OK" >/dev/null 2>&1 || { say "skipped: database host short of room"; exit 0; }

cd "$HOME/nuke" || exit 1
err="$(mktemp)"; trap 'rm -f "$err"' EXIT
tally="$(gtimeout -k 60 25m dotenvx run -q -f "$HOME/nuke/.env" -- node "$HERE/fold-ebay-relists.mjs" read --batches "${1:-5}" --size "${2:-20}" --apply 2>"$err" | grep '^{' | tail -1)"
rc=$?
say "exit=$rc ${tally:-no tally}"
if [ "$rc" -ne 0 ]; then
  touch "$HOLD"; say "holding for an hour: $(tail -1 "$err" | cut -c1-160)"; exit 1
fi
rm -f "$HOLD"
