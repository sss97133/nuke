#!/bin/bash
# From repo root, PGHOST pointed at a disposable local socket. Use the existing
# writer contract's listing pair and a fake HOME, probe, clock and q.sh.
set -euo pipefail
[[ ${PGHOST:-} = /* ]] || { echo "Set PGHOST to a local socket directory"; exit 1; }
worker=$PWD/scripts/images/flag-exact-url-image-dupes.sh
export PGDATABASE=dm_refinement_retire_duplicate_image_queue_$$
createdb "$PGDATABASE"
sandbox=$(mktemp -d)
trap 'dropdb "$PGDATABASE"; rm -rf "$sandbox"' EXIT
psql -Xq -f supabase/sql/test_retire_duplicate_vehicle_image.sql
export HOME=$sandbox DUPW=$sandbox/state PATH=$sandbox:$PATH
mkdir -p "$DUPW" "$HOME/nuke/scripts/data"
touch "$DUPW/discovered"
printf '#!/bin/bash\necho 0.1\n' > "$sandbox/dotenvx"
printf '#!/bin/bash\nexit 0\n' > "$sandbox/sleep"
cat > "$HOME/nuke/scripts/data/q.sh" <<'STUB'
#!/bin/bash
set -eu
if [[ $1 == *"with ranked"* ]]; then
  case $1 in
    *000000000902*) echo '{"message":"ERROR:  23514: simulated constraint failure"}'; exit ;;
    *000000000903*) echo '[{"flagged":0,"refused":1,"lockw":0}]'; exit ;;
  esac
fi
psql -XqtA -1 -v ON_ERROR_STOP=1 -c "${1%%;*}; select json_agg(q) from (${1#*;}) q;"
STUB
chmod +x "$sandbox"/{sleep,dotenvx,nuke/scripts/data/q.sh}
for i in 903 902 901 902; do
  printf '%s\t00000000-0000-4000-8000-%012d\n' "$((1000+i%2))" "$i"
done > "$DUPW/candidates.tsv"
psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
alter table vehicle_images add is_external boolean default true, add is_sensitive boolean,
  add is_document boolean, add doc_flag boolean, add image_vehicle_match_status text,
  add vision_gate_status text, add ai_scan_metadata jsonb;
create table image_observations(image_id uuid, is_active boolean, agent_version text);
create view vehicles as select vehicle_id id,count(*) image_count from vehicle_images where not is_duplicate group by 1;
SQL
bash "$worker" 5
[[ $(wc -l < "$DUPW/queue.tsv") -eq 3 && $(wc -l < "$DUPW/done.txt") -eq 1 ]]
grep -q '000000000902.*23514' "$DUPW/deferred.tsv"
grep -q '000000000903.*refused' "$DUPW/deferred.tsv"
[[ $(grep -c 'batch failed' "$DUPW/job.log") -eq 4 ]]
bash "$worker" 5
[[ $(wc -l < "$DUPW/done.txt") -eq 1 ]]
[[ $(psql -XAtc "select count(*) from capture_exact_copy_log where actor='$(cat "$DUPW/actor")' and matched_on='image_url' and vehicle_id=kept_vehicle_id") = 1 ]]
echo 'exact URL worker: ok'
