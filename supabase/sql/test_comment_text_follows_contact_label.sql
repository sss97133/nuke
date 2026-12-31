-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_comment_text -f this-file.sql (scripts/ci/run-db-contracts.sh test_comment_text_follows_contact_label.sql)
-- Proves 20261231005440: a value stored in contact_points for a comment stands as a mark in its words while its type is not labelled shown, in every writing of that
-- value and in no other digits; a type labelled shown leaves the words byte for byte; the rows a caller may read stay the same; six readers follow; a changed line
-- stops the file; it runs twice; its undo leaves the readers as they were.
-- Every name, number and address here is invented. The readers are cut to the line the migration changes, copied from the live bodies of 2026-12-31 00:00 UTC.
-- guardrail-allow(center-key-fk): auction_comments.merged_from_vehicle_id: fixture copy of a production column that has no foreign key; this change does not add it
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
-- As live: a new table in public is open to every role until it is closed.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
CREATE SCHEMA auth;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA public, auth, viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.role', true), '') $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, user_id uuid, is_public boolean NOT NULL DEFAULT true);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_read ON public.vehicles FOR SELECT USING (is_public OR user_id = (SELECT auth.uid()));
CREATE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN auth.role() = 'service_role' THEN true WHEN auth.uid() IS NULL THEN false
              ELSE coalesce((SELECT auth.uid() = v.user_id FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END $$;
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY, auction_event_id text, vehicle_id uuid REFERENCES public.vehicles (id), comment_type text, posted_at timestamptz, sequence_number text, hours_until_close text, author_username text, author_type text, author_total_likes text, is_seller boolean, comment_text text, word_count text, has_question text, has_media text, media_urls text, mentions text, comment_likes text, reply_count text, is_flagged text, bid_amount numeric, is_leading_bid text, bid_increment text, sentiment text, sentiment_score text, toxicity_score text, expertise_indicators text, authenticity_score text, expertise_score text, influence_score text, key_claims text, raw_html text, analyzed_at text, created_at text, platform text, source_url text, content_hash text, author_bat_user_id text, author_external_identity_id text, external_identity_id text, question_categories text, question_primary_l1 text, question_primary_l2 text, question_classified_at text, question_classify_method text, bat_author_id text, bat_comment_id text, bat_author_likes text, likers_count text, merged_from_vehicle_id text, community_stance_score text, stance_scored_at text, stance_model text, condition_polarity text, extracted_claims text, rubric_version text, source_comment_id text);
ALTER TABLE public.auction_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY comments_read ON public.auction_comments FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = auction_comments.vehicle_id));
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_key text UNIQUE NOT NULL, visibility text);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY);
CREATE TABLE public.contact_points (property_id uuid NOT NULL REFERENCES public.observation_properties (id), value text NOT NULL, as_written text NOT NULL, comment_id uuid, observation_id uuid REFERENCES public.vehicle_observations (id), vehicle_id uuid REFERENCES public.vehicles (id));
REVOKE ALL ON public.contact_points FROM anon, authenticated;
CREATE TABLE public.pipeline_registry (table_name text, column_name text, owned_by text, description text, do_not_write_directly boolean, write_via text);

-- The readers' own lines.
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_agg(jsonb_build_object('comment_id', c.id,
            'excerpt', left(c.comment_text, 1200),
            'excerpt_truncated', length(c.comment_text) > 1200) ORDER BY c.id) FROM public.auction_comments c WHERE c.vehicle_id = p_vehicle_id $f$;
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid, p_event uuid, p_filter jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  WITH f AS (SELECT h.id, h.comment_text, coalesce(h.comment_text ~ '[^[:space:]]', false) AS has_text FROM public.auction_comments h WHERE h.vehicle_id = p_vehicle_id)
  SELECT jsonb_agg(jsonb_build_object('comment_id',f.id,
          'excerpt',CASE WHEN f.has_text THEN left(f.comment_text,600) END) ORDER BY f.id) FROM f $f$;
