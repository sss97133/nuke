-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_auction_events_and_comments_follow_vehicle_visibility.sql
-- Proves 20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql. Before it a visitor reads a private car's
-- lots and comments, directly and through get_vehicle_engagement and card_cabinets. After it a visitor and a stranger read
-- only rows of cars they can read, a tied user keeps their own private car, an author keeps their own comments (INSERT ...
-- RETURNING, update and delete included), and a gone car's lot row is readable only when a public car holds the same lot.
-- A second run is harmless; an extra read policy and altered function bodies are refused.
-- Fixture cars: A public, B private (user 1's), C public but deleted (user 1's), D public and merged into A, P private (user 2's),
-- GONE has no vehicles row. User 3 is a stranger who commented on B.
-- guardrail-allow(testimony-write): fixture: synthetic rows in a disposable database
\ir fixtures/photo_reading_select_base.sql

-- vehicles as live 2026-12-23: the columns, helpers and three read policies the new policies inherit
ALTER TABLE public.vehicles ADD COLUMN merged_into_vehicle_id uuid;
GRANT SELECT ON public.vehicles TO anon, authenticated;
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged_into_vehicle_id uuid)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL) $$;
DROP POLICY vehicles_public_select ON public.vehicles;
DROP POLICY vehicles_private_select ON public.vehicles;
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT
  USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR auth.role() = 'service_role');
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT
  USING (auth.uid() IN (user_id, owner_id, uploaded_by) OR public.vehicle_user_has_access(id, auth.uid()));
CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  RETURN (SELECT CASE WHEN auth.role() = 'service_role' THEN true WHEN auth.uid() IS NULL THEN false
                      ELSE coalesce((SELECT auth.uid() IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                           OR coalesce(public.vehicle_user_has_access(p_vehicle_id, auth.uid()), false) END);
END $$;

\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''
\set D '''d0000000-0000-0000-0000-0000000000dd'''
\set P '''e0000000-0000-0000-0000-0000000000ee'''
\set GONE '''f0000000-0000-0000-0000-0000000000ff'''
\set U1 '''00000000-0000-0000-0000-000000000001'''
\set U2 '''00000000-0000-0000-0000-000000000002'''
\set U3 '''00000000-0000-0000-0000-000000000003'''
INSERT INTO auth.users (id) VALUES (:U2), (:U3) ON CONFLICT DO NOTHING;
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id) VALUES (:D, true, now(), :A);
INSERT INTO public.vehicles (id, is_public, user_id) VALUES (:P, false, :U2);

-- the four tables with the live policies
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source text, source_url text,
  auction_end_date timestamptz DEFAULT now() + interval '1 day', duplicate_of uuid);
CREATE TABLE public.comment_discoveries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL);
CREATE TABLE public.user_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), user_id uuid NOT NULL,
  comment_text text NOT NULL, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_comments (LIKE public.user_comments INCLUDING ALL);
INSERT INTO public.auction_events (vehicle_id, source, source_url)
  SELECT id, 'bat', 'https://x.test/' || left(id::text, 1) || '/' FROM public.vehicles;
-- rows without a car: no id, a lot nobody else holds, A's lot (URL without the slash), and private B's lot
INSERT INTO public.auction_events (vehicle_id, source, source_url) VALUES
  (NULL, 'bat', 'https://x.test/none/'), (:GONE, 'bat', 'https://x.test/alone/'), (:GONE, 'bat', 'https://x.test/a'),
  (:GONE, 'bat', 'https://x.test/b/'), (:GONE, 'other', 'https://x.test/a/');
-- a private car's row for a lot a public car also holds stays private
INSERT INTO public.auction_events (vehicle_id, source, source_url) VALUES (:P, 'bat', 'https://x.test/a/');
INSERT INTO public.comment_discoveries (vehicle_id) SELECT id FROM public.vehicles UNION ALL SELECT :GONE;
INSERT INTO public.user_comments (vehicle_id, user_id, comment_text) SELECT id, :U2, 'x' FROM public.vehicles;
INSERT INTO public.user_comments (vehicle_id, user_id, comment_text) VALUES (:B, :U3, 'mine');
INSERT INTO public.vehicle_comments (vehicle_id, user_id, comment_text) SELECT vehicle_id, user_id, comment_text FROM public.user_comments;

