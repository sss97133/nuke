-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_vehicle_events_follow_vehicle_visibility.sql
-- Proves 20261223110000_vehicle_events_follow_vehicle_visibility.sql: before it a visitor reads a private car's events
-- from the table, both views and the owner-run functions; after it a visitor and a stranger read only public cars
-- (merged ones included), a tied user keeps their own private car, service_role reads everything, a quarantined sale is
-- still reported to a visitor, a second run changes nothing, and an unexpected live body is refused before any DDL.
-- Fixture cars: A public, B private (user 1's), C public but deleted, D public and merged into A. Synthetic rows only.
-- guardrail-allow(testimony-write): fixture: synthetic events in a disposable database
-- guardrail-allow(center-key-fk): vehicle_events: stub without its foreign key so an orphan event can exist, as live (NOT VALID)
\ir fixtures/photo_reading_select_base.sql

-- vehicles as live 2026-12-22: the columns, helper and three read policies the new policy inherits
ALTER TABLE public.vehicles ADD COLUMN merged_into_vehicle_id uuid, ADD COLUMN make text DEFAULT 'M', ADD COLUMN model text DEFAULT 'X',
  ADD COLUMN year int DEFAULT 1970;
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
  USING (NOT public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) AND (SELECT auth.uid()) IS NOT NULL
     AND ((SELECT auth.uid()) = user_id OR (SELECT auth.uid()) = owner_id OR (SELECT auth.uid()) = uploaded_by
          OR public.vehicle_user_has_access(id, (SELECT auth.uid()))));

\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''
\set D '''d0000000-0000-0000-0000-0000000000dd'''
INSERT INTO public.vehicles (id, is_public, deleted_at, merged_into_vehicle_id) VALUES (:D, true, now(), :A);

CREATE TYPE public.sale_outcome_t AS ENUM ('sold', 'unknown', 'bid_to', 'no_sale', 'withdrawn');
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid NOT NULL, source_platform text DEFAULT 'bat', source_url text,
  event_status text DEFAULT 'sold', sale_outcome public.sale_outcome_t, source_suspect text[], duplicate_of_event_id uuid,
  started_at timestamptz, ended_at timestamptz, sold_at timestamptz, created_at timestamptz DEFAULT now(), final_price numeric,
  current_price numeric, high_bid numeric, bid_count int, comment_count bigint DEFAULT 20, view_count int, metadata jsonb DEFAULT '{}');
ALTER TABLE public.vehicle_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicle_events_public_read ON public.vehicle_events FOR SELECT USING (true);
CREATE POLICY vehicle_events_service_write ON public.vehicle_events FOR ALL TO service_role USING (true) WITH CHECK (true);
CREATE TABLE public.record_quarantine (tbl text, row_id uuid, released_at timestamptz);
ALTER TABLE public.record_quarantine ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.vehicle_events, public.record_quarantine TO anon, authenticated;
GRANT ALL ON public.vehicle_events, public.record_quarantine TO service_role;

-- one sold and one bid-to event per car, and one of each on a vehicle_id with no vehicles row
INSERT INTO public.vehicle_events (id, vehicle_id, source_url, sale_outcome, final_price, high_bid, sold_at)
SELECT md5(v.id::text || o)::uuid, v.id, 'https://example.test/' || o, o::public.sale_outcome_t,
       CASE o WHEN 'sold' THEN 100 END, CASE o WHEN 'bid_to' THEN 90 END, now()
  FROM (SELECT id FROM public.vehicles UNION ALL SELECT 'e0000000-0000-0000-0000-0000000000ee'::uuid) v, unnest(ARRAY['sold', 'bid_to']) o;
-- the sold events of A and B are quarantined
INSERT INTO public.record_quarantine SELECT 'vehicle_events', id, NULL FROM public.vehicle_events
 WHERE vehicle_id IN (:A, :B) AND sale_outcome = 'sold';

-- the live views and functions
CREATE FUNCTION public.vehicle_event_comp_excluded(p_id uuid, p_suspect text[]) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE VIEW public.vehicle_event_summary AS
SELECT vehicle_id, count(*) AS total_events, max(final_price) AS highest_sale_price FROM public.vehicle_events GROUP BY vehicle_id;
CREATE VIEW public.vehicle_event_comp_exclusions AS
SELECT e.id AS event_id, e.vehicle_id, 'suspect_platform_unresolved'::text AS reason FROM public.vehicle_events e
 WHERE 'source_platform' = ANY (e.source_suspect) AND public.vehicle_event_comp_excluded(e.id, e.source_suspect)