CREATE FUNCTION public.get_make_model_sentiment_points(p_make text, p_model text, p_year integer, p_grain text) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_agg(jsonb_build_object('comment_id', c.id,
          'likes', c.comment_likes, 'text', c.comment_text,   -- the whole comment
          'source_url', c.source_url) ORDER BY c.id) FROM public.auction_comments c $f$;
CREATE FUNCTION public.vehicle_sale_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$
  SELECT jsonb_agg(x.txt ORDER BY x.id) FROM (SELECT ac.id,
           replace(ac.comment_text, '&amp;', '&') AS txt FROM public.auction_comments ac WHERE ac.vehicle_id = p_vehicle_id) x $f$;
CREATE TABLE public.user_comments (id uuid, vehicle_id uuid REFERENCES public.vehicles (id), comment_text text, created_at timestamptz);
CREATE VIEW public.vehicle_comments_unified WITH (security_invoker = true) AS SELECT ac.id::text AS comment_id, ac.vehicle_id, ac.comment_text, ac.posted_at AS observed_at FROM public.auction_comments ac
  UNION ALL SELECT uc.id::text, uc.vehicle_id, uc.comment_text, uc.created_at FROM public.user_comments uc;
CREATE VIEW public.v_user_daily_activity WITH (security_invoker = true) AS
  SELECT v.user_id, ac.vehicle_id, COALESCE(NULLIF("left"(ac.comment_text, 200), ''::text), 'comment'::text) AS summary_text, ac.id AS source_id
    FROM public.vehicles v JOIN public.auction_comments ac ON ac.vehicle_id = v.id;
CREATE TABLE public.t_was AS
  SELECT p.oid::regprocedure::text AS reader, pg_get_functiondef(p.oid) AS def FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f' AND p.proname <> 'vehicle_viewer_tied'
  UNION ALL SELECT c.oid::regclass::text, pg_get_viewdef(c.oid) || c.reloptions::text FROM pg_class c WHERE c.relkind = 'v' AND c.relnamespace = 'public'::regnamespace;

INSERT INTO public.vehicles VALUES ('00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-0000000000aa', true), ('00000000-0000-4000-8000-00000000000b', '00000000-0000-4000-8000-0000000000bb', false);
INSERT INTO public.observation_properties (property_key, visibility) VALUES ('contact_phone', 'masked'), ('contact_email', 'masked');
CREATE TABLE public.t_case (n integer PRIMARY KEY, what text, words text, masked text, points text[]);
-- points: type, value, the one writing that was stored; three to a point. [P] in masked is the mark.
INSERT INTO public.t_case VALUES
  (1,  'as stored',                    'Call 702-555-0123 today',                                    'Call [P] today',                          ARRAY['contact_phone', '+17025550123', '702-555-0123']),
  (2,  'two writings, one stored',     'Call (702) 555-0123, or 7025550123, or +1 702.555.0123.',   'Call [P], or [P], or [P].',               ARRAY['contact_phone', '+17025550123', '(702) 555-0123']),
  (3,  'with and without its 1',       '1-702-555-0123 / 702 555 0123',                              '[P] / [P]',                               ARRAY['contact_phone', '+17025550123', '1-702-555-0123']),
  (4,  'inside longer digits',         '702-555-0123, part 17025550123456, chassis 97025550123',     '[P], part 17025550123456, chassis 97025550123', ARRAY['contact_phone', '+17025550123', '702-555-0123']),
  (5,  'another number, not stored',   'Mine is 702-555-0123, his 702-555-0199',                     'Mine is [P], his 702-555-0199',           ARRAY['contact_phone', '+17025550123', '702-555-0123']),
  (6,  'abroad, with its trunk zero',  'Tel +49 (0) 171 5550123 or +491715550123',                   'Tel [P] or [P]',                          ARRAY['contact_phone', '+491715550123', '+49 (0) 171 5550123']),
  (7,  'an address, any case',         'Write Joe.Bloggs+car@Example.com or joe.bloggs+car@example.com.', 'Write [P] or [P].',                  ARRAY['contact_email', 'joe.bloggs+car@example.com', 'Joe.Bloggs+car@Example.com']),
  (8,  'a dot is a dot',               'a.b@example.com, not aXb@example.com or a.b@example.com.au or za.b@example.com', '[P], not aXb@example.com or a.b@example.com.au or za.b@example.com', ARRAY['contact_email', 'a.b@example.com', 'a.b@example.com']),
  (9,  'both types',                   '7025550123@example.com and 702-555-0123',                    '[P] and [P]',                             ARRAY['contact_phone', '+17025550123', '702-555-0123', 'contact_email', '7025550123@example.com', '7025550123@example.com']),
  (10, 'nothing stored',               'Is 702-555-0123 your shop? 2,100 miles & $5 \ \1 done',      'Is 702-555-0123 your shop? 2,100 miles & $5 \ \1 done', '{}'),
  (11, 'a writing no pattern knows',   'Call 702/555/0123 now',                                      'Call [P] now',                            ARRAY['contact_phone', '+17025550123', '702/555/0123']),
  (12, 'no words',                     NULL,                                                         NULL,                                      '{}'),
  (13, 'cut in the middle',            repeat('x', 1194) || ' 702-555-0123',                         repeat('x', 1194) || ' [P]',               ARRAY['contact_phone', '+17025550123', '702-555-0123']);
