-- A place's page in the St Barth app opens on a real photograph of that place, and a beach's on one of that beach.
--
-- WHY. v_island_place.image was the first picture a crawl had found on a place's site. Of its 96 addresses on 2026-12-30,
-- 18 no longer loaded, and of the 78 that did only 13 were surely a photograph of that place: the others showed a logo, a
-- product, a campaign or another branch, and one weighed 5.3 MB. Nothing noticed when a picture died. A picture is now a
-- row that somebody looked at, with its size and the day it last loaded.
--
-- WHAT.
--   island.place_photo        one row per picture: up to 8 shown per place in order, the others with the reason they are left out.
--   island.place_site_read    what a place's own site gave when it was read for photographs; a refusal is an answer too.
--   island.place_photo_check  the last question asked about each address, and what came back.
--   public.island_land_place_photos(jsonb)   the one writer of the first two: it names every row it refuses and drops none silently.
--   public.island_land_place_about(jsonb)    the writer of island.place_about, which only a migration could fill so far.
--   public.island_check_place_photos()       every Monday: asks each address for one byte, takes the dead and the heavy ones out,
--                                            brings back those that load again. Many deaths at once are taken for a fault
--                                            of ours: nothing is dropped and the output check fails.
--   public.v_island_place     + photos, photo_thumb, photo_credit at the end. image is the first of photos, or null.
--   public.v_island_beach     + photos, photo_thumb, photo_credit, position_credit at the end.
-- Colombier Beach gets its point from OpenStreetMap, whose licence asks for the credit in position_credit.
-- The pictures themselves are landed through the writer: this repository is public. Contract: supabase/sql/test_island_place_photo_kept.sql
-- UNDO: re-run the two CREATE VIEW statements of 20261225100100 and 20261225100200 after dropping the views, unschedule the job.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.place_site_read (
  org_id  uuid PRIMARY KEY REFERENCES public.organizations (id) ON DELETE CASCADE,
  site    text NOT NULL CHECK (site ~ '^[a-z0-9.-]+$'),
  outcome text NOT NULL CHECK (outcome IN ('photos', 'no photo', 'refused', 'no answer', 'leads elsewhere')),
  note    text CHECK (btrim(note) <> ''),
  read_at timestamptz NOT NULL
);
COMMENT ON TABLE island.place_site_read IS
  'What a St Barth place''s own site gave when it was read for photographs, once and politely. refused: robots.txt or the server said no, and it is left alone. no photo: its pages show none of this place. leads elsewhere: the address opens somebody else''s site.';

-- guardrail-allow(center-key-fk): island.place_photo.photo_id: this table's own row number, counted here; it names no vehicle photo, and vehicle_images holds none of these
CREATE TABLE island.place_photo (
  photo_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  org_id      uuid REFERENCES public.organizations (id) ON DELETE CASCADE,
  beach       text REFERENCES island.beach (slug) ON DELETE CASCADE,
  place_id    text NOT NULL GENERATED ALWAYS AS (coalesce('org:' || org_id::text, 'beach:' || beach)) STORED,
  url         text NOT NULL,
  thumb_url   text,
  ord         smallint CHECK (ord BETWEEN 1 AND 8),
  left_out    text CHECK (btrim(left_out) <> ''),
  width       integer,
  height      integer,
  bytes       integer,
  thumb_bytes integer,
  page_url    text CHECK (page_url ~ '^https?://[!-~]+$'),
  site        text GENERATED ALWAYS AS (regexp_replace(lower(substring(page_url FROM '^https?://([^/:?#]+)')), '^www\.', '')) STORED,
  author      text CHECK (btrim(author) <> ''),
  licence     text CHECK (licence ~ '^(CC0|Public domain|CC BY(-SA)? [1-4]\.[0-9])'),
  licence_url text CHECK (licence_url ~ '^https?://[!-~]+$'),
  read_at     timestamptz NOT NULL,
  loaded_at   timestamptz,
  gone_at     timestamptz,
  gone_why    text,
  thumb_gone_at timestamptz,
  CONSTRAINT place_photo_one_place CHECK (num_nonnulls(org_id, beach) = 1),
  CONSTRAINT place_photo_shown_or_reason CHECK ((ord IS NULL) = (left_out IS NOT NULL)),
  CONSTRAINT place_photo_shown_is_measured CHECK (ord IS NULL OR (
    url ~ '^https://[!-~]+$' AND url !~* 'airbnb|muscache|wimco' AND num_nulls(page_url, loaded_at, width, height, bytes) = 0
    AND least(width, height) >= 250 AND bytes BETWEEN 1 AND 600000
    AND (thumb_url IS NULL) = (thumb_bytes IS NULL)
    AND (thumb_url IS NULL OR (thumb_url ~ '^https://[!-~]+$' AND thumb_bytes BETWEEN 1 AND 120000)))),
  CONSTRAINT place_photo_beach_is_licensed CHECK (ord IS NULL OR beach IS NULL OR num_nulls(author, licence, licence_url) = 0),
  CONSTRAINT place_photo_gone_says_why CHECK ((gone_at IS NULL) = (gone_why IS NULL)),
  UNIQUE (place_id, ord),
  UNIQUE (place_id, url)
);
CREATE UNIQUE INDEX place_photo_stands_for_one ON island.place_photo (url) WHERE ord IS NOT NULL;
COMMENT ON TABLE island.place_photo IS
  'Photographs of St Barth''s places and beaches, chosen by eye: an editor''s choice, not a fact about the place. ord 1 stands for it. Written by island_land_place_photos() only; island_check_place_photos() sets loaded_at and the gone columns.';
