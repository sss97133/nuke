-- Film form and the daily slot watch.
--
-- The zone doctrine (20261217233000) says where a frame may put a mark, a photo, a figure.
-- It does not say which column a figure is, or that the beats arrive in one order, or when an
-- approved cut is due. This does.
--
-- A fireship cut is eight beats. A spoken number is allowed only on a beat that names its
-- column: the card is the citation, the voice may say it. The two measure beats each cite one
-- lot-grain money column (a winning bid or a hammer), and the same column may appear twice
-- only on two different rows. The relative beat cites family_price_index, a series, not a
-- second copy of the lot. Seller-stated spend is testimony (reported_spend_statements:
-- low_usd, high_usd, and the quote), not a figure of this form, so the evidence beat
-- keeps it as a quote.
--
-- Four platforms, one contract. youtube and youtube_shorts both call videos.insert.
-- instagram_reels is a container then media_publish. tiktok is creator info, then video init.
-- film_publish(cut, slot) is the only gate, and it refuses every platform the same way.
-- It does not call the platform. No publish token is stored. The Instagram token on
-- instagram-connect is instagram_business_basic, which cannot publish.
--
-- The thirteen rendered films are shorts, so they queue on youtube_shorts, instagram_reels
-- and tiktok together. The full-length form has no beats yet: a plan against it fails
-- form_unset, and that slot stays inactive so the watch does not open an empty day.
-- Inactive is the missing form, not a lower rank.
--
-- The short clock is 17:05 America/Los_Angeles, every day. That minute is not an audience
-- optimum. Read 2026-12-18: social_posts held 6 rows, all platform x, and no impression count
-- to rank an hour. The alarm fires when an approved cut misses its minute. A developed cut
-- waits. The minute moves only from views.
--
-- REVERT: unschedule film-slot-watch and film-slot-alarm; drop the functions, then
-- film_cut_slots, film_cuts, film_publish_due, and the doctrine tables this file creates.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.film_figure_columns (
  column_key text PRIMARY KEY CHECK (column_key ~ '^[a-z0-9_.]+$'),
  relation_name text NOT NULL,
  column_name text NOT NULL,
  grain text NOT NULL CHECK (grain IN ('one_lot', 'series')),
  unit text NOT NULL CHECK (unit IN ('usd', 'count')),
  fees text NOT NULL CHECK (fees IN ('excluded', 'not_money')),
  purpose text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

CREATE TABLE IF NOT EXISTS public.film_forms (
  form_key text PRIMARY KEY CHECK (form_key ~ '^[a-z0-9_]+$'),
  purpose text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz
);

CREATE TABLE IF NOT EXISTS public.film_form_beats (
  form_key text NOT NULL REFERENCES public.film_forms (form_key),
  ord smallint NOT NULL CHECK (ord BETWEEN 1 AND 12),
  beat_key text NOT NULL REFERENCES public.film_beat_types (beat_key),
  max_figures smallint NOT NULL CHECK (max_figures BETWEEN 0 AND 1),
  max_spoken_words smallint NOT NULL CHECK (max_spoken_words BETWEEN 1 AND 16),
  figure_grain text NOT NULL CHECK (figure_grain IN ('none', 'one_lot', 'series')),
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (form_key, ord),
  CHECK ((max_figures = 0) = (figure_grain = 'none'))
);

CREATE TABLE IF NOT EXISTS public.film_pieces (
  piece_key text PRIMARY KEY CHECK (piece_key ~ '^[a-z0-9_]+$'),
  form_key text NOT NULL REFERENCES public.film_forms (form_key),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'approved', 'scheduled', 'posted', 'pulled')),
  plan jsonb NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.film_platform_apis (
  platform text PRIMARY KEY CHECK (platform IN ('youtube', 'youtube_shorts', 'instagram_reels', 'tiktok')),
  evidence_platform text NOT NULL CHECK (evidence_platform IN ('youtube', 'instagram', 'tiktok')),
  http_method text NOT NULL CHECK (http_method = 'POST'),
  init_endpoint text NOT NULL CHECK (init_endpoint ~ '^https://'),
  publish_endpoint text CHECK (publish_endpoint IS NULL OR publish_endpoint ~ '^https://'),
  scope text NOT NULL,
  doc_url text NOT NULL CHECK (doc_url ~ '^https://'),
  rule text NOT NULL CHECK (char_length(rule) >= 20),
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK ((publish_endpoint IS NULL) = (platform IN ('youtube', 'youtube_shorts'))),
  CHECK (
    (platform IN ('youtube', 'youtube_shorts') AND evidence_platform = 'youtube')
    OR (platform = 'instagram_reels' AND evidence_platform = 'instagram')
    OR (platform = 'tiktok' AND evidence_platform = 'tiktok')
  )
);

