-- guardrail-allow(testimony-write): follow_retained_listing_source: lands a derived listing claim again as a keyed successor on the vehicle its source now sits on, and supersedes the old row (is_superseded / superseded_by). No value is changed and nothing is deleted.
-- guardrail-allow(testimony-write): fold_held_vin_pairs: unchanged from 20261223060000; it closes the approved pair's merge_proposals row after merge_into_primary has merged it. Restated here only to change which rows hold a pair.
--
-- A listing claim (vehicle_observations, extraction_method 'retained_listing_property_projection_v1') is read from one source row, named in
-- source_observation_id. merge_into_primary moves the source row to the surviving vehicle, but it must leave the claim on the duplicate: the
-- insert/update guard (validate_retained_listing_property_source) refuses any change to a claim's vehicle_id. The queue row is already 'done',
-- so nothing lands the claim on the survivor and its page lacks the color, engine or mileage its own listing states.
-- Measured 2026-12-22 on a 0.4% sample of done rows: 267 of 7,682 (3.5%) sit on another vehicle than their source, always the merged
-- duplicate; about 58,000-66,000 of 1,887,808 by extrapolation (estimate).
--
-- The rule is symmetric, so an undo needs no code of its own: a current claim belongs on the vehicle its source sits on.
--   merge    source moves D -> P   claim on D is superseded by the same claim on P
--   unmerge  source moves P -> D   claim on P is superseded by the same claim on D
-- Edge:  vehicles.merged_into_vehicle_id changes -> retained_listing_follow_queue (one row per vehicle whose claims may be stranded)
-- Fold:  follow_retained_listing_source(vehicle), drained by retained_listing_follow_tick() every 5 minutes
-- A successor carries no merged_from_vehicle_id: it was written on its own vehicle and never moved. unmerge_vehicle moves every stamped row
-- back, which the guard would refuse. Its history is superseded_by / lineage_chain on the row it replaces.
-- Tables touched: retained_listing_follow_queue (new), a trigger on vehicles, functions, one cron job. fold_held_vin_pairs stops holding a pair
-- for claims this fold carries.

-- Section 5 replaces this body: refuse before any DDL if the live one is not the one it was built on
DO $guard$
DECLARE live text := md5(pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure));
BEGIN
  IF live <> 'e5f9f517c093331b329acfba7bd58d30'
     AND pg_get_functiondef('public.fold_held_vin_pairs(boolean,integer,uuid)'::regprocedure) NOT LIKE '%follow_retained_listing_source%' THEN
    RAISE EXCEPTION 'fold_held_vin_pairs changed since 2026-12-22 (md5 %): rebuild this body on the live one', live;
  END IF;
END
$guard$;

SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- 1. The queue ----------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.retained_listing_follow_queue (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  queued_at timestamptz NOT NULL DEFAULT now(),
  backfill boolean NOT NULL DEFAULT false,
  done_at timestamptz,
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 3),
  moved integer NOT NULL DEFAULT 0,
  refused integer NOT NULL DEFAULT 0,
  held integer NOT NULL DEFAULT 0,
  last_error text
);
CREATE INDEX IF NOT EXISTS retained_listing_follow_due ON public.retained_listing_follow_queue (backfill, queued_at, vehicle_id)
  WHERE done_at IS NULL;
ALTER TABLE public.retained_listing_follow_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.retained_listing_follow_queue FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.retained_listing_follow_queue TO service_role;
COMMENT ON TABLE public.retained_listing_follow_queue IS
  'One row per vehicle whose derived listing claims may sit apart from their source after a merge or an undo. Written by trigger on vehicles.merged_into_vehicle_id; drained by retained_listing_follow_tick(). moved = claims landed again on the source''s vehicle, refused = the claim guard said no, held = the source''s vehicle is not public.';