ALTER TABLE public.auction_events ADD FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) NOT VALID;
ALTER TABLE public.comment_discoveries ADD FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) NOT VALID;
ALTER TABLE public.auction_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY allow_anon_read_auction_events ON public.auction_events FOR SELECT TO anon USING (true);
CREATE POLICY allow_authenticated_read_auction_events ON public.auction_events FOR SELECT TO authenticated USING (true);
CREATE POLICY comment_discovery_select ON public.comment_discoveries FOR SELECT USING (true);
CREATE POLICY comment_discovery_service ON public.comment_discoveries USING (auth.role() = 'service_role');
CREATE POLICY "Anyone can view user comments" ON public.user_comments FOR SELECT USING (true);
CREATE POLICY "Authenticated users can create comments" ON public.user_comments FOR INSERT WITH CHECK (auth.uid() = user_id);
CREATE POLICY own_update ON public.user_comments FOR UPDATE USING (auth.uid() = user_id);
CREATE POLICY own_delete ON public.user_comments FOR DELETE USING (auth.uid() = user_id);
CREATE POLICY "Users can view vehicle comments" ON public.vehicle_comments FOR SELECT USING (true);
CREATE POLICY "Users can create vehicle comments" ON public.vehicle_comments FOR INSERT WITH CHECK ((SELECT auth.uid()) = user_id);
CREATE POLICY own_update ON public.vehicle_comments FOR UPDATE USING (auth.uid() = user_id);
CREATE POLICY own_delete ON public.vehicle_comments FOR DELETE USING (auth.uid() = user_id);
GRANT SELECT ON public.auction_events, public.comment_discoveries, public.user_comments, public.vehicle_comments TO anon, authenticated, service_role;
GRANT INSERT, UPDATE, DELETE ON public.user_comments, public.vehicle_comments TO authenticated;

-- what the two functions read besides
CREATE TABLE public.user_interactions (user_id uuid, interaction_type text, target_type text, target_id text);
CREATE TABLE IF NOT EXISTS public.profiles (id uuid PRIMARY KEY, username text, full_name text);
CREATE TABLE IF NOT EXISTS public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), kind text,
  structured_data jsonb, is_superseded boolean);
CREATE TABLE public.vehicle_card_cohort (vehicle_id uuid REFERENCES public.vehicles (id), cabinet smallint, as_of timestamptz);
CREATE TABLE public.classified_asks_live (vehicle_id uuid REFERENCES public.vehicles (id), seen_at timestamptz, live_until timestamptz);
CREATE TABLE public.card_dress_tiers (cabinet smallint, cabinet_label text, tier_key text, min_points int);
INSERT INTO public.card_dress_tiers VALUES (1, 'One', 'one', 0);
INSERT INTO public.vehicle_card_cohort SELECT id, 1, now() FROM public.vehicles;

CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  reader text NOT NULL DEFAULT '', sample_filter text, PRIMARY KEY (relation, subject_kind, subject_column, reader));

