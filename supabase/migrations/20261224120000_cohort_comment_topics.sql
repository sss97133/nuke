-- cohort_comment_topics: what the room asks about a model, folded from its own comments, and where one lot stands on each.
--
-- Why: the questions worth asking of a lot's photos are not a hand list. Bidders already ask them, model by model.
--   Measured 2026-12-24 from auction_comments (120 most recent lots per cohort, comments that are not bids):
--   BMW M3 2003-2007: subframe asked in 116 of 245 lots, vanos 115, rod 112, bearings 102.
--   Toyota Land Cruiser 1992-1996: gasket, lockers, knuckles. Mazda MX-5 Miata 1990-1997: belt, crank, airbag.
--   condition_taxonomy matched 3 of one M3 lot's 55 comments; no stored row says what a model's buyers check.
--
-- Rows.
--   cohort_comment_topics, grain (family_id, year_mid, lexeme): a cohort is the lots of one mv_family_outcomes family
--     whose car's year is within 2 of year_mid (no generation table exists; vehicles.generation is about 1% filled).
--     lots = cohort lots whose comments hold the word; asked_lots = lots where a comment that is not the seller's and
--     is marked has_question holds it; seller_lots = lots where a seller comment holds it; seller_media_lots = lots
--     where a seller comment holding it carried media. Words are to_tsvector('simple') lexemes: single words, not
--     phrases ("rod" and "bearings" are two rows). Kept when asked_lots >= greatest(8, 8% of the cohort).
--   cohort_comment_topic_runs, grain (family_id, year_mid): one row per fold, its lot count, rows kept and clock.
--   comment_topic_background, grain (lexeme): over every folded family, how many hold the word and the sum of each
--     family's highest asked share. A word asked everywhere ("what", "thanks") is not a model's question.
-- Writer: cohort_comment_topics_tick() from pg_cron, one cohort a run: the cohort with the most lots that are live or
--   closed in the last 14 days and no fold in 30 days. When the background is over 6 hours old the run refreshes it
--   and folds nothing.
-- Reader: lot_comment_questions(auction_event_id): the cohort's topics that are asked in at least 10% of its lots,
--   present in under 90% of them (a word in every lot is the car's name), and asked at 3 times the rate of other
--   families once 20 families are folded; for each, what this lot's comments hold: asked here, seller spoke, seller
--   posted media with it. No author is returned. Every house whose comments land in auction_comments is read alike.
-- Cost, measured 2026-12-24 through scripts/data/q.sh (the fold's select, read only): 4.52 s, 4.58 s, 4.71 s on the
--   M3 cohort and 4.39 s on the Land Cruiser cohort at 120 lots; 250 lots took 9.4 s, so the fold stops at 120.
-- Not in this change: phrases, a map from a topic to subject_taxonomy / condition_taxonomy keys, and any photo read.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.cohort_comment_topics (
  family_id         uuid        NOT NULL,
  year_mid          integer     NOT NULL,
  lexeme            text        NOT NULL,
  lots              integer     NOT NULL,
  asked_lots        integer     NOT NULL,
  seller_lots       integer     NOT NULL,
  seller_media_lots integer     NOT NULL,
  cohort_lots       integer     NOT NULL CHECK (cohort_lots > 0),
  folded_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (family_id, year_mid, lexeme),
  CHECK (asked_lots <= lots AND lots <= cohort_lots AND seller_media_lots <= seller_lots)
);
COMMENT ON TABLE public.cohort_comment_topics IS
  'Fold of auction_comments: per model family and year window, the words bidders ask about, with lot counts. Written only by cohort_comment_topics_fold(). Derived; recomputed, never testimony.';

CREATE TABLE IF NOT EXISTS public.cohort_comment_topic_runs (
  family_id    uuid        NOT NULL,
  year_mid     integer     NOT NULL,
  brand        text        NOT NULL,
  cohort_lots  integer     NOT NULL,
  lexemes      integer     NOT NULL,
  folded_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (family_id, year_mid)
);
COMMENT ON TABLE public.cohort_comment_topic_runs IS
  'One row per cohort fold of cohort_comment_topics: lots read, words kept, clock. The tick picks the next cohort from it.';

CREATE TABLE IF NOT EXISTS public.comment_topic_background (
  lexeme          text        PRIMARY KEY,
  families        integer     NOT NULL,
  share_sum       numeric     NOT NULL,
  families_total  integer     NOT NULL,
  refreshed_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.comment_topic_background IS
  'Fold of cohort_comment_topics across families: how many families ask about a word and the sum of each family''s highest asked share. lot_comment_questions() uses it to drop words asked about every car.';

ALTER TABLE public.cohort_comment_topics     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cohort_comment_topic_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_topic_background  ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.cohort_comment_topics, public.cohort_comment_topic_runs, public.comment_topic_background
  FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.cohort_comment_topics, public.cohort_comment_topic_runs, public.comment_topic_background
  TO service_role;

-- Fold one cohort. Returns the number of words kept.
CREATE OR REPLACE FUNCTION public.cohort_comment_topics_fold(p_brand text, p_family_id uuid, p_year_mid integer)
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE
  v_lots integer;
  v_kept integer;
BEGIN
  CREATE TEMP TABLE _cct ON COMMIT DROP AS
  WITH lots AS (
    SELECT a.id
      FROM public.auction_events a
      JOIN public.mv_family_outcomes fo ON fo.vehicle_id = a.vehicle_id
     WHERE fo.brand = p_brand AND fo.family_id = p_family_id
       AND fo.year BETWEEN p_year_mid - 2 AND p_year_mid + 2
       AND a.duplicate_of IS NULL AND a.comments_count > 0
     ORDER BY a.auction_end_date DESC NULLS LAST
     LIMIT 120),
  d AS (
    SELECT c.auction_event_id AS l,
           to_tsvector('simple', string_agg(left(c.comment_text, 700), ' ')) AS allv,
           to_tsvector('simple', coalesce(string_agg(left(c.comment_text, 700), ' ')
             FILTER (WHERE NOT coalesce(c.is_seller, false) AND coalesce(c.has_question, false)), '')) AS askv,
           to_tsvector('simple', coalesce(string_agg(left(c.comment_text, 700), ' ')
             FILTER (WHERE c.is_seller), '')) AS selv,
           to_tsvector('simple', coalesce(string_agg(left(c.comment_text, 700), ' ')
             FILTER (WHERE c.is_seller AND coalesce(c.has_media, false)), '')) AS medv
      FROM public.auction_comments c
      JOIN lots ON lots.id = c.auction_event_id
     WHERE c.comment_type <> 'bid' AND c.comment_text IS NOT NULL
     GROUP BY 1),
  n AS (SELECT count(*)::int AS n FROM d),
  a AS (SELECT u.lexeme, count(*)::int AS lots   FROM d, unnest(d.allv) u GROUP BY 1),
  q AS (SELECT u.lexeme, count(*)::int AS asked  FROM d, unnest(d.askv) u GROUP BY 1),
  s AS (SELECT u.lexeme, count(*)::int AS seller FROM d, unnest(d.selv) u GROUP BY 1),
  m AS (SELECT u.lexeme, count(*)::int AS media  FROM d, unnest(d.medv) u GROUP BY 1)
  SELECT a.lexeme, a.lots, q.asked, coalesce(s.seller, 0) AS seller, coalesce(m.media, 0) AS media, n.n
    FROM a JOIN q USING (lexeme) LEFT JOIN s USING (lexeme) LEFT JOIN m USING (lexeme), n
   WHERE q.asked >= greatest(8, ceil(0.08 * n.n))
     AND length(a.lexeme) BETWEEN 3 AND 40
     AND a.lexeme !~ '^[0-9]+$';

  SELECT coalesce(max(n), 0), count(*) INTO v_lots, v_kept FROM _cct;

  DELETE FROM public.cohort_comment_topics WHERE family_id = p_family_id AND year_mid = p_year_mid;
  INSERT INTO public.cohort_comment_topics
         (family_id, year_mid, lexeme, lots, asked_lots, seller_lots, seller_media_lots, cohort_lots)
  SELECT p_family_id, p_year_mid, lexeme, lots, asked, seller, least(media, seller), n FROM _cct;

  INSERT INTO public.cohort_comment_topic_runs (family_id, year_mid, brand, cohort_lots, lexemes, folded_at)
  VALUES (p_family_id, p_year_mid, p_brand, v_lots, v_kept, now())
  ON CONFLICT (family_id, year_mid) DO UPDATE
    SET brand = EXCLUDED.brand, cohort_lots = EXCLUDED.cohort_lots, lexemes = EXCLUDED.lexemes, folded_at = now();

  DROP TABLE _cct;
  RETURN v_kept;
END
$fn$;

-- Refresh the cross-family background. One group-by over the fold table.
CREATE OR REPLACE FUNCTION public.comment_topic_background_refresh()
RETURNS integer
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE
  v_total integer;
  v_rows  integer;
BEGIN
  SELECT count(DISTINCT family_id) INTO v_total FROM public.cohort_comment_topic_runs WHERE lexemes > 0;
  IF v_total = 0 THEN RETURN 0; END IF;

  DELETE FROM public.comment_topic_background b
   WHERE NOT EXISTS (SELECT 1 FROM public.cohort_comment_topics t WHERE t.lexeme = b.lexeme);

  INSERT INTO public.comment_topic_background (lexeme, families, share_sum, families_total, refreshed_at)
  SELECT f.lexeme, count(*)::int, sum(f.share), v_total, now()
    FROM (SELECT lexeme, family_id, max(asked_lots::numeric / cohort_lots) AS share
            FROM public.cohort_comment_topics GROUP BY 1, 2) f
   GROUP BY f.lexeme
  ON CONFLICT (lexeme) DO UPDATE
    SET families = EXCLUDED.families, share_sum = EXCLUDED.share_sum,
        families_total = EXCLUDED.families_total, refreshed_at = now();
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  RETURN v_rows;
END
$fn$;

-- One unit of work a run: refresh a stale background, or fold the next cohort.
CREATE OR REPLACE FUNCTION public.cohort_comment_topics_tick()
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE
  v_bg   timestamptz;
  v_runs integer;
  r      record;
  v_kept integer;
BEGIN
  SELECT max(refreshed_at) INTO v_bg FROM public.comment_topic_background;
  SELECT count(*) INTO v_runs FROM public.cohort_comment_topic_runs
   WHERE lexemes > 0 AND folded_at > coalesce(v_bg, '-infinity'::timestamptz);
  IF v_runs > 0 AND (v_bg IS NULL OR v_bg < now() - interval '6 hours' OR v_runs >= 12) THEN
    RETURN jsonb_build_object('did', 'background', 'rows', public.comment_topic_background_refresh());
  END IF;

  SELECT fo.brand, fo.family_id, fo.year AS year_mid, count(*) AS n
    INTO r
    FROM public.auction_events a
    JOIN public.mv_family_outcomes fo ON fo.vehicle_id = a.vehicle_id
   WHERE a.auction_end_date > now() - interval '14 days'
     AND a.auction_end_date < now() + interval '14 days'
     AND a.duplicate_of IS NULL AND a.comments_count > 0
     AND fo.family_id IS NOT NULL AND fo.year IS NOT NULL AND fo.brand IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.cohort_comment_topic_runs x
                      WHERE x.family_id = fo.family_id AND x.year_mid = fo.year
                        AND x.folded_at > now() - interval '30 days')
   GROUP BY 1, 2, 3
   ORDER BY count(*) DESC, fo.family_id, fo.year
   LIMIT 1;

  IF r.family_id IS NULL THEN
    RETURN jsonb_build_object('did', 'nothing_due');
  END IF;

  v_kept := public.cohort_comment_topics_fold(r.brand, r.family_id, r.year_mid);
  RETURN jsonb_build_object('did', 'fold', 'family_id', r.family_id, 'year_mid', r.year_mid, 'kept', v_kept);
END
$fn$;

REVOKE ALL ON FUNCTION public.cohort_comment_topics_fold(text, uuid, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.comment_topic_background_refresh()              FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cohort_comment_topics_tick()                    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cohort_comment_topics_fold(text, uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.comment_topic_background_refresh()              TO service_role;
GRANT EXECUTE ON FUNCTION public.cohort_comment_topics_tick()                    TO service_role;

-- Where one lot stands on its model's questions.
CREATE OR REPLACE FUNCTION public.lot_comment_questions(p_auction_event_id uuid)
RETURNS TABLE (
  topic                    text,
  cohort_family_id         uuid,
  cohort_year_mid          integer,
  cohort_lots              integer,
  cohort_asked_lots        integer,
  cohort_asked_share       numeric,
  other_families_share     numeric,
  background_families      integer,
  seller_media_share       numeric,
  asked_here               integer,
  seller_spoke_here        integer,
  seller_media_here        integer,
  status                   text,
  folded_at                timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $fn$
  WITH lot AS (
    SELECT a.id, fo.family_id, fo.year
      FROM public.auction_events a
      JOIN public.vehicles v ON v.id = a.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
      JOIN public.mv_family_outcomes fo ON fo.vehicle_id = a.vehicle_id
     WHERE a.id = p_auction_event_id AND a.duplicate_of IS NULL),
  cohort AS (
    SELECT r.family_id, r.year_mid
      FROM public.cohort_comment_topic_runs r, lot
     WHERE r.family_id = lot.family_id AND abs(r.year_mid - lot.year) <= 2 AND r.lexemes > 0
     ORDER BY abs(r.year_mid - lot.year), r.folded_at DESC
     LIMIT 1),
  topics AS (
    SELECT t.*, b.families, b.families_total,
           CASE WHEN b.families_total > 1
                THEN greatest(b.share_sum - own.share, 0) / (b.families_total - 1) END AS other_share
      FROM public.cohort_comment_topics t
      JOIN cohort c ON c.family_id = t.family_id AND c.year_mid = t.year_mid
      LEFT JOIN public.comment_topic_background b ON b.lexeme = t.lexeme
      LEFT JOIN LATERAL (
        SELECT max(x.asked_lots::numeric / x.cohort_lots) AS share
          FROM public.cohort_comment_topics x
         WHERE x.family_id = t.family_id AND x.lexeme = t.lexeme) own ON true
     WHERE t.asked_lots >= 0.10 * t.cohort_lots
       AND t.lots < 0.90 * t.cohort_lots),
  kept AS (
    SELECT * FROM topics
     WHERE families_total IS NULL OR families_total < 20
        OR (asked_lots::numeric / cohort_lots) >= 3 * greatest(other_share, 0.01)
     ORDER BY asked_lots DESC
     LIMIT 40),
  cm AS MATERIALIZED (
    SELECT coalesce(c.is_seller, false) AS s, coalesce(c.has_question, false) AS hq,
           coalesce(c.has_media, false) AS md, to_tsvector('simple', c.comment_text) AS v
      FROM public.auction_comments c, lot
     WHERE c.auction_event_id = lot.id AND c.comment_type <> 'bid' AND c.comment_text IS NOT NULL),
  here AS (
    SELECT k.lexeme,
           count(*) FILTER (WHERE NOT cm.s AND cm.hq)::int AS asked_here,
           count(*) FILTER (WHERE cm.s)::int              AS seller_spoke_here,
           count(*) FILTER (WHERE cm.s AND cm.md)::int    AS seller_media_here
      FROM kept k
      LEFT JOIN cm ON cm.v @@ plainto_tsquery('simple', k.lexeme)
     GROUP BY k.lexeme)
  SELECT k.lexeme, k.family_id, k.year_mid, k.cohort_lots, k.asked_lots,
         round(k.asked_lots::numeric / k.cohort_lots, 3),
         round(k.other_share, 3),
         CASE WHEN k.families_total >= 20 THEN k.families_total END,
         CASE WHEN k.seller_lots > 0 THEN round(k.seller_media_lots::numeric / k.seller_lots, 3) END,
         h.asked_here, h.seller_spoke_here, h.seller_media_here,
         CASE WHEN h.asked_here > 0 AND h.seller_spoke_here > 0 THEN 'asked_seller_spoke'
              WHEN h.asked_here > 0                             THEN 'asked_no_seller_word'
              WHEN h.seller_spoke_here > 0                      THEN 'seller_volunteered'
              ELSE 'not_raised' END,
         k.folded_at
    FROM kept k JOIN here h USING (lexeme)
   ORDER BY k.asked_lots DESC, k.lexeme
$fn$;

REVOKE ALL ON FUNCTION public.lot_comment_questions(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.lot_comment_questions(uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.lot_comment_questions(uuid) IS
  'For one public lot: the words its model''s bidders ask about (cohort_comment_topics, minus words asked of every car once 20 families are folded) and what this lot''s comments hold on each: asked here, seller spoke, seller posted media. background_families is null until the background is deep enough to trust. No author is returned.';

-- Schedule: one cohort every 5 minutes.
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'cohort-comment-topics') THEN
    PERFORM cron.unschedule('cohort-comment-topics');
  END IF;
  PERFORM cron.schedule('cohort-comment-topics', '1-59/5 * * * *', 'SELECT public.cohort_comment_topics_tick()');
END
$do$;

SELECT public.job_registry_register('cohort-comment-topics', 'skylar',
  'Folds auction_comments into cohort_comment_topics, one model family and year window a run, so lot_comment_questions() can say which of a model''s usual questions a lot has been asked and whether the seller answered.',
  8000, 12, 0.10, interval '1 hour', 0.02,
  'cohort-comment-topics: the fold''s select timed read-only through scripts/data/q.sh on 2026-12-24 at 120 lots: 4.52 s, 4.58 s, 4.71 s (BMW M3 cohort) and 4.39 s (Land Cruiser cohort); 250 lots took 9.4 s, so the fold stops at 120. 12 runs an hour at about 4.6 s is 55 s of each hour, 1.5% of DB time.',
  'migration 20261224120000_cohort_comment_topics', false, 3,
  'supabase/migrations/20261224120000_cohort_comment_topics.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'cohort-comment-topics');
