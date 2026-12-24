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
  esac
fi
psql -XqtA -1 -v ON_ERROR_STOP=1 -c "${1%;*}; select json_agg(q) from (${1##*;}) q;"
STUB
chmod +x "$sandbox"/{sleep,dotenvx,nuke/scripts/data/q.sh}
for i in 903 902 901 902; do
  printf '%s\t00000000-0000-4000-8000-%012d\n' "$((1000+i%2))" "$i"
done > "$DUPW/candidates.tsv"
psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
-- Expand the listing pair with synthetic copies in the disposable database.
-- The last copy on 903 is refused by the real writer. Its preceding copies
-- and audit rows must roll back, even though their own checks passed.
alter table vehicle_images rename to contract_images;
create table vehicle_images as
select ('00000000-0000-4000-8000-'||lpad((v*10+i)::text,12,'0'))::uuid id,
  ('00000000-0000-4000-8000-'||lpad(v::text,12,'0'))::uuid vehicle_id,
  user_id,image_url,file_hash,exif_data,taken_at,created_at,updated_at,
  i=2 is_primary,false is_duplicate,null::uuid duplicate_of,false is_superseded
from contract_images cross join generate_series(1,4) as i cross join (values(901),(903)) f(v)
where id='00000000-0000-4000-8000-000000000001';
alter table vehicle_images add primary key(id);
insert into vehicle_image_byte_mismatches values ('00000000-0000-4000-8000-000000009034');
create table recounts(vehicle_id uuid, remaining bigint);
create function test_recount() returns trigger language plpgsql as $$
begin
  if current_setting('app.skip_image_count_trigger',true) is distinct from '1' then
    insert into recounts select new.vehicle_id,count(*) from vehicle_images
      where vehicle_id=new.vehicle_id and not is_duplicate;
  end if;
  return null;
end $$;
create trigger recount after update of is_duplicate on vehicle_images
  for each row execute function test_recount();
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
[[ $(psql -XAtc "select count(*) from capture_exact_copy_log where actor='$(cat "$DUPW/actor")' and matched_on='image_url' and vehicle_id=kept_vehicle_id and original_id='00000000-0000-4000-8000-000000009012'") = 3 ]]
[[ $(psql -XAtc "select array_agg(remaining) from recounts") = '{1}' ]]
[[ $(psql -XAtc "select count(*) from vehicle_images where vehicle_id='00000000-0000-4000-8000-000000000903' and is_duplicate") = 0 ]]
[[ $(psql -XAtc "select count(*) from capture_exact_copy_log where actor='$(cat "$DUPW/actor")'") = 3 ]]
echo 'exact URL worker: ok'