-- the live bodies the migration was built on (its guard checks the md5)
CREATE OR REPLACE FUNCTION public.get_vehicle_engagement(p_vehicle_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $fn$
DECLARE v_uid uuid := auth.uid(); v_follows int; v_amf boolean; v_comments int; v_contribs int; v_recent jsonb;
BEGIN
  SELECT count(*) INTO v_follows FROM user_interactions
   WHERE interaction_type='follow' AND target_type='vehicle' AND target_id=p_vehicle_id::text;
  SELECT EXISTS(SELECT 1 FROM user_interactions WHERE user_id=v_uid AND interaction_type='follow'
                  AND target_type='vehicle' AND target_id=p_vehicle_id::text) INTO v_amf;
  SELECT count(*) INTO v_comments FROM user_comments WHERE vehicle_id=p_vehicle_id;
  -- Only LIVE contributions — exclude superseded (corrected/withdrawn) testimony.
  SELECT count(*) INTO v_contribs FROM vehicle_observations
   WHERE vehicle_id=p_vehicle_id AND structured_data->>'authored'='user_interaction'
     AND kind IN ('media','condition','specification','sighting')
     AND is_superseded IS NOT TRUE;
  SELECT coalesce(jsonb_agg(r ORDER BY (r->>'at') DESC), '[]'::jsonb) INTO v_recent FROM (
    SELECT jsonb_build_object('id', u.id, 'text', u.comment_text, 'at', u.created_at,
             'author', coalesce(p.username, p.full_name, 'someone'),
             'is_me', (u.user_id = v_uid), 'editable', (u.user_id = v_uid)) AS r
    FROM user_comments u LEFT JOIN profiles p ON p.id = u.user_id
    WHERE u.vehicle_id = p_vehicle_id ORDER BY u.created_at DESC LIMIT 30
  ) s;
  RETURN jsonb_build_object('following_count', coalesce(v_follows,0), 'is_following', coalesce(v_amf,false),
    'comment_count', coalesce(v_comments,0), 'contribution_count', coalesce(v_contribs,0), 'recent_comments', v_recent);
END;
$fn$;
CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' SET statement_timeout TO '15s' AS $fn$
  WITH shelf AS MATERIALIZED (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC
  ), live AS (
    -- The lots the caller's live board holds, else every open lot on record (auction_events closing in the next 30
    -- days; idx_auction_events_end_date, ~0.2 s, where market_pulse_live takes ~2 s).
    SELECT DISTINCT x AS vehicle_id FROM unnest(p_live_ids) x WHERE x IS NOT NULL
    UNION
    SELECT e.vehicle_id
      FROM public.auction_events e
     WHERE p_live_ids IS NULL AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL
       AND e.auction_end_date > now() AND e.auction_end_date < now() + interval '30 days'
  ), asks AS (
    SELECT DISTINCT f.vehicle_id
      FROM public.classified_asks_live f
     WHERE f.seen_at >= now() - make_interval(hours => least(greatest(coalesce(p_hours, 720), 1), 2160))
       AND f.live_until > now()
  ), board AS (
    SELECT coalesce(s.cabinet, 0)::smallint AS cabinet, 'live' AS kind, l.vehicle_id FROM live l LEFT JOIN shelf s USING (vehicle_id)
    UNION ALL
    SELECT coalesce(s.cabinet, 0)::smallint, 'ask', a.vehicle_id FROM asks a LEFT JOIN shelf s USING (vehicle_id)
  ), cabinets AS (
    (SELECT DISTINCT ON (t.cabinet) t.cabinet, t.cabinet_label, t.tier_key FROM public.card_dress_tiers t ORDER BY t.cabinet, t.min_points DESC)
    UNION ALL
    SELECT 0::smallint, 'Not shelved yet', NULL
  )
  SELECT c.cabinet, c.cabinet_label, c.tier_key,
         count(*) FILTER (WHERE b.kind = 'live')::integer AS live,
         count(*) FILTER (WHERE b.kind = 'ask')::integer AS asks,
         coalesce(array_agg(b.vehicle_id) FILTER (WHERE b.kind = 'live'), '{}') AS live_ids
    FROM cabinets c
    LEFT JOIN board b ON b.cabinet = c.cabinet
   GROUP BY c.cabinet, c.cabinet_label, c.tier_key
   ORDER BY CASE WHEN c.cabinet = 0 THEN 9 ELSE c.cabinet END
$fn$;