COMMENT ON COLUMN island.place_photo.left_out IS 'Why a picture is not shown: not this place, a logo, too heavy, replaced. Kept so that nobody adds it again.';
COMMENT ON COLUMN island.place_photo.page_url IS 'The page the picture was seen on; its site is the credit.';
COMMENT ON COLUMN island.place_photo.loaded_at IS 'When the large copy was last seen to load, as a phone loads it.';
COMMENT ON COLUMN island.place_photo.gone_at IS 'When a check found that it no longer loads, or weighs too much for a phone (gone_why). It comes back by itself if a later check loads it.';

CREATE TABLE island.place_photo_check (
  photo_id   bigint NOT NULL REFERENCES island.place_photo (photo_id) ON DELETE CASCADE,
  copy       text NOT NULL CHECK (copy IN ('large', 'small')),
  request_id bigint NOT NULL,
  asked_at   timestamptz NOT NULL,
  heard_at   timestamptz,
  status     integer,
  bytes      bigint,
  answer     text CHECK (answer IN ('works', 'gone', 'too heavy', 'no word')),
  applied_at timestamptz,
  PRIMARY KEY (photo_id, copy),
  CHECK ((heard_at IS NULL) = (answer IS NULL))
);
COMMENT ON TABLE island.place_photo_check IS
  'The last question the weekly check asked about each photo address (request_id in net._http_response, kept there for six hours) and what came back. no word: refused, broken or silent; it proves nothing and changes nothing.';

DO $rights$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['place_site_read', 'place_photo', 'place_photo_check'] LOOP
    EXECUTE format('ALTER TABLE island.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON island.%I FROM PUBLIC, anon, authenticated, service_role', t);
    EXECUTE format('GRANT SELECT ON island.%I TO service_role', t);
  END LOOP;
END
$rights$;

-- What a server's answer says about a picture. A page in the picture's place is a dead picture, whatever its status.
CREATE FUNCTION island.photo_answer(p_status integer, p_type text, p_bytes bigint, p_most integer) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
  SELECT CASE WHEN p_status IN (404, 410) THEN 'gone'
              WHEN p_status IS NULL OR p_status NOT IN (200, 206) THEN 'no word'
              WHEN p_type ~* '^(text/|application/(json|xml|xhtml))' OR p_bytes = 0 THEN 'gone'
              WHEN p_bytes > p_most THEN 'too heavy'
              ELSE 'works' END
$$;

