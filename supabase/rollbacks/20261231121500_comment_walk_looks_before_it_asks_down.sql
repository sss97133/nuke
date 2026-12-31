-- Undo of 20261231121500_comment_walk_looks_before_it_asks: the walk and the two rules as 20261231085500 and 20261231081500 left them, and the walk starts over,
-- so what the old rules read differently is filed again. Refuses if any of them is no longer what the migration left. Safe to run twice.
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.comment_ownership_walk(integer, integer)')), '') <> ALL (ARRAY['8edb6d6e31b2a042466fad988dc30c72', 'c3ab2a9e954c25bf94c58a0028a125ab']) THEN
    RAISE EXCEPTION 'comment_ownership_walk() is not what 20261231121500 left' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('sold-this', ARRAY['0443d396f14102c32673287faf861c9e', '6fe7cd049791fbd07ab0ba9a8f584bb6']), ('seller-states-a-date', ARRAY['c2a49b17efbe8dae24c5a7b6c829e5c9', '5d2a8721646324b22d454619393e2c93'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not what 20261231121500 left' USING ERRCODE = '55000';
  END IF;
END $before$;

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

WITH changed AS (
  UPDATE public.evidence_claim_patterns e SET refuse_pattern = r.refuse
    FROM (VALUES
      ('sold-this', '6fe7cd049791fbd07ab0ba9a8f584bb6', $re$\m(?:if|wish|wished|unless) (?:i|we)\M|\mwould\M[^.!?]{0,60} before (?:i|we)\M|\msold (?:this|it)(?: [a-z]+)? (?:brand )?new\M|\mfor (?:the|a|our|my) (?:[a-z]+ )?(?:owners?|customer|client|friend|estate)\M|\mreplaced it\M|\mfor an?\M|\mmine\M(?! (?:for|from|until|since|before))|\mnot this (?:car|one|exact)|\msame (?:colou?r|year|model|spec)|\mjust like\M|\mmy (?:[’']?[0-9]{2}(?![0-9]|th|st|nd|rd)|(?:19|20)[0-9]{2}\M|white|black|red|blue|silver|green|e[0-9][0-9])$re$),
      ('seller-states-a-date', '5d2a8721646324b22d454619393e2c93', $re$^.{0,10}\m(?:if|wish|wished|unless|imagine|as though) (?:only )?(?:i|we)\M$re$)
    ) AS r (rule_key, body, refuse)
   WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body
  RETURNING e.id)
UPDATE public.comment_walks w SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL
 WHERE w.reader = 'ownership' AND EXISTS (SELECT 1 FROM changed);
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