UPDATE public.t_case SET masked = replace(masked, '[P]', '[contact through Nuke]');
INSERT INTO public.auction_comments (id, vehicle_id, comment_text, comment_type, raw_html)
  SELECT ('00000000-0000-4000-8000-1000000000' || lpad(n::text, 2, '0'))::uuid, '00000000-0000-4000-8000-00000000000a'::uuid, words, 'comment', words FROM public.t_case
  UNION ALL SELECT '00000000-0000-4000-8000-200000000001', '00000000-0000-4000-8000-00000000000b', 'Private car, 702-555-0123', 'comment', NULL;
INSERT INTO public.contact_points (property_id, value, as_written, comment_id)
  SELECT p.id, t.points[i + 1], t.points[i + 2], ('00000000-0000-4000-8000-1000000000' || lpad(t.n::text, 2, '0'))::uuid
    FROM public.t_case t CROSS JOIN LATERAL generate_series(1, cardinality(t.points), 3) i JOIN public.observation_properties p ON p.property_key = t.points[i]
  UNION ALL SELECT p.id, '+17025550123', '702-555-0123', '00000000-0000-4000-8000-200000000001' FROM public.observation_properties p WHERE p.property_key = 'contact_phone';
CREATE VIEW public.t_rows AS SELECT ('00000000-0000-4000-8000-1000000000' || lpad(n::text, 2, '0'))::uuid AS id, * FROM public.t_case;
GRANT SELECT ON public.t_case, public.t_rows TO anon, authenticated, service_role;

\ir ../migrations/20261231005440_comment_text_follows_contact_label.sql
\ir ../migrations/20261231005440_comment_text_follows_contact_label.sql

