#!/bin/bash
# usage: q.sh "SQL"  — read-only queries via Supabase Management API (recovered from session f889b190)
# Every call names its session so the server-side guard (ops_session_guard_rule, 20261213162300) can bound it:
# 'repo_q' = an active statement over 90 s is cancelled. SET LOCAL, so the name ends with the call and never sticks
# to a reused Management API connection. NUKE_Q_APP=<name> picks another rule row; NUKE_Q_APP= (empty) sends the
# SQL untagged, for the rare statement that cannot run inside a transaction (VACUUM, CREATE INDEX CONCURRENTLY).
# No timeout is set here: the Management API session already runs under the role's 10 s statement_timeout
# (measured 2026-12-13) unless the SQL raises it.
APP="${NUKE_Q_APP-repo_q}"
SQL="$1"
if [ -n "$APP" ]; then
  [[ "$APP" =~ ^[a-z][a-z0-9_]*$ ]] || { echo "q.sh: bad NUKE_Q_APP: $APP" >&2; exit 2; }
  SQL="set local application_name = '$APP'; $1"
fi
cd /Users/skylar/nuke
dotenvx run -q -- bash -c 'jq -n --arg q "$1" "{query:\$q}" | curl -s --max-time 60 -X POST "https://api.supabase.com/v1/projects/qkgaybvrernstplzjaam/database/query" -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H "Content-Type: application/json" -d @-' _ "$SQL"
