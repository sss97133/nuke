-- Contract of 20261231005851_profile_later_sale, on an empty disposable database: the patch, its undo, who may call it, and the
-- words for a private sale. The later-lot rule holds no fixture here: production reads it daily on real cars (done_checks
-- later-sale-rule-holds). Here only that both counts run, and that a car with other facts is counted as changed, not as broken.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: production holds no foreign key on this column (read 2026-12-30); the stand-in matches it.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid,
  sale_status text, auction_outcome text, auction_end_date date, sale_price integer, provenance_metadata jsonb);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT,
  source_platform text, source_url text, event_type text, event_status text, ended_at timestamptz, sold_at timestamptz, sold_at_precision text, final_price numeric,
  currency_code text, duplicate_of_event_id uuid, identity_check text, source_suspect text[], sale_truth_role text, sale_outcome text, metadata jsonb);
CREATE FUNCTION public.vehicle_sold_event_source(uuid, numeric) RETURNS jsonb LANGUAGE sql STABLE AS 'SELECT NULL::jsonb';
CREATE FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT false';
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200), said_done_in text NOT NULL, stall_days int NOT NULL,
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0), closed_at timestamptz, closed_reason text CHECK (length(btrim(closed_reason)) >= 20));
GRANT USAGE ON SCHEMA public TO anon; GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;
-- The profile reader is a stand-in that holds production's text at the place the migration edits.
CREATE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $function$
DECLARE relist_doc jsonb; relist_head jsonb; relist_change jsonb;
BEGIN
  relist_doc := jsonb_build_object('vehicle_id', p_vehicle_id, 'sections', jsonb_build_array(jsonb_build_object('kind', 'masthead') || coalesce(nullif(current_setting('t.head', true), ''), '{}')::jsonb));
  relist_head := relist_doc#>'{sections,0}';
  -- end_live_lot_v1.
  -- active_relist_v1.
  RETURN relist_doc;
END $function$;
CREATE TEMP TABLE was AS SELECT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) d;

\ir ../migrations/20261231005851_profile_later_sale.sql
\ir ../migrations/20261231005851_profile_later_sale.sql

DO $$ DECLARE l bigint; o bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'later-sale-rule-holds') INTO l, o;
  ASSERT l = 0 AND o = 0, 'no known car here: nothing is called broken';
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'later-sale-examples-current') INTO l, o;
  ASSERT l = o AND o = 10, 'every example is called changed';
END $$;

INSERT INTO public.vehicles (id, sale_status, sale_price, is_public, provenance_metadata)
SELECT ('00000000-0000-0000-0000-00000000000' || k)::uuid, s, p, pub, m::jsonb FROM (VALUES
  (1, 'sold', NULL::int, true, '{"sale_provenance_corrections": [{"field": "sale_status", "source": {"note": "page: sold privately after the auction, no price stated"}}]}'),
  (2, 'sold', 145000, true, '{"sale_provenance_corrections": [{"field": "sale_status", "source": {"note": "page: sold privately after the auction"}}]}'),
  (3, 'sold', NULL, true, '{"sale_provenance_corrections": [{"field": "sale_status", "source": {"note": "sold privately"}}, {"field": "sale_status", "source": {"note": "sold on the block"}}]}'),
  (4, 'available', NULL, true, '{"sale_provenance_corrections": [{"field": "sale_status", "source": {"note": "sold privately"}}]}'),
  (5, 'sold', NULL, true, '{"sale_provenance_corrections": "none"}'),
  (6, 'sold', NULL, false, '{"sale_provenance_corrections": [{"field": "sale_status", "source": {"note": "sold privately"}}]}'),
  (7, 'sold', NULL, true, NULL)) t(k, s, p, pub, m);
CREATE FUNCTION public.head(k int) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT (public.vehicle_profile_read(('00000000-0000-0000-0000-00000000000' || k)::uuid)#>'{sections,0}') - 'kind'::text $$;
SET ROLE anon;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT FROM public.vehicle_later_sales((SELECT array_agg(v.id) FROM public.vehicles v))), 'a visitor may ask, and a car without lots has no later sale';
  ASSERT public.head(1) = '{"price": null, "priceLabel": "Sold privately"}', 'the words, and no price: ' || public.head(1);
  ASSERT public.head(2) = '{}' AND public.head(3) = '{}' AND public.head(4) = '{}' AND public.head(5) = '{}' AND public.head(6) = '{}' AND public.head(7) = '{}',
    'a stated price, a newer correction, a car not sold, no journal, a private car: unchanged';
  PERFORM set_config('t.head', '{"price": {"value": 5, "source": {"method": "ask"}}, "priceLabel": "Asking"}', true);
  ASSERT public.head(1)->>'priceLabel' = 'Asking', 'an asking price keeps its place';
  PERFORM set_config('t.head', '{"header_form": {"form": "x"}}', true);
  ASSERT public.head(1) = '{"header_form": {"form": "x"}}', 'a typed header keeps its place';
END $$;
RESET ROLE;
\ir ../rollbacks/20261231005851_profile_later_sale_down.sql
DO $$ BEGIN
  ASSERT pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure) = (SELECT d FROM was), 'undo restores the text';
  ASSERT (SELECT bool_and(closed_at IS NOT NULL) FROM public.done_checks), 'the undo stops both counts';
  ASSERT to_regprocedure('public.vehicle_recorded_sale_claim(uuid)') IS NULL AND to_regprocedure('public.vehicle_later_sales(uuid[])') IS NULL, 'undone';
END $$;
