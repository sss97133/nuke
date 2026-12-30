-- A photograph whose site stops serving it is taken out, whatever the site answers.
-- Of the 18 dead pictures the St Barth list showed on 2026-12-30, 11 answered 404 or 410, which the weekly check drops at once.
-- Six answered 400, 401 or 403, or did not answer at all. The check called that "no word" and would have kept them for good.
-- Now a photo the check has loaded before, and has not loaded for two weeks, is taken out. It comes back by itself when it loads again.
-- A photo the check has never loaded stays: its site may refuse this server and serve a phone. The done_checks row sbh-place-photos-load counts it.
-- The check also clears the bodies of its own answers in net._http_response once it has read them: they are picture bytes in a text column.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE island.place_photo_check DROP CONSTRAINT place_photo_check_answer_check;
ALTER TABLE island.place_photo_check ADD CONSTRAINT place_photo_check_answer_check
  CHECK (answer IN ('works', 'gone', 'too heavy', 'no word', 'lost'));
COMMENT ON TABLE island.place_photo_check IS
  'The last question the weekly check asked about each photo address (request_id in net._http_response, kept there for six hours without its body) and what came back. no word: refused, broken or silent; it proves nothing and changes nothing. lost: no word, for a photo this check had loaded before and has not loaded for two weeks; it is taken out.';

CREATE OR REPLACE FUNCTION public.island_check_place_photos() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  c_job constant text := 'island-check-place-photos';
  c_most_large constant int := 600000; c_most_small constant int := 120000;
  c_at_once constant int := 4; -- questions open at one site
  v_began timestamptz := clock_timestamp();
  v_asked int; v_open int; v_all int; v_works int; v_drop int; v_heavy int; v_silent int; v_lost int; v_back int; v_held boolean; v_quiet jsonb; v_reading jsonb;