-- What one caller reads through every reader. p_want: masked, or words (as typed).
CREATE FUNCTION public.t_reads(p_what text, p_role text, p_uid text, p_want text, p_rows integer) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; v_n integer;
BEGIN
  PERFORM set_config('test.uid', p_uid, true), set_config('test.role', p_role, true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  SELECT count(*) INTO v_n FROM public.auction_comments_public;
  ASSERT v_n = p_rows AND v_n = (SELECT count(*) FROM public.auction_comments), p_what || ': the same rows as the table, ' || v_n;
  ASSERT v_n = (SELECT count(*) FROM public.vehicle_comments_unified) AND v_n = (SELECT count(*) FROM public.v_user_daily_activity), p_what || ': and through the two older views';
  FOR r IN SELECT t.n, t.what, CASE p_want WHEN 'words' THEN t.words ELSE t.masked END AS want, a.comment_text AS a, u.comment_text AS u, d.summary_text AS d,
                  (SELECT x ->> 'excerpt' FROM jsonb_array_elements(public.popup_vehicle_intel('00000000-0000-4000-8000-00000000000a')) x WHERE x ->> 'comment_id' = t.id::text) AS p1,
                  (SELECT x ->> 'excerpt' FROM jsonb_array_elements(public.popup_vehicle_intel('00000000-0000-4000-8000-00000000000a', NULL, NULL)) x WHERE x ->> 'comment_id' = t.id::text) AS p2,
                  (SELECT x ->> 'text' FROM jsonb_array_elements(public.get_make_model_sentiment_points('a', 'b', 1, 'c')) x WHERE x ->> 'comment_id' = t.id::text) AS s,
                  public.vehicle_sale_read('00000000-0000-4000-8000-00000000000a') ->> (t.n - 1) AS v
             FROM public.t_rows t JOIN public.auction_comments_public a ON a.id = t.id JOIN public.vehicle_comments_unified u ON u.comment_id = t.id::text
             JOIN public.v_user_daily_activity d ON d.source_id = t.id LOOP
    ASSERT r.a IS NOT DISTINCT FROM r.want, format('%s, case %s (%s): %s', p_what, r.n, r.what, r.a);
    ASSERT r.u IS NOT DISTINCT FROM r.want AND r.s IS NOT DISTINCT FROM r.want AND r.v IS NOT DISTINCT FROM r.want, format('%s, case %s (%s): a reader differs', p_what, r.n, r.what);
    ASSERT r.p1 IS NOT DISTINCT FROM left(r.want, 1200) AND r.p2 IS NOT DISTINCT FROM left(r.want, 600) AND r.d IS NOT DISTINCT FROM coalesce(left(r.want, 200), 'comment'),
      format('%s, case %s (%s): a cut reader differs', p_what, r.n, r.what);
  END LOOP;
  RESET ROLE;
END $$;
SELECT public.t_reads('a visitor, both masked', 'anon', '', 'masked', 13);
SELECT public.t_reads('another account', 'authenticated', '00000000-0000-4000-8000-0000000000bb', 'masked', 14);
SELECT public.t_reads('the car''s account', 'authenticated', '00000000-0000-4000-8000-0000000000aa', 'words', 13);
SELECT public.t_reads('the service role', 'service_role', '', 'words', 14);
UPDATE public.observation_properties SET visibility = 'hidden';
SELECT public.t_reads('both hidden', 'anon', '', 'masked', 13);
UPDATE public.observation_properties SET visibility = NULL;
SELECT public.t_reads('no label', 'anon', '', 'masked', 13);
UPDATE public.observation_properties SET visibility = 'shown';
SELECT public.t_reads('both shown', 'anon', '', 'words', 13);
-- Each type by itself.
UPDATE public.observation_properties SET visibility = 'masked' WHERE property_key = 'contact_phone';
DO $$ BEGIN
  ASSERT viewer_text.comment_text('00000000-0000-4000-8000-100000000007') = (SELECT words FROM public.t_case WHERE n = 7), 'an address shown';
  ASSERT viewer_text.comment_text('00000000-0000-4000-8000-100000000001') = 'Call [contact through Nuke] today', 'a number masked';
END $$;
UPDATE public.observation_properties SET visibility = CASE property_key WHEN 'contact_phone' THEN 'shown' ELSE 'masked' END;
DO $$ BEGIN
  ASSERT viewer_text.comment_text('00000000-0000-4000-8000-100000000009') = '[contact through Nuke] and 702-555-0123', 'an address masked, a number shown';
END $$;
UPDATE public.observation_properties SET visibility = 'masked';

-- Rights: a visitor reads the view and does not write it, and the pattern is not theirs to call.
DO $$ BEGIN
  ASSERT has_table_privilege('anon', 'public.auction_comments_public', 'SELECT') AND NOT has_table_privilege('anon', 'public.auction_comments_public', 'INSERT, UPDATE, DELETE')
     AND NOT has_table_privilege('authenticated', 'public.auction_comments_public', 'INSERT, UPDATE, DELETE'), 'read only';
  ASSERT NOT has_function_privilege('anon', 'viewer_text.stored_contact_pattern(text,text)', 'EXECUTE'), 'the pattern';
  ASSERT NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'auction_comments_public' AND column_name IN ('raw_html', 'key_claims', 'extracted_claims')), 'no second copy of the words';
  ASSERT (SELECT count(*) FROM information_schema.columns WHERE table_name = 'auction_comments_public') = (SELECT count(*) - 3 FROM information_schema.columns WHERE table_name = 'auction_comments'), 'every other column';
  ASSERT (SELECT count(*) FROM public.pipeline_registry) = 1, 'registered once';
