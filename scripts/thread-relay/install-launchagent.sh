#!/bin/bash
# Installs launchd ag.nuke.thread-evidence-relay (every 5 minutes). The operator id is the Nuke user whose Mac this is;
# it lives in the local plist only. Usage: scripts/thread-relay/install-launchagent.sh <operator-user-uuid>
set -euo pipefail
OP="${1:?operator user uuid}"
[[ "$OP" =~ ^[0-9a-f-]{36}$ ]] || { echo "not a uuid" >&2; exit 2; }
LABEL=ag.nuke.thread-evidence-relay
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGDIR="$HOME/nuke-logs/thread-relay"
ENTRY="$HOME/.nuke-thread-relay/launchd-entry.mjs"
mkdir -p "$LOGDIR" "$HOME/.nuke-thread-relay"
# The entry is copied out of the checkout so a checkout refresh never leaves launchd without its program.
cp "$(cd "$(dirname "$0")" && pwd)/launchd-entry.mjs" "$ENTRY"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/opt/homebrew/bin/node</string><string>$ENTRY</string></array>
  <key>EnvironmentVariables</key><dict>
    <key>THREAD_RELAY_OPERATOR_USER_ID</key><string>$OP</string>
    <key>THREAD_RELAY_TZ</key><string>America/Los_Angeles</string>
  </dict>
  <key>StartInterval</key><integer>300</integer>
  <key>RunAtLoad</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOGDIR/relay.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/relay.log</string>
</dict></plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL; the node binary it runs ($(readlink -f /opt/homebrew/bin/node)) needs Full Disk Access"
