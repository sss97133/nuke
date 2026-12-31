-- The walk over the auction comments looks at a comment's words before it has it looked up; and two rules stop reading what is not about having had the car.
--
-- Live since 2026-12-31 05:18Z (20261231085500), measured on its first 48,000 comments.
-- 1. comment_ownership_walk() handed each comment of a batch to the writer by its id, and the writer read it again through the primary key: 990 of
--    the 1,250 pages a batch of 1,000 read from disk, two thirds of its time. 139 of those 1,000 pass the writer's first sieve, may_state_ownership().
--    The walk has the row at hand, so it asks there. It also hands over every comment a claim stands on: the writer withdraws a claim the rules
--    do not read any more. The same pages after it: 360 read from disk, not 1,250.
-- 2. Two of its first 190 claims were misread, each by one rule:
--    sold-this: "I sold this car for Eddie" is Eddie's agent. Refused when what follows "for" is a person: a name, him or her, one of the family, its
--    owner. A price or a purpose is not. In 246,625 comments kept aside for tests the rule reads 33, before and after.
--    seller-states-a-date: "I got it into the dealer's shop around May" is a visit. Refused for what one gets done to a car (painted, wrapped, inspected ...) and
--    for a car found for somebody else. In the same comments it read 1,846 and now 1,842; the four are such.
-- 3. The walk starts over, so what it read under the old rules is read again. That takes back the two claims and writes nothing else.
-- Contract: supabase/sql/test_comment_ownership_claims.sql. Undo: supabase/rollbacks/20261231121500_comment_walk_looks_before_it_asks_down.sql.
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.comment_ownership_walk(integer, integer)')), '') <> ALL (ARRAY['8edb6d6e31b2a042466fad988dc30c72', 'c3ab2a9e954c25bf94c58a0028a125ab']) THEN
    RAISE EXCEPTION 'comment_ownership_walk() is not the definition this migration was written from' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('sold-this', ARRAY['0443d396f14102c32673287faf861c9e', '6fe7cd049791fbd07ab0ba9a8f584bb6']), ('seller-states-a-date', ARRAY['c2a49b17efbe8dae24c5a7b6c829e5c9', '5d2a8721646324b22d454619393e2c93'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not the one this migration was written from' USING ERRCODE = '55000';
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
  c_relations constant text[] := (SELECT array_agg(DISTINCT e.field_hint) FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation');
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
    -- The writer reads each comment again by its id, one page of the disk for each. So it gets those whose words can say such a thing, seen here
    -- while the row is at hand (one in seven), and those a claim stands on, which it takes back when the words do not say it any more.
    -- The last row of a batch is the oldest and, among those that landed at the same moment, the one with the highest id.
    SELECT array_agg(b.id) FILTER (WHERE b.worth_reading), count(*),
           (array_agg(b.created_at ORDER BY b.created_at, b.id DESC))[1], (array_agg(b.id ORDER BY b.created_at, b.id DESC))[1]
      INTO v_rows, v_n, v_t, v_id
      FROM (SELECT c.id, c.created_at,
                   c.comment_type IS DISTINCT FROM 'bid' AND c.bid_amount IS NULL AND (public.may_state_ownership(c.comment_text) OR EXISTS (
                     SELECT 1 FROM public.vehicle_observations o WHERE o.source_identifier = ANY (ARRAY(SELECT 'comment-ownership:' || c.id || ':' || r FROM unnest(c_relations) r))
                        AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE)) AS worth_reading
              FROM public.auction_comments c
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
  UPDATE public.evidence_claim_patterns e SET refuse_pattern = e.refuse_pattern || r.refuse
    FROM (VALUES
      ('sold-this', '0443d396f14102c32673287faf861c9e', $re$|\msold (?:this|it)(?: [a-z0-9’'-]+){0,5} for (?:(?:my|our|his|her|its|their) (?:[a-z]+ )?(?:owners?|dad|daddy|father|pop|mom|mother|brother|sister|uncle|aunt|cousin|nephew|niece|son|daughter|wife|husband|grandfather|grandpa|grandmother|grandma|neighbou?r|buddy|boss|father-in-law|mother-in-law|brother-in-law|sister-in-law)\M(?![’'])|(?!(?:an?|the|this|that|these|those|what|whatever|which|it|its|me|us|my|our|your|sale|about|around|approximately|approx|roughly|almost|nearly|close|just|only|exactly|over|under|above|below|north|upwards|well|way|far|much|more|less|least|at|like|maybe|probably|something|somewhere|every|half|double|triple|twice|mid|high|low|big|good|great|decent|top|short|small|little|real|very|too|so|silly|stupid|crazy|serious|cheap|free|full|market|retail|cash|money|peanuts|pennies|nothing|parts|scrap|profit|room|space|college|tuition|school|personal|business|health|medical|financial|family|various|several|some|many|years|months|reasons?|no|not|any|all|as|in|on|by|to|if|when|other|another|new|different|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)\M)[a-z]+\M)$re$),
      ('seller-states-a-date', 'c2a49b17efbe8dae24c5a7b6c829e5c9', $re$|\mgot (?:it|her|him|(?:the|this|my)(?: [a-z0-9]+)?) (?:into|in to|back from|running|started|going|done|(?:re)?painted|resprayed|wrapped|accepted|registered|titled|insured|appraised|inspected|certified|smogged|serviced|repaired|fixed|tuned|detailed|restored|rebuilt)\M|\mfound (?:him|them|(?:the|my|a|our) (?:[a-z]+ )?(?:owner|buyer|seller|client|customer|friend|father|dad|brother|son)) (?:the|this|a)\M|\mfound (?:it|her|him|(?:the|this|my)(?: [a-z0-9]+)?) for (?:him|her|them|(?:the|my|a|our) (?:[a-z]+ )?(?:owner|buyer|seller|client|customer|friend|father|dad|brother|son))\M$re$)
    ) AS r (rule_key, body, refuse)
   WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body
  RETURNING e.id)
UPDATE public.comment_walks w SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL
 WHERE w.reader = 'ownership' AND EXISTS (SELECT 1 FROM changed);
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
