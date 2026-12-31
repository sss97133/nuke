#!/bin/bash
# usage: scripts/ci/merge-when-green.sh <pr-number>
# Merge your own PR once its CI has really run green. `gh pr checks --watch` returns at once when Actions has not
# registered any check yet (2026-12-02: #4285 and #4273 read as green with only Vercel present), so this waits for
# GitHub Actions check runs to exist on the head commit, waits until none is pending and no new one has appeared for
# 2 minutes, judges each check by its newest run (a cancelled newest run is red: the iOS job cancels at its time
# limit), refuses on any failure, and merges with --match-head-commit (a newer push aborts the merge). Gives up
# after 3 h. Waits, without merging, while the train is paused (~/nuke-logs/merge-train/HALT, written when production
# stops answering or a deploy goes red) or the PR carries the `hold` label; the PR that fixes a red deploy goes through
# with MERGE_THROUGH_HALT=1. 2026-12-24: neither was read here, so a green migration PR would have deployed into an outage.
# Exit 0 merged, 1 red, 2 gave up or the head moved.
set -uo pipefail
n=${1:?usage: merge-when-green.sh <pr-number>}
sha=$(gh pr view "$n" --json headRefOid --jq .headRefOid) || exit 2
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || exit 2

# Bash 3 writes here-strings to disk. When that disk filled, both "red?"
# and "pending?" failed and the empty results passed the old gate. Only a
# complete, explicitly green snapshot may start or finish the settle window.
check_snapshot() {
  gh api "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" --paginate |
    jq -ser --arg sha "$sha" '
      [.[].check_runs[]] as $runs
      | if length == 0 or any(.[]; .total_count != ($runs | length))
           or ($runs | unique_by(.id) | length) != ($runs | length)
           or any($runs[]; .head_sha != $sha or (.app.slug | length) == 0 or (.name | length) == 0 or (.id | type) != "number")
        then error("incomplete check runs") else $runs end
      | map(select(.app.slug == "github-actions"))
      | if length == 0 or any(.[]; .status != "completed") then "pending"
        else group_by(.name) | map(max_by([.started_at // "", .id]))
          | map(select(.conclusion != "success" and .conclusion != "neutral" and .conclusion != "skipped")) as $bad
          | if ($bad | length) > 0 then "red " + ($bad | map("\(.name) \(.conclusion)") | join(", "))
            else "green \(length) \(map(.id) | join(","))" end
        end'
}

HALT=${MERGE_TRAIN_HALT:-${HOME:-}/nuke-logs/merge-train/HALT}
deadline=$(( $(date +%s) + 3 * 3600 )); stable_since=0; last=""; told=""
while [ "$(date +%s)" -lt "$deadline" ]; do
  sleep 30
  head=$(gh pr view "$n" --json headRefOid --jq .headRefOid 2>/dev/null) || { last=""; continue; }
  [ -n "$head" ] || { last=""; continue; }
  [ "$head" = "$sha" ] || { echo "#$n: head moved to ${head:0:9}; not merging"; exit 2; }
  sig=$(check_snapshot) || { last=""; continue; }
  case "$sig" in
    "red "*) echo "#$n $sig"; exit 1 ;;
    pending) last=""; continue ;;
    *) [[ "$sig" =~ ^green\ [1-9][0-9]*\ [0-9,]+$ ]] || exit 2 ;;
  esac
  if [ "$sig" != "$last" ]; then last=$sig; stable_since=$(date +%s); continue; fi
  [ $(( $(date +%s) - stable_since )) -ge 120 ] || continue
  labels=$(gh pr view "$n" --json labels --jq '"labels:" + ([.labels[].name] | join(","))' 2>/dev/null) || continue
  [[ "$labels" == labels:* ]] || continue
  why=""
  [[ ",${labels#labels:}," == *,hold,* ]] && why="the hold label is on"
  [ -e "$HALT" ] && [ "${MERGE_THROUGH_HALT:-}" != 1 ] && why="merges are paused by $HALT"
  if [ -n "$why" ]; then
    [ "$why" = "$told" ] || echo "#$n: green, waiting: $why"
    told=$why; continue
  fi
  count=${sig#green }
  echo "#$n: ${count%% *} Actions checks green on ${sha:0:9}"
  # A version unique when CI ran can be taken by a PR merged since (#4501/#4504, 2026-12-04): check against main now.
  git fetch -q origin main || exit 2
  files=$(gh api "repos/{owner}/{repo}/pulls/$n/files" --paginate | jq -ser '
    [ .[][] ]
    | if length == 0 or any(.[]; (.filename | length) == 0 or (.status | length) == 0)
      then error("missing PR files") else . end
    | map(select(.status=="added" or .status=="renamed") | .filename | select(test("^supabase/migrations/.*[.]sql$")))
    | join("\n")') || exit 2
  if [ -n "$files" ]; then
    tree=$(git ls-tree --name-only origin/main supabase/migrations/) || exit 2
    [ -n "$tree" ] || exit 2
    tree=$'\n'"$tree"$'\n'
    printf '%s\n' "$files" | while IFS= read -r f; do
      [[ "$tree" == *$'\n'"$f"$'\n'* ]] && continue
      v=${f##*/}; v=${v%%_*}
      if [[ "$tree" == *$'\n'"supabase/migrations/${v}_"* ]]; then
        echo "#$n: main already has a migration with the version of: $f; rename it and push"
        exit 1
      fi
    done || exit 1
  fi
  [ "${DRY:-}" = 1 ] && exit 0
  gh pr merge "$n" --squash --match-head-commit "$sha" && exit 0 || exit 2
done
echo "#$n: gave up after 3 h"; exit 2
