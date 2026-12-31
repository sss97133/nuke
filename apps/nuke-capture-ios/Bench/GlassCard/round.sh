#!/usr/bin/env bash
# One look at the card in Apple's simulator: build the bench, open each page in pages.txt, save its picture.
#   round.sh <round number> <output folder>
# Round 1 takes the checked-out commit. A later round waits up to WAIT seconds for a newer commit on the same branch, so
# one machine can serve several looks in a row; with none it ends and leaves no picture.
set -uo pipefail
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }    # macOS has no timeout: a simulator that hangs must not hold the run
main() {
  local n=$1 out=$2 here; here=$(cd "$(dirname "$0")" && pwd); cd "$here" || exit 1
  if [ "$n" -gt 1 ]; then
    local old new end; old=$(git rev-parse HEAD); end=$((SECONDS + ${WAIT:-900}))
    while :; do
      git fetch -q --depth 1 origin "$GITHUB_REF_NAME" && new=$(git rev-parse FETCH_HEAD) || new=$old
      [ "$new" != "$old" ] && break
      [ $SECONDS -ge $end ] && { echo "no newer commit in ${WAIT:-900} s"; return 0; }
      sleep 10
    done
    git checkout -q --force --detach "$new"
  fi
  mkdir -p "$out"; git log -1 --format='%H %s' | tee "$out/commit.txt"
  xcodegen generate -q || return 0
  local t=$SECONDS
  if ! xcodebuild build -project GlassCardBench.xcodeproj -scheme GlassCardBench -configuration "${CONFIG:-Debug}" \
      -destination "platform=iOS Simulator,name=$SIM" -derivedDataPath "$RUNNER_TEMP/bench-dd" CODE_SIGNING_ALLOWED=NO > "$out/build.log" 2>&1; then
    grep -E "error:|fatal" "$out/build.log" | sort -u | head -40; echo "BUILD FAILED after $((SECONDS - t)) s"; return 0
  fi
  echo "built in $((SECONDS - t)) s"
  limit 300 xcrun simctl bootstatus "$SIM" -b > /dev/null 2>&1
  limit 120 xcrun simctl install booted "$RUNNER_TEMP/bench-dd/Build/Products/${CONFIG:-Debug}-iphonesimulator/GlassCardBench.app" || return 0
  # pages.txt: name|KEY=value KEY=value|seconds before the picture|seconds of film (0 = none)
  while IFS='|' read -r name env wait film; do
    [ -z "$name" ] && continue; case "$name" in \#*) continue;; esac
    local pre=(); for kv in $env; do pre+=("SIMCTL_CHILD_$kv"); done
    limit 60 env "${pre[@]}" xcrun simctl launch --terminate-running-process --stdout="$out/$name.txt" --stderr="$out/$name.err.txt" booted ag.nuke.glassbench > /dev/null
    for _ in $(seq 60); do grep -q "BENCH face" "$out/$name.txt" 2>/dev/null && break; sleep 0.5; done    # a busy simulator starts the app late
    sleep "$wait"
    limit 30 xcrun simctl io booted screenshot --type=png "$out/$name.png" > /dev/null 2>&1
    if [ "${film:-0}" != 0 ]; then
      xcrun simctl io booted recordVideo --codec=h264 --force "$out/$name.mp4" > /dev/null 2>&1 & local pid=$!
      sleep "$film"; kill -INT $pid; wait $pid 2>/dev/null
    fi
    grep -h "BENCH" "$out/$name.txt" 2>/dev/null | head -40
  done < pages.txt
  ls -la "$out" | awk '{print $5, $9}'; echo "round $n done in $((SECONDS - t)) s"
}
main "$@"; exit 0
