-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_auction_comments_follow_vehicle_visibility.sql
-- Proves 20261224090000_auction_comments_follow_vehicle_visibility.sql: before it a visitor reads a private car's rows and
-- in_market_buyers_v1 hands one owner the bidders of another person's private car. After it a visitor and a stranger read
-- only rows of cars they can read, a tied user keeps their own private car, rows with no car (null, or an id with no
-- vehicles row) are service-only, and the function counts public lots and the caller's own subject. A second run is
-- harmless; an extra read policy and an altered function body are refused.
-- Fixture cars: A public, B private (user 1's), C public but deleted, D public and merged into A, P private (user 2's).
-- guardrail-allow(testimony-write): fixture: synthetic rows in a disposable database
\ir fixtures/photo_reading_select_base.sql

-- vehicles as live 2026-12-23: the columns, helper and three read policies the new policy inherits
ALTER TABLE public.vehicles ADD COLUMN merged_into_vehicle_id uuid, ADD COLUMN make text, ADD COLUMN model text, ADD COLUMN year int,
  ADD COLUMN trim text, ADD COLUMN listing_title text, ADD COLUMN bat_listing_title text, ADD COLUMN engine_size text,
  ADD COLUMN transmission text, ADD COLUMN is_replica boolean, ADD COLUMN high_bid int, ADD COLUMN sale_price int,
  ADD COLUMN sold_price int, ADD COLUMN winning_bid int, ADD COLUMN bat_seller text, ADD COLUMN status text;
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
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;

\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''
\set D '''d0000000-0000-0000-0000-0000000000dd'''
\set P '''e0000000-0000-0000-0000-0000000000ee'''
\set GONE '''f0000000-0000-0000-0000-0000000000ff'''
INSERT INTO auth.users (id) VALUES ('00000000-0000-0000-0000-000000000002') ON CONFLICT DO NOTHING;
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id) VALUES (:D, true, now(), :A);
INSERT INTO public.vehicles (id, is_public, user_id) VALUES (:P, false, '00000000-0000-0000-0000-000000000002');
UPDATE public.vehicles SET make = 'Pontiac', model = 'Firebird', year = 1973;

CREATE TABLE public.vehicle_ownerships (vehicle_id uuid REFERENCES public.vehicles (id), owner_profile_id uuid, is_current boolean);
CREATE TABLE public.listing_exports (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id),
  source text, source_url text, outcome text, winning_bidder text, auction_end_date timestamptz, winning_bid numeric, high_bid numeric);
INSERT INTO public.auction_events (vehicle_id, source, outcome, winning_bidder, auction_end_date, winning_bid)
  SELECT id, 'bat', 'sold', 'the_winner', now() - interval '10 days', 30000 FROM public.vehicles;

CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  auction_event_id uuid REFERENCES public.auction_events (id), author_username text, comment_type text, comment_text text,
  bid_amount numeric, posted_at timestamptz DEFAULT now());
-- one losing bidder per car, named after the car's first character; then a row with no car and one whose car is gone
INSERT INTO public.auction_comments (vehicle_id, auction_event_id, author_username, comment_type, comment_text, bid_amount)
  SELECT e.vehicle_id, e.id, 'bidder_' || left(e.vehicle_id::text, 1), 'bid', 'x', 29000 FROM public.auction_events e;
INSERT INTO public.auction_comments (vehicle_id, comment_text) VALUES (NULL, 'x'), (:GONE, 'x');
ALTER TABLE public.auction_comments ADD FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) NOT VALID;
ALTER TABLE public.auction_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public read auction comments" ON public.auction_comments FOR SELECT USING (true);
CREATE POLICY "Service role write comments" ON public.auction_comments USING ((auth.jwt() ->> 'role') = 'service_role');
GRANT SELECT ON public.auction_comments TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.auction_comments TO service_role;

CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  reader text NOT NULL DEFAULT '', sample_filter text, PRIMARY KEY (relation, subject_kind, subject_column, reader));

-- the live body the migration was built on (its guard checks the md5)
\ir ../migrations/20261201223100_in_market_buyers_v1.sql

