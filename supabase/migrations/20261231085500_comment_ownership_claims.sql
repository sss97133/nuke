-- vehicle_observations: who says in public that they had a car, and when, filed on the car.
--
-- 20261231081500 reads one comment into the claims it makes (stated_ownership_claims). This file lands them, for every comment there is and
-- every one that comes, as ownership_claim_v1 rows (20261007020000): one observation a comment and relation, the speaker keyed by the
-- comment's own account, the words exact, the days the start and the end can lie between, trust T3, inferred.
--
-- WHAT IT ADDS
--   land_comment_ownership_claims(comment ids)   the writer. Reads those comments again and makes the rows say what the reader says now: a new
--       claim is inserted, one read otherwise is superseded by its successor, one no longer read is withdrawn, one whose comment went to
--       another car goes after it. The same comments a second time write nothing.
--   comment_walks, comment_ownership_walk(ms, n) where the reading stands, newest landed comment first, and the run that moves it on. Once
--       all are read it goes on over what landed since. Job comment-ownership-walk, every minute, then every ten.
--   comment_walk_waiting                         a comment that says something but cannot land yet, and what it waits for: a lot, a lot on the
--       same car, a speaker, a public car. Tried again every day.
--   trg_claims_follow_their_comment              when a merge, or the undo of one, moves a comment to another car, the comment is put on that
--       list, due at once, so its claim follows within one run. Three functions merge cars and only one of them moves such rows.
--   comment_ownership_check()                    the job's check of what it landed: sellers' dated claims beside what their own listing's
--       text says of the same lot (listing_observations seller.held).
-- WHAT IT CHANGES
--   guard_ownership_claim_update                 a claim may go to the car its comment stands under (validate_comment_observation_source, on
--       the same update, refuses any other). Before, only when merged_from_vehicle_id named the car it left, which the undo of a merge cannot say.
--   unmerge_vehicle                              leaves these claims to their comments: it moves observations before comments, and the comment
--       gate refuses that, which would stop the whole undo.
--   vehicle_observations.observer_id             its comment said UNUSED; this is the first writer that fills it.
--
-- MEASURED on production, read-only, 2026-12-31 03:49Z, with the query of this file, at three places in the table: 1,000 comments in 0.8 to 1.0 s
--   in a session of its own, 5,000 in one go in 3.4 to 5.0 s. A run reads 5,000 to 7,000, so the 25.6 million there are take three to four days at
--   one run a minute, the closing hours off.
--   The deployed reader beside the one its rules were measured with, on 3,045 comments read in place there: 2,454 claims, every column the same.
-- To read everything again after a rule changed:
--   UPDATE public.comment_walks SET down_to = '-infinity', landed_before = 'infinity', after_id = NULL, done_at = NULL WHERE reader = 'ownership';
-- Contract: supabase/sql/test_comment_ownership_claims.sql. Undo: supabase/rollbacks/20261231085500_comment_ownership_claims_down.sql
-- guardrail-allow(testimony-write): land_comment_ownership_claims: the one writer of ownership_claim_v1 rows, listed in AGENTS.md; both gates decide each row
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
DO $guard$
BEGIN
  IF to_regprocedure('public.stated_ownership_claims(text, date, boolean, integer)') IS NULL OR to_regprocedure('public.validate_ownership_claim()') IS NULL
     OR to_regprocedure('public.validate_comment_observation_source()') IS NULL OR to_regprocedure('public.auction_close_yield(text)') IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = 'ownership_relation' AND p.namespace = 'core' AND p.deprecated_at IS NULL) THEN
    RAISE EXCEPTION 'comment ownership claims: 20261231081500 (the reader and its key), 20261007020000 (the contract), the comment gate and auction_close_yield must be live first';
  END IF;
END $guard$;

