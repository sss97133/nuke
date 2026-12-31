-- The walk over the comments about who had a car no longer stops the job that hands it comments.
--
-- Defect, live since 20261231121500, seen in its second run (2026-12-31 09:21Z): comment_ownership_walk() held its row of comment_walks FOR UPDATE for
-- the 8 seconds it ran. contact_points_fill_tick() starts in the same second; when it hands over a comment, the foreign key of comment_walk_waiting
-- asks for that row FOR KEY SHARE, which FOR UPDATE refuses. Its lock_timeout of 2 s ended the run, and the minute's reading was done again.
-- Now: FOR NO KEY UPDATE. It still keeps a second walk out (SKIP LOCKED) and lets the foreign key look. The walk never changes the row's key.
-- One word of one function; no table, row or job changes. Contract: supabase/sql/test_comment_ownership_claims.sql, section 12b.
-- Undo: supabase/rollbacks/20261231170500_comment_walk_shares_its_row_down.sql
SET statement_timeout = '30s';
SET lock_timeout = '3s';
BEGIN;
DO $guard$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.comment_ownership_walk(integer, integer)')), '') <> ALL (ARRAY['d44118c4ccf529beb2d06460307c978e', '23456d19a080e3d1c6f69a6bf7b54d33']) THEN
    RAISE EXCEPTION 'comment_ownership_walk() is not the version this migration changes: rebuild on the live one' USING ERRCODE = '55000';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.comment_ownership_walk(p_ms integer DEFAULT 5000, p_n integer DEFAULT 2000) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE
  w public.comment_walks;
  v_started constant timestamptz := clock_timestamp();
  v_rows uuid[];
  v_n integer;
  v_t timestamptz;
  v_id uuid;
  v_did jsonb;
  v_landed uuid[] := '{}';
BEGIN
  -- NO KEY: whoever hands this reader a comment meanwhile checks that the reader exists, and must not wait for the walk to end.
  SELECT * INTO w FROM public.comment_walks x WHERE x.reader = 'ownership' FOR NO KEY UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('busy', true); END IF;

  -- its own check, once an hour, filed where v_job_health looks
  IF w.touched_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.job_assay_readings j WHERE j.jobname = 'comment-ownership-walk' AND j.attempted_at > now() - interval '55 minutes') THEN
    v_did := public.comment_ownership_check();
    INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
      VALUES ('comment-ownership-walk', v_did, now(), round(1000 * extract(epoch FROM clock_timestamp() - v_started))::integer, now(), NULL, interval '1 hour', interval '3 hours')
      ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms, attempted_at = EXCLUDED.attempted_at,
        attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  END IF;

  -- Those handed over by the read that goes through all comments (contact_points_fill_tick), and those that wait and are due again, the ones that
  -- changed car among them. Read, not locked: one walk runs at a time (the row above), and a lock here could meet a merge the other way round.
  LOOP
    SELECT array_agg(d.comment_id) INTO v_rows FROM (
      SELECT x.comment_id FROM public.comment_walk_waiting x WHERE x.reader = 'ownership' AND x.next_try <= now() ORDER BY x.next_try, x.comment_id LIMIT 200) d;
    EXIT WHEN v_rows IS NULL;
    v_did := public.land_comment_ownership_claims(v_rows);
    w.found_n := w.found_n + (v_did ->> 'found')::integer;
    v_landed := v_landed || ARRAY(SELECT jsonb_array_elements_text(v_did -> 'landed')::uuid);
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;

  -- And, until it is done, the comments that read had gone past before it asked this too: from landed_before down to down_to, once; a batch at least.
  WHILE w.done_at IS NULL LOOP
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    SELECT array_agg(b.id) FILTER (WHERE b.comment_type IS DISTINCT FROM 'bid' AND b.bid_amount IS NULL AND b.is_seller IS NOT TRUE AND public.may_state_ownership(b.comment_text, false)), count(*),
           (array_agg(b.created_at ORDER BY b.created_at, b.id DESC))[1], (array_agg(b.id ORDER BY b.created_at, b.id DESC))[1]
      INTO v_rows, v_n, v_t, v_id
      FROM (SELECT c.id, c.created_at, c.comment_type, c.bid_amount, c.is_seller, c.comment_text FROM public.auction_comments c
             WHERE c.created_at >= w.down_to AND c.created_at <= w.landed_before AND (c.created_at < w.landed_before OR c.id > w.after_id)
             ORDER BY c.created_at DESC, c.id LIMIT p_n) b;
    IF v_rows IS NOT NULL THEN
      v_did := public.land_comment_ownership_claims(v_rows);
      w.found_n := w.found_n + (v_did ->> 'found')::integer;
      v_landed := v_landed || ARRAY(SELECT jsonb_array_elements_text(v_did -> 'landed')::uuid);
    END IF;
    w.read_n := w.read_n + v_n;
    w.landed_before := coalesce(v_t, w.landed_before);
    w.after_id := coalesce(v_id, w.after_id);
    IF v_n < p_n THEN w.done_at := now(); END IF;
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.comment_walks x
     SET pass_began = w.pass_began, down_to = w.down_to, landed_before = w.landed_before, after_id = w.after_id, read_n = w.read_n, found_n = w.found_n,
         landed_n = w.landed_n + cardinality(v_landed), touched_at = now(), done_at = w.done_at,
         last_landed = CASE WHEN cardinality(v_landed) > 0 THEN (v_landed || w.last_landed)[1:500] ELSE x.last_landed END
   WHERE x.reader = 'ownership';
  RETURN jsonb_build_object('read', w.read_n, 'found', w.found_n, 'landed', cardinality(v_landed), 'done', w.done_at IS NOT NULL);
END
$fn$;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;