END $$;
-- The view goes on when the words close: this is what the last step does. A visitor has every other column of the table, and not the words.
BEGIN;
REVOKE SELECT ON public.auction_comments FROM anon;
DO $$ BEGIN EXECUTE (SELECT 'GRANT SELECT (' || string_agg(quote_ident(attname), ', ') || ') ON public.auction_comments TO anon' FROM pg_attribute
  WHERE attrelid = 'public.auction_comments'::regclass AND attnum > 0 AND attname NOT IN ('comment_text', 'raw_html', 'key_claims', 'extracted_claims')); END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT comment_text FROM public.auction_comments_public WHERE id = '00000000-0000-4000-8000-100000000001') = 'Call [contact through Nuke] today', 'the view reads on';
  ASSERT (SELECT comment_text FROM public.vehicle_comments_unified WHERE comment_id = '00000000-0000-4000-8000-100000000001') = 'Call [contact through Nuke] today', 'so does the discussion';
  BEGIN
    PERFORM comment_text FROM public.auction_comments;
    RAISE EXCEPTION 'the table still hands out the words';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
ROLLBACK;

-- 300 comments, 5 with a stored value.
DO $$
DECLARE v_t timestamptz; v_plain numeric; v_view numeric;
BEGIN
  INSERT INTO public.vehicles VALUES ('00000000-0000-4000-8000-00000000000c', NULL, true);
  INSERT INTO public.auction_comments (id, vehicle_id, comment_text) SELECT gen_random_uuid(), '00000000-0000-4000-8000-00000000000c', repeat('A clean car, well kept. ', 12) || '702-555-0123' FROM generate_series(1, 300);
  INSERT INTO public.contact_points SELECT p.id, '+17025550123', '702-555-0123', c.id FROM public.observation_properties p, (SELECT id FROM public.auction_comments WHERE vehicle_id = '00000000-0000-4000-8000-00000000000c' LIMIT 5) c WHERE p.property_key = 'contact_phone';
  CREATE INDEX ON public.contact_points (comment_id);
  FOR i IN 1..3 LOOP
    v_t := clock_timestamp(); PERFORM sum(length(comment_text)) FROM public.auction_comments WHERE vehicle_id = '00000000-0000-4000-8000-00000000000c'; v_plain := extract(epoch FROM clock_timestamp() - v_t) * 1000;
    v_t := clock_timestamp(); PERFORM sum(length(comment_text)) FROM public.auction_comments_public WHERE vehicle_id = '00000000-0000-4000-8000-00000000000c'; v_view := extract(epoch FROM clock_timestamp() - v_t) * 1000;
  END LOOP;
  RAISE NOTICE 'TIMES 300 comments: table % ms, view % ms', round(v_plain, 2), round(v_view, 2);
  ASSERT (SELECT count(*) FROM public.auction_comments_public WHERE vehicle_id = '00000000-0000-4000-8000-00000000000c' AND comment_text LIKE '%[contact through Nuke]') = 5, 'the five stored';
END $$;

-- The undo, then the file refuses a reader whose line has changed.
\ir revert_20261231005440_comment_text_follows_contact_label.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.t_was w WHERE w.def IS DISTINCT FROM CASE WHEN strpos(w.reader, '(') > 0 THEN pg_get_functiondef(to_regprocedure(w.reader))
    ELSE (SELECT pg_get_viewdef(c.oid) || c.reloptions::text FROM pg_class c WHERE c.oid = to_regclass(w.reader)) END), 'every reader as it was';
  ASSERT to_regclass('public.auction_comments_public') IS NULL AND to_regprocedure('viewer_text.comment_text(uuid)') IS NULL, 'gone';
END $$;
CREATE OR REPLACE FUNCTION public.vehicle_sale_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS $f$ SELECT jsonb_agg(ac.comment_text) FROM public.auction_comments ac $f$;
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20261231005440_comment_text_follows_contact_label.sql
COMMIT;
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT to_regclass('public.auction_comments_public') IS NULL, 'a changed line stops the file'; END $$;