-- 1. Where the reading of comments stands, and what waits -------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.comment_walks (
  reader text PRIMARY KEY CHECK (reader ~ '^[a-z][a-z_]*$'),
  pass_began timestamptz NOT NULL DEFAULT now(),
  down_to timestamptz NOT NULL DEFAULT '-infinity',
  landed_before timestamptz NOT NULL DEFAULT 'infinity',
  after_id uuid,
  read_n bigint NOT NULL DEFAULT 0,
  found_n bigint NOT NULL DEFAULT 0,
  landed_n bigint NOT NULL DEFAULT 0,
  last_landed uuid[] NOT NULL DEFAULT '{}',
  touched_at timestamptz,
  done_at timestamptz
);
COMMENT ON TABLE public.comment_walks IS 'Where a reader of auction_comments stands, one row a reader. It reads newest landed first (created_at down, id up), from landed_before / after_id to down_to, then again over what landed since. Set back down_to, landed_before, after_id and done_at and it reads everything again.';
COMMENT ON COLUMN public.comment_walks.reader IS 'Which reader: ownership is comment_ownership_walk().';
COMMENT ON COLUMN public.comment_walks.pass_began IS 'When the present pass began.';
COMMENT ON COLUMN public.comment_walks.down_to IS 'This pass ends here: -infinity on the first, then ten minutes before the last pass began.';
COMMENT ON COLUMN public.comment_walks.landed_before IS 'The next comment to read landed at this moment or before it; infinity between passes.';
COMMENT ON COLUMN public.comment_walks.after_id IS 'Of the comments that landed at that moment, those with a higher id are still to be read.';
COMMENT ON COLUMN public.comment_walks.read_n IS 'Comments looked at, bids included, over all passes.';
COMMENT ON COLUMN public.comment_walks.found_n IS 'Statements read in them, landed or not, over all passes.';
COMMENT ON COLUMN public.comment_walks.landed_n IS 'Observations it inserted, or made stand again.';
COMMENT ON COLUMN public.comment_walks.last_landed IS 'The last 500 of those, newest first, for its check.';
COMMENT ON COLUMN public.comment_walks.touched_at IS 'The last run.';
COMMENT ON COLUMN public.comment_walks.done_at IS 'When every comment had been read once.';

-- its key to auction_comments is added at the end of this file
CREATE TABLE IF NOT EXISTS public.comment_walk_waiting (
  reader text NOT NULL REFERENCES public.comment_walks (reader),
  comment_id uuid NOT NULL,
  waits_for text NOT NULL CHECK (waits_for IN ('lot', 'lot on the same car', 'speaker', 'public car', 'source', 'its claim to follow', 'the gate', 'the reader')),
  note text,
  since timestamptz NOT NULL DEFAULT now(),
  next_try timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (reader, comment_id)
);
CREATE INDEX IF NOT EXISTS comment_walk_waiting_comment ON public.comment_walk_waiting (comment_id);
CREATE INDEX IF NOT EXISTS comment_walk_waiting_due ON public.comment_walk_waiting (reader, next_try);
COMMENT ON TABLE public.comment_walk_waiting IS 'Comments a reader found something in that cannot land yet, or whose landed reading has to follow its comment to another car. Tried again at next_try; the row goes when it lands or when the words are read otherwise.';
COMMENT ON COLUMN public.comment_walk_waiting.reader IS 'Which reader: a row of comment_walks.';
COMMENT ON COLUMN public.comment_walk_waiting.comment_id IS 'The comment.';
COMMENT ON COLUMN public.comment_walk_waiting.waits_for IS 'What is missing: the comment has no lot, its lot is on another car, its author has no account row, its car is not public (or deleted), its site has no source row; or its claim still has to follow it; or a gate refused it, or the reader failed on it (note says why).';
COMMENT ON COLUMN public.comment_walk_waiting.note IS 'What the gate or the reader said, when one of them refused it.';
COMMENT ON COLUMN public.comment_walk_waiting.since IS 'When it was first set aside.';
COMMENT ON COLUMN public.comment_walk_waiting.next_try IS 'When it is due again: a day after the last try, ten minutes after a gate first refused it, at once when its comment moved.';

