#!/usr/bin/env bash
# One look at the glass card in Apple's simulator: build the bench, open each page in pages.txt, save its picture.
#   SIM="iPhone 17 Pro" round.sh <output folder>        (boot that simulator first)
#   ROWS=<file> ... round.sh <output folder>            cars' own cards instead: the file is an answer of vehicle_card_layers
# Fails when the bench does not build, a page dies or the touch test fails.
set -uo pipefail
mkdir -p "${1:?an output folder}" && out=$(cd "$1" && pwd) || exit 1
cd "$(dirname "$0")" || exit 1
sim=${SIM:?the name of a booted simulator} app=${RUNNER_TEMP:-/tmp}/glass-bench bad=0
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }    # macOS has no timeout: a simulator that hangs must not hold the run
xcodegen generate -q || exit 1
t=$SECONDS
if ! xcodebuild build -project GlassCardBench.xcodeproj -scheme GlassCardBench -configuration "${CONFIG:-Debug}" \
    -destination "platform=iOS Simulator,name=$sim" -derivedDataPath "$app" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES > "$out/build.log" 2>&1; then
  grep -E "error:|fatal" "$out/build.log" | sort -u | head -40; echo "the bench does not build"; exit 1
fi
echo "built in $((SECONDS - t)) s"
limit 300 xcrun simctl bootstatus "$sim" -b > /dev/null 2>&1
limit 120 xcrun simctl install booted "$app/Build/Products/${CONFIG:-Debug}-iphonesimulator/GlassCardBench.app" || exit 1
pages=pages.txt
if [ -n "${ROWS:-}" ]; then
  pages=$out/pages.txt
  # The Mac's own cut-out, for a simulator that has none.
  if swiftc cut.swift -o "$app/cut" > "$out/cut.log" 2>&1; then limit 120 "$app/cut" "$ROWS" "$out"; else tail -5 "$out/cut.log"; fi
  python3 - "$ROWS" "$out" > "$pages" <<'PY'
import json, sys
for n in range(len(json.load(open(sys.argv[1])))):
    car = f"ROWS={sys.argv[1]} CAR={n} CUT={sys.argv[2]}/car-{n}-cut.png"
    print(f"car-{n}|BENCH=card {car} NUMBERS=1|7|0")
    if n < 3: print(f"car-{n}-spin|BENCH=spin {car}|4|6")
PY
fi
# A page: name|KEY=value KEY=value|seconds before the picture|seconds of film (0 = none)
while IFS='|' read -r name env wait film; do
  case "$name" in ''|\#*) continue;; esac
  pre=(); for kv in $env; do pre+=("SIMCTL_CHILD_$kv"); done
  limit 60 env "${pre[@]}" xcrun simctl launch --terminate-running-process --stdout="$out/$name.txt" --stderr="$out/$name.err.txt" booted ag.nuke.glassbench > /dev/null
  for _ in $(seq 60); do grep -q "BENCH face" "$out/$name.txt" 2>/dev/null && break; sleep 0.5; done    # a busy simulator starts the app late
  sleep "$wait"
  limit 30 xcrun simctl io booted screenshot --type=png "$out/$name.png" > /dev/null 2>&1
  if [ "${film:-0}" != 0 ]; then
    xcrun simctl io booted recordVideo --codec=h264 --force "$out/$name.mp4" > /dev/null 2>&1 & pid=$!
    sleep "$film"; kill -INT $pid; wait $pid 2>/dev/null
  fi
  grep -h "BENCH" "$out/$name.txt" 2>/dev/null | head -40
  if ! grep -q "BENCH face [0-9]" "$out/$name.txt" 2>/dev/null || grep -q "BENCH died" "$out/$name.txt"; then echo "page $name did not draw"; bad=1; fi
done < "$pages"
[ -z "${ROWS:-}" ] || exit $bad
# Touch/ puts a finger on the card; the film shows what it did.
finger() {
  limit "$1" xcodebuild "$2" -project GlassCardBench.xcodeproj -scheme GlassCardBench -configuration "${CONFIG:-Debug}" \
    -destination "platform=iOS Simulator,name=$sim" -derivedDataPath "$app" CODE_SIGNING_ALLOWED=NO >> "$out/touch.log" 2>&1
}
if finger 300 build-for-testing; then
  xcrun simctl io booted recordVideo --codec=h264 --force "$out/touch.mp4" > /dev/null 2>&1 & pid=$!
  finger 300 test-without-building || bad=1
  kill -INT $pid; wait $pid 2>/dev/null
else bad=1; fi
grep -E "error:|BENCH went back|Test Case.*(passed|failed)" "$out/touch.log" | sort -u | head -20
exit $bad