BEGIN
  IF NOT pg_catalog.pg_try_advisory_xact_lock(pg_catalog.hashtext('island.place_photo')) THEN
    RETURN jsonb_build_object('waiting', 'another run or a landing holds the photos');
  END IF;

  -- 1. what came back; ten minutes without an answer is an answer
  UPDATE island.place_photo_check c
     SET heard_at = v_began, status = r.status_code, bytes = r.size,
         answer = island.photo_answer(r.status_code, r.content_type, r.size, CASE c.copy WHEN 'large' THEN c_most_large ELSE c_most_small END)
    FROM (SELECT q.photo_id, q.copy, h.status_code, h.content_type,
                 CASE WHEN h.status_code = 206 THEN substring((SELECT e.value FROM jsonb_each_text(h.headers) e WHERE lower(e.key) = 'content-range' LIMIT 1) FROM '/([0-9]{1,12})$')
                      ELSE substring((SELECT e.value FROM jsonb_each_text(h.headers) e WHERE lower(e.key) = 'content-length' LIMIT 1) FROM '^[0-9]{1,12}$') END::bigint AS size
            FROM island.place_photo_check q JOIN net._http_response h ON h.id = q.request_id
           WHERE q.heard_at IS NULL) r
   WHERE c.photo_id = r.photo_id AND c.copy = r.copy;
  UPDATE island.place_photo_check SET heard_at = v_began, answer = 'no word'
   WHERE heard_at IS NULL AND asked_at < v_began - interval '10 minutes';
  -- pg_net keeps a body as text, and a picture's bytes are not valid text: a job that reads everybody's answers can fail on them
  -- (web_call_refusals_fold, on Postgres 17.8 and later). These are ours and have been heard, so their bodies go.
  UPDATE net._http_response h SET content = NULL
    FROM island.place_photo_check c
   WHERE h.id = c.request_id AND c.heard_at = v_began AND h.content IS NOT NULL;

  -- 2. ask on, a few at a time at each site: every large copy, and the small one a list draws
  WITH address AS (
    SELECT f.photo_id, 'large' AS copy, f.url FROM island.place_photo f WHERE f.ord IS NOT NULL
    UNION ALL
    SELECT s.photo_id, 'small', s.thumb_url
      FROM (SELECT DISTINCT ON (f.place_id) f.photo_id, f.thumb_url FROM island.place_photo f
             WHERE f.ord IS NOT NULL AND f.gone_at IS NULL ORDER BY f.place_id, f.ord) s
     WHERE s.thumb_url IS NOT NULL
  ), state AS (
    SELECT a.*, lower(substring(a.url FROM '^https://([^/:?#]+)')) AS host, c.heard_at IS NULL AND c.photo_id IS NOT NULL AS open,
           c.photo_id IS NULL OR c.asked_at < v_began - interval '1 day' AS due
      FROM address a LEFT JOIN island.place_photo_check c ON c.photo_id = a.photo_id AND c.copy = a.copy
  ), turn AS (
    SELECT s.*, row_number() OVER (PARTITION BY s.host, s.due ORDER BY s.copy DESC, s.photo_id)
                + count(*) FILTER (WHERE s.open AND NOT s.due) OVER (PARTITION BY s.host) AS place_in_line
      FROM state s
  )
  INSERT INTO island.place_photo_check AS c (photo_id, copy, request_id, asked_at)
  SELECT t.photo_id, t.copy,
         net.http_get(url := t.url, headers := '{"User-Agent": "photo-check/1.0", "Accept": "*/*", "Range": "bytes=0-0"}'::jsonb, timeout_milliseconds := 15000),
         v_began
    FROM turn t WHERE t.due AND t.place_in_line <= c_at_once
  ON CONFLICT (photo_id, copy) DO UPDATE SET request_id = EXCLUDED.request_id, asked_at = EXCLUDED.asked_at,
    heard_at = NULL, status = NULL, bytes = NULL, answer = NULL, applied_at = NULL;
  GET DIAGNOSTICS v_asked = ROW_COUNT;
  SELECT count(*) INTO v_open FROM island.place_photo_check WHERE heard_at IS NULL;
  IF v_asked + v_open > 0 THEN RETURN jsonb_build_object('asked', v_asked, 'open', v_open); END IF;
  IF NOT EXISTS (SELECT 1 FROM island.place_photo_check WHERE applied_at IS NULL) THEN RETURN jsonb_build_object('due', 0); END IF;

  -- 3. every address has been asked: judge them together
  -- No word proves nothing by itself: a site may refuse this server and serve a phone. A photo this check has loaded since it was read,
  -- and has not loaded for two weeks, is lost.
  UPDATE island.place_photo_check c SET answer = 'lost'
    FROM island.place_photo f
   WHERE f.photo_id = c.photo_id AND c.applied_at IS NULL AND c.copy = 'large' AND c.answer = 'no word'
     AND f.loaded_at > f.read_at AND f.loaded_at < v_began - interval '13 days';
  SELECT count(*), count(*) FILTER (WHERE c.answer = 'works'),
         count(*) FILTER (WHERE c.answer IN ('gone', 'too heavy', 'lost') AND f.gone_at IS NULL),
         count(*) FILTER (WHERE c.answer = 'too heavy'), count(*) FILTER (WHERE c.answer IN ('no word', 'lost')),
         count(*) FILTER (WHERE c.answer = 'lost' AND f.gone_at IS NULL),
         count(*) FILTER (WHERE c.answer = 'works' AND f.gone_at IS NOT NULL),
         jsonb_agg(DISTINCT lower(substring(f.url FROM '^https://([^/:?#]+)'))) FILTER (WHERE c.answer IN ('no word', 'lost'))
    INTO v_all, v_works, v_drop, v_heavy, v_silent, v_lost, v_back, v_quiet
    FROM island.place_photo_check c JOIN island.place_photo f ON f.photo_id = c.photo_id
   WHERE c.applied_at IS NULL AND c.copy = 'large' AND f.ord IS NOT NULL;
  v_held := v_drop > greatest(5, v_all / 10);
  IF NOT v_held THEN
    UPDATE island.place_photo f
       SET loaded_at = CASE c.answer WHEN 'works' THEN c.heard_at ELSE f.loaded_at END,
           bytes = CASE c.answer WHEN 'works' THEN coalesce(c.bytes::int, f.bytes) ELSE f.bytes END,
           gone_at = CASE c.answer WHEN 'works' THEN NULL WHEN 'no word' THEN f.gone_at ELSE coalesce(f.gone_at, c.heard_at) END,
           gone_why = CASE c.answer WHEN 'works' THEN NULL WHEN 'no word' THEN f.gone_why
                                    WHEN 'too heavy' THEN 'weighs ' || c.bytes || ' bytes'
                                    WHEN 'lost' THEN coalesce(f.gone_why, 'no word since ' || to_char(f.loaded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) ELSE 'answered ' || c.status || ' without a picture' END
      FROM island.place_photo_check c
     WHERE c.photo_id = f.photo_id AND c.copy = 'large' AND c.applied_at IS NULL AND f.ord IS NOT NULL;
    UPDATE island.place_photo f
       SET thumb_gone_at = CASE c.answer WHEN 'works' THEN NULL WHEN 'no word' THEN f.thumb_gone_at ELSE coalesce(f.thumb_gone_at, c.heard_at) END
      FROM island.place_photo_check c
     WHERE c.photo_id = f.photo_id AND c.copy = 'small' AND c.applied_at IS NULL AND f.ord IS NOT NULL;
  END IF;
  UPDATE island.place_photo_check SET applied_at = v_began WHERE applied_at IS NULL;

  v_reading := jsonb_strip_nulls(jsonb_build_object(
    'status', CASE WHEN v_held OR v_silent > v_all / 3 THEN 'failed' ELSE 'passed' END,
    'why', CASE WHEN v_held THEN 'too many photos dead at once: nothing was dropped' WHEN v_silent > v_all / 3 THEN 'more than a third of the photos gave no word' END,
    'photos', v_all, 'works', v_works, 'dropped', CASE WHEN v_held THEN 0 ELSE v_drop END, 'dead_or_heavy', v_drop, 'too_heavy', v_heavy,
    'no_word', v_silent, 'lost', v_lost, 'back', v_back, 'sites_without_a_word', v_quiet));
  INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES (c_job, v_reading, clock_timestamp(), (extract(epoch FROM clock_timestamp() - v_began) * 1000)::int, v_began, interval '7 days', interval '8 days')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;

COMMIT;
