-- PG17, empty disposable dm_refinement_* database only. Proves 20261225090510_plain_shelf_names.sql: the feed's five
-- shelves get names a car person knows, in the same order, and nothing else of their rules changes.
-- Run: scripts/ci/run-db-contracts.sh test_plain_shelf_names.sql
\set ON_ERROR_STOP on
SET client_min_messages = notice;
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace) THEN
    RAISE EXCEPTION 'empty disposable PG17 dm_refinement database required';
  END IF;
END $$;
CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;

-- The table and its rows as they stand on production.
CREATE TABLE public.card_dress_tiers (tier_key text PRIMARY KEY, min_points smallint NOT NULL UNIQUE,
  cabinet smallint NOT NULL UNIQUE CHECK (cabinet BETWEEN 1 AND 9), cabinet_label text NOT NULL, frames text[] NOT NULL,
  parallel_tier text NOT NULL, ornament text NOT NULL, rule text NOT NULL, run_id text NOT NULL, created_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.card_dress_tiers (tier_key, min_points, cabinet, cabinet_label, frames, parallel_tier, ornament, rule, run_id) VALUES
  ('plain',    -99, 5, 'Commons',      ARRAY['house'],            'plain',    'none',        'Earned nothing.', 'card-cohort-20261204'),
  ('standard',   2, 4, 'Open shelf',   ARRAY['house','creature'], 'common',   'keyline',     'Two points.',     'card-cohort-20261204'),
  ('foil',       4, 3, 'Foil case',    ARRAY['stages','battle'],  'uncommon', 'bevel',       'Four points.',    'card-cohort-20261204'),
  ('premium',    6, 2, 'Premium case', ARRAY['tech'],             'rare',     'bevel_metal', 'Six points.',     'card-cohort-20261204'),
  ('grail',      8, 1, 'Top case',     ARRAY['tech'],             'ultra',    'gold',        'Eight points.',   'card-cohort-20261204');
CREATE TABLE public.t_before AS SELECT * FROM public.card_dress_tiers;
CREATE FUNCTION public.t_names() RETURNS text LANGUAGE sql AS
  $$ SELECT string_agg(cabinet || ' ' || cabinet_label, ', ' ORDER BY min_points DESC) FROM public.card_dress_tiers $$;

SELECT public.t_assert(public.t_names() = '1 Top case, 2 Premium case, 3 Foil case, 4 Open shelf, 5 Commons', 'before: the names of a card shop');

\ir ../migrations/20261225090510_plain_shelf_names.sql
\ir ../migrations/20261225090510_plain_shelf_names.sql

SELECT public.t_assert(public.t_names() = '1 Top cars, 2 High-end cars, 3 Collector cars, 4 Enthusiast cars, 5 Everyday cars',
  'after, applied twice: names a car person knows, most points first');
SELECT public.t_assert(NOT EXISTS (
    SELECT to_jsonb(b) - 'cabinet_label' FROM public.t_before b EXCEPT SELECT to_jsonb(t) - 'cabinet_label' FROM public.card_dress_tiers t)
  AND (SELECT count(*) FROM public.card_dress_tiers) = 5, 'points, order, frames and rules stay as they were');

-- Somebody else renamed or added a shelf in the meantime: the migration refuses and changes nothing.
UPDATE public.card_dress_tiers t SET cabinet_label = CASE t.cabinet WHEN 3 THEN 'Another name' ELSE b.cabinet_label END
  FROM public.t_before b WHERE b.tier_key = t.tier_key;
\set ON_ERROR_STOP off
\ir ../migrations/20261225090510_plain_shelf_names.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(public.t_names() = '1 Top case, 2 Premium case, 3 Another name, 4 Open shelf, 5 Commons',
  'other names than on 2026-12-25: refused, nothing renamed');
