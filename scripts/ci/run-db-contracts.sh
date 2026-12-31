#!/usr/bin/env bash
# Database contracts: every supabase/sql/test_*.sql, each in its own fresh database on a PostgreSQL server.
# Not run here: a file a workflow job names (that job runs it with its own setup) and a file listed in
# scripts/ci/db-contracts-skip.txt. A contract runs as `psql -X -v ON_ERROR_STOP=1 -f <file>` from the repo root in
# a database named dm_refinement_<name>, the prefix the contracts' disposable-database guards accept. Afterwards its
# database and any role it created are dropped, and the server's roles, memberships, databases and role settings
# must be what they were before the first contract, so each contract sees the server a job of its own would.
#
#   scripts/ci/run-db-contracts.sh [test_x.sql ...]  on a fresh local server (PG_BINDIR, default Homebrew PG 17)
#   scripts/ci/run-db-contracts.sh --ci-service      on the CI postgres service (CI=true, PGHOST=localhost)
#   scripts/ci/run-db-contracts.sh --jobs N          N servers side by side, one contract at a time on each
#   scripts/ci/run-db-contracts.sh --changed <ref>   only the contracts that read a file changed since <ref>
#   scripts/ci/run-db-contracts.sh --list            print the contracts and exit
#
# A contract runs in a folder that holds only the files it names, and those they name (scripts/ci/contract-files.mjs). That is what makes
# --changed safe: a file outside that folder cannot change its result. A pull request uses it; main and the daily run take all.
#
# Roles belong to a whole server, so contracts never share one: with --jobs each worker has its own (a second local
# cluster, or in CI a second container of the service's image) and takes the next contract from one list. A failure is a
# failure, as without --jobs, with one exception: a contract whose log shows a statement or lock timeout, and that left its
# server as it found it, runs once more, alone on a new server, and that run is its result; when it passes there, its result
# reads "alone", not "pass". A contract left without a result, because its worker died, counts as failed.
#
# Named files run regardless of the skip rules. Keeps going after a failure, prints a summary table, and exits 1 if
# any contract failed.
set -euo pipefail
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"
skip_list=scripts/ci/db-contracts-skip.txt

usage() { echo "usage: $0 [--ci-service] [--jobs 1-8] [--changed <ref>] [--list] [test_x.sql ...]" >&2; exit 2; }
mode=local; list_only=false; requested=(); jobs=1; changed_since=""; known=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --ci-service) mode=ci ;;
    --jobs) shift; jobs="${1:-}"; [[ "$jobs" =~ ^[1-8]$ ]] || usage ;;
    --changed) shift; changed_since="${1:-}"; [[ -n "$changed_since" ]] || usage ;;
    --list) list_only=true ;;
    test_*.sql | supabase/sql/test_*.sql) requested+=("${1##*/}") ;;
    *) usage ;;
  esac
  shift
done
if [[ "$mode" == ci && ( "${CI:-}" != true || "${PGHOST:-}" != localhost ) ]]; then
  echo '--ci-service needs CI=true and PGHOST=localhost' >&2; exit 2
fi

contracts=(); not_named=0; not_listed=0
if [[ ${#requested[@]} -gt 0 ]]; then
  for f in "${requested[@]}"; do
    [[ -f "supabase/sql/$f" ]] || { echo "no such contract: supabase/sql/$f" >&2; exit 2; }
    case " ${contracts[*]:-} " in *" $f "*) ;; *) contracts+=("$f") ;; esac
  done
else
  named=" $(grep -ohE 'supabase/sql/test_[A-Za-z0-9_]+\.sql' .github/workflows/*.yml | sed 's#.*/##' | tr '\n' ' ' ||
    true)"
  listed=" $(sed 's/#.*//' "$skip_list" | tr -s ' \t' '\n\n' | grep -E '^test_' | tr '\n' ' ' || true)"
  for f in $(cd supabase/sql && printf '%s\n' test_*.sql | LC_ALL=C sort); do
    case "$named" in *" $f "*) not_named=$((not_named + 1)); continue ;; esac
    case "$listed" in *" $f "*) not_listed=$((not_listed + 1)); continue ;; esac
    contracts+=("$f")
  done
