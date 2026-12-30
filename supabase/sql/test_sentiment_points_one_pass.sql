-- Contract for 20261230235700_sentiment_points_one_pass in a fresh dm_refinement_* database: the one-pass comment map gives the
-- answer the three-pass one gave, and a car that goes private takes its comments with it on the next read.
-- The rollback file holds the earlier definition, so it is loaded first as the live one. Fixture rows only.
-- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;

-- The columns the reader touches, the live row policies, and stand-ins for the two cohort readers.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz);
CREATE TABLE public.canonical_models (make text, canonical_model text, aliases text[]);
CREATE TABLE public.make_model_profiles (subject_id uuid, canonical_make text, canonical_model text, grain text, year integer);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), content_hash text,
  sentiment_score integer, community_stance_score numeric, comment_type text, bid_amount numeric, is_seller boolean,
  author_username text, comment_likes integer, comment_text text, source_url text, UNIQUE (vehicle_id, content_hash));
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.auction_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY v ON public.vehicles FOR SELECT TO anon USING (is_public = true);
CREATE POLICY c ON public.auction_comments FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id));
CREATE FUNCTION public.cohort_members(uuid) RETURNS TABLE (vehicle_id uuid) LANGUAGE sql STABLE AS 'SELECT id FROM public.vehicles';
CREATE FUNCTION public.cohort_members_public(uuid) RETURNS TABLE (vehicle_id uuid) LANGUAGE sql STABLE SECURITY DEFINER
  AS 'SELECT id FROM public.vehicles WHERE is_public AND deleted_at IS NULL';
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;

INSERT INTO public.canonical_models VALUES ('Porsche', '911', ARRAY['Nine Eleven']);
INSERT INTO public.make_model_profiles VALUES (md5('s')::uuid, 'PORSCHE', '911', 'year', 1987), (md5('e')::uuid, 'PORSCHE', '912', 'year', 1968);
INSERT INTO public.vehicles SELECT md5('v' || n)::uuid, n <> 4, NULL FROM generate_series(1, 4) n;   -- car 4 is private
-- 40 comments a car: some unscored, some bids, some with a stance, one of those without a sentiment
INSERT INTO public.auction_comments
  SELECT md5(v || '-' || n)::uuid, md5('v' || v)::uuid, n::text, CASE WHEN n % 4 <> 0 THEN n * 5 - 100 + v END,
         CASE WHEN n % 8 IN (0, 1) THEN round((n - 20) / 20.0, 2) END, CASE WHEN n % 10 = 3 THEN 'bid' ELSE 'comment' END,
         CASE WHEN n % 10 = 7 THEN 1000 END, n = 1, 'person' || n, n, 'Comment ' || v || '-' || n, 'https://example.test/' || v
    FROM generate_series(1, 4) v, generate_series(1, 40) n;

\ir ../rollbacks/20261230235700_sentiment_points_one_pass_down.sql
SELECT pg_get_functiondef('public.get_make_model_sentiment_points(text,text,integer,text)'::regprocedure) AS def0 \gset
SET ROLE anon;
SELECT public.get_make_model_sentiment_points('porsche', 'nine eleven', 1987) AS before,
       public.get_make_model_sentiment_points('porsche', '914', 1974) AS unknown_before \gset
RESET ROLE;
SELECT pg_temp.ok('the fixture has points and stances', (:'before'::jsonb #>> '{comment_points,n}')::int > 50
  AND (:'before'::jsonb #>> '{second_axis,n}')::int > 0 AND position('Comment 4-' IN :'before') = 0);

\ir ../migrations/20261230235700_sentiment_points_one_pass.sql
\ir ../migrations/20261230235700_sentiment_points_one_pass.sql
SET ROLE anon;
SELECT pg_temp.ok('the answer is the same',
  public.get_make_model_sentiment_points('porsche', 'nine eleven', 1987) = :'before'::jsonb);
SELECT pg_temp.ok('an unregistered cohort still says so',
  public.get_make_model_sentiment_points('porsche', '914', 1974) = :'unknown_before'::jsonb);
SELECT pg_temp.ok('the caller keeps its own planner setting', current_setting('enable_indexscan') = 'on');
RESET ROLE;

UPDATE public.vehicles SET is_public = false WHERE id = md5('v1')::uuid;
UPDATE public.vehicles SET deleted_at = now() WHERE id = md5('v2')::uuid;
SET ROLE anon;
SELECT pg_temp.ok('a car made private or deleted takes its comments along', position('Comment 1-' IN r::text) = 0
    AND position('Comment 2-' IN r::text) = 0 AND position('Comment 3-' IN r::text) > 0 AND r #>> '{comment_points,n_vehicles}' = '1')
  FROM public.get_make_model_sentiment_points('Porsche', '911', 1987) r;
RESET ROLE;
UPDATE public.vehicles SET is_public = false;
SET ROLE anon;
SELECT pg_temp.ok('a cohort with no public car is empty, not an error', r #>> '{comment_points,n}' = '0' AND r #>> '{spectrum,populated}' = 'false')
  FROM public.get_make_model_sentiment_points('Porsche', '911', 1987) r;
RESET ROLE;

\ir ../rollbacks/20261230235700_sentiment_points_one_pass_down.sql
SELECT pg_temp.ok('the rollback restores the reader',
  pg_get_functiondef('public.get_make_model_sentiment_points(text,text,integer,text)'::regprocedure) = :'def0');
