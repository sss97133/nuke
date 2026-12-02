#!/bin/bash
# Installs launchd ag.nuke.album-adjacent (daily 03:40 local). The user id is the Nuke account whose Photos library
# this Mac holds; it lives in the local plist only. Usage: scripts/album-adjacent/install-launchagent.sh <user-uuid>
set -euo pipefail
U="${1:?user uuid}"
[[ "$U" =~ ^[0-9a-f-]{36}$ ]] || { echo "not a uuid" >&2; exit 2; }
LABEL=ag.nuke.album-adjacent
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOGDIR="$HOME/nuke-logs/album-adjacent"
ENTRY="$HOME/.nuke-album-adjacent/launchd-entry.mjs"
mkdir -p "$LOGDIR" "$HOME/.nuke-album-adjacent"
cp "$(cd "$(dirname "$0")" && pwd)/launchd-entry.mjs" "$ENTRY"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>/opt/homebrew/bin/node</string><string>$ENTRY</string></array>
  <key>EnvironmentVariables</key><dict><key>ALBUM_ADJACENT_USER_ID</key><string>$U</string></dict>
  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>3</integer><key>Minute</key><integer>40</integer></dict>
  <key>Nice</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOGDIR/scan.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/scan.log</string>
</dict></plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL; the node binary it runs ($(readlink -f /opt/homebrew/bin/node)) needs Full Disk Access"