CREATE FUNCTION public.island_land_place_photos(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_listed uuid[]; v_place jsonb; v_pic jsonb; v_id text; v_org uuid; v_beach text; v_read timestamptz; v_why text;
  v_good jsonb; v_urls text[]; v_refused jsonb := '[]';
  v_places int := 0; v_shown int := 0; v_left int := 0;
BEGIN
  IF jsonb_typeof(p -> 'places') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'places must be a list'; END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtext('island.place_photo'));
  SELECT coalesce(array_agg(l.org_id), '{}') INTO v_listed FROM public.v_island_place l;

  FOR v_place IN SELECT e FROM jsonb_array_elements(p -> 'places') e LOOP
    v_id := v_place ->> 'place'; v_org := NULL; v_beach := NULL; v_good := '[]'; v_urls := '{}';
    IF v_id LIKE 'org:%' THEN
      v_org := CASE WHEN pg_input_is_valid(substr(v_id, 5), 'uuid') THEN substr(v_id, 5)::uuid END;
      IF v_org <> ALL (v_listed) THEN v_org := NULL; END IF;
    ELSE
      SELECT b.slug INTO v_beach FROM island.beach b WHERE 'beach:' || b.slug = v_id;
    END IF;
    v_read := (v_place ->> 'read_at')::timestamptz;
    v_why := CASE WHEN num_nonnulls(v_org, v_beach) = 0 THEN 'not in the list of places or beaches'
                  WHEN v_read IS NULL OR v_read > now() + interval '5 minutes' THEN 'no day it was read, or a day to come' END;
    IF v_why IS NOT NULL THEN
      v_refused := v_refused || jsonb_build_object('place', v_id, 'why', v_why);
      CONTINUE;
    END IF;

    FOR v_pic IN SELECT e FROM jsonb_array_elements(coalesce(v_place -> 'photos', '[]')) e LOOP
      v_why := CASE
        WHEN coalesce(v_pic ->> 'url', '') !~ '^https://[!-~]+$' THEN 'not a plain https address'
        WHEN concat_ws(' ', v_pic ->> 'url', v_pic ->> 'thumb_url', v_pic ->> 'page_url') ~* 'airbnb|muscache|wimco' THEN 'a site we never show'
        WHEN coalesce(v_pic ->> 'page_url', '') !~ '^https?://[!-~]+$' THEN 'no page it was seen on'
        WHEN coalesce((v_pic ->> 'bytes')::int, 0) NOT BETWEEN 1 AND 600000 THEN 'over 600 kB, or never weighed'
        WHEN coalesce(least((v_pic ->> 'width')::int, (v_pic ->> 'height')::int), 0) < 250
          OR num_nulls(v_pic ->> 'width', v_pic ->> 'height') > 0 THEN 'under 250 pixels, or never measured'
        WHEN v_pic ->> 'thumb_url' IS NOT NULL AND (v_pic ->> 'thumb_url' !~ '^https://[!-~]+$'
          OR coalesce((v_pic ->> 'thumb_bytes')::int, 0) NOT BETWEEN 1 AND 120000) THEN 'small copy over 120 kB, never weighed or not https'
        WHEN v_beach IS NOT NULL AND (coalesce(v_pic ->> 'licence', '') !~ '^(CC0|Public domain|CC BY(-SA)? [1-4]\.[0-9])'
          OR coalesce(btrim(v_pic ->> 'author'), '') = '' OR coalesce(v_pic ->> 'licence_url', '') !~ '^https?://[!-~]+$')
          THEN 'no author, or no licence that allows reuse'
        WHEN v_pic ->> 'url' = ANY (v_urls) THEN 'twice in this list'
        WHEN EXISTS (SELECT 1 FROM island.place_photo s WHERE s.url = v_pic ->> 'url' AND s.ord IS NOT NULL AND s.place_id <> v_id)
          THEN 'stands for another place'
        WHEN cardinality(v_urls) = 8 THEN 'a ninth photo' END;
      IF v_why IS NULL THEN
        v_good := v_good || v_pic; v_urls := v_urls || (v_pic ->> 'url');
      ELSE
        v_refused := v_refused || jsonb_build_object('place', v_id, 'url', v_pic ->> 'url', 'why', v_why);
      END IF;
    END LOOP;

    IF v_org IS NOT NULL AND v_place ->> 'outcome' IS NOT NULL THEN
      INSERT INTO island.place_site_read AS s (org_id, site, outcome, note, read_at)
      VALUES (v_org, v_place ->> 'site', v_place ->> 'outcome', v_place ->> 'note', v_read)
      ON CONFLICT (org_id) DO UPDATE SET site = EXCLUDED.site, outcome = EXCLUDED.outcome, note = EXCLUDED.note, read_at = EXCLUDED.read_at;
    END IF;

    -- A new list replaces the old one, whose rows stay with the reason. No list leaves it alone, unless asked to clear it.
    IF cardinality(v_urls) > 0 OR coalesce((v_place ->> 'clear')::boolean, false) THEN
      UPDATE island.place_photo f SET ord = NULL, left_out = 'replaced on ' || to_char(v_read, 'YYYY-MM-DD')
       WHERE f.place_id = v_id AND f.ord IS NOT NULL;
      INSERT INTO island.place_photo AS f (org_id, beach, url, thumb_url, ord, width, height, bytes, thumb_bytes, page_url,
                                           author, licence, licence_url, read_at, loaded_at)
      SELECT v_org, v_beach, g ->> 'url', g ->> 'thumb_url', n, (g ->> 'width')::int, (g ->> 'height')::int, (g ->> 'bytes')::int,
             CASE WHEN g ->> 'thumb_url' IS NOT NULL THEN (g ->> 'thumb_bytes')::int END, g ->> 'page_url',
             btrim(g ->> 'author'), g ->> 'licence', g ->> 'licence_url', v_read, v_read
        FROM jsonb_array_elements(v_good) WITH ORDINALITY x (g, n)
      ON CONFLICT (place_id, url) DO UPDATE SET thumb_url = EXCLUDED.thumb_url, ord = EXCLUDED.ord, left_out = NULL, width = EXCLUDED.width,
        height = EXCLUDED.height, bytes = EXCLUDED.bytes, thumb_bytes = EXCLUDED.thumb_bytes, page_url = EXCLUDED.page_url, author = EXCLUDED.author,
        licence = EXCLUDED.licence, licence_url = EXCLUDED.licence_url, read_at = EXCLUDED.read_at, loaded_at = EXCLUDED.loaded_at,
        gone_at = NULL, gone_why = NULL, thumb_gone_at = NULL;
      v_shown := v_shown + cardinality(v_urls);
    END IF;

    -- Left out, with the reason. This also takes a picture that is shown out again.
    FOR v_pic IN SELECT e FROM jsonb_array_elements(coalesce(v_place -> 'left_out', '[]')) e LOOP
      v_why := CASE WHEN coalesce(v_pic ->> 'url', '') = '' THEN 'no address'
                    WHEN coalesce(btrim(v_pic ->> 'why'), '') = '' THEN 'left out without a reason'
                    WHEN v_pic ->> 'url' = ANY (v_urls) THEN 'both shown and left out' END;
      IF v_why IS NOT NULL THEN
        v_refused := v_refused || jsonb_build_object('place', v_id, 'url', v_pic ->> 'url', 'why', v_why);
        CONTINUE;
      END IF;
      INSERT INTO island.place_photo AS f (org_id, beach, url, left_out, read_at)
      VALUES (v_org, v_beach, v_pic ->> 'url', btrim(v_pic ->> 'why'), v_read)
      ON CONFLICT (place_id, url) DO UPDATE SET ord = NULL, left_out = EXCLUDED.left_out, read_at = EXCLUDED.read_at;
      v_left := v_left + 1;
    END LOOP;
    v_places := v_places + 1;
  END LOOP;
  RETURN jsonb_build_object('places', v_places, 'shown', v_shown, 'left_out', v_left, 'refused', v_refused);