fi
if [[ "$list_only" == true ]]; then
  [[ ${#contracts[@]} -eq 0 ]] || printf '%s\n' "${contracts[@]}"
  exit 0
fi
if [[ ${#contracts[@]} -eq 0 ]]; then
  echo '::error::no database contracts found in supabase/sql/test_*.sql' >&2; exit 1
fi
work="$(mktemp -d /tmp/db-contracts.XXXXXX)"
printf '%s\n' "${contracts[@]}" | node scripts/ci/contract-files.mjs "$work/trees" ${changed_since:+--changed "$changed_since"} >"$work/folders"
if [[ -n "$changed_since" ]]; then
  known=${#contracts[@]}; contracts=()
  while IFS=$'\t' read -r f _; do contracts+=("$f"); done <"$work/folders"
  if [[ ${#contracts[@]} -eq 0 ]]; then
    echo "db-contracts: none of the $known contracts reads a file changed since $changed_since"; rm -rf "$work"; exit 0
  fi
fi
[[ "$jobs" -le ${#contracts[@]} ]] || jobs=${#contracts[@]}

# The longest contracts start first, so none is left running alone at the end. This only sets the order; a name here
# that no longer exists does nothing.
if [[ "$jobs" -gt 1 ]]; then
  long=" test_vehicle_sale_read.sql test_harness_contact_end_accounting.sql test_harness_manual_context_references.sql "
  long+="test_sale_price_trust_drain_budget.sql test_listing_work_plan_shown_photos.sql "
  long+="test_child_read_policies_contributors_conflicts.sql "
  ordered=()
  for f in "${contracts[@]}"; do case "$long" in *" $f "*) ordered+=("$f") ;; esac; done
  for f in "${contracts[@]}"; do case "$long" in *" $f "*) ;; *) ordered+=("$f") ;; esac; done
  contracts=("${ordered[@]}")
fi

containers=()
stop_servers() {
  local d
  for d in "$work"/server.*; do
    if [[ -d "$d/data" ]]; then "$pg_bin/pg_ctl" -D "$d/data" -m immediate stop >/dev/null 2>&1 || true; fi
  done
  if [[ ${#containers[@]} -gt 0 ]]; then docker rm --force "${containers[@]}" >/dev/null 2>&1 || true; fi
  rm -rf "$work"
}
trap stop_servers EXIT
if [[ "$mode" == ci ]]; then
  pg_bin="$(dirname "$(command -v psql)")"
  service_port="${PGPORT:-5432}"
else
  pg_bin="${PG_BINDIR:-/opt/homebrew/opt/postgresql@17/bin}"
  if [[ ! -x "$pg_bin/initdb" ]]; then pg_bin="$(pg_config --bindir)"; fi
  export PGUSER=postgres
  unset PGPASSWORD PGDATABASE PGSERVICE
fi
psql=("$pg_bin/psql" -X -v ON_ERROR_STOP=1)
export DB_CONTRACT_PSQL="$pg_bin/psql"
# For a contract that asks whether a file its data names is in the repository: its own folder holds only what it reads.
export DB_CONTRACT_ROOT="$repo_root"
in_actions=false
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then in_actions=true; fi

start_server() {  # start_server <k>: worker k's own server; where it answers goes to $work/server.<k>/address
  local d="$work/server.$1" host port i
  mkdir -p "$d"
  if [[ "$mode" == local ]]; then
    "$pg_bin/initdb" -D "$d/data" -U postgres -A trust -E UTF8 --locale-provider=icu --icu-locale=en-US \
      --locale=en_US.UTF-8 >"$d/initdb.log" 2>&1
    "$pg_bin/pg_ctl" -D "$d/data" -l "$d/server.log" -w -t 60 -o "-c listen_addresses= -c timezone=UTC -k $d -p 5432" \
      start >/dev/null
    echo "$d 5432" >"$d/address"
  elif [[ "$1" -eq 1 ]]; then
    echo "localhost $service_port" >"$d/address"
  else
    # The same image and settings as the workflow's service, and like it one port number inside and outside: contracts
    # that open a second connection from the server use the first, those that open it from psql use the second.
    port=$((service_port + $1 - 1))
    containers+=("$(docker run -d -e POSTGRES_PASSWORD=postgres -e PGPORT="$port" -p "$port:$port" postgres:17)")
    # The image first runs a private server for its setup, which does not listen here: wait for an answer on the port.
    for ((i = 0; i < 60; i++)); do
      if "${psql[@]}" -qAt -h localhost -p "$port" -d postgres -c 'SELECT 1' >/dev/null 2>&1; then break; fi
      sleep 1
    done
    "${psql[@]}" -qAt -h localhost -p "$port" -d postgres -c 'SELECT 1' >/dev/null
    echo "localhost $port" >"$d/address"
  fi
  # No autovacuum. It locks a table while a contract is changing it (a deadlock stopped an unrelated pull request on 2026-12-30) and
  # changes plans halfway through; a database here lives for seconds and needs none.
  # No just-in-time compiling, as in production; the image has it on. A contract's tables carry no statistics, so the planner overrates
  # them and compiles queries over ten rows: 15 contracts took 1,052 s in run 52897595000 and 15 s on a server without it (2026-12-31).
  read -r host port <"$d/address"
  "${psql[@]}" -qAt -h "$host" -p "$port" -d postgres -c 'ALTER SYSTEM SET autovacuum = off' -c 'ALTER SYSTEM SET jit = off' \
    -c 'SELECT pg_reload_conf()' >/dev/null
}
use_server() {  # use_server <k>: later commands in this shell go to worker k's server
  read -r PGHOST PGPORT <"$work/server.$1/address"
  export PGHOST PGPORT
  baseline="$(server_state)"; baseline_roles="$(server_roles)"
}

now() {  # bash 5 has EPOCHREALTIME; macOS's bash 3.2 does not
  if [[ -n "${EPOCHREALTIME:-}" ]]; then echo "${EPOCHREALTIME/,/.}"
  else perl -MTime::HiRes=time -e 'printf "%.6f", time'; fi
}
seconds() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
server_state() {
  "${psql[@]}" -qAt -d postgres <<'SQL'
SELECT format('role %s super=%s inherit=%s createrole=%s createdb=%s login=%s replication=%s bypassrls=%s connlimit=%s',
              rolname, rolsuper, rolinherit, rolcreaterole, rolcreatedb, rolcanlogin, rolreplication, rolbypassrls,
              rolconnlimit) FROM pg_roles
UNION ALL SELECT format('member %s of %s', member::regrole, roleid::regrole) FROM pg_auth_members
UNION ALL SELECT format('database %s', datname) FROM pg_database
UNION ALL SELECT format('setting %s %s %s', setdatabase, setrole, setconfig) FROM pg_db_role_setting
UNION ALL SELECT format('tablespace %s', spcname) FROM pg_tablespace
ORDER BY 1;
SQL
}
server_roles() { "${psql[@]}" -qAt -d postgres -c "SELECT string_agg(rolname, ',') FROM pg_roles"; }
reset_server() {  # drop the contract's database, then every role created since the first contract
  "$pg_bin/dropdb" --if-exists --force "$1" &&
    "${psql[@]}" -q -d postgres -v keep="$baseline_roles" <<'SQL'
SELECT format('DROP ROLE %I', rolname) FROM pg_roles WHERE rolname <> ALL (string_to_array(:'keep', ',')) \gexec
SQL
}

run_contract() {  # run_contract <file>: sets result, took and changed, and writes what to print to $report
  local f="$1" name db log t0 status after folder
  name="${f#test_}"; db="dm_refinement_${name%.sql}"; db="${db:0:63}"; log="$work/${f%.sql}.log"
  report="$log.report"; folder="$(awk -F'\t' -v f="$f" '$1 == f { print $2 }' "$work/folders")"
  t0="$(now)"
  set +e
  { "$pg_bin/createdb" "$db" && (cd "$folder" && "${psql[@]}" -d "$db" -f "supabase/sql/$f"); } >"$log" 2>&1 </dev/null
  status=$?
  set -e
  took="$(seconds "$t0" "$(now)")"
  if reset_server "$db" >"$log.reset" 2>&1; then
    after="$(server_state)"; changed=""
    if [[ "$after" != "$baseline" ]]; then
      changed="  changed:
$(diff <(printf '%s\n' "$baseline") <(printf '%s\n' "$after") | sed -n 's/^< /  was: /p; s/^> /  now: /p' || true)"
    fi
  else
    changed="  reset failed: $(tr '\n' ' ' <"$log.reset")"
  fi
  if [[ "$status" -ne 0 ]]; then result=fail; elif [[ -n "$changed" ]]; then result=leak; else result=pass; fi
  {
    if $in_actions; then echo "::group::$f ($db)"; cat "$log"; echo '::endgroup::'; fi
    case "$result" in
      fail)
        echo "::error file=supabase/sql/$f,title=Database contract failed::$f failed (exit $status) after $took s"
        tail -n 40 "$log"
        if grep -q 'No such file' "$log"; then echo "$f runs in a folder with only the files it names (scripts/ci/contract-files.mjs): write the path out"; fi ;;
      leak)
        echo "::error file=supabase/sql/$f,title=Database contract changed the server::$f passed but changed the server" ;;
    esac
    if [[ -n "$changed" ]]; then printf '%s\n' "$changed"; fi
    if ! $in_actions; then echo "$result $took s $f"; fi
  } >"$report"
  if [[ -n "$changed" ]]; then  # report the change once; the next contract is judged from the server it starts on
    baseline="$(server_state)"; baseline_roles="$(server_roles)"
  fi
}

lock() {  # the shell creates the file itself, only if it is not there. Not mkdir: Ubuntu 26.04's (uutils 0.8) also answers
  # "created" when another worker made the directory a moment before, and two workers then hold one lock (run 52652005008).
  local i
  for ((i = 0; i < 3000; i++)); do if (set -C; : >"$work/lock") 2>/dev/null; then return 0; fi; sleep 0.02; done
  echo '::error title=Database contract worker stopped::waited a minute for a turn'; return 1
}
unlock() { rm -f "$work/lock"; }
timed_out() { grep -qE 'canceling statement due to (statement|lock) timeout' "$work/${1%.sql}.log"; }
record() { cat "$report"; printf '%-6s %7s  %s\n' "$result" "$took" "$1" >>"$work/rows"; }
worker() {
  local f turn
  use_server "$1"
  while :; do
    lock; turn="$(<"$work/turn")"; echo $((turn + 1)) >"$work/turn"
    if [[ "$turn" -ge ${#contracts[@]} ]]; then unlock; return 0; fi
    f="${contracts[$turn]}"
    echo "started $f"  # so a contract that never ends can be found in the log
    unlock
    run_contract "$f"
    lock
    if [[ "$result" == fail && -z "$changed" && "$jobs" -gt 1 ]] && timed_out "$f"; then
      echo "$f" >>"$work/again"
      sed 's/^::error /::warning /' "$report"  # its second run overwrites this report
    else
      record "$f"
    fi
    unlock
  done
}

for ((k = 1; k <= jobs; k++)); do start_server "$k"; done
started="$(now)"
echo 0 >"$work/turn"; : >"$work/rows"; : >"$work/again"
pids=()
for ((k = 1; k <= jobs; k++)); do worker "$k" & pids+=($!); done
stopped=0
for p in "${pids[@]}"; do wait "$p" || stopped=$((stopped + 1)); done
if [[ "$stopped" -gt 0 ]]; then echo "::error title=Database contract worker stopped::$stopped of $jobs workers ended early"; fi
if [[ -s "$work/again" ]]; then
  start_server $((jobs + 1)); use_server $((jobs + 1))
  for f in $(cat "$work/again"); do
    run_contract "$f"
    if [[ "$result" == pass ]]; then
      result=alone
      echo "::warning file=supabase/sql/$f,title=Database contract passed only alone::$f ran out of time beside others and passed alone"
    fi
    record "$f"
  done
fi

rows=(); failed=0; alone=0
for f in "${contracts[@]}"; do
  row="$(awk -v f="$f" '$3 == f' "$work/rows")"
  if [[ -z "$row" ]]; then
    row="$(printf '%-6s %7s  %s' none - "$f")"
    echo "::error file=supabase/sql/$f,title=Database contract has no result::$f was not run to its end"
    cat "$work/${f%.sql}.log.report" 2>/dev/null || tail -n 40 "$work/${f%.sql}.log" 2>/dev/null || true
  fi
  case "$row" in "pass "*) ;; "alone "*) alone=$((alone + 1)) ;; *) failed=$((failed + 1)) ;; esac
  rows+=("$row")
done

headline="db-contracts: $((${#contracts[@]} - failed)) passed, $failed failed in $(seconds "$started" "$(now)") s"
if [[ "$jobs" -gt 1 ]]; then headline="$headline on $jobs servers"; fi
if [[ "$alone" -gt 0 ]]; then headline="$headline; $alone of the passed ran out of time beside others and passed alone"; fi
if [[ -n "$known" ]]; then headline="$headline; the other $((known - ${#contracts[@]})) read none of the files changed since $changed_since"; fi
if [[ ${#requested[@]} -eq 0 ]]; then
  headline="$headline; not run here: $not_named named by a workflow job, $not_listed in $skip_list"
fi
echo; echo "$headline"; printf '%-6s %7s  %s\n' result seconds contract; printf '%s\n' "${rows[@]}"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  { echo "### $headline"; echo; echo '| result | seconds | contract |'; echo '|---|---:|---|'
    printf '%s\n' "${rows[@]}" | awk '{ printf "| %s | %s | `%s` |\n", $1, $2, $3 }'; } >>"$GITHUB_STEP_SUMMARY"
fi
[[ "$failed" -eq 0 && "$stopped" -eq 0 ]]
