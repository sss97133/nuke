-- An auction comment is read once, by one job, and asked every question then.
--
-- Two jobs were going through the same 25.6 million comments, 13 GB, newest landed first: contact-points-fill for phone numbers and comment-ownership-walk
-- for people who say they had the car. The second was also the dear one. Measured on production, 2026-12-31:
--   comment-ownership-walk, 05:18 to 06:07Z: 165,000 comments in 319 s, one in ten of all seconds the scheduled jobs took; 358 statements, 41 of them
--     by somebody who is not the seller, which is what it is for. It gave every comment to the writer, which reads it again by its id, looks it up among
--     the claims and, for a seller, reads every date in it (1.6 ms a comment on a Mac, against 0.01 for the first look).
--   What sellers say is known: of the 50 lots of such statements whose listing has been read, 44 give the date in the listing (listing_observations
--     seller.held, a job that lands 17 dated owners a second).
--   The question alone, asked while the phone-number read has the row at hand: 0.17 to 0.18 s for 6,000 comments, 0.03 ms each, against the 1.9 ms each took
--     that job.
-- So:
-- 1. may_state_ownership(text, is_seller)   the reader's own first step: would a rule for such a speaker read this text. Of 20,000 comments kept aside for
--    tests it takes 55, among them all 41 the reader finds something in.
-- 2. contact_points_fill_tick()             asks it of every comment by somebody who is not the seller, and puts those that say so on comment_walk_waiting.
-- 3. comment_ownership_walk()               reads what it is handed. The comments the phone-number read had gone past before it asked are left to it, once,
--    with the same question; then it reads none by itself. Every ten minutes, not every minute.
-- 4. trg_claims_follow_their_rules          a rule changed: the comments a claim was ever read from are due again. Before, the whole walk started over.
-- 5. Two rules stop reading what is not about having had the car; each had misread one of the first 190 claims, which go by 4.
--    sold-this: "I sold this car for Eddie" is Eddie's agent. Refused when what follows "for" is a person: a name, him or her, one of the family, its
--    owner. A price or a purpose is not. In 246,625 comments kept aside for tests the rule reads 33, before and after.
--    seller-states-a-date: "I got it into the dealer's shop around May" is a visit. Refused for what one gets done to a car (painted, wrapped, inspected ...)
--    and for a car found for somebody else. In the same comments it read 1,846 and now 1,842; the four are such.
-- What a changed rule would newly read in comments asked before is not looked for. To ask them all again, more than an hour of database time:
--   UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
-- Contract: supabase/sql/test_comment_ownership_claims.sql. Undo: supabase/rollbacks/20261231121500_comments_read_once_down.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.contact_points_fill_tick(text, integer, integer)')), '') <> ALL (ARRAY['4a4c2ec348c38d88e28585bc93982c09', 'cbe965048091810b56a9ec97c8cbe7d1']) THEN
    RAISE EXCEPTION 'contact_points_fill_tick() is not the definition this migration was written from' USING ERRCODE = '55000';
  END IF;
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.comment_ownership_walk(integer, integer)')), '') <> ALL (ARRAY['8edb6d6e31b2a042466fad988dc30c72', 'd44118c4ccf529beb2d06460307c978e']) THEN
    RAISE EXCEPTION 'comment_ownership_walk() is not the definition this migration was written from' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('sold-this', ARRAY['0443d396f14102c32673287faf861c9e', '6fe7cd049791fbd07ab0ba9a8f584bb6']), ('seller-states-a-date', ARRAY['c2a49b17efbe8dae24c5a7b6c829e5c9', '5d2a8721646324b22d454619393e2c93'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not the one this migration was written from' USING ERRCODE = '55000';
  END IF;
END $before$;

-- 1. The question -----------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.may_state_ownership(p_text text, p_is_seller boolean) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path TO pg_catalog, public
AS $fn$
DECLARE
  v_text text;
  v_low text;
BEGIN
  IF public.may_state_ownership(p_text) IS NOT TRUE THEN RETURN false; END IF;
  -- as stated_ownership_claims() does: the text with its blanks squeezed, a rule's words before its pattern
  v_text := public.squeeze_blanks(p_text);
  v_low := lower(v_text);
  RETURN EXISTS (SELECT 1 FROM public.evidence_claim_patterns r
                  WHERE r.claim_kind = 'ownership_relation' AND r.active AND r.speaker = CASE WHEN p_is_seller THEN 'seller' ELSE 'not_seller' END
                    AND CASE WHEN r.needs_any IS NULL OR v_low LIKE ANY (r.needs_any) THEN v_text ~* r.pattern ELSE false END);
END
$fn$;
COMMENT ON FUNCTION public.may_state_ownership(text, boolean) IS
  'Would an active rule for this speaker (the seller, or anybody else) read this text: the first step of stated_ownership_claims(), which may still refuse it. False means that it reads nothing. For a reader that goes through many comments.';
REVOKE ALL ON FUNCTION public.may_state_ownership(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.may_state_ownership(text, boolean) TO service_role;

ALTER TABLE public.comment_walk_waiting DROP CONSTRAINT IF EXISTS comment_walk_waiting_waits_for_check;
ALTER TABLE public.comment_walk_waiting ADD CONSTRAINT comment_walk_waiting_waits_for_check CHECK (waits_for IN ('lot', 'lot on the same car', 'speaker', 'public car', 'source', 'its claim to follow', 'the gate', 'the reader', 'to be read'));
COMMENT ON TABLE public.comment_walk_waiting IS
  'Comments for a reader to read: handed over by the job that goes through them all, or read once and waiting for what is missing before their claim can land or follow them to another car. Tried at next_try; the row goes when that is done or when the words say nothing.';
COMMENT ON COLUMN public.comment_walk_waiting.waits_for IS
  'to be read: handed over by contact_points_fill_tick(), or a rule changed. Else what is missing: the comment has no lot, its lot is on another car, its author has no account row, its car is not public (or deleted), its site has no source row; or its claim still has to follow it to another car; or the gate or the reader refused it.';

-- 2. The one read asks it ---------------------------------------------------------------------------------------------------------------
-- Held until the end, so no run of the old body is under way when the place it has reached is noted below. Its job skips a held row.
SET LOCAL lock_timeout = '20s';
DO $hold$ BEGIN PERFORM 1 FROM public.contact_points_fill x WHERE x.relation = 'auction_comments' FOR UPDATE; END $hold$;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.contact_points_fill_tick(p_relation text, p_ms integer DEFAULT 3000, p_n integer DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  f public.contact_points_fill;
  v_started timestamptz := clock_timestamp();
  v_limit integer := coalesce(p_n, CASE p_relation WHEN 'vehicle_observations' THEN 200 ELSE 2000 END);
  v_rows uuid[];
  v_said uuid[];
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
      -- One read, every question: a comment is asked while its row is at hand, and what it holds for another reader is handed over. A new question for all
      -- the comments goes here, not into a second walk over them.
      SELECT array_agg(r.id) FILTER (WHERE r.comment_type IS DISTINCT FROM 'bid' AND public.may_hold_contact(r.comment_text)),
             array_agg(r.id) FILTER (WHERE r.comment_type IS DISTINCT FROM 'bid' AND r.bid_amount IS NULL AND r.is_seller IS NOT TRUE AND public.may_state_ownership(r.comment_text, false)),
             count(*), (array_agg(r.t ORDER BY r.t, r.id DESC))[1], (array_agg(r.id ORDER BY r.t, r.id DESC))[1] INTO v_rows, v_said, v_n, v_t, v_id
        FROM (SELECT c.id, c.created_at AS t, c.comment_type, c.bid_amount, c.is_seller, c.comment_text FROM public.auction_comments c
               WHERE c.created_at >= f.down_to AND c.created_at <= f.landed_before AND (c.created_at < f.landed_before OR c.id > f.after_id)
               ORDER BY c.created_at DESC, c.id LIMIT v_limit) r;
      INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for) SELECT 'ownership', x.id, 'to be read' FROM unnest(v_said) AS x (id) ON CONFLICT DO NOTHING;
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
  'One step of the job contact-points-fill on one table: reads the next rows, newest first, in batches of p_n (200 listings or 2,000 comments), for about p_ms and the batch it is in. The one read of all comments: it asks each for contacts, and whether somebody who is not the seller says they had the car; those go to comment_walk_waiting. service_role.';

-- 3. The reader is handed its comments --------------------------------------------------------------------------------------------------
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
COMMENT ON FUNCTION public.comment_ownership_walk(integer, integer) IS
  'One run of the ownership reader: the comments handed over or due again (comment_walk_waiting), then, until comment_walks.done_at, batches of p_n from where the last run stopped, asked by may_state_ownership() as they are read. For p_ms and the batch it is in. Job comment-ownership-walk.';
COMMENT ON TABLE public.comment_walks IS
  'A reader of auction_comments, one row a reader. The comments landed between landed_before and down_to are read by its own walk, newest landed first (created_at down, id up), once, until done_at. All others are asked for it by contact_points_fill_tick() and come through comment_walk_waiting.';
COMMENT ON COLUMN public.comment_walks.down_to IS 'Its own walk ends here: where the read of all comments stood when it began to ask for this reader. -infinity: at the first comment.';
COMMENT ON COLUMN public.comment_walks.landed_before IS 'The next comment of its own walk landed at this moment or before it.';
COMMENT ON COLUMN public.comment_walks.done_at IS 'When its own walk had read its part.';
COMMENT ON COLUMN public.comment_walks.read_n IS 'Comments its own walk looked at, bids included.';
COMMENT ON COLUMN public.comment_walks.found_n IS 'Statements read, landed or not, handed over or found by its own walk; again each time a comment is read again.';

-- What the phone-number read has gone past without asking is left to the walk: all of it when that read is done, nothing when it has not begun.
UPDATE public.comment_walks w SET down_to = f.landed_before
  FROM public.contact_points_fill f
 WHERE w.reader = 'ownership' AND f.relation = 'auction_comments' AND f.done_at IS NULL AND w.down_to = '-infinity' AND w.done_at IS NULL;

-- 4. A changed rule, 5. the two rules ---------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claims_follow_their_rules() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
BEGIN
  -- The comment is in the claim's own name, so the index has it (idx_vobs_source_identifier_kind); an id is hex, so all of them sort before g.
  INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for)
  SELECT DISTINCT 'ownership', split_part(o.source_identifier, ':', 2)::uuid, 'to be read' FROM public.vehicle_observations o
   WHERE o.source_identifier >= 'comment-ownership:' AND o.source_identifier < 'comment-ownership:g' AND o.source_identifier LIKE 'comment-ownership:%' AND o.kind = 'comment'
  ON CONFLICT (reader, comment_id) DO UPDATE SET next_try = least(comment_walk_waiting.next_try, EXCLUDED.next_try);
  RETURN NULL;
END
$fn$;
COMMENT ON FUNCTION public.claims_follow_their_rules() IS
  'A rule of the ownership reader was added or changed: every comment a claim was ever read from is due again, and land_comment_ownership_claims() makes the claims say what the rules say now.';
REVOKE ALL ON FUNCTION public.claims_follow_their_rules() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claims_follow_their_rules() TO service_role;
DROP TRIGGER IF EXISTS trg_claims_follow_their_rules ON public.evidence_claim_patterns;
CREATE TRIGGER trg_claims_follow_their_rules AFTER INSERT OR UPDATE ON public.evidence_claim_patterns
  FOR EACH ROW WHEN (NEW.claim_kind = 'ownership_relation') EXECUTE FUNCTION public.claims_follow_their_rules();

UPDATE public.evidence_claim_patterns e SET refuse_pattern = e.refuse_pattern || r.refuse
  FROM (VALUES
    ('sold-this', '0443d396f14102c32673287faf861c9e', $re$|\msold (?:this|it)(?: [a-z0-9’'-]+){0,5} for (?:(?:my|our|his|her|its|their) (?:[a-z]+ )?(?:owners?|dad|daddy|father|pop|mom|mother|brother|sister|uncle|aunt|cousin|nephew|niece|son|daughter|wife|husband|grandfather|grandpa|grandmother|grandma|neighbou?r|buddy|boss|father-in-law|mother-in-law|brother-in-law|sister-in-law)\M(?![’'])|(?!(?:an?|the|this|that|these|those|what|whatever|which|it|its|me|us|my|our|your|sale|about|around|approximately|approx|roughly|almost|nearly|close|just|only|exactly|over|under|above|below|north|upwards|well|way|far|much|more|less|least|at|like|maybe|probably|something|somewhere|every|half|double|triple|twice|mid|high|low|big|good|great|decent|top|short|small|little|real|very|too|so|silly|stupid|crazy|serious|cheap|free|full|market|retail|cash|money|peanuts|pennies|nothing|parts|scrap|profit|room|space|college|tuition|school|personal|business|health|medical|financial|family|various|several|some|many|years|months|reasons?|no|not|any|all|as|in|on|by|to|if|when|other|another|new|different|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)\M)[a-z]+\M)$re$),
    ('seller-states-a-date', 'c2a49b17efbe8dae24c5a7b6c829e5c9', $re$|\mgot (?:it|her|him|(?:the|this|my)(?: [a-z0-9]+)?) (?:into|in to|back from|running|started|going|done|(?:re)?painted|resprayed|wrapped|accepted|registered|titled|insured|appraised|inspected|certified|smogged|serviced|repaired|fixed|tuned|detailed|restored|rebuilt)\M|\mfound (?:him|them|(?:the|my|a|our) (?:[a-z]+ )?(?:owner|buyer|seller|client|customer|friend|father|dad|brother|son)) (?:the|this|a)\M|\mfound (?:it|her|him|(?:the|this|my)(?: [a-z0-9]+)?) for (?:him|her|them|(?:the|my|a|our) (?:[a-z]+ )?(?:owner|buyer|seller|client|customer|friend|father|dad|brother|son))\M$re$)
  ) AS r (rule_key, body, refuse)
 WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body;

-- 6. The job, its budget, and the open count --------------------------------------------------------------------------------------------
DO $job$
BEGIN
  PERFORM cron.schedule(j.jobname, '1-59/10 * * * *', j.command) FROM cron.job j WHERE j.jobname = 'comment-ownership-walk' AND j.schedule <> '1-59/10 * * * *';
  IF EXISTS (SELECT 1 FROM public.job_registry j WHERE j.jobname = 'comment-ownership-walk' AND j.purpose IS DISTINCT FROM 'Files what people say in auction comments about having had the car, each as an observation on that car keyed to who said it. It is handed the comments that say so by contact-points-fill, which reads them all; what that job had gone past on 2026-12-31 it asks itself, once.') THEN
    PERFORM public.job_registry_set_budget('comment-ownership-walk', 9500, 10, 0.25, interval '1 day', 0.02,
      'read-only on production, 2026-12-31 06:17Z, five places in the table: 6,000 comments read from disk 0.5 to 0.8 s, the question 0.18 s more. A run ends with the batch that passes 5 s; six an hour, 21 hours a day, at most 760 s. When the 12 million comments it has left are read, only what it is handed.', 'migration 20261231121500_comments_read_once');
    UPDATE public.job_registry SET purpose = 'Files what people say in auction comments about having had the car, each as an observation on that car keyed to who said it. It is handed the comments that say so by contact-points-fill, which reads them all; what that job had gone past on 2026-12-31 it asks itself, once.' WHERE jobname = 'comment-ownership-walk';
  END IF;
  UPDATE public.job_registry SET purpose = 'Reads the public ads and auction comments already in the database for phone numbers and email addresses and files each with its page and car (contact_points). Once all are read it runs every ten minutes over what landed since. The one read of all comments: it also hands those that say who had the car to comment-ownership-walk.'
   WHERE jobname = 'contact-points-fill' AND purpose IS DISTINCT FROM 'Reads the public ads and auction comments already in the database for phone numbers and email addresses and files each with its page and car (contact_points). Once all are read it runs every ten minutes over what landed since. The one read of all comments: it also hands those that say who had the car to comment-ownership-walk.';
END $job$;

UPDATE public.done_checks SET expectation = 'Every auction comment is asked once whether its writer, not being the seller, had the car. Counted in days of landed comments not asked yet.',
  count_sql = $q$SELECT CASE WHEN w.done_at IS NULL THEN greatest(0, ceil(extract(epoch FROM least(w.landed_before, now()) - greatest(w.down_to, f.first_at)) / 86400)) ELSE 0 END
             + CASE WHEN p.done_at IS NULL THEN ceil(extract(epoch FROM least(p.landed_before, now()) - f.first_at) / 86400) ELSE 0 END AS left_n, ceil(extract(epoch FROM now() - f.first_at) / 86400) AS of_n
        FROM public.comment_walks w, public.contact_points_fill p, (SELECT min(c.created_at) AS first_at FROM public.auction_comments c) f WHERE w.reader = 'ownership' AND p.relation = 'auction_comments'$q$
 WHERE key = 'comments-read-for-who-had-the-car';
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