CREATE TABLE IF NOT EXISTS public.film_publish_slots (
  slot_key text PRIMARY KEY CHECK (slot_key ~ '^[a-z0-9_-]+$'),
  platform text NOT NULL REFERENCES public.film_platform_apis (platform),
  form_key text NOT NULL REFERENCES public.film_forms (form_key),
  iso_dow smallint CHECK (iso_dow BETWEEN 1 AND 7),
  local_time time NOT NULL,
  tz text NOT NULL DEFAULT 'America/Los_Angeles',
  basis text NOT NULL,
  alarm_when_empty boolean NOT NULL DEFAULT false,
  active boolean NOT NULL DEFAULT true,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.film_publish_due (
  slot_key text NOT NULL REFERENCES public.film_publish_slots (slot_key),
  due_on date NOT NULL,
  status text NOT NULL CHECK (status IN ('open', 'assigned', 'posted', 'missed')),
  piece_key text REFERENCES public.film_pieces (piece_key),
  social_post_id uuid REFERENCES public.social_posts (id),
  opened_at timestamptz NOT NULL DEFAULT now(),
  assigned_at timestamptz,
  posted_at timestamptz,
  missed_at timestamptz,
  PRIMARY KEY (slot_key, due_on),
  CHECK (
    (status = 'open' AND piece_key IS NULL AND posted_at IS NULL AND missed_at IS NULL)
    OR (status = 'assigned' AND piece_key IS NOT NULL AND posted_at IS NULL AND missed_at IS NULL)
    OR (status = 'posted' AND piece_key IS NOT NULL AND posted_at IS NOT NULL AND social_post_id IS NOT NULL)
    OR (status = 'missed' AND missed_at IS NOT NULL)
  )
);

CREATE UNIQUE INDEX film_publish_due_one_post
  ON public.film_publish_due (social_post_id)
  WHERE social_post_id IS NOT NULL;

COMMENT ON TABLE public.film_figure_columns IS
  'Columns a film may print as a figure. one_lot is one auction lot; series is family_price_index. Fees excluded means the column is a winning bid or a hammer, not a gross. Seller-stated spend is testimony on reported_spend_statements, not a figure of this form.';
COMMENT ON TABLE public.film_forms IS
  'The ordered cut. fireship is the first form: hook, subject, evidence, two measures, relative, turn, end.';
COMMENT ON TABLE public.film_form_beats IS
  'One row per beat of a form. max_figures 0 forbids a number on the card and in the spoken line.';
COMMENT ON TABLE public.film_pieces IS
  'A cut. status leaves draft only when film_form_violations returns no row. scheduled requires a slot assignment.';
COMMENT ON TABLE public.film_platform_apis IS
  'The publish call for each platform. Same columns. youtube and youtube_shorts are both videos.insert and both require a social_posts row whose platform is youtube. instagram_reels requires instagram. tiktok requires tiktok. No token is stored here.';
COMMENT ON TABLE public.film_publish_slots IS
  'The posting clock. One row per platform, no rank. 17:05 America/Los_Angeles is the short minute, not a measured best hour. The full-length slot stays inactive until its form has beats.';
COMMENT ON TABLE public.film_publish_due IS
  'One row per slot per local day once the minute has passed. missed is an assignment that was not posted within 40 minutes.';

CREATE TABLE IF NOT EXISTS public.film_form_days (
  form_key text NOT NULL REFERENCES public.film_forms (form_key),
  due_on date NOT NULL,
  piece_key text NOT NULL REFERENCES public.film_pieces (piece_key),
  PRIMARY KEY (form_key, due_on)
);

COMMENT ON TABLE public.film_form_days IS
  'One piece for a form on a local day. The primary key is the lock the slot rows share, so two films cannot take the same day.';

INSERT INTO public.film_figure_columns
  (column_key, relation_name, column_name, grain, unit, fees, purpose, run_id)
VALUES
  ('auction_events.winning_bid', 'auction_events', 'winning_bid', 'one_lot', 'usd', 'excluded',
   'The winning bid of one lot. Fees are a different column and may not be printed as this figure.', 'film-form-clock-20261218'),
  ('auction_events.hammer_price', 'auction_events', 'hammer_price', 'one_lot', 'usd', 'excluded',
   'The hammer of one lot, when that is the stored price.', 'film-form-clock-20261218'),
  ('vehicle_events.hammer_price', 'vehicle_events', 'hammer_price', 'one_lot', 'usd', 'excluded',
   'The hammer copied onto the vehicle event.', 'film-form-clock-20261218'),
  ('family_price_index.index_usd', 'family_price_index', 'index_usd', 'series', 'usd', 'excluded',
   'The fitted family index for a period. A relative beat cites this, not the lot.', 'film-form-clock-20261218'),
  ('family_price_index.n', 'family_price_index', 'n', 'series', 'count', 'not_money',
   'How many sales the index period rests on.', 'film-form-clock-20261218')
ON CONFLICT (column_key) DO NOTHING;

INSERT INTO public.film_forms (form_key, purpose, run_id) VALUES
  ('fireship',
   'Eight beats. No number until a measure card. Two lot-grain figures, then one series figure, then a turn that adds none, then the end beat. This is the YouTube reel.',
   'film-form-clock-20261218'),
  ('youtube_long',
   'The full-length YouTube video. No beats yet, so film_form_violations returns form_unset and nothing can be approved onto the channel slot.',
   'film-form-clock-20261218')
ON CONFLICT (form_key) DO NOTHING;

INSERT INTO public.film_form_beats
  (form_key, ord, beat_key, max_figures, max_spoken_words, figure_grain, run_id)
VALUES
  ('fireship', 1, 'hook',     0, 12, 'none',    'film-form-clock-20261218'),
  ('fireship', 2, 'subject',  0, 12, 'none',    'film-form-clock-20261218'),
  ('fireship', 3, 'evidence', 0, 12, 'none',    'film-form-clock-20261218'),
  ('fireship', 4, 'measure',  1, 12, 'one_lot', 'film-form-clock-20261218'),
  ('fireship', 5, 'measure',  1, 12, 'one_lot', 'film-form-clock-20261218'),
  ('fireship', 6, 'relative', 1, 14, 'series',  'film-form-clock-20261218'),
  ('fireship', 7, 'turn',     0, 12, 'none',    'film-form-clock-20261218'),
  ('fireship', 8, 'end',      0,  8, 'none',    'film-form-clock-20261218')
ON CONFLICT (form_key, ord) DO NOTHING;

INSERT INTO public.film_platform_apis
  (platform, evidence_platform, http_method, init_endpoint, publish_endpoint, scope, doc_url, rule, run_id)
VALUES
  ('youtube', 'youtube', 'POST',
   'https://youtube.googleapis.com/upload/youtube/v3/videos', NULL,
   'https://www.googleapis.com/auth/youtube.upload',
   'https://developers.google.com/youtube/data/reference/rest/v3/videos/insert',
   'videos.insert with a media body and part=snippet,status. A metadata-only call is rejected. Same method as the short.',
   'film-form-clock-20261218'),
  ('youtube_shorts', 'youtube', 'POST',
   'https://youtube.googleapis.com/upload/youtube/v3/videos', NULL,
   'https://www.googleapis.com/auth/youtube.upload',
   'https://developers.google.com/youtube/data/reference/rest/v3/videos/insert',
   'videos.insert with a media body and part=snippet,status. Same method as the full-length video. The form decides which.',
   'film-form-clock-20261218'),
  ('instagram_reels', 'instagram', 'POST',
   'https://graph.instagram.com/{ig-user-id}/media',
   'https://graph.instagram.com/{ig-user-id}/media_publish',
   'instagram_business_content_publish',
   'https://developers.facebook.com/documentation/instagram-platform/content-publishing',
   'Create the container with media_type=REELS, then media_publish with creation_id. instagram_business_basic cannot publish.',
   'film-form-clock-20261218'),
  ('tiktok', 'tiktok', 'POST',
   'https://open.tiktokapis.com/v2/post/publish/creator_info/query/',
   'https://open.tiktokapis.com/v2/post/publish/video/init/',
   'video.publish',
   'https://developers.tiktok.com/docs/en/content-posting-api-reference-direct-post',
   'Query creator info first. privacy_level must be one of privacy_level_options. Then init the video. The file goes to the upload_url init returns.',
   'film-form-clock-20261218')
ON CONFLICT (platform) DO NOTHING;

INSERT INTO public.film_publish_slots
  (slot_key, platform, form_key, local_time, tz, basis, alarm_when_empty, active, run_id)
VALUES
  ('youtube-channel', 'youtube', 'youtube_long', '17:05', 'America/Los_Angeles',
   'Full-length YouTube. Same videos.insert as the short. Inactive because youtube_long has no beats and no film is rendered, so the watch does not open an empty day.',
   false, false, 'film-form-clock-20261218'),
  ('shorts-daily', 'youtube_shorts', 'fireship', '17:05', 'America/Los_Angeles',
   'unmeasured. One short at 17:05 America/Los_Angeles every day. social_posts held 6 rows, all x, with no impression count (2026-12-18).',
   false, true, 'film-form-clock-20261218'),
  ('reels-daily', 'instagram_reels', 'fireship', '17:05', 'America/Los_Angeles',
   'Same minute, same cut, same gate as the YouTube short.',
   false, true, 'film-form-clock-20261218'),
  ('tiktok-daily', 'tiktok', 'fireship', '17:05', 'America/Los_Angeles',
   'Same minute, same cut, same gate as the YouTube short.',
   false, true, 'film-form-clock-20261218')
ON CONFLICT (slot_key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.film_cuts (
  cut_key text PRIMARY KEY CHECK (cut_key ~ '^[a-z0-9_]+$'),
  series_key text NOT NULL,
  ord smallint NOT NULL CHECK (ord BETWEEN 1 AND 40),
  title text NOT NULL,
  status text NOT NULL DEFAULT 'developed' CHECK (status IN ('developed', 'approved', 'scheduled', 'posted', 'held')),
  approved_at timestamptz,
  source_note text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (series_key, ord)
);

CREATE TABLE IF NOT EXISTS public.film_cut_slots (
  cut_key text NOT NULL REFERENCES public.film_cuts (cut_key),
  slot_key text NOT NULL REFERENCES public.film_publish_slots (slot_key),
  due_on date NOT NULL,
  status text NOT NULL CHECK (status IN ('queued', 'posted', 'missed')),
  posted_at timestamptz,
  missed_at timestamptz,
  PRIMARY KEY (slot_key, due_on),
  CHECK (
    (status = 'queued' AND posted_at IS NULL AND missed_at IS NULL)
    OR (status = 'posted' AND posted_at IS NOT NULL)
    OR (status = 'missed' AND missed_at IS NOT NULL)
  )
);

COMMENT ON TABLE public.film_cuts IS
  'A film already rendered. developed waits. approved_at is set when it first leaves developed. The watch marks it missed only if that stamp, read in the slot zone, is at or before the local grace. No amounts are stored here.';
COMMENT ON TABLE public.film_cut_slots IS
  'The day a developed film is due. The rendered shorts queue on youtube_shorts, instagram_reels and tiktok. The full-length slot has none.';

CREATE OR REPLACE FUNCTION public.film_cut_status_stamps()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status IN ('approved', 'scheduled') AND NEW.approved_at IS NULL THEN
    NEW.approved_at := now();
  END IF;
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS film_cut_status_stamps ON public.film_cuts;
CREATE TRIGGER film_cut_status_stamps
  BEFORE INSERT OR UPDATE OF status ON public.film_cuts
  FOR EACH ROW EXECUTE FUNCTION public.film_cut_status_stamps();

INSERT INTO public.film_cuts (cut_key, series_key, ord, title, source_note, run_id) VALUES
  ('open',   'was-it-worth-it', 1,  'Where the money went',     'Same chassis at two auctions. Winning bids, fees excluded.', 'film-form-clock-20261218'),
  ('part2',  'was-it-worth-it', 2,  'Against the line',         'One chassis against family_price_index over the same months. Winning bids, fees excluded.', 'film-form-clock-20261218'),
  ('part3',  'was-it-worth-it', 3,  'Who keeps the rest',       'Listings that mention receipts against listings that do not, same job.', 'film-form-clock-20261218'),
  ('worth',  'was-it-worth-it', 4,  'Twenty two cars',          'Chassis matched across two sales. Winning bids, fees excluded.', 'film-form-clock-20261218'),
  ('market', 'was-it-worth-it', 5,  'The car against its market','The subject against the family index over the holding period.', 'film-form-clock-20261218'),
  ('paper',  'was-it-worth-it', 6,  'The folder',               'Listings that mention receipts against listings that do not.', 'film-form-clock-20261218'),
  ('cents',  'was-it-worth-it', 7,  'Cents on the dollar',      'Stated job cost against the later winning bid, with and without a receipt mention.', 'film-form-clock-20261218'),
  ('cartoon','was-it-worth-it', 8,  'Same job, two cars',       'One job, two listings, one of them citing receipts.', 'film-form-clock-20261218'),
  ('jan',    'auction-count',   9,  'January',                  'Cars sold and dollars by house, January against the same months.', 'film-form-clock-20261218'),
  ('easy',   'auction-count',   10, 'How hard to sell',         'Share of lots that sold, by year.', 'film-form-clock-20261218'),
  ('six',    'auction-count',   11, 'The top of the market',    'Share of sales at six figures, and one make''s share of cars against its share of dollars.', 'film-form-clock-20261218'),
  ('conv',   'auction-count',   12, 'The convertible season',   'Convertible premium against the coupe of the same car, by season.', 'film-form-clock-20261218'),
  ('sun',    'auction-count',   13, 'The Sunliner',             'Typical winning bid of one model across the years it sold.', 'film-form-clock-20261218')
ON CONFLICT (cut_key) DO NOTHING;

INSERT INTO public.film_cut_slots (cut_key, slot_key, due_on, status)
SELECT c.cut_key, s.slot_key, DATE '2026-12-18' + (c.ord - 1), 'queued'
  FROM public.film_cuts c
  CROSS JOIN public.film_publish_slots s
 WHERE s.active AND s.form_key = 'fireship'
ON CONFLICT (slot_key, due_on) DO NOTHING;

CREATE OR REPLACE FUNCTION public.film_form_violations(p_plan jsonb)
RETURNS TABLE (beat_no integer, beat text, rule text, detail text)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
  WITH form AS (
    SELECT f.form_key
    FROM film_forms f
    WHERE f.form_key = p_plan->>'form' AND f.retired_at IS NULL
  ),
  spec AS (
    SELECT b.ord, b.beat_key, b.max_figures, b.max_spoken_words, b.figure_grain
    FROM film_form_beats b
    JOIN form ON form.form_key = b.form_key
  ),
  got AS (
    SELECT o.ord::int AS n,
           o.e->>'beat' AS beat,
           NULLIF(o.e->>'spoken', '') AS spoken,
           NULLIF(o.e->>'figure_column', '') AS figure_column,
           NULLIF(o.e->>'figure_row', '') AS figure_row,
           COALESCE(o.e->'zones', '{}'::jsonb) AS zones
    FROM jsonb_array_elements(COALESCE(p_plan->'beats', '[]'::jsonb)) WITH ORDINALITY AS o(e, ord)
  ),
  figs AS (
    SELECT g.n,
           count(*) FILTER (WHERE c.value = 'figure') AS n_figures
    FROM got g
    LEFT JOIN LATERAL jsonb_array_elements_text(
      CASE WHEN jsonb_typeof(g.zones->'figure') = 'array' THEN g.zones->'figure' ELSE '[]'::jsonb END
    ) AS c(value) ON true
    GROUP BY g.n
  )
  SELECT 0, NULL::text, 'unknown_form', COALESCE(p_plan->>'form', 'missing')
   WHERE NOT EXISTS (SELECT 1 FROM form)
  UNION ALL
  SELECT 0, NULL::text, 'form_unset', form.form_key
    FROM form
   WHERE NOT EXISTS (SELECT 1 FROM spec)
  UNION ALL
  SELECT s.ord, s.beat_key, 'beat_missing', 'form ord ' || s.ord::text
    FROM spec s
   WHERE NOT EXISTS (SELECT 1 FROM got g WHERE g.n = s.ord)
  UNION ALL
  SELECT g.n, g.beat, 'extra_beat', 'past the form'
    FROM got g
   WHERE EXISTS (SELECT 1 FROM form)
     AND NOT EXISTS (SELECT 1 FROM spec s WHERE s.ord = g.n)
  UNION ALL
  SELECT g.n, g.beat, 'wrong_beat', s.beat_key || ' required'
    FROM got g
    JOIN spec s ON s.ord = g.n
   WHERE g.beat IS DISTINCT FROM s.beat_key
  UNION ALL
  SELECT g.n, g.beat, 'spoken_missing', 'a beat has one clause'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken IS NULL
  UNION ALL
  SELECT g.n, g.beat, 'spoken_too_long',
         cardinality(regexp_split_to_array(trim(g.spoken), '\s+'))::text || ' words over ' || s.max_spoken_words::text
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken IS NOT NULL
     AND cardinality(regexp_split_to_array(trim(g.spoken), '\s+')) > s.max_spoken_words
  UNION ALL
  SELECT g.n, g.beat, 'number_without_column', 'a spoken number has to name its column'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.spoken ~ '[0-9$%]' AND g.figure_column IS NULL
  UNION ALL
  SELECT g.n, g.beat, 'figure_not_allowed', g.figure_column
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE s.figure_grain = 'none' AND g.figure_column IS NOT NULL
  UNION ALL
  SELECT g.n, g.beat, 'figure_uncited', 'name the column and the row'
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE s.max_figures = 1 AND (g.figure_column IS NULL OR g.figure_row IS NULL)
  UNION ALL
  SELECT g.n, g.beat, 'figure_column_unknown', g.figure_column
    FROM got g JOIN spec s ON s.ord = g.n
   WHERE g.figure_column IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM film_figure_columns c
        WHERE c.column_key = g.figure_column AND c.retired_at IS NULL)
  UNION ALL
  SELECT g.n, g.beat, 'figure_grain', c.grain || ' column on a ' || s.figure_grain || ' beat'
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN film_figure_columns c ON c.column_key = g.figure_column AND c.retired_at IS NULL
   WHERE s.figure_grain <> 'none' AND c.grain IS DISTINCT FROM s.figure_grain
  UNION ALL
  SELECT g.n, g.beat, 'relative_not_index', g.figure_column
    FROM got g
    JOIN spec s ON s.ord = g.n
   WHERE s.beat_key = 'relative'
     AND g.figure_column IS DISTINCT FROM 'family_price_index.index_usd'
  UNION ALL
  SELECT g.n, g.beat, 'figure_not_on_card', 'the figure zone is empty'
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN figs f ON f.n = g.n
   WHERE s.max_figures = 1 AND f.n_figures < 1
  UNION ALL
  SELECT g.n, g.beat, 'too_many_figures', f.n_figures::text
    FROM got g
    JOIN spec s ON s.ord = g.n
    JOIN figs f ON f.n = g.n
   WHERE f.n_figures > s.max_figures
  UNION ALL
  SELECT g2.n, g2.beat, 'figure_repeated', g1.figure_column || ' row ' || g1.figure_row
    FROM got g1
    JOIN got g2 ON g2.n > g1.n
     AND g2.figure_column = g1.figure_column
     AND g2.figure_row = g1.figure_row
   WHERE g1.figure_column IS NOT NULL
  UNION ALL
  SELECT v.beat_no, v.beat, v.rule, v.detail
    FROM film_plan_violations(p_plan) v
  ORDER BY 1, 3;
$$;

COMMENT ON FUNCTION public.film_form_violations(jsonb) IS
  'A fireship plan fails closed. Checks beat order, one clause, a spoken number only on a beat that names its column, and that each figure names a live film_figure_columns row of the beat''s grain. Also returns film_plan_violations. An empty result is the only pass.';

REVOKE ALL ON FUNCTION public.film_form_violations(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.film_form_violations(jsonb) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.film_piece_status_holds()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_why text;
BEGIN
  IF NEW.status IN ('approved', 'scheduled', 'posted') THEN
    IF NEW.plan->>'form' IS DISTINCT FROM NEW.form_key THEN
      RAISE EXCEPTION 'film piece %: plan form does not match form_key', NEW.piece_key;
    END IF;
    SELECT string_agg(format('beat %s %s: %s', beat_no, rule, COALESCE(detail, '')), '; ' ORDER BY beat_no, rule)
      INTO v_why
      FROM film_form_violations(NEW.plan);
    IF v_why IS NOT NULL THEN
      RAISE EXCEPTION 'film piece % fails the form: %', NEW.piece_key, v_why;
    END IF;
  END IF;
  IF NEW.status = 'pulled' THEN
    UPDATE film_publish_due
       SET status = 'open', piece_key = NULL, assigned_at = NULL
     WHERE piece_key = NEW.piece_key AND status = 'assigned';
  END IF;
  IF NEW.status IN ('scheduled', 'posted') AND NOT EXISTS (
    SELECT 1 FROM film_publish_due d
     WHERE d.piece_key = NEW.piece_key AND d.status IN ('assigned', 'posted')
  ) THEN
    RAISE EXCEPTION 'film piece % has no slot', NEW.piece_key;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS film_piece_status_holds ON public.film_pieces;
CREATE TRIGGER film_piece_status_holds
  BEFORE INSERT OR UPDATE ON public.film_pieces
  FOR EACH ROW EXECUTE FUNCTION public.film_piece_status_holds();

CREATE OR REPLACE FUNCTION public.film_publish_due_one_piece()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_form text;
  v_active boolean;
BEGIN
  SELECT form_key, active INTO v_form, v_active
    FROM film_publish_slots
   WHERE slot_key = NEW.slot_key;
  IF v_form IS NULL OR NOT v_active THEN
    RETURN NULL;
  END IF;
  IF NEW.status IN ('assigned', 'posted', 'missed') AND NEW.piece_key IS NOT NULL THEN
    INSERT INTO film_form_days (form_key, due_on, piece_key)
    VALUES (v_form, NEW.due_on, NEW.piece_key)
    ON CONFLICT (form_key, due_on) DO NOTHING;
    IF EXISTS (
      SELECT 1 FROM film_form_days
       WHERE form_key = v_form
         AND due_on = NEW.due_on
         AND piece_key IS DISTINCT FROM NEW.piece_key
    ) THEN
      RAISE EXCEPTION 'film day % already has another piece', NEW.due_on;
    END IF;
  ELSE
    -- The day row is the lock. The second release waits, then sees the first.
    PERFORM 1
      FROM film_form_days
     WHERE form_key = v_form AND due_on = NEW.due_on
     FOR UPDATE;
    IF NOT EXISTS (
      SELECT 1
        FROM film_publish_due d
        JOIN film_publish_slots s ON s.slot_key = d.slot_key
       WHERE d.due_on = NEW.due_on
         AND s.form_key = v_form
         AND s.active
         AND d.status IN ('assigned', 'posted', 'missed')
         AND d.piece_key IS NOT NULL
    ) THEN
      DELETE FROM film_form_days
       WHERE form_key = v_form AND due_on = NEW.due_on;
    END IF;
  END IF;
  RETURN NULL;
END
$$;

DROP TRIGGER IF EXISTS film_publish_due_one_piece ON public.film_publish_due;
CREATE TRIGGER film_publish_due_one_piece
  AFTER INSERT OR UPDATE OF status, piece_key ON public.film_publish_due
  FOR EACH ROW EXECUTE FUNCTION public.film_publish_due_one_piece();

CREATE OR REPLACE FUNCTION public.film_publish_due_post_platform()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status = 'posted' AND NOT EXISTS (
    SELECT 1
      FROM social_posts p
      JOIN film_publish_slots s ON s.slot_key = NEW.slot_key
      JOIN film_platform_apis a ON a.platform = s.platform
     WHERE p.id = NEW.social_post_id
       AND p.platform = a.evidence_platform
  ) THEN
    RAISE EXCEPTION 'film_mark_posted: post platform does not match the slot';
  END IF;
  RETURN NEW;
END
$$;

DROP TRIGGER IF EXISTS film_publish_due_post_platform ON public.film_publish_due;
CREATE TRIGGER film_publish_due_post_platform
  BEFORE INSERT OR UPDATE OF status, social_post_id ON public.film_publish_due
  FOR EACH ROW EXECUTE FUNCTION public.film_publish_due_post_platform();

CREATE OR REPLACE FUNCTION public.film_assign_slot(p_piece text, p_slot text, p_due date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
  v_form text;
  v_slot_form text;
  v_tz text;
  v_n int;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_assign_slot: service admission required' USING ERRCODE = '42501';
  END IF;
  SELECT status, form_key INTO v_status, v_form FROM film_pieces WHERE piece_key = p_piece;
  IF v_status IS NULL THEN
    RAISE EXCEPTION 'film_assign_slot: no piece %', p_piece;
  END IF;
  IF v_status NOT IN ('approved', 'scheduled') THEN
    RAISE EXCEPTION 'film_assign_slot: % is %', p_piece, v_status;
  END IF;
  SELECT form_key, tz INTO v_slot_form, v_tz
    FROM film_publish_slots WHERE slot_key = p_slot AND active;
  IF v_slot_form IS NULL THEN
    RAISE EXCEPTION 'film_assign_slot: no active slot %', p_slot;
  END IF;
  IF v_slot_form IS DISTINCT FROM v_form THEN
    RAISE EXCEPTION 'film_assign_slot: piece form % does not match slot form %', v_form, v_slot_form;
  END IF;
  IF p_due < (timezone(v_tz, now()))::date THEN
    RAISE EXCEPTION 'film_assign_slot: % is past', p_due;
  END IF;
  IF EXISTS (
    SELECT 1
      FROM film_publish_due d
      JOIN film_publish_slots s ON s.slot_key = d.slot_key
     WHERE d.due_on = p_due
       AND s.form_key = v_form
       AND s.active
       AND d.status IN ('assigned', 'posted', 'missed')
       AND d.piece_key IS DISTINCT FROM p_piece
  ) THEN
    RAISE EXCEPTION 'film_assign_slot: % already has another piece', p_due;
  END IF;

  INSERT INTO film_publish_due (slot_key, due_on, status, piece_key, assigned_at)
  VALUES (p_slot, p_due, 'assigned', p_piece, now())
  ON CONFLICT (slot_key, due_on) DO UPDATE
    SET status = 'assigned',
        piece_key = EXCLUDED.piece_key,
        assigned_at = now(),
        missed_at = NULL,
        posted_at = NULL
  WHERE film_publish_due.status IN ('open', 'missed');
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n = 0 THEN
    RAISE EXCEPTION 'film_assign_slot: % on % is not open', p_slot, p_due;
  END IF;

  UPDATE film_pieces
     SET status = 'scheduled'
   WHERE piece_key = p_piece AND status = 'approved';
END
$$;

CREATE OR REPLACE FUNCTION public.film_mark_posted(p_slot text, p_due date, p_social_post uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_piece text;
  v_status text;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_mark_posted: service admission required' USING ERRCODE = '42501';
  END IF;
  IF p_social_post IS NULL THEN
    RAISE EXCEPTION 'film_mark_posted: a post needs a social_posts id';
  END IF;
  SELECT piece_key INTO v_piece
    FROM film_publish_due
   WHERE slot_key = p_slot AND due_on = p_due AND status IN ('assigned', 'missed');
  IF v_piece IS NULL THEN
    RAISE EXCEPTION 'film_mark_posted: % on % is not an assignment', p_slot, p_due;
  END IF;
  SELECT status INTO v_status FROM film_pieces WHERE piece_key = v_piece FOR UPDATE;
  IF v_status = 'pulled' THEN
    RAISE EXCEPTION 'film_mark_posted: % is pulled', v_piece;
  END IF;
  SELECT piece_key INTO v_piece
    FROM film_publish_due
   WHERE slot_key = p_slot AND due_on = p_due AND status IN ('assigned', 'missed')
   FOR UPDATE;
  IF v_piece IS NULL THEN
    RAISE EXCEPTION 'film_mark_posted: % on % is not an assignment', p_slot, p_due;
  END IF;
  IF EXISTS (SELECT 1 FROM film_publish_due WHERE social_post_id = p_social_post) THEN
    RAISE EXCEPTION 'film_mark_posted: post % already closed a slot', p_social_post;
  END IF;
  UPDATE film_publish_due
     SET status = 'posted', posted_at = now(), social_post_id = p_social_post
   WHERE slot_key = p_slot AND due_on = p_due;
  UPDATE film_pieces p
     SET status = 'posted'
   WHERE p.piece_key = v_piece
     AND NOT EXISTS (
       SELECT 1 FROM film_publish_due d
        WHERE d.piece_key = v_piece AND d.status IS DISTINCT FROM 'posted'
     );
END
$$;

CREATE OR REPLACE FUNCTION public.film_slot_watch()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_opened int;
  v_missed int;
  v_cut_missed int;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_slot_watch: service admission required' USING ERRCODE = '42501';
  END IF;

  INSERT INTO film_publish_due (slot_key, due_on, status)
  SELECT s.slot_key, (timezone(s.tz, now()))::date, 'open'
    FROM film_publish_slots s
   WHERE s.active
     AND (s.iso_dow IS NULL OR s.iso_dow = EXTRACT(ISODOW FROM timezone(s.tz, now()))::smallint)
     AND (timezone(s.tz, now()))::time >= s.local_time
  ON CONFLICT (slot_key, due_on) DO NOTHING;
  GET DIAGNOSTICS v_opened = ROW_COUNT;

  UPDATE film_publish_due d
     SET status = 'missed', missed_at = now()
    FROM film_publish_slots s
   WHERE d.slot_key = s.slot_key
     AND d.status = 'assigned'
     AND d.posted_at IS NULL
     AND d.due_on >= (timezone(s.tz, now()))::date - 1
     AND (d.due_on + s.local_time + interval '40 minutes') < timezone(s.tz, now());
  GET DIAGNOSTICS v_missed = ROW_COUNT;

  UPDATE film_cut_slots d
     SET status = 'missed', missed_at = now()
    FROM film_cuts c, film_publish_slots s
   WHERE d.cut_key = c.cut_key
     AND d.slot_key = s.slot_key
     AND c.status IN ('approved', 'scheduled')
     AND c.approved_at IS NOT NULL
     AND timezone(s.tz, c.approved_at) <= (d.due_on + s.local_time + interval '40 minutes')
     AND d.status = 'queued'
     AND d.due_on >= (timezone(s.tz, now()))::date - 1
     AND (d.due_on + s.local_time + interval '40 minutes') < timezone(s.tz, now());
  GET DIAGNOSTICS v_cut_missed = ROW_COUNT;
  v_missed := v_missed + v_cut_missed;

  RETURN jsonb_build_object('opened', v_opened, 'newly_missed', v_missed, 'watched_at', now());
END
$$;

CREATE OR REPLACE FUNCTION public.film_slot_alarm()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_why text;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_slot_alarm: service admission required' USING ERRCODE = '42501';
  END IF;

  SELECT string_agg(line, '; ' ORDER BY line)
    INTO v_why
    FROM (
      SELECT format('%s %s %s', d.slot_key, d.due_on, d.status) AS line
        FROM film_publish_due d
        JOIN film_publish_slots s ON s.slot_key = d.slot_key
       WHERE d.due_on >= (timezone(s.tz, now()))::date - 1
         AND (
           d.status = 'missed'
           OR (d.status = 'assigned'
               AND (d.due_on + s.local_time + interval '40 minutes') < timezone(s.tz, now()))
           OR (s.alarm_when_empty AND d.status = 'open'
               AND (d.due_on + s.local_time + interval '40 minutes') < timezone(s.tz, now()))
         )
      UNION ALL
      SELECT format('cut %s %s %s', cs.cut_key, cs.due_on, cs.status)
        FROM film_cut_slots cs
        JOIN film_cuts c ON c.cut_key = cs.cut_key
        JOIN film_publish_slots ss ON ss.slot_key = cs.slot_key
       WHERE c.status IN ('approved', 'scheduled')
         AND cs.due_on >= (timezone(ss.tz, now()))::date - 1
         AND (
           cs.status = 'missed'
           OR (cs.status = 'queued'
               AND c.approved_at IS NOT NULL
               AND timezone(ss.tz, c.approved_at) <= (cs.due_on + ss.local_time + interval '40 minutes')
               AND (cs.due_on + ss.local_time + interval '40 minutes') < timezone(ss.tz, now()))
         )
    ) q;
  IF v_why IS NOT NULL THEN
    RAISE EXCEPTION 'film slot: %', v_why;
  END IF;
END
$$;

COMMENT ON FUNCTION public.film_slot_watch() IS
  'Opens today''s due rows once the local minute has passed, and marks an assignment missed 40 minutes later. Does not raise. Cron film-slot-watch, hourly at :50.';
COMMENT ON FUNCTION public.film_slot_alarm() IS
  'Raises when a slot was missed in the last two local days, or when alarm_when_empty is on and today''s slot is still empty past the grace. Cron film-slot-alarm, hourly at :55. Service role only.';

CREATE OR REPLACE FUNCTION public.film_publish(p_cut text, p_slot text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cut_status text;
  v_active boolean;
  v_platform text;
  v_endpoint text;
  v_queued boolean;
  reasons text[] := '{}';
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'film_publish: service admission required' USING ERRCODE = '42501';
  END IF;

  SELECT s.active, s.platform, a.init_endpoint
    INTO v_active, v_platform, v_endpoint
    FROM film_publish_slots s
    JOIN film_platform_apis a ON a.platform = s.platform
   WHERE s.slot_key = p_slot;
  IF v_platform IS NULL THEN
    reasons := array_append(reasons, 'slot_unknown');
  ELSE
    IF NOT v_active THEN
      reasons := array_append(reasons, 'slot_inactive');
    END IF;
  END IF;

  SELECT status INTO v_cut_status FROM film_cuts WHERE cut_key = p_cut;
  IF v_cut_status IS NULL THEN
    reasons := array_append(reasons, 'cut_unknown');
  ELSIF v_cut_status NOT IN ('approved', 'scheduled') THEN
    reasons := array_append(reasons, 'cut_not_approved');
  END IF;

  IF v_platform IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM film_cut_slots cs
       WHERE cs.cut_key = p_cut AND cs.slot_key = p_slot AND cs.status = 'queued'
    ) INTO v_queued;
    IF NOT v_queued THEN
      reasons := array_append(reasons, 'not_queued');
    END IF;
  END IF;

  -- The same refusal on every platform. instagram-connect's token is a read scope.
  reasons := array_append(reasons, 'no_publish_credential');

  RETURN jsonb_build_object(
    'disposition', 'refused',
    'platform', v_platform,
    'endpoint', v_endpoint,
    'reasons', to_jsonb(reasons));
END
$$;

COMMENT ON FUNCTION public.film_publish(text, text) IS
  'The one publish gate. Same arguments and the same refusal for youtube, youtube_shorts, instagram_reels and tiktok. Does not call the platform and does not write social_posts. no_publish_credential stays until a publish token exists; a read token is not one.';

REVOKE ALL ON FUNCTION public.film_assign_slot(text, text, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.film_mark_posted(text, date, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.film_slot_watch() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.film_slot_alarm() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.film_publish(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.film_assign_slot(text, text, date) TO service_role;
GRANT EXECUTE ON FUNCTION public.film_mark_posted(text, date, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.film_slot_watch() TO service_role;
GRANT EXECUTE ON FUNCTION public.film_slot_alarm() TO service_role;
GRANT EXECUTE ON FUNCTION public.film_publish(text, text) TO service_role;

ALTER TABLE public.film_figure_columns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_forms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_form_beats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_platform_apis ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_publish_slots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_pieces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_publish_due ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_form_days ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_cuts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.film_cut_slots ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['film_figure_columns', 'film_forms', 'film_form_beats', 'film_platform_apis', 'film_publish_slots', 'film_cuts', 'film_cut_slots'] LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_read', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO anon, authenticated USING (true)', t || '_read', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO anon, authenticated', t);
  END LOOP;
  REVOKE ALL ON public.film_pieces FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON public.film_publish_due FROM PUBLIC, anon, authenticated;
  REVOKE ALL ON public.film_form_days FROM PUBLIC, anon, authenticated;
  GRANT SELECT, INSERT, UPDATE ON public.film_pieces TO service_role;
  GRANT SELECT, INSERT, UPDATE ON public.film_publish_due TO service_role;
  GRANT SELECT, INSERT, UPDATE ON public.film_cuts TO service_role;
  GRANT SELECT, INSERT, UPDATE ON public.film_cut_slots TO service_role;
END $$;

DO $$
DECLARE j text;
BEGIN
  FOR j IN SELECT jobname FROM cron.job WHERE jobname IN ('film-slot-watch', 'film-slot-alarm') LOOP
    PERFORM cron.unschedule(j);
  END LOOP;
  PERFORM cron.schedule('film-slot-watch', '50 * * * *',
    $cmd$SET statement_timeout = '20s'; SELECT public.film_slot_watch();$cmd$);
  PERFORM cron.schedule('film-slot-alarm', '55 * * * *',
    $cmd$SET statement_timeout = '20s'; SELECT public.film_slot_alarm();$cmd$);
END $$;

-- Register after schedule: an active cron job with no job_registry row is an unregistered breach.
SELECT public.job_registry_register(
  'film-slot-watch', 'skylar',
  'Opens the day film_publish_due rows after 17:05 America/Los_Angeles and marks an approved cut missed 40 minutes later.',
  20000, 2, 0.34, interval '6 hours', 0.01,
  'No finished runs (the job is new, 2026-12-18). One run an hour at minute 50; the command caps statement_timeout at 20s. Budget is that cap, 2 runs an hour, a 6 hour window, failure rate 0.34, and 1 percent of cron time until job_run_hourly has a week.',
  'film-form-clock migration 20261218015300',
  false, 3, 'supabase/migrations/20261218015300_film_form_and_slot_watch.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'film-slot-watch');

SELECT public.job_registry_register(
  'film-slot-alarm', 'skylar',
  'Raises when an approved cut missed its 17:05 America/Los_Angeles slot in the last two local days. The raise is the alarm.',
  20000, 2, 0.34, interval '6 hours', 0.01,
  'No finished runs (the job is new, 2026-12-18). One run an hour at minute 55; the command caps statement_timeout at 20s. failure_is_signal is on because a raise is the page, not a broken job. Budget matches the watch.',
  'film-form-clock migration 20261218015300',
  true, 3, 'supabase/migrations/20261218015300_film_form_and_slot_watch.sql')
 WHERE NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'film-slot-alarm');

DO $chk$
DECLARE
  v_good jsonb := $g${
    "form": "fireship",
    "beats": [
      {"beat": "hook", "seconds": 4, "spoken": "Same car, sold twice.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_photo"], "credit": ["credit"]}},
      {"beat": "subject", "seconds": 3, "spoken": "The car itself.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_photo"], "credit": ["credit"]}},
      {"beat": "evidence", "seconds": 4, "spoken": "What the seller wrote.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["subject_quote"], "credit": ["credit"]}},
      {"beat": "measure", "seconds": 3, "spoken": "The first sale.",
       "figure_column": "auction_events.winning_bid", "figure_row": "lot-a",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "figure": ["figure"]}},
      {"beat": "measure", "seconds": 3, "spoken": "The later sale.",
       "figure_column": "auction_events.winning_bid", "figure_row": "lot-b",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "figure": ["figure"]}},
      {"beat": "relative", "seconds": 5, "spoken": "What the family did.",
       "figure_column": "family_price_index.index_usd", "figure_row": "family-a",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"],
                 "stage": ["chart"], "figure": ["figure"]}},
      {"beat": "turn", "seconds": 4, "spoken": "What that does not settle.",
       "zones": {"mark": ["nuke_mark"], "caption": ["caption"], "source": ["source_line"]}},
      {"beat": "end", "seconds": 2, "spoken": "The mark.",
       "zones": {"mark": ["nuke_mark"]}}
    ]
  }$g$;
  v_bad jsonb;
  v_n int;
  v_why text;
  v_due date;
  v_post uuid;
BEGIN
  IF to_regprocedure('public.film_form_violations(jsonb)') IS NULL THEN
    RAISE EXCEPTION 'film_form_violations missing';
  END IF;
  SELECT count(*), string_agg(format('%s %s', rule, COALESCE(detail, '')), '; ')
    INTO v_n, v_why
    FROM film_form_violations(v_good);
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'fireship plan should pass: %', v_why;
  END IF;

  v_bad := jsonb_set(v_good, '{beats,6,spoken}', '"About 49 cents."');
  SELECT count(*) INTO v_n FROM film_form_violations(v_bad);
  IF v_n = 0 THEN
    RAISE EXCEPTION 'a number in the turn should fail';
  END IF;

  SELECT count(*) INTO v_n
    FROM film_form_violations('{"form":"youtube_long","beats":[]}'::jsonb)
   WHERE rule = 'form_unset';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'a full-length plan with no beats must fail';
  END IF;

  v_bad := jsonb_set(v_good, '{beats,5,figure_column}', '"family_price_index.n"');
  SELECT count(*) INTO v_n
    FROM film_form_violations(v_bad)
   WHERE rule = 'relative_not_index';
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'the relative beat must cite the family index';
  END IF;

  IF has_function_privilege('anon', 'public.film_slot_watch()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.film_slot_alarm()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.film_assign_slot(text,text,date)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.film_publish(text,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.film_slot_watch()', 'EXECUTE') THEN
    RAISE EXCEPTION 'slot writers must be service_role only';
  END IF;
  IF NOT has_function_privilege('anon', 'public.film_form_violations(jsonb)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon must be able to check a plan';
  END IF;
  IF (SELECT count(*) FROM film_publish_slots WHERE active) <> 3 THEN
    RAISE EXCEPTION 'expected 3 daily slots';
  END IF;
  IF (SELECT count(*) FROM film_cuts) <> 13 THEN
    RAISE EXCEPTION 'expected 13 developed cuts';
  END IF;
  IF (SELECT count(*) FROM film_cut_slots) <> 39 THEN
    RAISE EXCEPTION 'expected 39 queued slot rows';
  END IF;
  IF (SELECT due_on FROM film_cut_slots WHERE cut_key = 'open' AND slot_key = 'shorts-daily') <> DATE '2026-12-18' THEN
    RAISE EXCEPTION 'the first cut is due 2026-12-18';
  END IF;
  IF (SELECT status FROM film_cuts WHERE cut_key = 'open') <> 'developed'
     OR (SELECT approved_at FROM film_cuts WHERE cut_key = 'open') IS NOT NULL THEN
    RAISE EXCEPTION 'a rendered cut stays developed until it is approved';
  END IF;
  IF (SELECT count(*) FROM film_platform_apis) <> 4 THEN
    RAISE EXCEPTION 'expected one api row for each platform';
  END IF;
  IF (SELECT count(DISTINCT init_endpoint) FROM film_platform_apis
       WHERE platform IN ('youtube', 'youtube_shorts')) <> 1 THEN
    RAISE EXCEPTION 'full-length and shorts must share videos.insert';
  END IF;
  IF (SELECT publish_endpoint FROM film_platform_apis WHERE platform = 'instagram_reels')
       IS DISTINCT FROM 'https://graph.instagram.com/{ig-user-id}/media_publish'
     OR (SELECT publish_endpoint FROM film_platform_apis WHERE platform = 'tiktok')
       IS DISTINCT FROM 'https://open.tiktokapis.com/v2/post/publish/video/init/' THEN
    RAISE EXCEPTION 'instagram and tiktok publish calls drifted';
  END IF;
  IF (SELECT active FROM film_publish_slots WHERE slot_key = 'youtube-channel') THEN
    RAISE EXCEPTION 'the full-length slot stays inactive until its form has beats';
  END IF;
  IF EXISTS (SELECT 1 FROM film_cut_slots WHERE slot_key = 'youtube-channel') THEN
    RAISE EXCEPTION 'a short must not queue on the full-length slot';
  END IF;
  IF (SELECT film_publish('open', 'shorts-daily')->'reasons')
       IS DISTINCT FROM (SELECT film_publish('open', 'reels-daily')->'reasons')
     OR (SELECT film_publish('open', 'shorts-daily')->'reasons')
       IS DISTINCT FROM (SELECT film_publish('open', 'tiktok-daily')->'reasons') THEN
    RAISE EXCEPTION 'the three short platforms must refuse a developed cut for the same reasons';
  END IF;
  IF NOT ((SELECT film_publish('open', 'shorts-daily')->'reasons') ? 'cut_not_approved'
      AND (SELECT film_publish('open', 'shorts-daily')->'reasons') ? 'no_publish_credential')
     OR (SELECT film_publish('open', 'shorts-daily')->>'disposition') IS DISTINCT FROM 'refused' THEN
    RAISE EXCEPTION 'a developed cut is refused, and nothing is posted';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'film-slot-watch')
     OR NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'film-slot-alarm') THEN
    RAISE EXCEPTION 'slot jobs not scheduled';
  END IF;
  IF (SELECT count(*) FROM job_registry
       WHERE jobname IN ('film-slot-watch', 'film-slot-alarm') AND status = 'active') <> 2 THEN
    RAISE EXCEPTION 'slot jobs must be registered active';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM job_registry WHERE jobname = 'film-slot-alarm' AND failure_is_signal) THEN
    RAISE EXCEPTION 'the slot alarm raises on purpose';
  END IF;

  -- Noon local is after 17:45 read as UTC and before the 17:45 local grace.
  -- Yesterday stays inside the one-day lookback. The probe rolls back.
  v_due := (timezone('America/Los_Angeles', now()))::date - 1;
  BEGIN
    UPDATE film_cut_slots
       SET due_on = DATE '1999-01-01'
                    + CASE slot_key
                        WHEN 'shorts-daily' THEN 0
                        WHEN 'reels-daily' THEN 1
                        ELSE 2
                      END
     WHERE due_on = v_due
       AND slot_key IN ('shorts-daily', 'reels-daily', 'tiktok-daily')
       AND cut_key <> 'open';
    UPDATE film_cuts SET status = 'approved' WHERE cut_key = 'open';
    UPDATE film_cuts
       SET approved_at = (v_due + time '12:00') AT TIME ZONE 'America/Los_Angeles'
     WHERE cut_key = 'open';
    UPDATE film_cut_slots
       SET due_on = v_due
     WHERE cut_key = 'open'
       AND slot_key IN ('shorts-daily', 'reels-daily', 'tiktok-daily');
    PERFORM public.film_slot_watch();
    IF EXISTS (
      SELECT 1 FROM film_cut_slots
       WHERE cut_key = 'open' AND due_on = v_due AND status IS DISTINCT FROM 'missed'
    ) THEN
      RAISE EXCEPTION 'noon approval before the local grace must be missed';
    END IF;
    BEGIN
      PERFORM public.film_slot_alarm();
      RAISE EXCEPTION 'the alarm must see a noon approval that missed';
    EXCEPTION
      WHEN raise_exception THEN
        IF SQLERRM NOT LIKE 'film slot:%' THEN
          RAISE;
        END IF;
    END;
    RAISE EXCEPTION 'rollback noon probe';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM IS DISTINCT FROM 'rollback noon probe' THEN
        RAISE;
      END IF;
  END;

  BEGIN
    UPDATE film_cut_slots
       SET due_on = DATE '1999-01-01'
                    + CASE slot_key
                        WHEN 'shorts-daily' THEN 0
                        WHEN 'reels-daily' THEN 1
                        ELSE 2
                      END
     WHERE due_on = v_due
       AND slot_key IN ('shorts-daily', 'reels-daily', 'tiktok-daily')
       AND cut_key <> 'open';
    UPDATE film_cuts SET status = 'approved' WHERE cut_key = 'open';
    UPDATE film_cuts
       SET approved_at = (v_due + time '18:00') AT TIME ZONE 'America/Los_Angeles'
     WHERE cut_key = 'open';
    UPDATE film_cut_slots
       SET due_on = v_due
     WHERE cut_key = 'open'
       AND slot_key IN ('shorts-daily', 'reels-daily', 'tiktok-daily');
    PERFORM public.film_slot_watch();
    IF EXISTS (
      SELECT 1 FROM film_cut_slots
       WHERE cut_key = 'open' AND due_on = v_due AND status IS DISTINCT FROM 'queued'
    ) THEN
      RAISE EXCEPTION 'an approval after the local grace must stay queued';
    END IF;
    PERFORM public.film_slot_alarm();
    RAISE EXCEPTION 'rollback late probe';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM IS DISTINCT FROM 'rollback late probe' THEN
        RAISE;
      END IF;
  END;

  BEGIN
    INSERT INTO film_pieces (piece_key, form_key, status, plan, run_id) VALUES
      ('probe_a', 'fireship', 'approved', v_good, 'film-form-clock-probe'),
      ('probe_b', 'fireship', 'approved', v_good, 'film-form-clock-probe');
    INSERT INTO film_publish_due (slot_key, due_on, status, piece_key, assigned_at)
    VALUES ('shorts-daily', DATE '2099-01-01', 'assigned', 'probe_a', now());
    BEGIN
      INSERT INTO film_publish_due (slot_key, due_on, status, piece_key, assigned_at)
      VALUES ('reels-daily', DATE '2099-01-01', 'assigned', 'probe_b', now());
      RAISE EXCEPTION 'a second piece on the same form and day must fail';
    EXCEPTION
      WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%already has another piece%' THEN
          RAISE;
        END IF;
    END;
    INSERT INTO film_publish_due (slot_key, due_on, status, piece_key, assigned_at)
    VALUES ('tiktok-daily', DATE '2099-01-01', 'assigned', 'probe_a', now());
    IF (SELECT piece_key FROM film_form_days
         WHERE form_key = 'fireship' AND due_on = DATE '2099-01-01') IS DISTINCT FROM 'probe_a' THEN
      RAISE EXCEPTION 'one form day keeps the first piece';
    END IF;
    RAISE EXCEPTION 'rollback day probe';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM IS DISTINCT FROM 'rollback day probe' THEN
        RAISE;
      END IF;
  END;
  IF (SELECT count(*) FROM film_pieces) <> 0 OR EXISTS (SELECT 1 FROM film_form_days) THEN
    RAISE EXCEPTION 'the day probe must roll back';
  END IF;
  IF has_table_privilege('anon', 'public.film_form_days', 'SELECT') THEN
    RAISE EXCEPTION 'form days are not public';
  END IF;

  BEGIN
    INSERT INTO film_pieces (piece_key, form_key, status, plan, run_id)
    VALUES ('probe_a', 'fireship', 'approved', v_good, 'film-form-clock-probe');
    PERFORM public.film_assign_slot('probe_a', 'shorts-daily', DATE '2099-01-01');
    PERFORM public.film_assign_slot('probe_a', 'reels-daily', DATE '2099-01-01');
    INSERT INTO social_posts (platform) VALUES ('x') RETURNING id INTO v_post;
    BEGIN
      PERFORM public.film_mark_posted('shorts-daily', DATE '2099-01-01', v_post);
      RAISE EXCEPTION 'an x post must not close a youtube slot';
    EXCEPTION
      WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%post platform%' THEN
          RAISE;
        END IF;
    END;
    INSERT INTO social_posts (platform) VALUES ('youtube') RETURNING id INTO v_post;
    PERFORM public.film_mark_posted('shorts-daily', DATE '2099-01-01', v_post);
    BEGIN
      PERFORM public.film_mark_posted('reels-daily', DATE '2099-01-01', v_post);
      RAISE EXCEPTION 'one post must not close a second slot';
    EXCEPTION
      WHEN raise_exception THEN
        IF SQLERRM NOT LIKE '%already closed a slot%' THEN
          RAISE;
        END IF;
    END;
    RAISE EXCEPTION 'rollback post probe';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM IS DISTINCT FROM 'rollback post probe' THEN
        RAISE;
      END IF;
  END;
  IF (SELECT count(*) FROM film_pieces) <> 0 THEN
    RAISE EXCEPTION 'the post probe must roll back';
  END IF;

  BEGIN
    INSERT INTO film_pieces (piece_key, form_key, status, plan, run_id)
    VALUES ('probe_a', 'fireship', 'approved', v_good, 'film-form-clock-probe');
    PERFORM public.film_assign_slot('probe_a', 'shorts-daily', DATE '2099-01-02');
    PERFORM public.film_assign_slot('probe_a', 'reels-daily', DATE '2099-01-02');
    UPDATE film_pieces SET status = 'pulled' WHERE piece_key = 'probe_a';
    IF EXISTS (
      SELECT 1 FROM film_form_days
       WHERE form_key = 'fireship' AND due_on = DATE '2099-01-02'
    ) THEN
      RAISE EXCEPTION 'pulling the piece must release the day';
    END IF;
    RAISE EXCEPTION 'rollback pull probe';
  EXCEPTION
    WHEN raise_exception THEN
      IF SQLERRM IS DISTINCT FROM 'rollback pull probe' THEN
        RAISE;
      END IF;
  END;
END
$chk$;