END
$fn$;
COMMENT ON FUNCTION public.island_land_place_photos(jsonb) IS
  '{"places": [{"place": "org:<uuid>" or "beach:<slug>", "read_at", "site", "outcome", "note", "photos": [{url, thumb_url, width, height, bytes, thumb_bytes, page_url, author, licence, licence_url}], "left_out": [{url, why}], "clear": false}]}. '
  'The first photo stands for the place. Returns what it took and every row it refused, with the reason. Look at each picture before it goes in.';

CREATE FUNCTION public.island_land_place_about(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE v jsonb; v_listed uuid[]; v_org uuid; v_why text; v_n int := 0; v_refused jsonb := '[]';
BEGIN
  IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'lines must be a list'; END IF;
  SELECT coalesce(array_agg(l.org_id), '{}') INTO v_listed FROM public.v_island_place l;
  FOR v IN SELECT e FROM jsonb_array_elements(p -> 'lines') e LOOP
    v_org := CASE WHEN pg_input_is_valid(v ->> 'org_id', 'uuid') THEN (v ->> 'org_id')::uuid END;
    v_why := CASE
      WHEN v_org IS NULL OR v_org <> ALL (v_listed) THEN 'not in the list of places'
      WHEN coalesce(v ->> 'about', '') !~ '^[[:upper:]0-9].*\.$' OR v ->> 'about' ~ '[\n\r]' THEN 'not one sentence'
      WHEN char_length(v ->> 'about') > 90 THEN 'over 90 characters'
      WHEN v ->> 'about' ~ '[€$!@]|https?:' THEN 'a price, an address or a slogan'
      WHEN coalesce(v ->> 'source_url', '') !~ '^https?://[!-~]+$' THEN 'no page it comes from'
      WHEN NOT coalesce((v ->> 'read_on')::date <= current_date + 1, false) THEN 'no day it was read, or a day to come'
      WHEN NOT coalesce((v ->> 'replace')::boolean, false) AND EXISTS (SELECT 1 FROM island.place_about a WHERE a.org_id = v_org)
        THEN 'it has a line already' END;
    IF v_why IS NOT NULL THEN
      v_refused := v_refused || jsonb_build_object('org_id', v ->> 'org_id', 'why', v_why);
      CONTINUE;
    END IF;
    INSERT INTO island.place_about AS a (org_id, about, source_url, read_on)
    VALUES (v_org, v ->> 'about', v ->> 'source_url', (v ->> 'read_on')::date)
    ON CONFLICT (org_id) DO UPDATE SET about = EXCLUDED.about, source_url = EXCLUDED.source_url, read_on = EXCLUDED.read_on;
    v_n := v_n + 1;
  END LOOP;
  RETURN jsonb_build_object('landed', v_n, 'refused', v_refused);
END
$fn$;
COMMENT ON FUNCTION public.island_land_place_about(jsonb) IS
  '{"lines": [{"org_id", "about", "source_url", "read_on", "replace": false}]}: one plain sentence of at most 90 characters, only what the page at source_url says. A line that is there already stays, unless replace is true.';

CREATE FUNCTION public.island_check_place_photos() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  c_job constant text := 'island-check-place-photos';
  c_most_large constant int := 600000; c_most_small constant int := 120000;
  c_at_once constant int := 4; -- questions open at one site
  v_began timestamptz := clock_timestamp();
  v_asked int; v_open int; v_all int; v_works int; v_drop int; v_heavy int; v_silent int; v_back int; v_held boolean; v_quiet jsonb; v_reading jsonb;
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
  SELECT count(*), count(*) FILTER (WHERE c.answer = 'works'),
         count(*) FILTER (WHERE c.answer IN ('gone', 'too heavy') AND f.gone_at IS NULL),
         count(*) FILTER (WHERE c.answer = 'too heavy'), count(*) FILTER (WHERE c.answer = 'no word'),
         count(*) FILTER (WHERE c.answer = 'works' AND f.gone_at IS NOT NULL),
         jsonb_agg(DISTINCT lower(substring(f.url FROM '^https://([^/:?#]+)'))) FILTER (WHERE c.answer = 'no word')
    INTO v_all, v_works, v_drop, v_heavy, v_silent, v_back, v_quiet
    FROM island.place_photo_check c JOIN island.place_photo f ON f.photo_id = c.photo_id
   WHERE c.applied_at IS NULL AND c.copy = 'large' AND f.ord IS NOT NULL;
  v_held := v_drop > greatest(5, v_all / 10);
  IF NOT v_held THEN
    UPDATE island.place_photo f
       SET loaded_at = CASE c.answer WHEN 'works' THEN c.heard_at ELSE f.loaded_at END,
           bytes = CASE c.answer WHEN 'works' THEN coalesce(c.bytes::int, f.bytes) ELSE f.bytes END,
           gone_at = CASE c.answer WHEN 'works' THEN NULL WHEN 'no word' THEN f.gone_at ELSE coalesce(f.gone_at, c.heard_at) END,
           gone_why = CASE c.answer WHEN 'works' THEN NULL WHEN 'no word' THEN f.gone_why
                                    WHEN 'too heavy' THEN 'weighs ' || c.bytes || ' bytes' ELSE 'answered ' || c.status || ' without a picture' END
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
    'no_word', v_silent, 'back', v_back, 'sites_without_a_word', v_quiet));
  INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES (c_job, v_reading, clock_timestamp(), (extract(epoch FROM clock_timestamp() - v_began) * 1000)::int, v_began, interval '7 days', interval '8 days')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;