-- the lots, and the cars per table, the caller reads
CREATE FUNCTION public.t_lots() RETURNS text LANGUAGE sql AS
$$ SELECT string_agg(coalesce(left(vehicle_id::text, 1), '-') || ':' || source || ':' || substr(source_url, 15), ' ' ORDER BY vehicle_id, source, source_url) FROM public.auction_events $$;
CREATE FUNCTION public.t_cars(t regclass) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN
  EXECUTE format('SELECT coalesce(string_agg(DISTINCT left(vehicle_id::text, 1), '''' ORDER BY left(vehicle_id::text, 1)), '''') FROM %s', t) INTO r; RETURN r; END $$;
CREATE FUNCTION public.t_says(p_car uuid) RETURNS text LANGUAGE sql AS
$$ SELECT (g->>'comment_count') || '/' || coalesce((SELECT string_agg(c->>'text', ',' ORDER BY c->>'text') FROM jsonb_array_elements(g->'recent_comments') c), '')
     FROM public.get_vehicle_engagement(p_car) g $$;
CREATE FUNCTION public.t_live(p uuid[]) RETURNS text LANGUAGE sql AS
$$ SELECT coalesce(string_agg(left(i::text, 1), '' ORDER BY i), '') FROM public.card_cabinets(720, p) c, unnest(c.live_ids) i $$;
GRANT EXECUTE ON FUNCTION public.t_lots(), public.t_cars(regclass), public.t_says(uuid), public.t_live(uuid[]) TO anon, authenticated, service_role;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_cars('auction_events') LIKE '%b%' AND t_cars('comment_discoveries') LIKE '%b%' AND t_cars('user_comments') LIKE '%b%'
  AND t_cars('vehicle_comments') LIKE '%b%', 'before: anon reads the private car''s rows in all four (the defect)');
SELECT t_assert(t_says(:B) = '2/mine,x', 'before: anon gets the private car''s comments from the function, got ' || t_says(:B));
SELECT t_assert(t_live(NULL) LIKE '%b%' AND t_live(ARRAY[:B]::uuid[]) = 'b', 'before: the cabinets hand out the private car''s id');
RESET ROLE;

\ir ../migrations/20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql
\ir ../migrations/20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE active AND rank BETWEEN 48 AND 51) = 4, 'four probes, once each');

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_lots() = 'a:bat:/a/ d:bat:/d/ f:bat:/a', 'anon: public cars'' lots, and the gone car''s row for A''s lot, got ' || t_lots());
SELECT t_assert(t_cars('comment_discoveries') = 'ad' AND t_cars('user_comments') = 'ad' AND t_cars('vehicle_comments') = 'ad', 'anon: rows of public cars only');
SELECT t_assert(t_says(:B) = '0/' AND t_says(:GONE) = '0/' AND t_says(:A) = '1/x', 'anon: the function gives a public car''s comments only');
SELECT t_assert((SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(get_vehicle_engagement(:B)) k)
  = '{comment_count,contribution_count,following_count,is_following,recent_comments}', 'the function keeps its five keys');
SELECT t_assert(t_live(NULL) = 'a' AND t_live(ARRAY[:A, :B, :P, :GONE, NULL]::uuid[]) = 'a', 'the cabinets list public cars only, given ids included');
SELECT t_assert((SELECT live FROM card_cabinets(720, NULL) WHERE cabinet = 1) = 1, 'and count what they list');
RESET ROLE;

SET ROLE authenticated; SELECT t_claims(:U1);
SELECT t_assert(t_lots() = 'a:bat:/a/ b:bat:/b/ c:bat:/c/ d:bat:/d/ f:bat:/a', 'user 1 keeps their own cars'' lots, not user 2''s, got ' || t_lots());
SELECT t_assert(t_cars('comment_discoveries') = 'abcd' AND t_cars('user_comments') = 'abcd' AND t_cars('vehicle_comments') = 'abcd', 'user 1 reads their own cars');
SELECT t_assert(t_says(:B) = '2/mine,x' AND t_says(:P) = '0/', 'the owner reads every comment on their car, and none on another''s');

