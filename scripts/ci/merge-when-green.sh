#!/bin/bash
# usage: scripts/ci/merge-when-green.sh <pr-number>
# Merge your own PR once its CI has really run green. `gh pr checks --watch` returns at once when Actions has not
# registered any check yet (2026-12-02: #4285 and #4273 read as green with only Vercel present), so this waits for
# GitHub Actions check runs to exist on the head commit, waits until none is pending and no new one has appeared for
# 2 minutes, judges each check by its newest run (a cancelled newest run is red: the iOS job cancels at its time
# limit), refuses on any failure, and merges with --match-head-commit (a newer push aborts the merge). Gives up
# after 3 h. Exit 0 merged, 1 red, 2 gave up or the head moved.
set -uo pipefail
n=${1:?usage: merge-when-green.sh <pr-number>}
sha=$(gh pr view "$n" --json headRefOid --jq .headRefOid) || exit 2
deadline=$(( $(date +%s) + 3 * 3600 )); stable_since=0; last=""
while [ "$(date +%s)" -lt "$deadline" ]; do
  sleep 30
  head=$(gh pr view "$n" --json headRefOid --jq .headRefOid 2>/dev/null) || continue   # a network blip is not a push
  [ -z "$head" ] && continue
  [ "$head" = "$sha" ] || { echo "#$n: head moved to ${head:0:9}; not merging"; exit 2; }
  runs=$(gh api "repos/{owner}/{repo}/commits/$sha/check-runs?per_page=100" --paginate \
    --jq '[.check_runs[] | select(.app.slug=="github-actions")] | group_by(.name)[] | max_by(.started_at // "")
      | "\(.name)\t\(.status)\t\(.conclusion)"' 2>/dev/null) || continue
  [ -n "$runs" ] || continue
  bad=$(awk -F'\t' '$2=="completed" && $3!="success" && $3!="skipped" && $3!="neutral"' <<<"$runs")
  [ -n "$bad" ] && { echo "#$n red:"; echo "$bad" | cut -f1,3; exit 1; }
  if awk -F'\t' '$2!="completed"' <<<"$runs" | grep -q .; then stable_since=0; last=""; continue; fi
  sig=$(sort <<<"$runs" | md5)
  if [ "$sig" != "$last" ]; then last=$sig; stable_since=$(date +%s); continue; fi
  [ $(( $(date +%s) - stable_since )) -ge 120 ] || continue
  echo "#$n: $(wc -l <<<"$runs" | tr -d ' ') Actions checks green on ${sha:0:9}"
  # A version unique when CI ran can be taken by a PR merged since (#4501/#4504, 2026-12-04): check against main now.
  git fetch -q origin main 2>/dev/null
  taken=$(gh api "repos/{owner}/{repo}/pulls/$n/files" --paginate --jq '.[] | select(.status=="added" or .status=="renamed")
      | .filename | select(test("^supabase/migrations/.*[.]sql$"))' | while read -r f; do
    git ls-tree --name-only origin/main supabase/migrations/ | grep "^supabase/migrations/${f##*/}" >/dev/null && continue
    v=${f##*/}; v=${v%%_*}
    git ls-tree --name-only origin/main supabase/migrations/ | grep -q "^supabase/migrations/${v}_" && echo "$f"
  done)
  [ -n "$taken" ] && { echo "#$n: main already has a migration with the version of: $taken; rename it and push"; exit 1; }
  [ "${DRY:-}" = 1 ] && exit 0
  gh pr merge "$n" --squash --match-head-commit "$sha" && exit 0 || exit 2
done
echo "#$n: gave up after 3 h"; exit 2
