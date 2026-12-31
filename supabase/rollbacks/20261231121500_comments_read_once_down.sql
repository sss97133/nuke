-- Undo of 20261231121500_comments_read_once: two reads again, each its own; the two rules, the budget and the open count as they were; and the walk reads
-- the rest of the archive itself, from where it stands. What is on the waiting list stays on it. Refuses if anything is no longer what the migration left.
-- Safe to run twice.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.contact_points_fill_tick(text, integer, integer)')), '') <> ALL (ARRAY['4a4c2ec348c38d88e28585bc93982c09', 'cbe965048091810b56a9ec97c8cbe7d1']) THEN
    RAISE EXCEPTION 'contact_points_fill_tick() is not what 20261231121500 left' USING ERRCODE = '55000';
  END IF;
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.comment_ownership_walk(integer, integer)')), '') <> ALL (ARRAY['8edb6d6e31b2a042466fad988dc30c72', 'd44118c4ccf529beb2d06460307c978e']) THEN
    RAISE EXCEPTION 'comment_ownership_walk() is not what 20261231121500 left' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('sold-this', ARRAY['0443d396f14102c32673287faf861c9e', '6fe7cd049791fbd07ab0ba9a8f584bb6']), ('seller-states-a-date', ARRAY['c2a49b17efbe8dae24c5a7b6c829e5c9', '5d2a8721646324b22d454619393e2c93'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not what 20261231121500 left' USING ERRCODE = '55000';
  END IF;
END $before$;

CREATE OR REPLACE FUNCTION public.contact_points_fill_tick(p_relation text, p_ms integer DEFAULT 3000, p_n integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  f public.contact_points_fill;
  v_started timestamptz := clock_timestamp();
  v_limit integer := coalesce(p_n, CASE p_relation WHEN 'vehicle_observations' THEN 200 ELSE 2000 END);
  v_rows uuid[];
  v_n integer;
  v_t timestamptz;
  v_id uuid;
BEGIN
  SELECT * INTO f FROM public.contact_points_fill x WHERE x.relation = p_relation FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('relation', p_relation, 'busy', true); END IF;
  IF f.landed_before = 'infinity' THEN f.pass_began := now(); END IF;
  LOOP
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    IF p_relation = 'vehicle_observations' THEN
      SELECT array_agg(r.id), count(*), (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT o.id, o.ingested_at AS t FROM public.vehicle_observations o
               WHERE o.kind = 'listing' AND o.ingested_at >= f.down_to AND o.ingested_at <= f.landed_before AND (o.ingested_at < f.landed_before OR o.id > f.after_id)
               ORDER BY o.ingested_at DESC, o.id LIMIT v_limit) r;
    ELSE
      SELECT array_agg(r.id) FILTER (WHERE r.comment_type IS DISTINCT FROM 'bid' AND public.may_hold_contact(r.comment_text)), count(*),
             (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_n, v_t, v_id
        FROM (SELECT c.id, c.created_at AS t, c.comment_type, c.comment_text FROM public.auction_comments c
               WHERE c.created_at >= f.down_to AND c.created_at <= f.landed_before AND (c.created_at < f.landed_before OR c.id > f.after_id)
               ORDER BY c.created_at DESC, c.id LIMIT v_limit) r;
    END IF;
    f.found_n := f.found_n + public.contact_points_land(p_relation, v_rows);
    f.read_n := f.read_n + v_n;
    IF v_n < v_limit THEN
      f.done_at := coalesce(f.done_at, now());
      f.down_to := f.pass_began - interval '10 minutes';
      f.landed_before := 'infinity';
      f.after_id := NULL;
      EXIT;
    END IF;
    f.landed_before := v_t;
    f.after_id := v_id;
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.contact_points_fill x
     SET pass_began = f.pass_began, down_to = f.down_to, landed_before = f.landed_before, after_id = f.after_id,
         read_n = f.read_n, found_n = f.found_n, touched_at = now(), done_at = f.done_at
   WHERE x.relation = p_relation;
  -- Both tables read once: from every minute to every ten. A run reads about 2,400 listings, and a busy day lands 66,000.
  IF NOT EXISTS (SELECT 1 FROM public.contact_points_fill x WHERE x.done_at IS NULL) THEN
    PERFORM cron.schedule(j.jobname, '*/10 * * * *', j.command) FROM cron.job j WHERE j.jobname = 'contact-points-fill' AND j.schedule <> '*/10 * * * *';
  END IF;
  RETURN jsonb_build_object('relation', p_relation, 'read', f.read_n, 'found', f.found_n, 'done', f.done_at IS NOT NULL);
END $f$;
COMMENT ON FUNCTION public.contact_points_fill_tick(text, integer, integer) IS
  'One step of the job contact-points-fill on one table: reads the next rows, newest first, in batches of p_n (200 listings or 2,000 comments), for about p_ms and the batch it is in. service_role.';
CREATE OR REPLACE FUNCTION public.comment_ownership_walk(p_ms integer DEFAULT 5000, p_n integer DEFAULT 1000) RETURNS jsonb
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
  SELECT * INTO w FROM public.comment_walks x WHERE x.reader = 'ownership' FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN jsonb_build_object('busy', true); END IF;

  -- its own check, once an hour, filed where v_job_health looks
  IF w.touched_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.job_assay_readings j WHERE j.jobname = 'comment-ownership-walk' AND j.attempted_at > now() - interval '55 minutes') THEN
    v_did := public.comment_ownership_check();
    INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, attempt_error, refresh_every, fresh_for)
      VALUES ('comment-ownership-walk', v_did, now(), round(1000 * extract(epoch FROM clock_timestamp() - v_started))::integer, now(), NULL, interval '1 hour', interval '3 hours')
      ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms, attempted_at = EXCLUDED.attempted_at,
        attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  END IF;

  -- Those that wait and are due again, the ones that changed car among them. Read, not locked: one walk runs at a time (the row above), and a
  -- lock here could meet a merge the other way round.
  SELECT array_agg(d.comment_id) INTO v_rows FROM (
    SELECT x.comment_id FROM public.comment_walk_waiting x WHERE x.reader = 'ownership' AND x.next_try <= now() ORDER BY x.next_try LIMIT 200) d;
  IF v_rows IS NOT NULL THEN
    v_did := public.land_comment_ownership_claims(v_rows);
    v_landed := ARRAY(SELECT jsonb_array_elements_text(v_did -> 'landed')::uuid);
  END IF;

  IF w.landed_before = 'infinity' THEN w.pass_began := now(); END IF;
  LOOP
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    SELECT array_agg(b.id) FILTER (WHERE b.comment_type IS DISTINCT FROM 'bid' AND b.bid_amount IS NULL), count(*),
           (array_agg(b.created_at ORDER BY b.created_at, b.id DESC))[1], (array_agg(b.id ORDER BY b.created_at, b.id DESC))[1]
      INTO v_rows, v_n, v_t, v_id
      FROM (SELECT c.id, c.created_at, c.comment_type, c.bid_amount FROM public.auction_comments c
             WHERE c.created_at >= w.down_to AND c.created_at <= w.landed_before AND (c.created_at < w.landed_before OR c.id > w.after_id)
             ORDER BY c.created_at DESC, c.id LIMIT p_n) b;
    IF v_rows IS NOT NULL THEN
      v_did := public.land_comment_ownership_claims(v_rows);
      w.found_n := w.found_n + (v_did ->> 'found')::integer;
      v_landed := v_landed || ARRAY(SELECT jsonb_array_elements_text(v_did -> 'landed')::uuid);
    END IF;
    w.read_n := w.read_n + v_n;
    IF v_n < p_n THEN
      w.done_at := coalesce(w.done_at, now());
      w.down_to := w.pass_began - interval '10 minutes';
      w.landed_before := 'infinity';
      w.after_id := NULL;
      EXIT;
    END IF;
    w.landed_before := v_t;
    w.after_id := v_id;
    EXIT WHEN clock_timestamp() - v_started > make_interval(secs => p_ms / 1000.0);
  END LOOP;
  UPDATE public.comment_walks x
     SET pass_began = w.pass_began, down_to = w.down_to, landed_before = w.landed_before, after_id = w.after_id, read_n = w.read_n, found_n = w.found_n,
         landed_n = w.landed_n + cardinality(v_landed), touched_at = now(), done_at = w.done_at,
         last_landed = CASE WHEN cardinality(v_landed) > 0 THEN (v_landed || w.last_landed)[1:500] ELSE x.last_landed END
   WHERE x.reader = 'ownership';

  -- Every minute until each comment has been read once, then every ten: a day lands 3,000 to 35,000 comments and a run reads thousands.
  PERFORM cron.schedule(j.jobname, s.at, j.command)
     FROM cron.job j, (SELECT CASE WHEN w.done_at IS NULL THEN '* * * * *' ELSE '1-59/10 * * * *' END AS at) s
    WHERE j.jobname = 'comment-ownership-walk' AND j.schedule <> s.at;
  RETURN jsonb_build_object('read', w.read_n, 'found', w.found_n, 'landed', cardinality(v_landed), 'done', w.done_at IS NOT NULL);
END
$fn$;
COMMENT ON FUNCTION public.comment_ownership_walk(integer, integer) IS
  'One run of the ownership reader over auction_comments: first the waiting comments that are due, then batches of p_n comments from where the last run stopped (comment_walks), until p_ms are over. At least one batch. Job comment-ownership-walk.';
UPDATE public.comment_walks SET down_to = '-infinity', done_at = NULL WHERE reader = 'ownership' AND to_regprocedure('public.may_state_ownership(text, boolean)') IS NOT NULL;

UPDATE public.evidence_claim_patterns e SET refuse_pattern = r.refuse
  FROM (VALUES
    ('sold-this', '6fe7cd049791fbd07ab0ba9a8f584bb6', $re$\m(?:if|wish|wished|unless) (?:i|we)\M|\mwould\M[^.!?]{0,60} before (?:i|we)\M|\msold (?:this|it)(?: [a-z]+)? (?:brand )?new\M|\mfor (?:the|a|our|my) (?:[a-z]+ )?(?:owners?|customer|client|friend|estate)\M|\mreplaced it\M|\mfor an?\M|\mmine\M(?! (?:for|from|until|since|before))|\mnot this (?:car|one|exact)|\msame (?:colou?r|year|model|spec)|\mjust like\M|\mmy (?:[’']?[0-9]{2}(?![0-9]|th|st|nd|rd)|(?:19|20)[0-9]{2}\M|white|black|red|blue|silver|green|e[0-9][0-9])$re$),
    ('seller-states-a-date', '5d2a8721646324b22d454619393e2c93', $re$^.{0,10}\m(?:if|wish|wished|unless|imagine|as though) (?:only )?(?:i|we)\M$re$)
  ) AS r (rule_key, body, refuse)
 WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body;
DROP TRIGGER IF EXISTS trg_claims_follow_their_rules ON public.evidence_claim_patterns;
DROP FUNCTION IF EXISTS public.claims_follow_their_rules();
DROP FUNCTION IF EXISTS public.may_state_ownership(text, boolean);

UPDATE public.comment_walk_waiting SET waits_for = 'its claim to follow' WHERE waits_for = 'to be read';
ALTER TABLE public.comment_walk_waiting DROP CONSTRAINT IF EXISTS comment_walk_waiting_waits_for_check;
ALTER TABLE public.comment_walk_waiting ADD CONSTRAINT comment_walk_waiting_waits_for_check CHECK (waits_for IN ('lot', 'lot on the same car', 'speaker', 'public car', 'source', 'its claim to follow', 'the gate', 'the reader'));

DO $job$
BEGIN
  PERFORM cron.schedule(j.jobname, '* * * * *', j.command) FROM cron.job j WHERE j.jobname = 'comment-ownership-walk' AND j.schedule <> '* * * * *';
  IF EXISTS (SELECT 1 FROM public.job_registry j WHERE j.jobname = 'comment-ownership-walk' AND j.purpose IS DISTINCT FROM 'Reads auction comments, newest landed first, for people who say they had the car and when, and files each as an observation on that car keyed to who said it. Once all are read it runs every ten minutes over what landed since.') THEN
    PERFORM public.job_registry_set_budget('comment-ownership-walk', 9500, 60, 0.25, interval '1 day', 0.12,
      'read-only on production, 2026-12-31 03:49Z, with the query of this migration: 5,000 comments in 3.4 to 5.0 s. A run ends with the batch that passes 5 s, so after 5 to 7 s; 60 runs an hour for 21 hours a day until every comment has been read once.', 'undo of 20261231121500_comments_read_once');
    UPDATE public.job_registry SET purpose = 'Reads auction comments, newest landed first, for people who say they had the car and when, and files each as an observation on that car keyed to who said it. Once all are read it runs every ten minutes over what landed since.' WHERE jobname = 'comment-ownership-walk';
  END IF;
  UPDATE public.job_registry SET purpose = 'Reads the public ads and auction comments already in the database for phone numbers and email addresses and files each with its page and car (contact_points). Once all are read it runs every ten minutes over what landed since.'
   WHERE jobname = 'contact-points-fill' AND purpose IS DISTINCT FROM 'Reads the public ads and auction comments already in the database for phone numbers and email addresses and files each with its page and car (contact_points). Once all are read it runs every ten minutes over what landed since.';
END $job$;

UPDATE public.done_checks SET expectation = 'Every auction comment is read for people who say they had the car, and when. Counted in days of landed comments not read yet, from comment_walks.',
  count_sql = $q$SELECT CASE WHEN w.done_at IS NULL THEN ceil(extract(epoch FROM least(w.landed_before, now()) - f.first_at) / 86400) ELSE 0 END AS left_n, ceil(extract(epoch FROM now() - f.first_at) / 86400) AS of_n
        FROM public.comment_walks w, (SELECT min(c.created_at) AS first_at FROM public.auction_comments c) f WHERE w.reader = 'ownership'$q$
 WHERE key = 'comments-read-for-who-had-the-car';
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