SELECT t_claims(:U3);
SELECT t_assert(t_lots() = 'a:bat:/a/ d:bat:/d/ f:bat:/a' AND t_cars('comment_discoveries') = 'ad', 'a stranger: public cars only');
SELECT t_assert((SELECT string_agg(comment_text, ',') FROM user_comments WHERE vehicle_id = :B) = 'mine'
  AND (SELECT string_agg(comment_text, ',') FROM vehicle_comments WHERE vehicle_id = :B) = 'mine', 'an author reads their own comment on a car they cannot read');
SELECT t_assert(t_says(:B) = '1/mine', 'and gets only that one from the function');
WITH i AS (INSERT INTO vehicle_comments (vehicle_id, user_id, comment_text) VALUES (:P, :U3, 'new') RETURNING id)
SELECT t_assert(count(id) = 1, 'an author inserts and reads the id back on a car they cannot read') FROM i;
WITH i AS (INSERT INTO user_comments (vehicle_id, user_id, comment_text) VALUES (:P, :U3, 'new') RETURNING id)
SELECT t_assert(count(id) = 1, 'the same in user_comments') FROM i;
WITH u AS (UPDATE vehicle_comments SET comment_text = 'edited' WHERE vehicle_id = :P RETURNING user_id)
SELECT t_assert(count(*) = 1 AND min(user_id::text) = :U3, 'an author edits their own row and no other') FROM u;
WITH d AS (DELETE FROM vehicle_comments WHERE vehicle_id = :P RETURNING user_id)
SELECT t_assert(count(*) = 1, 'and deletes it') FROM d;
RESET ROLE;

SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert((SELECT count(*) FROM auction_events) = 11 AND t_cars('comment_discoveries') = 'abcdef', 'service_role reads every row, those without a car included');
SELECT t_assert(t_says(:B) = '2/mine,x', 'service_role gets every comment from the function');
RESET ROLE; SELECT t_claims('');

-- the watch's sample (private_row_probes): private cars' rows, never a gone car's or a merged one's
SELECT sample_filter AS f FROM private_row_probes WHERE relation = 'auction_events' \gset
SELECT t_assert((SELECT string_agg(DISTINCT left(x.vehicle_id::text, 1), '' ORDER BY left(x.vehicle_id::text, 1)) FROM public.auction_events x
  WHERE NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL) AND (:f)) = 'bce',
  'the watch samples private and deleted cars');

-- the migration's own guard refuses before any DDL (run from the repository root)
\set guard `sed -n '/^DO \$g\$/,/^END \$g\$;/p' supabase/migrations/20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql`
:guard
SELECT t_assert(:'guard' LIKE 'DO $g$%END $g$;', 'the guard passes on the state it was written for');
CREATE POLICY someone_elses ON public.user_comments FOR SELECT USING (false);
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'another read policy would keep rows open: user_comments.someone_elses%', 'an extra read policy is refused');
DROP POLICY someone_elses ON public.user_comments;
ALTER POLICY allow_authenticated_read_auction_events ON public.auction_events USING (vehicle_id IS NOT NULL);
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'read policy is not the one%allow_authenticated_read_auction_events', 'a changed read policy is refused');
ALTER POLICY allow_authenticated_read_auction_events ON public.auction_events USING (true);
BEGIN;
CREATE OR REPLACE FUNCTION public.get_vehicle_engagement(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{}'::jsonb $$;
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
ROLLBACK;
SELECT t_assert(:'refused' LIKE 'get_vehicle_engagement is not the body%', 'a changed engagement body is refused');
BEGIN;
CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL)
RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[]) LANGUAGE plpgsql AS $$ BEGIN RETURN; END $$;
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
ROLLBACK;
SELECT t_assert(:'refused' LIKE 'card_cabinets is not the body%', 'a changed cabinets body is refused');

-- the revert reopens the tables and stops the watch from reporting them
\ir revert_20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql
SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_cars('auction_events') = 'abcdef' AND t_cars('user_comments') = 'abcde', 'reverted: the tables are open again');
SELECT t_assert(t_says(:B) = '0/', 'reverted: the function keeps its test');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE active) = 0, 'reverted: the probes are off');
SELECT 'done' AS auction_events_and_comments_visibility_contract;