-- 2. One vehicle ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.follow_retained_listing_source(p_vehicle_id uuid, p_limit integer DEFAULT 200,
  p_deadline timestamptz DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
SET lock_timeout TO '1s'
AS $function$
DECLARE
  k record;
  c public.vehicle_observations%ROWTYPE;
  successor uuid;
  v_moved integer := 0; v_refused integer := 0; v_held integer := 0; v_more boolean := false; v_queue integer := 0; v_why text;
  v_writer text := current_setting('app.writer', true);
BEGIN
  IF p_vehicle_id IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'follow_retained_listing_source: one vehicle, limit 1..500' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer', 'follow_retained_listing_source', true);

  FOR k IN
    SELECT o.id, o.is_superseded AS retired, p.id AS source_id, p.vehicle_id AS target,
           (v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item') AS admits
      FROM public.vehicle_observations o
      JOIN public.vehicle_observations p ON p.id = o.source_observation_id
      JOIN public.vehicles v ON v.id = p.vehicle_id
     WHERE o.vehicle_id = p_vehicle_id AND o.property_id IS NOT NULL
       AND o.extraction_method = 'retained_listing_property_projection_v1'
       AND p.vehicle_id <> o.vehicle_id AND p.is_superseded = false
       -- current, or retired by nothing: merged, undone and merged again, the merge retires the duplicate's claim against
       -- the survivor's own retired copy (same source_identifier). A current claim already on the survivor is reused below
       AND (o.is_superseded = false OR (
             EXISTS (SELECT 1 FROM public.retained_listing_property_work q
                      WHERE q.source_observation_id = p.id AND q.property_id = o.property_id
                        AND q.status = 'done' AND q.observation_id = o.id)
         AND EXISTS (SELECT 1 FROM public.vehicle_observations b
                      WHERE b.id = o.superseded_by AND b.is_superseded AND b.source_observation_id = p.id
                        AND b.property_id = o.property_id AND b.extraction_method = o.extraction_method)))
     ORDER BY o.id
  LOOP
    IF NOT k.admits THEN v_held := v_held + 1; CONTINUE; END IF;
    IF v_moved >= p_limit THEN v_more := true; EXIT; END IF;
    -- a slow vehicle hands the tick back; at least one claim is tried first, so every pass makes progress
    IF p_deadline IS NOT NULL AND v_moved + v_refused > 0 AND clock_timestamp() >= p_deadline THEN v_more := true; EXIT; END IF;
    SELECT * INTO c FROM public.vehicle_observations WHERE id = k.id AND is_superseded = k.retired FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN v_more := true; CONTINUE; END IF;
    BEGIN
      -- the claim may already stand on the source's vehicle (its queue row ran again after the merge)
      SELECT o.id INTO successor FROM public.vehicle_observations o
       WHERE o.vehicle_id = k.target AND o.property_id = c.property_id AND o.is_superseded = false
         AND o.source_observation_id = k.source_id AND o.extraction_method = c.extraction_method LIMIT 1;
      IF NOT FOUND THEN
        successor := gen_random_uuid();
        -- the guard on insert checks the claim against its source again; the hash names the row it replaces, so a claim that goes
        -- D -> P -> D (merge, undo) never meets its own earlier row on unique_observation
        INSERT INTO public.vehicle_observations
        SELECT (jsonb_populate_record(NULL::public.vehicle_observations, to_jsonb(c) || jsonb_build_object(
          'id', successor, 'vehicle_id', k.target, 'ingested_at', now(), 'merged_from_vehicle_id', NULL,
          'content_hash', encode(sha256(convert_to(c.content_hash || ':follows_source_v1:' || c.id::text, 'UTF8')), 'hex'),
          'is_superseded', false, 'superseded_by', NULL, 'superseded_at', NULL, 'lineage_chain', NULL))).*;
      END IF;
      IF public.retained_listing_property_result_matches(k.source_id, c.property_id, successor) IS NOT TRUE THEN
        RAISE EXCEPTION 'successor does not match its source' USING ERRCODE = '23514';
      END IF;
      UPDATE public.vehicle_observations
         SET is_superseded = true, superseded_by = successor, superseded_at = now(),
             lineage_chain = array_append(coalesce(lineage_chain, ARRAY[]::uuid[]), successor)
       WHERE id = c.id;
      UPDATE public.retained_listing_property_work
         SET vehicle_id = k.target, observation_id = successor
       WHERE source_observation_id = k.source_id AND property_id = c.property_id AND status = 'done';
      v_moved := v_moved + 1;
    EXCEPTION WHEN check_violation OR foreign_key_violation OR unique_violation THEN
      v_refused := v_refused + 1;   -- this claim stays where it is; the others go on
      v_why := coalesce(v_why, left(SQLSTATE || ' ' || SQLERRM, 200));
    END;
  END LOOP;

  -- work not finished yet: finish_retained_listing_property admits a result only on the queue row's own vehicle
  UPDATE public.retained_listing_property_work q
     SET vehicle_id = p.vehicle_id
    FROM (SELECT DISTINCT x.other FROM (
            SELECT v.merged_into_vehicle_id AS other FROM public.vehicles v WHERE v.id = p_vehicle_id
            UNION ALL
            SELECT m.duplicate_vehicle_id FROM public.vehicle_merge_proposals m
             WHERE m.primary_vehicle_id = p_vehicle_id AND m.status = 'unmerged') x WHERE x.other IS NOT NULL) t
    JOIN public.vehicle_observations p ON p.vehicle_id = t.other AND p.kind IN ('listing', 'sale_result')
   WHERE q.source_observation_id = p.id AND q.vehicle_id = p_vehicle_id AND q.status <> 'done';
  GET DIAGNOSTICS v_queue = ROW_COUNT;

  PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
  RETURN jsonb_build_object('vehicle_id', p_vehicle_id, 'moved', v_moved, 'refused', v_refused, 'held', v_held,
                            'work_rows', v_queue, 'more', v_more, 'why', v_why);
END
$function$;
COMMENT ON FUNCTION public.follow_retained_listing_source(uuid, integer, timestamptz) IS
  'Lands each current derived listing claim on this vehicle again on the vehicle its source row now sits on (after a merge or an undo), through the claim guard, and supersedes the old row. Service role only.';

-- 3. The edge: every merge path and every undo changes this one column ---------------------------------------------------
CREATE OR REPLACE FUNCTION public.queue_retained_listing_follow()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  INSERT INTO public.retained_listing_follow_queue (vehicle_id)
  SELECT DISTINCT x.id FROM unnest(ARRAY[
    CASE WHEN NEW.merged_into_vehicle_id IS NOT NULL THEN NEW.id END,   -- merged: its claims were left behind on it
    OLD.merged_into_vehicle_id]) AS x(id)                               -- undone or re-pointed: the earlier survivor holds them
   WHERE x.id IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.id)
  ON CONFLICT (vehicle_id) DO UPDATE
    SET queued_at = now(), backfill = false, done_at = NULL, attempts = 0, last_error = NULL;
  RETURN NULL;
END
$function$;

DROP TRIGGER IF EXISTS vehicles_queue_retained_listing_follow ON public.vehicles;
CREATE TRIGGER vehicles_queue_retained_listing_follow
  AFTER UPDATE OF merged_into_vehicle_id ON public.vehicles FOR EACH ROW
  WHEN (OLD.merged_into_vehicle_id IS DISTINCT FROM NEW.merged_into_vehicle_id)
  EXECUTE FUNCTION public.queue_retained_listing_follow();

-- 4. The drain -----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.retained_listing_follow_tick(p_budget_ms integer DEFAULT 5000)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
SET lock_timeout TO '1s'
AS $function$
DECLARE
  t0 timestamptz := clock_timestamp();
  q public.retained_listing_follow_queue%ROWTYPE;
  r jsonb; n integer := 0; v_moved integer := 0; v_refused integer := 0; v_held integer := 0; v_errors integer := 0;
BEGIN
  IF p_budget_ms IS NULL OR p_budget_ms NOT BETWEEN 100 AND 7000 THEN
    RAISE EXCEPTION 'retained_listing_follow_tick: budget 100..7000 ms' USING ERRCODE = '22023';
  END IF;
  -- the same load guard as claim_retained_listing_properties
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_stat_activity WHERE wait_event_type = 'Lock' AND pid <> pg_backend_pid())
     OR (SELECT count(*) FROM pg_catalog.pg_stat_activity WHERE state = 'active' AND backend_type = 'client backend' AND pid <> pg_backend_pid()) > 8 THEN
    RETURN jsonb_build_object('paused', 'load');
  END IF;
  WHILE clock_timestamp() < t0 + make_interval(secs => p_budget_ms / 1000.0) LOOP
    SELECT * INTO q FROM public.retained_listing_follow_queue
     WHERE done_at IS NULL AND queued_at <= t0   -- a vehicle this tick put back waits for the next one
     ORDER BY backfill, queued_at, vehicle_id LIMIT 1 FOR UPDATE SKIP LOCKED;
    EXIT WHEN NOT FOUND;
    n := n + 1;
    BEGIN
      r := public.follow_retained_listing_source(q.vehicle_id, 40, t0 + make_interval(secs => p_budget_ms / 1000.0));   -- a larger vehicle comes back on the next pass
      UPDATE public.retained_listing_follow_queue
         SET moved = moved + (r ->> 'moved')::int, refused = (r ->> 'refused')::int, held = (r ->> 'held')::int,
             -- more to move: again on the next tick; more, but nothing moved (rows another session holds): three tries
             attempts = CASE WHEN (r ->> 'more')::boolean AND (r ->> 'moved')::int = 0 THEN least(q.attempts + 1, 3) ELSE 0 END,
             done_at = CASE WHEN (r ->> 'more')::boolean AND ((r ->> 'moved')::int > 0 OR q.attempts < 2) THEN NULL ELSE clock_timestamp() END,
             queued_at = CASE WHEN (r ->> 'more')::boolean THEN clock_timestamp() ELSE queued_at END, last_error = r ->> 'why'
       WHERE vehicle_id = q.vehicle_id;
      v_moved := v_moved + (r ->> 'moved')::int; v_refused := v_refused + (r ->> 'refused')::int; v_held := v_held + (r ->> 'held')::int;
    EXCEPTION WHEN query_canceled THEN RAISE;
      WHEN OTHERS THEN
        v_errors := v_errors + 1;
        UPDATE public.retained_listing_follow_queue
           SET attempts = least(q.attempts + 1, 3), last_error = left(SQLSTATE || ' ' || SQLERRM, 200), queued_at = clock_timestamp(),
               done_at = CASE WHEN q.attempts + 1 >= 3 THEN clock_timestamp() END
         WHERE vehicle_id = q.vehicle_id;
    END;
  END LOOP;
  RETURN jsonb_build_object('vehicles', n, 'moved', v_moved, 'refused', v_refused, 'held', v_held, 'errors', v_errors,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$;
COMMENT ON FUNCTION public.retained_listing_follow_tick(integer) IS
  'Drains retained_listing_follow_queue inside a time budget, new merges before the backfill. Pauses under load. Cron job retained-listing-follow.';

REVOKE ALL ON FUNCTION public.follow_retained_listing_source(uuid, integer, timestamptz), public.queue_retained_listing_follow(),
  public.retained_listing_follow_tick(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.follow_retained_listing_source(uuid, integer, timestamptz), public.retained_listing_follow_tick(integer) TO service_role;

-- 5. Held-VIN pairs: a claim this fold carries no longer holds the merge ---------------------------------------------------
-- (the drift guard on the live body is at the top of this file, before any DDL)

CREATE OR REPLACE FUNCTION public.fold_held_vin_pairs(p_execute boolean DEFAULT false, p_max integer DEFAULT 10, p_after uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  q record; v jsonb; r jsonb; v_pid uuid; v_seen int := 0; v_last uuid; v_merged jsonb := '[]'; v_skipped jsonb := '[]'; v_writer text; v_why text;
BEGIN
  IF p_max IS NULL OR p_max < 1 OR p_max > 50 THEN RAISE EXCEPTION 'max must be 1 to 50' USING ERRCODE = '22023'; END IF;
  v_writer := current_setting('app.writer', true);
  FOR q IN
    SELECT m.id, m.vehicle_a_id AS holder, m.vehicle_b_id AS listed, m.ai_confidence, m.ai_reasoning, m.reviewed_by
      FROM merge_proposals m JOIN vehicles d ON d.id = m.vehicle_b_id AND d.status IS DISTINCT FROM 'merged'
     WHERE m.status = 'approved' AND m.detection_source = 'held_vin_v1' AND m.ai_decision = 'MERGE' AND m.ai_verified
       AND (p_after IS NULL OR m.id > p_after)
     ORDER BY m.id LIMIT p_max FOR UPDATE OF m SKIP LOCKED
  LOOP
    v_seen := v_seen + 1; v_last := q.id;
    v := held_vin_verdict(q.listed, q.holder);
    -- a derived listing claim follows its source to a public survivor (follow_retained_listing_source); every other keyed row still holds
    v_why := CASE WHEN v ->> 'class' <> 'same_car' THEN 'verdict ' || (v ->> 'failed')
                  WHEN EXISTS (SELECT 1 FROM vehicle_observations o WHERE o.vehicle_id = q.listed
                    AND o.is_superseded IS NOT TRUE
                    AND ((o.source_observation_id IS NOT NULL AND NOT (
                            o.extraction_method IS NOT DISTINCT FROM 'retained_listing_property_projection_v1' AND o.property_id IS NOT NULL
                            AND EXISTS (SELECT 1 FROM vehicles h WHERE h.id = q.holder AND h.is_public AND h.deleted_at IS NULL
                                         AND h.listing_kind IS DISTINCT FROM 'non_vehicle_item')))
                      OR o.source_vin IS NOT NULL OR o.source_vin_taxonomy_revision_id IS NOT NULL
                      OR o.source_vehicle_event_id IS NOT NULL OR o.source_comment_id IS NOT NULL OR o.source_snapshot_id IS NOT NULL
                      OR o.extraction_method = 'protected_retained_vin_reference_v1')) THEN 'holds derived claims' END;
    IF v_why IS NULL AND p_execute THEN
      BEGIN
        PERFORM set_config('app.writer', 'fold_held_vin_pairs', true);
        v_pid := propose_vehicle_merge(q.holder, q.listed, 'vin_exact', round(q.ai_confidence * 100)::int,
                   v || jsonb_build_object('merge_proposal_id', q.id, 'read_by', q.reviewed_by), q.ai_reasoning,
                   'survivor: the vehicle that already holds the VIN');
        PERFORM set_config('app.writer', coalesce(v_writer, ''), true);
        IF v_pid IS NULL THEN RAISE EXCEPTION 'pair decided before'; END IF;
        r := merge_into_primary(q.holder, q.listed);
        IF r ? 'skipped' OR NOT EXISTS (SELECT 1 FROM vehicles WHERE id = q.listed AND merged_into_vehicle_id = q.holder) THEN
          RAISE EXCEPTION 'merge_into_primary: %', coalesce(r ->> 'skipped', 'not merged');
        END IF;
        UPDATE public.merge_proposals
           SET status = 'executed', executed_at = now()
         WHERE id = q.id;
        v_merged := v_merged || jsonb_build_object('listed', q.listed, 'holder', q.holder, 'vehicle_merge_proposal_id', v_pid);
      EXCEPTION WHEN query_canceled THEN RAISE;
        WHEN OTHERS THEN v_why := left(SQLERRM, 200);   -- this pair's writes are rolled back; the run goes on
      END;
    END IF;
    IF v_why IS NOT NULL THEN v_skipped := v_skipped || jsonb_build_object('listed', q.listed, 'why', v_why); END IF;
  END LOOP;
  RETURN jsonb_build_object('execute', p_execute, 'approved_seen', v_seen, 'last', v_last, 'merged', v_merged, 'skipped', v_skipped);
END $function$;
REVOKE ALL ON FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_held_vin_pairs(boolean, integer, uuid) TO service_role;

-- 6. Backfill: the vehicles merged before this trigger existed (70,116 on 2026-12-22). Queue rows only; the job drains them --------
INSERT INTO public.retained_listing_follow_queue (vehicle_id, backfill)
SELECT v.id, true FROM public.vehicles v WHERE v.merged_into_vehicle_id IS NOT NULL
ON CONFLICT (vehicle_id) DO NOTHING;

-- 7. The job ---------------------------------------------------------------------------------------------------------------
DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'retained-listing-follow';
  PERFORM cron.schedule('retained-listing-follow', '3-58/5 * * * *', $cmd$SELECT public.retained_listing_follow_tick(5000);$cmd$);
END
$job$;

SELECT public.job_registry_register(
  p_jobname => 'retained-listing-follow', p_owner => 'ingest',
  p_purpose => 'Lands derived listing claims on the vehicle their source row moved to in a merge or an undo (retained_listing_follow_queue).',
  p_max_runtime_ms => 9000, p_max_runs_per_hour => 13, p_max_failure_rate => 0.2, p_failure_window => interval '6 hours',
  p_max_daily_db_share => 0.05,
  p_budget_basis => 'The tick stops taking vehicles after 5 s (p_budget_ms) under the 10 s role timeout; 12 runs an hour. At most 288 runs x 5 s = 24 min a day while the 70,116-vehicle backfill drains, then only new merges.',
  p_actor => 'migration 20261223100000');
