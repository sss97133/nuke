-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_valuation_feed_public_reads_gated.sql
-- Proves 20261223070000_valuation_feed_public_reads_gated.sql: before it, a visitor reads a private car from both
-- matviews; after it, neither anon nor authenticated reads the matviews or the two views over the feed, the popups still
-- answer a public car's estimate, a private car's estimate reaches only a tied viewer, service_role reads everything,
-- a second run changes nothing, and a popup body that names the feed another number of times is refused.
-- Fixture cars: A public, B private, C public but deleted. Synthetic rows only.
\ir fixtures/photo_reading_select_base.sql

CREATE MATERIALIZED VIEW public.vehicle_valuation_feed AS
  SELECT id AS vehicle_id, 'VIN' || left(id::text, 1) AS vin, 100::numeric AS nuke_estimate, 90::numeric AS nuke_estimate_low,
         110::numeric AS nuke_estimate_high, 50 AS nuke_estimate_confidence, 'v2'::text AS estimate_model, 1::numeric AS deal_score,
         'fair'::text AS deal_score_label, NULL::text AS deal_gate_reason FROM public.vehicles;
CREATE MATERIALIZED VIEW public.mv_finds AS SELECT id AS vehicle_id FROM public.vehicles;
CREATE VIEW public.vehicle_search_feed WITH (security_invoker = true) AS SELECT vehicle_id FROM public.vehicle_valuation_feed;
CREATE VIEW public.feed_event_items WITH (security_invoker = true) AS SELECT vehicle_id FROM public.vehicle_valuation_feed;
GRANT ALL ON public.vehicle_valuation_feed, public.mv_finds, public.vehicle_search_feed, public.feed_event_items
  TO anon, authenticated, service_role;

-- the popups' feed reads, in the live form (unqualified in one, qualified in the others)
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  -- the gated feed row (vehicle_valuation_feed, 20261202010100)
  RETURN (SELECT to_jsonb(f.nuke_estimate) FROM (SELECT p_vehicle_id AS id) v LEFT JOIN vehicle_valuation_feed f ON f.vehicle_id = v.id);
END $$;
CREATE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid, b uuid, c jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT c $$;
CREATE FUNCTION public.popup_model_intel(p_make text, p_model text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_array(
    (SELECT count((SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id)) FROM public.vehicles WHERE is_public),
    (SELECT max((SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id)) FROM public.vehicles WHERE is_public)) $$;
CREATE FUNCTION public.popup_make_intel(p_make text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT to_jsonb((SELECT max((SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id)) FROM public.vehicles WHERE is_public)) $$;

CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  added_at timestamptz NOT NULL DEFAULT now(), reader text NOT NULL DEFAULT '', sample_filter text,
  PRIMARY KEY (relation, subject_kind, subject_column, reader));

CREATE FUNCTION public.t_refused(q text) RETURNS boolean LANGUAGE plpgsql AS $$
  BEGIN EXECUTE q; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
GRANT EXECUTE ON FUNCTION public.t_refused(text) TO anon, authenticated, service_role;
\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''

SET ROLE anon; SELECT t_claims('');
SELECT t_assert((SELECT count(*) FROM public.vehicle_valuation_feed WHERE vehicle_id = :B) = 1
  AND (SELECT count(*) FROM public.mv_finds WHERE vehicle_id = :B) = 1, 'before: anon reads the private car (the defect)');
RESET ROLE;

\ir ../migrations/20261223070000_valuation_feed_public_reads_gated.sql
CREATE TEMP TABLE once AS SELECT p.oid::regprocedure::text sig, md5(p.prosrc) h FROM pg_proc p WHERE p.proname LIKE 'popup\_%';
\ir ../migrations/20261223070000_valuation_feed_public_reads_gated.sql
SELECT t_assert(NOT EXISTS (SELECT 1 FROM once o JOIN pg_proc p ON p.oid = o.sig::regprocedure WHERE md5(p.prosrc) <> o.h),
  'a second run changes no function');
SELECT t_assert((SELECT count(*) FROM private_row_probes) = 2, 'both matviews are probed, once each');

-- a visitor and a stranger: no direct read anywhere, the public car's estimate through the popups, nothing for B
SET ROLE anon; SELECT t_claims('');
SELECT t_assert(bool_and(t_refused('SELECT 1 FROM public.' || t || ' LIMIT 1')), 'anon is refused the four relations')
  FROM unnest(ARRAY['vehicle_valuation_feed','mv_finds','vehicle_search_feed','feed_event_items']) t;
SELECT t_assert((SELECT array_agg(vehicle_id) FROM vehicle_feed_estimates) = ARRAY[:A::uuid], 'anon sees only the public, undeleted car');
SELECT t_assert(popup_vehicle_intel(:A) = '100' AND popup_vehicle_intel(:B) IS NULL, 'vehicle popup: public estimate yes, private no');
SELECT t_assert(popup_model_intel('m', 'x') = '[1, 100]' AND popup_make_intel('m') = '100', 'make and model popups still answer');
SELECT t_assert(NOT has_table_privilege('anon', 'public.vehicle_feed_estimates', 'INSERT, UPDATE, DELETE, TRUNCATE')
  AND NOT has_table_privilege('authenticated', 'public.vehicle_feed_estimates', 'INSERT, UPDATE, DELETE, TRUNCATE'), 'the view grants no writes');
RESET ROLE;
SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(bool_and(t_refused('SELECT 1 FROM public.' || t || ' LIMIT 1')), 'a stranger is refused the four relations')
  FROM unnest(ARRAY['vehicle_valuation_feed','mv_finds','vehicle_search_feed','feed_event_items']) t;
SELECT t_assert(popup_vehicle_intel(:B) IS NULL, 'a stranger gets no private estimate');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(popup_vehicle_intel(:B) = '100', 'a tied viewer keeps the estimate of the private car');
RESET ROLE;
SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert((SELECT count(*) FROM vehicle_valuation_feed) = 3 AND (SELECT count(*) FROM mv_finds) = 3
  AND (SELECT count(*) FROM feed_event_items) = 3, 'service_role reads the feeds whole');
RESET ROLE;

-- a popup body that reads the feed in a place the migration was not written for is refused, and nothing is applied
CREATE OR REPLACE FUNCTION public.popup_make_intel(p_make text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT to_jsonb((SELECT max(f.nuke_estimate) FROM public.vehicle_valuation_feed f) + (SELECT max(f.nuke_estimate) FROM public.vehicle_valuation_feed f)) $$;
GRANT SELECT ON public.mv_finds TO anon;
\set ON_ERROR_STOP 0
\ir ../migrations/20261223070000_valuation_feed_public_reads_gated.sql
\set ON_ERROR_STOP 1
SELECT t_assert(has_table_privilege('anon', 'public.mv_finds', 'SELECT'), 'an unexpected popup body stops the whole migration');