ALTER TABLE public.comment_walks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_walk_waiting ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.comment_walks, public.comment_walk_waiting FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.comment_walks, public.comment_walk_waiting TO service_role;
INSERT INTO public.comment_walks (reader) VALUES ('ownership') ON CONFLICT (reader) DO NOTHING;

-- 2. The writer -------------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.land_comment_ownership_claims(p_comments uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' SET "TimeZone" TO 'UTC'
AS $fn$
DECLARE
  c_method constant text := 'stated_ownership_claims_v1';
  c_property constant uuid := (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation' AND p.namespace = 'core' AND p.deprecated_at IS NULL);
  c_relations constant text[] := (SELECT array_agg(DISTINCT e.field_hint) FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation');
  -- the comments among these that wait now; one that a merge adds or renews from here on is left for the next run
  v_were constant tid[] := ARRAY(SELECT w.ctid FROM public.comment_walk_waiting w WHERE w.reader = 'ownership' AND w.comment_id = ANY (p_comments));
  v_n constant integer := cardinality(p_comments);
  r record;
  v_id uuid;
  v_waits text;
  v_why text;
  v_wait_for uuid[] := '{}';
  v_wait_what text[] := '{}';
  v_wait_why text[] := '{}';
  v_found integer := 0;
  v_moved integer := 0;
  v_superseded integer := 0;
  v_landed uuid[] := '{}';
  v_one jsonb;
  v_two jsonb;
BEGIN
  IF c_property IS NULL THEN
    RAISE EXCEPTION 'land_comment_ownership_claims: the key ownership_relation is not live' USING ERRCODE = '55000';
  END IF;
  PERFORM set_config('app.writer', 'comment-ownership-walk', true);
  FOR r IN
    WITH says AS MATERIALIZED (
      -- what the reader reads now
      SELECT c.id AS comment_id, k.relation, k.words,
             jsonb_strip_nulls(jsonb_build_object(
               'analysis_kind', 'comment_atom', 'is_inferred', true, 'claim_type', 'ownership_claim', 'claim_contract', 'ownership_claim_v1',
               'statement_kind', 'assertion', 'subject_scope', 'vehicle', 'trust_tier', 'T3', 'detector', 'stated_ownership_claims:' || k.rule_key,
               'ownership_relation', k.relation, 'relation_detail', k.relation_detail,
               'speaker_identity_id', c.external_identity_id, 'source_comment_id', c.id, 'source_lot_id', c.auction_event_id,
               'window_precision', k.window_precision, 'window_basis', k.window_basis, 'window_quote', k.window_quote,
               'window_start_earliest', k.start_earliest, 'window_start_latest', k.start_latest,
               'window_end_earliest', k.end_earliest, 'window_end_latest', k.end_latest,
               'window_length_days_min', k.days_min, 'window_length_days_max', k.days_max)) AS claim
        FROM unnest(p_comments) AS i (id)
        JOIN public.auction_comments c ON c.id = i.id
        LEFT JOIN public.vehicles v ON v.id = c.vehicle_id
       CROSS JOIN LATERAL public.stated_ownership_claims(c.comment_text, c.posted_at::date, c.is_seller IS TRUE, v.year) k
       WHERE c.posted_at IS NOT NULL AND c.comment_type IS DISTINCT FROM 'bid' AND c.bid_amount IS NULL AND public.may_state_ownership(c.comment_text)
    ), stands AS MATERIALIZED (
      -- what stands from these comments, on whichever car; one look in the index a comment, its names stand side by side there
      SELECT i.id AS comment_id, split_part(o.source_identifier, ':', 3) AS relation, o.id AS claim_id, o.vehicle_id AS on_car, o.content_hash AS hash
        FROM unnest(p_comments) AS i (id)
       CROSS JOIN LATERAL (SELECT array_agg('comment-ownership:' || i.id || ':' || x.relation) AS names FROM unnest(c_relations) AS x (relation)) n
        JOIN public.vehicle_observations o ON o.source_identifier = ANY (n.names) AND o.kind = 'comment' AND o.is_superseded IS NOT TRUE
    )
    SELECT c.id AS comment_id, c.vehicle_id, c.merged_from_vehicle_id, c.external_identity_id, c.posted_at, c.source_url, s.id AS source_id,
           'comment-ownership:' || c.id || ':' || coalesce(n.relation, t.relation) AS identifier, n.words, n.claim, h.hash, t.claim_id, t.on_car, t.hash AS standing,
           CASE WHEN v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL THEN 'public car'
                WHEN c.auction_event_id IS NULL THEN 'lot'
                WHEN lot.vehicle_id IS DISTINCT FROM c.vehicle_id THEN 'lot on the same car'
                WHEN c.external_identity_id IS NULL THEN 'speaker'
                WHEN s.id IS NULL THEN 'source' END AS waits_for
      FROM says n
      FULL JOIN stands t ON t.comment_id = n.comment_id AND t.relation = n.relation
      JOIN public.auction_comments c ON c.id = coalesce(n.comment_id, t.comment_id)
      LEFT JOIN public.vehicles v ON v.id = c.vehicle_id
      LEFT JOIN public.auction_events lot ON lot.id = c.auction_event_id
      LEFT JOIN public.observation_sources s ON s.slug = CASE c.platform WHEN 'cars_and_bids' THEN 'cars-and-bids' ELSE c.platform END
      -- the reading: who, on which lot, what words, what days; not which rule found it
     CROSS JOIN LATERAL (SELECT encode(sha256(convert_to((n.claim - 'detector')::text || n.words, 'UTF8')), 'hex') AS hash) h
     ORDER BY c.id, identifier
  LOOP
    v_found := v_found + (r.hash IS NOT NULL)::integer;
    CONTINUE WHEN r.hash = r.standing AND r.on_car = r.vehicle_id;
    v_waits := r.waits_for;
    v_why := NULL;
    IF v_waits IS NULL THEN
      BEGIN
        IF r.hash = r.standing THEN
          UPDATE public.vehicle_observations o SET vehicle_id = r.vehicle_id, merged_from_vehicle_id = r.merged_from_vehicle_id WHERE o.id = r.claim_id;
          v_moved := v_moved + 1;
        ELSE
          v_id := NULL;
          IF r.hash IS NOT NULL THEN
            INSERT INTO public.vehicle_observations (vehicle_id, observed_at, observed_at_basis, kind, source_id, source_url, source_identifier, observer_id, source_comment_id,
                property_id, content_text, content_hash, structured_data, confidence_score, extraction_method, analysis_deferred)
              VALUES (r.vehicle_id, r.posted_at, 'source_publication_time', 'comment', r.source_id, r.source_url, r.identifier, r.external_identity_id, r.comment_id,
                c_property, r.words, r.hash, r.claim, 0.60, c_method, true)
              ON CONFLICT (source_id, source_identifier, kind, content_hash) DO NOTHING RETURNING id INTO v_id;
            IF v_id IS NULL THEN
              -- read so once, then otherwise, and now so again: the first row stands again, unless it was not this reader that took it back
              UPDATE public.vehicle_observations o
                 SET is_superseded = false, superseded_by = NULL, superseded_at = NULL, processing_metadata = o.processing_metadata - 'read_otherwise', vehicle_id = r.vehicle_id,
                     merged_from_vehicle_id = CASE WHEN o.vehicle_id = r.vehicle_id THEN o.merged_from_vehicle_id ELSE r.merged_from_vehicle_id END
               WHERE o.source_id = r.source_id AND o.source_identifier = r.identifier AND o.kind = 'comment' AND o.content_hash = r.hash
                 AND o.is_superseded AND o.processing_metadata ->> 'read_otherwise' = c_method
              RETURNING o.id INTO v_id;
            END IF;
          END IF;
          IF r.claim_id IS NOT NULL THEN
            UPDATE public.vehicle_observations o
               SET is_superseded = true, superseded_by = v_id, superseded_at = now(), vehicle_id = r.vehicle_id,
                   processing_metadata = coalesce(o.processing_metadata, '{}'::jsonb) || jsonb_build_object('read_otherwise', c_method),
                   merged_from_vehicle_id = CASE WHEN o.vehicle_id = r.vehicle_id THEN o.merged_from_vehicle_id ELSE r.merged_from_vehicle_id END
             WHERE o.id = r.claim_id;
            v_superseded := v_superseded + 1;
          END IF;
          IF v_id IS NOT NULL THEN v_landed := v_landed || v_id; END IF;
        END IF;
      EXCEPTION WHEN check_violation OR foreign_key_violation OR not_null_violation OR lock_not_available OR deadlock_detected THEN
        GET STACKED DIAGNOSTICS v_why = MESSAGE_TEXT;
        v_waits := 'the gate';
      END;
    END IF;
    IF v_waits IS NOT NULL THEN
      v_wait_for := array_append(v_wait_for, r.comment_id);
      v_wait_what := array_append(v_wait_what, v_waits);
      v_wait_why := array_append(v_wait_why, v_why);
    END IF;
  END LOOP;
  -- Tried again in a day. A first refusal by a gate, sooner: it may be a merge that was under way.
  INSERT INTO public.comment_walk_waiting AS w (reader, comment_id, waits_for, note, next_try)
  SELECT DISTINCT ON (x.id) 'ownership', x.id, x.what, x.why, now() + CASE x.what WHEN 'the gate' THEN interval '10 minutes' ELSE interval '1 day' END
    FROM unnest(v_wait_for, v_wait_what, v_wait_why) AS x (id, what, why) ORDER BY x.id, x.what
  ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = EXCLUDED.note,
    next_try = CASE WHEN w.waits_for = EXCLUDED.waits_for THEN now() + interval '1 day' ELSE EXCLUDED.next_try END;
  DELETE FROM public.comment_walk_waiting w WHERE w.ctid = ANY (ARRAY(
    SELECT x.ctid FROM public.comment_walk_waiting x WHERE x.ctid = ANY (v_were) AND x.comment_id = ANY (p_comments) AND x.comment_id <> ALL (v_wait_for) FOR UPDATE SKIP LOCKED));
  RETURN jsonb_build_object('found', v_found, 'landed', to_jsonb(v_landed), 'moved', v_moved, 'superseded', v_superseded,
    'waiting', (SELECT count(DISTINCT x.id) FROM unnest(v_wait_for) AS x (id)));
EXCEPTION WHEN data_exception OR program_limit_exceeded THEN
  -- One text the reader cannot take does not hold up the others: halve until it stands alone, then set it aside with the reason.
  GET STACKED DIAGNOSTICS v_why = MESSAGE_TEXT;
  IF v_n = 1 THEN
    INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, note, next_try) VALUES ('ownership', p_comments[1], 'the reader', v_why, now() + interval '1 day')
      ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = EXCLUDED.note, next_try = EXCLUDED.next_try;
    RETURN jsonb_build_object('found', 0, 'landed', '[]'::jsonb, 'moved', 0, 'superseded', 0, 'waiting', 1);
  END IF;
  v_one := public.land_comment_ownership_claims(p_comments[1:v_n / 2]);
  v_two := public.land_comment_ownership_claims(p_comments[v_n / 2 + 1:v_n]);
  RETURN jsonb_build_object('found', (v_one ->> 'found')::integer + (v_two ->> 'found')::integer, 'landed', (v_one -> 'landed') || (v_two -> 'landed'),
    'moved', (v_one ->> 'moved')::integer + (v_two ->> 'moved')::integer, 'superseded', (v_one ->> 'superseded')::integer + (v_two ->> 'superseded')::integer,
    'waiting', (v_one ->> 'waiting')::integer + (v_two ->> 'waiting')::integer);
END
$fn$;
COMMENT ON FUNCTION public.land_comment_ownership_claims(uuid[]) IS
  'The only writer of ownership_claim_v1 rows. Reads the named comments with stated_ownership_claims and makes vehicle_observations say the same: inserts, supersedes, withdraws, and moves a claim after its comment. One observation a comment and relation (source_identifier comment-ownership:<comment>:<relation>); content_hash is the reading, so the same reading writes nothing. What cannot land goes to comment_walk_waiting.';

-- 3. The run ----------------------------------------------------------------------------------------------------------------------------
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

-- 4. A claim stays with its comment -----------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.claims_follow_their_comment() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
BEGIN
  INSERT INTO public.comment_walk_waiting (reader, comment_id, waits_for, next_try)
  SELECT 'ownership', NEW.id, 'its claim to follow', now()
   WHERE EXISTS (SELECT 1 FROM public.vehicle_observations o
                  WHERE o.vehicle_id = OLD.vehicle_id AND o.is_superseded = false AND o.source_comment_id = NEW.id
                    AND o.property_id = (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation'))
  ON CONFLICT (reader, comment_id) DO UPDATE SET waits_for = EXCLUDED.waits_for, note = NULL, next_try = EXCLUDED.next_try;
  RETURN NULL;
END
$fn$;
COMMENT ON FUNCTION public.claims_follow_their_comment() IS 'A comment moved to another car: if an ownership claim was read from it, the comment is due again at once, and land_comment_ownership_claims moves the claim after it. Trigger trg_claims_follow_their_comment on auction_comments.';

CREATE OR REPLACE FUNCTION public.guard_ownership_claim_update() RETURNS trigger
LANGUAGE plpgsql SET search_path TO ''
AS $fn$
DECLARE
  -- Supersession and processing state may change. The row may go to the car its comment stands under, or be relinked by a merge.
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
  -- With a source comment, validate_comment_observation_source runs on the same update and refuses a car the comment does not stand under.
  IF NEW.vehicle_id IS DISTINCT FROM OLD.vehicle_id AND (OLD.source_comment_id IS NOT NULL OR NEW.merged_from_vehicle_id IS NOT DISTINCT FROM OLD.vehicle_id) THEN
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
  'Immutability guard for ownership claims (contract ownership_claim_v1). An update may change only supersession and processing state (is_superseded, superseded_by, superseded_at, is_processed, processing_metadata, rank), or the car: to the one its source comment stands under (validate_comment_observation_source checks which, on the same update), or to a merge primary, merged_from_vehicle_id naming the car it left. No row becomes a claim by update. Refusals are check_violation (23514), which the merge writers count and skip.';

-- The undo of a merge moves observations first and comments last. These rows come back with their comment instead.
DO $unmerge$
DECLARE
  c_was constant text := 'WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id;
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;';
  c_is constant text := 'WHERE vehicle_id = v_primary_id AND merged_from_vehicle_id = v_dup_id
     AND NOT (source_comment_id IS NOT NULL AND structured_data ? ''ownership_relation'');  -- trg_claims_follow_their_comment brings those back
  GET DIAGNOSTICS v_observations_returned = ROW_COUNT;';
  v_def text := pg_get_functiondef('public.unmerge_vehicle(uuid, text)'::regprocedure);
BEGIN
  IF strpos(v_def, c_is) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_was, ''))) IS DISTINCT FROM length(c_was) THEN
    RAISE EXCEPTION 'unmerge_vehicle: the lines that move observations back do not stand there exactly once; read them again' USING ERRCODE = '55000';
  END IF;
  EXECUTE replace(v_def, c_was, c_is);
END $unmerge$;

-- 5. The check --------------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.comment_ownership_check() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$
  WITH w AS (SELECT * FROM public.comment_walks x WHERE x.reader = 'ownership'
  ), seller AS (
    -- the seller's words in a comment beside the seller's words in the listing, for the same lot
    SELECT CASE WHEN h.from_day <= c.latest AND h.to_day >= c.earliest THEN 'agree'
                WHEN h.from_day <= c.latest + 396 AND h.to_day >= c.earliest - 396 THEN 'near'
                ELSE 'differ' END AS verdict
      FROM w
     CROSS JOIN LATERAL unnest(w.last_landed) AS x (id)
      JOIN public.vehicle_observations o ON o.id = x.id AND o.is_superseded = false AND o.structured_data ->> 'ownership_relation' = 'owner_current' AND o.structured_data ? 'window_start_latest'
     CROSS JOIN LATERAL (SELECT (o.structured_data ->> 'window_start_earliest')::date AS earliest, (o.structured_data ->> 'window_start_latest')::date AS latest) c
     -- by the lot: with the bare key the planner, which has never seen this kind counted, reads every seller.held row there is for each claim
     CROSS JOIN LATERAL (SELECT min(l.value_from) AS from_day, max(l.value_to) AS to_day FROM public.listing_observations l
                          WHERE l.auction_event_id = (o.structured_data ->> 'source_lot_id')::uuid AND l.type_key || '' = 'seller.held' AND l.read_id IS NULL) h
     WHERE h.from_day IS NOT NULL
  ), n AS (
    SELECT count(*) FILTER (WHERE s.verdict = 'agree') AS agree, count(*) FILTER (WHERE s.verdict = 'near') AS near, count(*) FILTER (WHERE s.verdict = 'differ') AS differ, count(*) AS of_n FROM seller s
  ), waits AS (
    SELECT coalesce(jsonb_object_agg(q.waits_for, q.n), '{}'::jsonb) AS by_reason, coalesce(sum(q.n) FILTER (WHERE q.waits_for IN ('the gate', 'the reader')), 0) AS refused
      FROM (SELECT z.waits_for, count(*) AS n FROM public.comment_walk_waiting z WHERE z.reader = 'ownership' GROUP BY 1) q
  ), says AS (
    SELECT CASE WHEN w.touched_at IS NULL OR w.touched_at < now() - interval '6 hours' THEN 'no run in six hours'
                WHEN waits.refused > greatest(20, w.found_n / 20) THEN 'the gates refuse, or the reader fails on, more than one in twenty'
                WHEN n.agree + n.near < 0.8 * n.of_n AND n.of_n >= 40 THEN 'sellers and their own listings disagree on when they got the car' END AS wrong
      FROM w, n, waits
  )
  SELECT jsonb_build_object(
    'status', CASE WHEN says.wrong IS NOT NULL THEN 'failed' WHEN n.of_n < 40 THEN 'partial' ELSE 'passed' END,
    'reason', coalesce(says.wrong, CASE WHEN n.of_n < 40 THEN 'fewer than 40 of the last 500 claims have their own listing read for the same thing' END),
    'read', w.read_n, 'found', w.found_n, 'landed', w.landed_n, 'read_down_to', w.landed_before, 'done_at', w.done_at, 'waiting', waits.by_reason,
    'sellers_beside_their_listing', jsonb_build_object('of', n.of_n, 'agree', n.agree, 'within_13_months', n.near, 'differ', n.differ))
    FROM w, n, waits, says
$fn$;
COMMENT ON FUNCTION public.comment_ownership_check() IS
  'What the ownership reader has done and whether it can be trusted: of its last 500 claims, the sellers who date their own start beside what their listing says of the same lot (listing_observations seller.held). passed: 40 or more such pairs, at least 80 in 100 the same or within 13 months. Measured before it ran, 2026-12-30: 94 in 100 of 1,129.';

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.land_comment_ownership_claims(uuid[])', 'public.comment_ownership_walk(integer, integer)', 'public.comment_ownership_check()',
    'public.claims_follow_their_comment()'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $acl$;

COMMENT ON COLUMN public.vehicle_observations.observer_id IS
  'Who made the observation, as a foreign key to external_identities.id: the person or account on the source platform, such as a comment author. Filled by land_comment_ownership_claims (the account of the comment a claim was read from; validate_ownership_claim checks it is that comment''s own); reattribute_observation(), demote_observation_to_user() and reassign_observation_subject() copy it to the successor row. Empty on every other row: older comment and bid authors sit in structured_data.author_username as text. Unit: none. Grain: one observation. Clock: n/a.';

-- 6. The job ----------------------------------------------------------------------------------------------------------------------------
DO $job$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job j WHERE j.jobname = 'comment-ownership-walk') THEN
    PERFORM cron.schedule('comment-ownership-walk', '* * * * *',
      $cmd$SET client_min_messages = error; SET lock_timeout = '2s'; SELECT public.comment_ownership_walk() WHERE NOT public.auction_close_yield('comment-ownership-walk');$cmd$);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry j WHERE j.jobname = 'comment-ownership-walk') THEN
    PERFORM public.job_registry_register('comment-ownership-walk', 'skylar',
      'Reads auction comments, newest landed first, for people who say they had the car and when, and files each as an observation on that car keyed to who said it. Once all are read it runs every ten minutes over what landed since.',
      9500, 60, 0.25, interval '1 day', 0.12,
      'read-only on production, 2026-12-31 03:49Z, with the query of this migration: 5,000 comments in 3.4 to 5.0 s. A run ends with the batch that passes 5 s, so after 5 to 7 s; 60 runs an hour for 21 hours a day until every comment has been read once, at most 8,800 s or 0.10 of the day the governor counts by; 6 an hour from then on',
      'migration 20261231085500_comment_ownership_claims', false, 5, 'supabase/migrations/20261231085500_comment_ownership_claims.sql');
  END IF;
  -- It steps aside while auctions close, like the other walks.
  UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["comment-ownership-walk"]'::jsonb)
   WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array' AND NOT (config_value -> 'jobs') ? 'comment-ownership-walk';
