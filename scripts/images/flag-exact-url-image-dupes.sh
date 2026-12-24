#!/bin/bash
# WRITES PROD via retire_duplicate_vehicle_image. launchd runs the private run.sh copy.
# Only repeated web URLs on the same vehicle's external listing rows. Keep the primary,
# then earliest row. The writer stores before-images for revert_duplicate_image_run.
# done.txt means eligible rows drained. Inspect deferred.tsv and job.log for exceptions.
# The actor UUID identifies this local worker installation, never a human account.
# Resumable: state lives in $W (cursor, candidates.tsv, done.txt); run it again and it continues.
# Single instance: a lock directory with the pid; a second copy exits. Run it under launchd (ag.nuke.image-url-dupes).
# IO gate: skip while more than 3 client queries wait on IO/DataFileRead (the Mecum walk runs back to back from 03:00Z).
# Load gate before every batch (10-15 night, disk-read-bound): REST probe under 3 s, 0 lock waits, fewer than 25 active sessions, no active client query older than 10 s.
# Count and cover fire on the final retirement per vehicle batch.
# Order: vehicles with the most image rows first.
set -uo pipefail
BATCH=${1:-30}; MIN=${2:-1000}; MINB=5   # BATCH adapts: halves when a batch takes over 5 s or fails, doubles (to 120) under 2 s
W=${DUPW:-$HOME/nuke-logs/image-url-dupes}; mkdir -p "$W"
Q="${HOME}/nuke/scripts/data/q.sh"
LOG=$W/job.log
cd "$HOME/nuke" || exit 1

uuid='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
[[ $BATCH =~ ^[1-9][0-9]{0,2}$ && $MIN =~ ^[0-9]+$ ]] && (( BATCH <= 120 )) || exit 1

# single instance
if ! mkdir "$W/lock" 2>/dev/null; then
  if kill -0 "$(cat "$W/lock/pid" 2>/dev/null)" 2>/dev/null; then echo "already running" >&2; exit 0; fi
  [[ -s "$W/lock/pid" ]] || exit 1
  rm -f "$W/lock/pid" && rmdir "$W/lock" && mkdir "$W/lock" || exit 1
fi
echo $$ > "$W/lock/pid"; trap 'rm -rf "$W/lock"' EXIT

log() { echo "$(date -u +%FT%TZ) $*" >> "$LOG"; }
probe() { dotenvx run -q -- bash -c 'curl -fs -o /dev/null --max-time 15 -w "%{time_total}" "$VITE_SUPABASE_URL/rest/v1/vehicles?select=id&limit=1" -H "apikey: $VITE_SUPABASE_ANON_KEY" -H "Authorization: Bearer $VITE_SUPABASE_ANON_KEY"'; }
slow=0
gate() {
  while :; do
    local t; t=$(probe) || t=99
    [[ $t =~ ^[0-9]+([.][0-9]+)?$ ]] || t=99
    if [ "$(echo "${t:-99} > 3" | bc -l)" = "1" ]; then
      slow=$((slow+1)); log "probe ${t}s slow ($slow); pausing 120s"; [ "$slow" -ge 5 ] && { log "STOP: prod slow"; exit 2; }; sleep 120; continue
    fi
    local g; g=$($Q "set statement_timeout='6s'; select count(*) filter (where wait_event_type='Lock') lockw, count(*) filter (where state='active' and wait_event_type='IO' and wait_event='DataFileRead' and backend_type='client backend' and pid <> pg_backend_pid()) iow, count(*) filter (where state='active' and pid <> pg_backend_pid()) act, coalesce(max(extract(epoch from now()-query_start)) filter (where state='active' and pid <> pg_backend_pid() and backend_type='client backend' and query !~ 'pg_stat_activity'),0)::int longest from pg_stat_activity where datname=current_database()")
    local lw act lg iow; iow=$(echo "$g" | jq -r '.[0].iow // 99' 2>/dev/null); lw=$(echo "$g" | jq -r '.[0].lockw // 99' 2>/dev/null); act=$(echo "$g" | jq -r '.[0].act // 99' 2>/dev/null); lg=$(echo "$g" | jq -r '.[0].longest // 999' 2>/dev/null)
    # Disk-read-bound nights: run only with no lock waits, fewer than 25 active sessions, and no active client query older than 10 s.
    if [ "${lw:-99}" -ge 1 ] || [ "${act:-99}" -ge 25 ] || [ "${lg:-999}" -ge 10 ] || [ "${iow:-99}" -gt 3 ]; then log "gate: lock waits=$lw active=$act longest=${lg}s io_waiters=$iow; pausing 60s"; sleep 60; continue; fi
    return 0
  done
}