COMMENT ON FUNCTION public.island_check_place_photos() IS
  'One step of the weekly check of island.place_photo: hears the open answers, asks at most four more addresses per site, and when all have been asked applies the verdicts and writes the output check. Call it until it returns a status; it asks nothing again for a day, so a run by hand never leaves Monday''s with nothing to ask.';

REVOKE ALL ON FUNCTION island.photo_answer(integer, text, bigint, integer), public.island_land_place_photos(jsonb), public.island_land_place_about(jsonb),
  public.island_check_place_photos() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.island_land_place_photos(jsonb), public.island_land_place_about(jsonb), public.island_check_place_photos() TO service_role;

-- Colombier: the middle of the sand of OpenStreetMap way 361794587, read 2026-12-30.
ALTER TABLE island.beach DROP CONSTRAINT beach_position_url_check;
ALTER TABLE island.beach ADD CONSTRAINT beach_position_url_check
  CHECK (position_url ~ '^https://www\.(wikidata\.org/wiki/Q|openstreetmap\.org/(node|way|relation)/)[0-9]+$');
COMMENT ON TABLE island.beach IS
  'Public beaches of St Barth, read through v_island_beach. source_url = the page the name and the line come from; position_url = where the point comes from: a Wikidata item (CC0), or an OpenStreetMap element (ODbL), which v_island_beach.position_credit credits.';