END $job$;

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('comments-read-for-who-had-the-car', 'Every auction comment is read for people who say they had the car, and when. Counted in days of landed comments not read yet, from comment_walks.',
   'migration 20261231085500', 3,
   $q$SELECT CASE WHEN w.done_at IS NULL THEN ceil(extract(epoch FROM least(w.landed_before, now()) - f.first_at) / 86400) ELSE 0 END AS left_n, ceil(extract(epoch FROM now() - f.first_at) / 86400) AS of_n
        FROM public.comment_walks w, (SELECT min(c.created_at) AS first_at FROM public.auction_comments c) f WHERE w.reader = 'ownership'$q$)
ON CONFLICT (key) DO UPDATE SET closed_at = NULL, closed_reason = NULL WHERE done_checks.closed_reason = 'The migration that added it was rolled back.';

-- 7. Last, because both hold auction_comments until the commit: the key of the waiting list to its comments, and the trigger -------------
DO $comments$
BEGIN
  -- The table is written all day: short tries for its lock, so nothing queues behind this one for long.
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      LOCK TABLE public.auction_comments IN SHARE ROW EXCLUSIVE MODE;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(0.5);
    END;
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = 'public.comment_walk_waiting'::regclass AND k.conname = 'comment_walk_waiting_comment_id_fkey') THEN
    ALTER TABLE public.comment_walk_waiting ADD CONSTRAINT comment_walk_waiting_comment_id_fkey FOREIGN KEY (comment_id) REFERENCES public.auction_comments (id) ON DELETE CASCADE;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger t WHERE t.tgrelid = 'public.auction_comments'::regclass AND t.tgname = 'trg_claims_follow_their_comment') THEN
    CREATE TRIGGER trg_claims_follow_their_comment AFTER UPDATE OF vehicle_id ON public.auction_comments
      FOR EACH ROW WHEN (OLD.vehicle_id IS DISTINCT FROM NEW.vehicle_id) EXECUTE FUNCTION public.claims_follow_their_comment();
  END IF;
END $comments$;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;