# intake first: do nothing before $W/not_before (an ISO time; the Mecum walk ends about 17:00Z on 2026-10-15)
NB=$(cat "$W/not_before" 2>/dev/null || echo 0)
while [ "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \< "$NB" ]; do sleep 300; done

# 1. discovery: walk vehicles by primary key, 4,000 rows a chunk, collecting those with more than MIN image rows
CUR=$(cat "$W/cursor" 2>/dev/null || echo "00000000-0000-0000-0000-000000000000")
[[ $CUR =~ $uuid ]] || exit 1
if [ ! -f "$W/discovered" ]; then
  while :; do
    gate
    r=$($Q "set statement_timeout='6s'; with c as (select id, image_count from vehicles where id > '$CUR'::uuid order by id limit 4000) select (select id::text from c order by id desc limit 1) mx, (select count(*) from c) n, coalesce((select json_agg(json_build_object('id',id,'n',image_count)) from c where image_count > $MIN),'[]'::json) hits")
    mx=$(echo "$r" | jq -r '.[0].mx // empty' 2>/dev/null)
    if [ -z "$mx" ]; then if echo "$r" | jq -e '.[0].n == 0' >/dev/null 2>&1; then touch "$W/discovered"; log "discovery complete"; break; fi; log "discovery chunk failed: $(echo "$r" | head -c 200)"; sleep 90; continue; fi
    echo "$r" | jq -r '.[0].hits[] | "\(.n)\t\(.id)"' >> "$W/candidates.tsv"
    [[ $mx =~ $uuid ]] || exit 1
    CUR=$mx; echo "$CUR" > "$W/cursor"
  done
fi

# 2. Count determines priority, vehicle id determines uniqueness (including replayed pages).
sort -t$'\t' -k1,1nr -k2,2 "$W/candidates.tsv" | awk -F'\t' '!seen[$2]++' > "$W/queue.tsv" || exit 1
touch "$W/done.txt" || exit 1
[[ -s $W/actor ]] || uuidgen > "$W/actor" || exit 1
actor=$(cat "$W/actor")
run=$(uuidgen)
[[ $actor =~ $uuid && $run =~ $uuid ]] || exit 1
total=0
deferred=0
log "start: $(wc -l < "$W/queue.tsv") candidates, batch $BATCH run $run actor $actor"
while IFS=$'\t' read -r n v; do
  [[ $v =~ $uuid && $n =~ ^[0-9]+$ ]] || exit 1
  grep -qx "$v" "$W/done.txt" && continue
  [[ $? == 1 ]] || exit 1
  before=$n
  failures=0
  while :; do
    gate
    s0=$(date +%s)
    # Lock both endpoints and recheck identity. Legacy relative URLs can fail the
    # NOT VALID scheme check on UPDATE. Empty capture placeholders are not keys.
    res=$("$Q" "set local lock_timeout='1s';
      do \$batch\$
      declare
        item record;
        result jsonb;
        retired int := 0;
        refused int := 0;
        prior text := coalesce(current_setting('app.skip_image_count_trigger',true),'');
      begin
        if prior='1' then raise exception 'Image recount unavailable'; end if;
        -- The same deferral as supersede_junk_listing_images, confined to this
        -- transaction and vehicle. Every row still goes through the audit writer.
        -- The final retirement runs the normal count and cover triggers. A
        -- refusal rolls back the entire group, including any earlier audit rows.
        begin
          for item in
            with ranked as (
              select id, image_url, first_value(id) over w keeper
              from public.vehicle_images
              where vehicle_id='$v' and image_url ~ '^https?://[^/[:space:]]'
                and is_external and user_id is null and is_duplicate is not true and is_superseded is not true
                and is_sensitive is not true and is_document is not true and doc_flag is not true
                and coalesce(image_vehicle_match_status,'') not in ('mismatch','unrelated')
                and coalesce(vision_gate_status::text,'approved')='approved'
              window w as (partition by image_url order by (is_primary is true) desc, created_at, id)
            ), batch as materialized (
              select c.id, k.id keeper from ranked r
              join public.vehicle_images c on c.id=r.id
              join public.vehicle_images k on k.id=r.keeper
              where r.id<>r.keeper and c.vehicle_id='$v' and k.vehicle_id=c.vehicle_id
                and c.image_url=r.image_url and k.image_url=c.image_url
                and c.is_primary is not true and c.user_id is null and k.user_id is null
                and (c.file_hash is null or k.file_hash is null or c.file_hash=k.file_hash)
                and not coalesce(c.ai_scan_metadata ? 'byok_deep_analysis',false)
                and not exists (select from public.image_observations io where io.image_id=c.id
                  and io.is_active and io.agent_version='reviewed_image_analysis_v1')
              limit $BATCH for update of c,k
            )
            select id, keeper, lead(id) over (order by id) is null as final_row
            from batch order by id
          loop
            perform set_config('app.skip_image_count_trigger',
              case when item.final_row then prior else '1' end,true);
            result := public.retire_duplicate_vehicle_image(item.id,item.keeper,
              'same vehicle and exact external image URL','$run','$actor');
            if result->>'status' is distinct from 'retired' then
              raise exception 'Duplicate refused' using errcode='NX001';
            end if;
            retired := retired+1;
          end loop;
          if current_setting('app.skip_image_count_trigger',true)='1' then
            raise exception 'Missing final image recount';
          end if;
        exception when sqlstate 'NX001' then
          retired := 0;
          refused := 1;
        end;
        perform set_config('nuke.dupes_retired',retired::text,true);
        perform set_config('nuke.dupes_refused',refused::text,true);
      end
      \$batch\$;
      select current_setting('nuke.dupes_retired')::int flagged,
             current_setting('nuke.dupes_refused')::int refused")
    f=$(printf '%s' "$res" | jq -er '.[0].flagged | numbers' 2>/dev/null)
    if [[ ! $f =~ ^[0-9]+$ ]]; then
      failures=$((failures+1))
      BATCH=$(( BATCH / 2 )); (( BATCH >= 1 )) || BATCH=1
      code=$(printf '%s' "$res" | grep -Eo 'ERROR: +[A-Z0-9]{5}' | head -1)
      log "vehicle $v batch failed ${code:-transport} attempt $failures batch $BATCH"
      if (( failures >= 4 )); then
        printf '%s\t%s\t%s\n' "$run" "$v" "${code:-transport}" >> "$W/deferred.tsv" || exit 1
        deferred=$((deferred+1))
        continue 2
      fi
      sleep 90
      continue
    fi
    failures=0
    el=$(( $(date +%s) - s0 ))
    total=$((total+f)); log "vehicle $v: flagged $f in ${el}s, batch $BATCH (job total $total)"
    if (( f > 0 )); then
      "$Q" "set statement_timeout='6s'; select count(*) lockw from pg_stat_activity where wait_event_type='Lock'" |
        jq -e '.[0].lockw == 0' >/dev/null || { log "STOP: lock check failed or waits present"; exit 2; }
    fi
    if ! printf '%s' "$res" | jq -e '.[0].refused == 0' >/dev/null; then
      printf '%s\t%s\trefused\n' "$run" "$v" >> "$W/deferred.tsv" || exit 1
      deferred=$((deferred+1))
      continue 2
    fi
    if (( el > 5 && BATCH > MINB )); then BATCH=$(( BATCH / 2 )); elif (( el < 2 && BATCH < 120 )); then BATCH=$(( BATCH * 2 )); (( BATCH <= 120 )) || BATCH=120; fi
    [ "$f" = "0" ] && break
    sleep 3
  done
  ic=$("$Q" "set statement_timeout='6s'; select image_count from vehicles where id='$v'" | jq -r '.[0].image_count // empty')
  if [[ ! $ic =~ ^[0-9]+$ ]]; then
    printf '%s\t%s\tcount_unavailable\n' "$run" "$v" >> "$W/deferred.tsv" || exit 1
    deferred=$((deferred+1))
    continue
  fi
  log "vehicle $v done: image_count $before -> $ic"
  echo "$v" >> "$W/done.txt" || exit 1
done < "$W/queue.tsv"
log "complete: $total rows flagged, $deferred vehicles deferred"