-- the cars whose rows the caller reads (a null for the row with no car), and the cars they can read in vehicles
CREATE FUNCTION public.t_cars() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(DISTINCT vehicle_id ORDER BY vehicle_id) FROM public.auction_comments $$;
CREATE FUNCTION public.t_readable() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(id ORDER BY id) FROM public.vehicles $$;
CREATE FUNCTION public.t_buyers(p_car uuid) RETURNS text LANGUAGE sql AS
$$ SELECT coalesce(string_agg(username, ',' ORDER BY username), '') FROM public.in_market_buyers_v1(p_car) $$;
GRANT EXECUTE ON FUNCTION public.t_cars(), public.t_readable(), public.t_buyers(uuid) TO anon, authenticated, service_role;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(:B = ANY (t_cars()), 'before: anon reads the private car''s rows (the defect)');
RESET ROLE;
SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(t_buyers(:B) = 'bidder_a,bidder_b,bidder_e', 'before: user 1 gets the bidder on user 2''s private car (the defect), got ' || t_buyers(:B));
RESET ROLE;

\ir ../migrations/20261224090000_auction_comments_follow_vehicle_visibility.sql
\ir ../migrations/20261224090000_auction_comments_follow_vehicle_visibility.sql
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE relation = 'auction_comments' AND active) = 1, 'one probe, once');

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(t_readable() = ARRAY[:A, :D]::uuid[], 'anon can read A and merged D');
SELECT t_assert(t_cars() = t_readable(), 'anon: rows of exactly the readable cars, none without a car');
RESET ROLE;

SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000003');
SELECT t_assert(t_cars() = ARRAY[:A, :D]::uuid[], 'a stranger: public cars only');
SELECT t_assert(t_buyers(:B) = '' AND t_buyers(:A) = '', 'a stranger gets no buyers');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(:B = ANY (t_cars()) AND NOT :P = ANY (t_cars()) AND t_cars() = t_readable(), 'user 1 keeps their own private car, not user 2''s');
SELECT t_assert(t_buyers(:B) = 'bidder_a,bidder_b', 'buyers: the public lot and the caller''s own private subject, got ' || t_buyers(:B));
RESET ROLE;

SET ROLE service_role; SELECT t_claims('service');
INSERT INTO public.auction_comments (vehicle_id, comment_text) VALUES (:B, 'y');
SELECT t_assert((SELECT count(*) FROM auction_comments) = (SELECT count(*) FROM vehicles) + 3, 'service_role writes, and reads every row, those without a car included');
RESET ROLE; SELECT t_claims('');

-- the migration's own guard refuses before any DDL (run from the repository root)
\set guard `sed -n '/^DO \$g\$/,/^END \$g\$;/p' supabase/migrations/20261224090000_auction_comments_follow_vehicle_visibility.sql`
:guard
SELECT t_assert(:'guard' LIKE 'DO $g$%END $g$;', 'the guard passes on the state it was written for');
CREATE POLICY someone_elses ON public.auction_comments FOR SELECT USING (false);
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'another read policy would keep rows open%', 'an extra read policy is refused');
DROP POLICY someone_elses ON public.auction_comments;
CREATE OR REPLACE FUNCTION public.in_market_buyers_v1(p_vehicle_id uuid, p_limit integer DEFAULT 25)
RETURNS TABLE(reader text, match_rank integer, username text, score integer, lots_bid integer, max_bid numeric, wins integer, losses integer, serious_lost_close integer, already_on_subject boolean, subject_max_bid numeric, still_in_market boolean, recent_winner boolean, latest_activity timestamp with time zone, reasons text, evidence text, evidence_comment_ids uuid[], source_mark_label text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ BEGIN RETURN; END $$;
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'in_market_buyers_v1 is not the body%', 'a changed function body is refused');

-- the revert reopens the table and stops the watch from reporting it
\ir revert_20261224090000_auction_comments_follow_vehicle_visibility.sql
SET ROLE anon; SELECT t_claims('');
SELECT t_assert(:B = ANY (t_cars()), 'reverted: the table is open again');
RESET ROLE;
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE active) = 0, 'reverted: the probe is off');
SELECT 'done' AS auction_comments_visibility_contract;