UPDATE island.beach SET lat = 17.9229, lon = -62.86855, position_url = 'https://www.openstreetmap.org/way/361794587'
 WHERE slug = 'colombier' AND lat IS NULL;

CREATE OR REPLACE VIEW public.v_island_place WITH (security_invoker = true) AS
WITH listed AS (
  SELECT s.org_id, s.name, s.city, s.subcategory, s.website, s.instagram
    FROM public.concierge_supply_stbarth s
  UNION ALL
  SELECT o.id, o.business_name, o.city, NULL, o.website, o.metadata->>'instagram'
    FROM island.place_member m
    JOIN public.organizations o ON o.id = m.org_id
   WHERE NOT EXISTS (SELECT 1 FROM public.concierge_supply_stbarth s WHERE s.org_id = m.org_id)
),
placed AS (
  SELECT l.org_id, r.kind, r.label,
         coalesce(m.display_name,
           -- a sole trader registered as "BRAND - SURNAME Firstname" shows the brand only
           CASE WHEN l.name ~ ' - [A-ZÀ-Ý''-]{2,} [A-ZÀ-Ý][a-zà-ÿ''-]+$' THEN split_part(l.name, ' - ', 1) ELSE l.name END) AS name,
         regexp_replace(btrim(coalesce(h.city, l.city)), '^(St\.?|Saint)[ -]Jean$', 'Saint Jean') AS area,
         coalesce(m.lat, h.latitude, o.latitude)::float8 AS lat,
         coalesce(m.lon, h.longitude, o.longitude)::float8 AS lon,
         l.website, l.instagram,
         (m.lat IS NOT NULL OR h.id IS NOT NULL
          OR coalesce(o.metadata->'geocode'->>'precision', 'address') NOT IN ('locality', 'city_fallback')) AS address_grade,
         o.phone AS phones,
         nullif(btrim(coalesce(h.address, o.address)),
                (SELECT c.left_address FROM island.place_phone_check c WHERE c.org_id = l.org_id)) AS address,
         -- one unreadable day must not fail the whole list
         CASE WHEN pg_input_is_valid(left(o.metadata->>'scraped_at', 10), 'date')
              THEN left(o.metadata->>'scraped_at', 10)::date ELSE o.created_at::date END AS read_on
    FROM listed l
    JOIN public.organizations o ON o.id = l.org_id
    LEFT JOIN island.place_member m ON m.org_id = l.org_id
    LEFT JOIN public.organizations h ON h.id = m.at_org_id
    JOIN island.place_kind_rule r ON r.subcategory = coalesce(m.subcategory, l.subcategory)
   WHERE btrim(l.name) <> ''
),
kept AS (
  SELECT DISTINCT ON (p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g')) p.*
    FROM placed p
   WHERE p.address_grade AND p.lat IS NOT NULL AND p.lon IS NOT NULL
   ORDER BY p.kind, regexp_replace(upper(p.name), '[^A-Z0-9]', '', 'g'), (p.name ~ '''') DESC, p.org_id
),
numbered AS (
  SELECT k.*, c.own_no, c.read_on AS checked_on,
         '+590' || substring(regexp_replace(split_part(k.phones, '/', greatest(c.own_no, 1)), '\D', '', 'g')
                             FROM '^(?:0|590)((?:590|690|691)\d{6})$') AS tel
    FROM kept k
    LEFT JOIN island.place_phone_check c ON c.org_id = k.org_id AND c.phone = k.phones
),
reached AS (
  SELECT n.*,
         CASE WHEN n.own_no > 0 AND count(*) OVER (PARTITION BY n.tel) = 1 THEN n.tel END AS phone_shown,
         CASE WHEN n.address !~ '@|^B\.P\.'
               AND regexp_replace(lower(translate(n.address, '-', ' ')), '^st ', 'saint ')
                   IS DISTINCT FROM lower(translate(n.area, '-', ' '))
              THEN replace(replace(regexp_replace(n.address, ', B\.P\. \d+', ''), ' ,', ','), '&#039;', '''') END AS address_shown
    FROM numbered n
),
pictured AS (
  SELECT f.org_id, array_agg(f.url ORDER BY f.ord) AS photos,
         (array_agg(CASE WHEN f.thumb_gone_at IS NULL THEN f.thumb_url END ORDER BY f.ord))[1] AS photo_thumb,
         (array_agg(f.site ORDER BY f.ord))[1] AS photo_credit
    FROM island.place_photo f
   WHERE f.org_id IS NOT NULL AND f.ord IS NOT NULL AND f.gone_at IS NULL
   GROUP BY f.org_id
)
SELECT 'org:' || r.org_id::text AS place_id,
       r.org_id, r.kind, r.label, r.name, r.area, r.lat, r.lon, r.website, r.instagram, s.photos[1] AS image,
       r.phone_shown AS phone,
       nullif(r.address_shown, '') AS address,
       a.about,
       CASE WHEN r.phone_shown IS NOT NULL THEN r.checked_on
            WHEN r.address_shown <> '' THEN r.read_on END AS contact_read_on,
       s.photos, s.photo_thumb, s.photo_credit
  FROM reached r
  LEFT JOIN island.place_about a ON a.org_id = r.org_id
  LEFT JOIN pictured s ON s.org_id = r.org_id;

COMMENT ON VIEW public.v_island_place IS
  'Concierge app place directory: restaurants, shops, hotels, groceries and activities with address-grade points and public links. '
  'Kinds from island.place_kind_rule, exceptions from island.place_member. phone (E.164) is the business''s own line as judged in island.place_phone_check, or null, '
  'contact_read_on the day it was read (without a phone, the day the address was read). photos: up to 8 photographs of the place, each at most 600 kB, '
  'the one that stands for it first (image is that one); photo_thumb its copy of at most 120 kB, null when its server makes none; photo_credit the site they are on. '
  'A place without a photograph has null in all four. No email or owner fields.';

REVOKE ALL ON public.v_island_place FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_island_place TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_place RESET (security_invoker);

CREATE OR REPLACE VIEW public.v_island_beach WITH (security_invoker = true) AS
SELECT 'beach:' || b.slug AS place_id, 'beach' AS kind, 'Beach' AS label, b.name, b.area, b.lat, b.lon, b.about,
       s.photos, s.photo_thumb, s.photo_credit,
       CASE WHEN b.position_url LIKE 'https://www.openstreetmap.org/%' THEN '© OpenStreetMap contributors' END AS position_credit
  FROM island.beach b
  LEFT JOIN LATERAL (
    SELECT array_agg(f.url ORDER BY f.ord) AS photos,
           (array_agg(CASE WHEN f.thumb_gone_at IS NULL THEN f.thumb_url END ORDER BY f.ord))[1] AS photo_thumb,
           (SELECT 'Photo: ' || string_agg(c.author || ', ' || c.licence, '; ' ORDER BY c.first)
              FROM (SELECT g.author, g.licence, min(g.ord) AS first FROM island.place_photo g
                     WHERE g.beach = b.slug AND g.ord IS NOT NULL AND g.gone_at IS NULL GROUP BY g.author, g.licence) c) AS photo_credit
      FROM island.place_photo f
     WHERE f.beach = b.slug AND f.ord IS NOT NULL AND f.gone_at IS NULL
  ) s ON true;
COMMENT ON VIEW public.v_island_beach IS
  'Concierge app: the island''s public beaches, with the column names of v_island_place. Show about wherever a beach is '
  'shown: Toiny''s says that swimming is advised against. lat and lon are null when no free source places the beach; position_credit must be on screen where its point is drawn. '
  'photos come from Wikimedia Commons: photo_credit names every author and licence, and the licences ask for it on screen with the pictures.';

REVOKE ALL ON public.v_island_beach FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_beach TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read island.* (20261210203000 pattern)
ALTER VIEW public.v_island_beach RESET (security_invoker);

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'island-check-place-photos';
  PERFORM cron.schedule('island-check-place-photos', '*/3 9-10 * * 1',
    $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SELECT public.island_check_place_photos()$cmd$);
END
$job$;
SELECT public.job_registry_register('island-check-place-photos', 'skylar',
  'Asks once a week whether the photographs of St Barth''s places and beaches still load at a weight a phone can take, and takes out those that do not.',
  30000, 20, 0.34, interval '7 days', 0.002,
  'Mondays 09:00 to 10:57 UTC. About 470 one-byte questions to 51 sites, at most four at a time each; the site with the most has 60, so 15 runs ask everything and the rest find nothing to do. Four of the 51 answer with the whole picture. Each run reads a few hundred rows.',
  'migration 20261230173500_island_place_photo_kept', false, 3, 'supabase/migrations/20261230173500_island_place_photo_kept.sql');

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES
  ('sbh-place-photos-load', 'Every photo the St Barth app shows for a place or a beach was seen to load in the last nine days.',
   $q$SELECT count(*) FILTER (WHERE loaded_at < now() - interval '9 days') AS left_n, count(*) AS of_n FROM island.place_photo WHERE ord IS NOT NULL AND gone_at IS NULL$q$,
   'supabase/migrations/20261230173500_island_place_photo_kept.sql'),
  ('sbh-place-sites-read', 'Every St Barth place with a site of its own has had it read once for photographs.',
   $q$SELECT count(*) FILTER (WHERE r.org_id IS NULL) AS left_n, count(*) AS of_n FROM public.v_island_place p LEFT JOIN island.place_site_read r ON r.org_id = p.org_id WHERE p.website IS NOT NULL$q$,
   'supabase/migrations/20261230173500_island_place_photo_kept.sql')
ON CONFLICT (key) DO NOTHING;

COMMIT;
