#!/bin/bash
# Works only with an empty disposable cluster. No shared server, TCP database or cloud credentials.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
export PATH="/opt/homebrew/opt/postgresql@17/bin:/usr/local/opt/postgresql@17/bin:$PATH"
pg_ctl --version | grep -q ' 17\.' || { echo 'PostgreSQL 17 tools required'; exit 1; }
scratch=$(mktemp -d /tmp/dm_commerce.XXXXXXXX)
trap 'pg_ctl -D "$scratch/pg" -m fast -w stop >/dev/null 2>&1 || true; if [[ $scratch == /tmp/dm_commerce.???????? ]]; then rm -rf -- "$scratch"; fi' EXIT
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGOPTIONS PGUSER PGPASSFILE PGPASSWORD PGDATA PGSSLMODE PGTARGETSESSIONATTRS
export PGHOST="$scratch" PGDATABASE=dm_commerce PGPORT=54886 PGCONNECT_TIMEOUT=5 TMPDIR="$scratch"
initdb -D "$scratch/pg" --no-locale -E UTF8 -A trust > "$scratch/init"
pg_ctl -D "$scratch/pg" -l "$scratch/pg.log" -o "-h '' -k $scratch -p $PGPORT" -w start >/dev/null
createdb "$PGDATABASE"
for file in [0-9][0-9]_*.sql; do
  psql -X -v ON_ERROR_STOP=1 -q -f "$file" > "$scratch/out"
done
if [[ "${1:-}" == '--sql' ]]; then psql -X -v ON_ERROR_STOP=1 -q -f -; exit 0; fi
export TEST_POSTGREST="${TEST_POSTGREST:-$(command -v postgrest || true)}"
[[ -x "$TEST_POSTGREST" ]] || { echo 'Set TEST_POSTGREST to a local PostgREST executable'; exit 1; }
node --test shopify.test.mjs
python3 -B test_api.py
