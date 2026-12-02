#!/usr/bin/env bash
# usage: psql-session.sh <statement_timeout> <lock_timeout|-> <db-url> [psql args...]
# Runs psql with the two timeouts SET in the session before the caller's -c/-f/stdin.
# PGOPTIONS "-c statement_timeout=..." is a startup option, and the Supavisor pooler (port 5432,
# session mode) drops startup options, so every file got the postgres role's 10 s default
# (2026-12-02: run 46894404416 cancelled the #4148 index build at exactly 10 s). A SET sent
# on the session holds for the rest of it; a migration that sets its own timeouts still wins.
set -euo pipefail
st="$1"; lt="$2"; url="$3"; shift 3
[[ "$st" =~ ^[0-9]+(ms|s|min)$ ]] || { echo "bad statement_timeout: $st" >&2; exit 2; }
args=(-c "SET statement_timeout = '$st'")
if [ "$lt" != "-" ]; then
  [[ "$lt" =~ ^[0-9]+(ms|s|min)$ ]] || { echo "bad lock_timeout: $lt" >&2; exit 2; }
  args+=(-c "SET lock_timeout = '$lt'")
fi
exec psql "$url" "${args[@]}" "$@"
