-- Undo 20261231085500_comment_ownership_claims.sql: no job, no writer, no walk and no waiting list; the guard, the undo of a merge and the
-- column's note as they were. The claims that landed stay: they are testimony, and 20261007020000 reads them without this file. Without the
-- trigger they no longer follow a comment that a merge moves. Its row in job_registry stays too: the guard there refuses a delete.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
SELECT cron.unschedule(j.jobname) FROM cron.job j WHERE j.jobname = 'comment-ownership-walk';
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') - 'comment-ownership-walk')
 WHERE config_key = 'auction_close_yield' AND (config_value -> 'jobs') ? 'comment-ownership-walk';
DELETE FROM public.job_assay_readings WHERE jobname = 'comment-ownership-walk';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'comments-read-for-who-had-the-car' AND closed_at IS NULL;

DO $unmerge$
DECLARE
  c_was constant text := 'WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;';
  c_is constant text := 'WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id
     AND NOT (source_comment_id IS NOT NULL AND structured_data ? ''ownership_relation'');  -- trg_claims_follow_their_comment brings those back
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;';
  v_def text := pg_get_functiondef('public.unmerge_vehicle(uuid, text)'::regprocedure);
BEGIN
  IF strpos(v_def, c_is) = 0 THEN
    IF strpos(v_def, c_was) > 0 THEN RETURN; END IF;
    RAISE EXCEPTION 'unmerge_vehicle has moved on: undo it by hand' USING ERRCODE = '55000';
  END IF;
  EXECUTE replace(v_def, c_is, c_was);
END $unmerge$;

CREATE OR REPLACE FUNCTION public.guard_ownership_claim_update()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $fn$
DECLARE
  -- Supersession and processing state may change. A vehicle merge may relink the row in place.
  v_allowed text[] := ARRAY['is_superseded', 'superseded_by', 'superseded_at', 'is_processed', 'processing_metadata', 'rank'];
  o jsonb;
  n jsonb;
BEGIN
  IF NOT (OLD.structured_data ? 'ownership_relation'
          OR coalesce(OLD.structured_data->>'claim_contract' = 'ownership_claim_v1', false)) THEN
    RAISE EXCEPTION 'an observation cannot become an ownership claim by update; insert a new claim' USING ERRCODE = '23514';
  END IF;
  o := to_jsonb(OLD) - v_allowed;
  n := to_jsonb(NEW) - v_allowed;
  IF NEW.vehicle_id IS DISTINCT FROM OLD.vehicle_id AND NEW.merged_from_vehicle_id IS NOT DISTINCT FROM OLD.vehicle_id THEN
    o := o - ARRAY['vehicle_id', 'merged_from_vehicle_id'];
    n := n - ARRAY['vehicle_id', 'merged_from_vehicle_id'];
  END IF;
  IF o IS DISTINCT FROM n THEN
    RAISE EXCEPTION 'ownership claims are immutable testimony; supersede instead' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$fn$;
COMMENT ON FUNCTION public.guard_ownership_claim_update() IS
'Immutability guard for ownership claims (contract ownership_claim_v1). An update may change only supersession and '
'processing state (is_superseded, superseded_by, superseded_at, is_processed, processing_metadata, rank), or relink the '
'row to a merge primary (vehicle_id moves and merged_from_vehicle_id names the old vehicle, as merge_vehicles_into does). '
'No row becomes a claim by update. Refusals are check_violation (23514), which the merge writer counts and skips.';
COMMENT ON COLUMN public.vehicle_observations.observer_id IS
  'Who made the observation, as a foreign key to external_identities.id: the person or account on the source platform, such as a comment author (creating file and docs/library/reference/encyclopedia/02-observation-model.md). UNUSED: no writer sets it; reattribute_observation(), demote_observation_to_user() and reassign_observation_subject() copy it to the successor row. Empty everywhere measured (2026-10-07). Comment and bid authors sit in structured_data.author_username as text instead. Unit: none. Grain: one observation. Clock: n/a.';

DROP FUNCTION IF EXISTS public.comment_ownership_walk(integer, integer);
DROP FUNCTION IF EXISTS public.comment_ownership_check();
DROP FUNCTION IF EXISTS public.land_comment_ownership_claims(uuid[]);
-- last, because both take the lock on auction_comments that writers wait behind
DROP TRIGGER IF EXISTS trg_claims_follow_their_comment ON public.auction_comments;
DROP FUNCTION IF EXISTS public.claims_follow_their_comment();
DROP TABLE IF EXISTS public.comment_walk_waiting;
DROP TABLE IF EXISTS public.comment_walks;
COMMIT;