UNION ALL
SELECT e.id, e.vehicle_id, 'quarantined'::text FROM public.record_quarantine q JOIN public.vehicle_events e ON e.id = q.row_id
 WHERE q.tbl = 'vehicle_events' AND q.released_at IS NULL
UNION ALL
SELECT e.id, e.vehicle_id, 'sale_outcome_' || e.sale_outcome::text FROM public.vehicle_events e
 WHERE e.sale_outcome IS NOT NULL AND e.sale_outcome <> ALL (ARRAY['sold', 'unknown']::public.sale_outcome_t[]);
GRANT SELECT ON public.vehicle_event_summary, public.vehicle_event_comp_exclusions TO anon, authenticated, service_role;
CREATE FUNCTION public.get_high_bid_signals(p_make text, p_model text DEFAULT NULL, p_year integer DEFAULT NULL, p_year_range integer DEFAULT 5,
  p_limit integer DEFAULT 20) RETURNS TABLE(event_id uuid, vehicle_id uuid) LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
begin
  return query select h.id, v.id from public.vehicle_events h join public.vehicles v on v.id = h.vehicle_id
   where h.high_bid is not null and lower(v.make) = lower(p_make) and v.deleted_at is null
     and v.id <> all (array(select q.row_id from public.record_quarantine q where q.tbl = 'vehicles' and q.released_at is null));
end $$;
CREATE FUNCTION public.get_unextracted_comment_events(p_batch_size integer DEFAULT 20) RETURNS TABLE(id uuid, vehicle_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT ve.id, ve.vehicle_id FROM public.vehicle_events ve LIMIT p_batch_size $$;
CREATE FUNCTION public.vehicle_sold_event_source(p_vehicle_id uuid, p_amount numeric) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_build_object('url', e.source_url) FROM public.vehicle_events e
   WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold' AND e.duplicate_of_event_id IS NULL
     AND coalesce(e.final_price, e.current_price) = p_amount LIMIT 1 $$;

CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL,
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}', sample_size int NOT NULL DEFAULT 50, active boolean NOT NULL DEFAULT true,
  reader text NOT NULL DEFAULT '', sample_filter text, PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE FUNCTION public.t_refused(q text) RETURNS boolean LANGUAGE plpgsql AS $$
  BEGIN EXECUTE q; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
-- the distinct cars a relation shows the caller, against the cars the caller can read in vehicles
CREATE FUNCTION public.t_cars(rel text) RETURNS uuid[] LANGUAGE plpgsql AS $$
  DECLARE r uuid[]; BEGIN EXECUTE format('SELECT array_agg(DISTINCT vehicle_id ORDER BY vehicle_id) FROM public.%I', rel) INTO r; RETURN r; END $$;
CREATE FUNCTION public.t_readable() RETURNS uuid[] LANGUAGE sql AS $$ SELECT array_agg(id ORDER BY id) FROM public.vehicles $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(bool_and(:B = ANY (t_cars(r))), 'before: anon reads the private car in all three relations (the defect)')
  FROM unnest(ARRAY['vehicle_events', 'vehicle_event_summary', 'vehicle_event_comp_exclusions']) r;
SELECT t_assert(vehicle_sold_event_source(:B, 100) IS NOT NULL AND EXISTS (SELECT 1 FROM get_high_bid_signals('m') s WHERE s.vehicle_id = :B)
  AND EXISTS (SELECT 1 FROM get_unextracted_comment_events(100) s WHERE s.vehicle_id = :B), 'before: and through the three functions');
RESET ROLE;

\ir ../migrations/20261223110000_vehicle_events_follow_vehicle_visibility.sql
CREATE TEMP TABLE once AS
  SELECT md5(pg_get_viewdef('public.vehicle_event_comp_exclusions'::regclass)) v,
         md5(pg_get_functiondef('public.get_high_bid_signals(text,text,integer,integer,integer)'::regprocedure)) f;
