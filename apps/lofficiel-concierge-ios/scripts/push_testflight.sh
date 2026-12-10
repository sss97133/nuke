#!/usr/bin/env bash
# push_testflight.sh — archive → export → upload LOfficiel to TestFlight.
#
# ────────────────────────────────────────────────────────────────────────────
# VERIFIED STATE of this machine, 2026-07-14 — READ THIS
# ────────────────────────────────────────────────────────────────────────────
# App ID ag.nuke.lofficiel lives in Apple Developer team JZ28MFU3VB. This machine
# CAN already:
#   ✓ archive the app cleanly, and
#   ✓ export a valid **distribution-signed** TestFlight IPA — signed
#     "Apple Distribution: Skylar Williams (JZ28MFU3VB)" with the store profile
#     "iOS Team Store Provisioning Profile: ag.nuke.lofficiel".
#   A freshly-built IPA is preserved at: ~/lofficiel-testflight-build/LOfficiel.ipa
#   (version 0.1.0, build 1783967877, includes the story-spine drawer).
#
# The ONE remaining blocker is **App Store Connect authentication** — the machine
# has no way to log the upload in:
#   ✗ App Store Connect API key .p8 — the handoff named AuthKey_77637BYL66.p8
#     (key id 77637BYL66) but NO .p8 exists on disk (`find ~ -name '*.p8'` → 0).
#     A .p8 downloads exactly once; if the original is lost, generate a NEW key.
#   ✗ Issuer ID — never recorded here.
#   ✗ No app-specific password / no live Xcode account session (a direct
#     `destination=upload` export failed with "Error Downloading App Information").
#
# TO UNBLOCK — pick ONE:
#  (A) Xcode GUI, no key needed: open LOfficiel-iOS.xcodeproj → Product ▸ Archive
#      → Organizer ▸ Distribute App ▸ App Store Connect ▸ Upload; sign into the
#      JZ28MFU3VB Apple ID when prompted.
#  (B) CLI with an API key (this script): App Store Connect ▸ Users and Access ▸
#      Integrations ▸ App Store Connect API ▸ (+) generate a key ("App Manager")
#      ▸ download AuthKey_<KEYID>.p8, and copy the **Issuer ID** at the top of
#      that page. Then:
#
#        # upload the already-built IPA (fastest):
#        ASC_ISSUER_ID=<ISSUER-UUID> ASC_KEY_ID=<KEYID> \
#        ASC_KEY_PATH=/path/AuthKey_<KEYID>.p8 \
#        IPA_PATH=~/lofficiel-testflight-build/LOfficiel.ipa \
#        bash scripts/push_testflight.sh
#
#        # or rebuild from source then upload (omit IPA_PATH):
#        ASC_ISSUER_ID=<ISSUER-UUID> ASC_KEY_ID=<KEYID> \
#        ASC_KEY_PATH=/path/AuthKey_<KEYID>.p8 bash scripts/push_testflight.sh
#
# (ASC_KEY_ID defaults to 77637BYL66 — the id the handoff recorded. Pass the new
#  id if you had to generate a fresh key.)
# ────────────────────────────────────────────────────────────────────────────
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE"

TEAM_ID="JZ28MFU3VB"
SCHEME="LOfficiel-iOS"
PROJECT="LOfficiel-iOS.xcodeproj"
ARCHIVE="${ARCHIVE:-/tmp/LOfficiel.xcarchive}"   # override per run so parallel pushes never share files
EXPORT_DIR="${EXPORT_DIR:-/tmp/LOfficiel-export}"
EXPORT_OPTS="scripts/ExportOptions.plist"

# Durable creds — survive a crash/new session (the issuer was lost once). Sourced
# only when not already provided on the command line, so an explicit env still wins.
if [ -z "${ASC_ISSUER_ID:-}" ] && [ -f "$HOME/.appstoreconnect/asc.env" ]; then
  source "$HOME/.appstoreconnect/asc.env"
fi

ASC_KEY_ID="${ASC_KEY_ID:-9C4CV43289}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-<PASTE-ISSUER-ID-HERE>}"   # App Store Connect ▸ Users and Access ▸ Integrations
ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"

echo "▸ 0/3  preflight"
if [[ "$ASC_ISSUER_ID" == "<PASTE-ISSUER-ID-HERE>" ]]; then
  echo "  ✗ ASC_ISSUER_ID not set. Copy it from App Store Connect ▸ Users and Access"
  echo "    ▸ Integrations ▸ App Store Connect API (the Issuer ID at the top)."
  exit 2
fi
if [[ -z "$ASC_KEY_PATH" || ! -f "$ASC_KEY_PATH" ]]; then
  echo "  ✗ ASC_KEY_PATH points to no .p8 ('$ASC_KEY_PATH')."
  echo "    Download AuthKey_${ASC_KEY_ID}.p8 from App Store Connect ▸ Integrations,"
  echo "    or generate a fresh key if the original is lost (it downloads once)."
  exit 2
fi
# altool finds the key by id in these dirs — put a copy where it looks.
mkdir -p ~/.appstoreconnect/private_keys
cp -f "$ASC_KEY_PATH" ~/.appstoreconnect/private_keys/ 2>/dev/null || true

IPA_PATH="${IPA_PATH:-}"
if [[ -n "$IPA_PATH" && -f "$IPA_PATH" ]]; then
  echo "▸ skipping build — uploading existing IPA: $IPA_PATH"
  IPA="$IPA_PATH"
else
  # XcodeGen keeps the .pbxproj in sync with project.yml. Regenerate so the build
  # number bump in project.yml is what ships.
  command -v xcodegen >/dev/null && xcodegen generate >/dev/null

  echo "▸ 1/3  archive (Release, automatic signing, team ${TEAM_ID})"
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM_ID" archive

  echo "▸ 2/3  export signed IPA (app-store-connect)"
  rm -rf "$EXPORT_DIR"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" \
    -exportOptionsPlist "$EXPORT_OPTS" -exportPath "$EXPORT_DIR" \
    -allowProvisioningUpdates
  IPA="$(find "$EXPORT_DIR" -name '*.ipa' | head -1)"
  echo "  IPA: $IPA"
fi

echo "▸ 3/3  upload to TestFlight"
xcrun altool --upload-app -f "$IPA" -t ios \
  --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
# altool reads the key from ./private_keys or ~/.appstoreconnect/private_keys or
# ~/.private_keys — copy the .p8 there if altool can't find it by id:
#   mkdir -p ~/.appstoreconnect/private_keys && cp "$ASC_KEY_PATH" ~/.appstoreconnect/private_keys/

echo "✓ uploaded — the build appears in App Store Connect ▸ TestFlight in a few minutes."