\ir ../migrations/20261223110000_vehicle_events_follow_vehicle_visibility.sql
SELECT t_assert(v = md5(pg_get_viewdef('public.vehicle_event_comp_exclusions'::regclass))
  AND f = md5(pg_get_functiondef('public.get_high_bid_signals(text,text,integer,integer,integer)'::regprocedure)), 'a second run changes no body') FROM once;
SELECT t_assert((SELECT count(*) FROM private_row_probes WHERE sample_filter IS NOT NULL) = 3, 'three probes, once each');

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(:A = ANY (t_readable()) AND :D = ANY (t_readable()) AND NOT :B = ANY (t_readable()), 'anon can read A and merged D, not B');
SELECT t_assert(bool_and(t_cars(r) = t_readable()), 'anon: each relation shows exactly the readable cars')
  FROM unnest(ARRAY['vehicle_events', 'vehicle_event_summary', 'vehicle_event_comp_exclusions']) r;
SELECT t_assert((SELECT count(*) FROM vehicle_event_comp_exclusions WHERE reason = 'quarantined') = 1, 'anon still sees that A''s sale is quarantined');
SELECT t_assert(vehicle_sold_event_source(:A, 100) IS NOT NULL AND vehicle_sold_event_source(:B, 100) IS NULL, 'sold source: public yes, private no');
SELECT t_assert((SELECT count(*) FROM get_high_bid_signals('m') s WHERE s.vehicle_id = :A) = 1
  AND NOT EXISTS (SELECT 1 FROM get_high_bid_signals('m') s WHERE s.vehicle_id = :B), 'high bids: public yes, private no');
SELECT t_assert(t_refused('SELECT * FROM public.get_unextracted_comment_events(5)'), 'anon is refused the worker queue');
RESET ROLE;

SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(NOT :B = ANY (t_readable()) AND bool_and(t_cars(r) = t_readable()), 'a stranger: exactly the readable cars, without B')
  FROM unnest(ARRAY['vehicle_events', 'vehicle_event_summary', 'vehicle_event_comp_exclusions']) r;
SELECT t_assert(t_refused('SELECT * FROM public.get_unextracted_comment_events(5)'), 'a stranger is refused the worker queue');
SELECT t_claims('00000000-0000-0000-0000-000000000001');
SELECT t_assert(bool_and(:B = ANY (t_cars(r))), 'the owner keeps their private car in all three')
  FROM unnest(ARRAY['vehicle_events', 'vehicle_event_summary', 'vehicle_event_comp_exclusions']) r;
SELECT t_assert(vehicle_sold_event_source(:B, 100) IS NOT NULL, 'the owner keeps the sold source');
RESET ROLE;

SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert((SELECT count(DISTINCT vehicle_id) FROM vehicle_events) = (SELECT count(*) + 1 FROM vehicles)
  AND cardinality(t_cars('vehicle_event_comp_exclusions')) = (SELECT count(*) + 1 FROM vehicles)
  AND (SELECT count(*) FROM get_unextracted_comment_events(3)) = 3, 'service_role reads everything, the orphan event included');
RESET ROLE; SELECT t_claims('');

-- the migration's own guard refuses an extra read policy, and a changed body, before any DDL (run from the repository root)
\set guard `sed -n '/^DO \$g\$/,/^END \$g\$;/p' supabase/migrations/20261223110000_vehicle_events_follow_vehicle_visibility.sql`
:guard
SELECT t_assert(:'guard' LIKE 'DO $g$%END $g$;', 'the guard passes on the state it was written for');
CREATE POLICY someone_elses ON public.vehicle_events FOR SELECT USING (false);
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'vehicle_events has other read policies%', 'an extra read policy is refused');
DROP POLICY someone_elses ON public.vehicle_events;
CREATE OR REPLACE FUNCTION public.get_high_bid_signals(p_make text, p_model text DEFAULT NULL, p_year integer DEFAULT NULL,
  p_year_range integer DEFAULT 5, p_limit integer DEFAULT 20) RETURNS TABLE(event_id uuid, vehicle_id uuid) LANGUAGE sql AS $$
  SELECT NULL::uuid, NULL::uuid $$;
\set ON_ERROR_STOP 0
:guard
\set refused :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP 1
SELECT t_assert(:'refused' LIKE 'get_high_bid_signals changed%', 'a changed function body is refused');
SELECT 'done' AS vehicle_events_visibility_contract;
