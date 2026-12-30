-- Disposable PG17 only (database name dm_refinement_*), run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_make_names -f supabase/sql/test_live_board_make_names.sql
-- Contract for 20261231001600_live_board_make_names.sql on the BaT board fixture, over the body live before it: a known
-- make comes back as its readable name whatever its case, on snapshot rows and on lots read live; an unknown make and an
-- empty one are sent as they were; nothing else in the payload moves; a second run changes nothing; the undo restores it.
\set ON_ERROR_STOP on
\ir test_live_lot_title_and_value.sql
\ir ../migrations/20261230230100_live_lot_title_and_value.sql

ALTER TABLE public.canonical_makes ADD COLUMN IF NOT EXISTS display_name text;
GRANT SELECT ON public.canonical_makes TO PUBLIC;
CREATE TEMP TABLE make_body AS SELECT md5(prosrc) body, proacl FROM pg_proc WHERE oid = 'market_pulse_live()'::regprocedure;
-- Lots that close at the same moment have no set order between them, so both readings are put in address order.
CREATE FUNCTION pg_temp.lots() RETURNS jsonb LANGUAGE sql AS $f$
  SELECT jsonb_agg(a ORDER BY a->>10, a->>0) FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a $f$;
CREATE FUNCTION pg_temp.board_but_makes() RETURNS jsonb LANGUAGE sql AS $f$
  SELECT jsonb_set(public.market_pulse_live(), '{auctions}', (SELECT jsonb_agg(jsonb_set(a, '{2}', '"-"') ORDER BY n) FROM jsonb_array_elements(pg_temp.lots()) WITH ORDINALITY x(a, n))) $f$;
CREATE TEMP TABLE make_before AS SELECT public.market_pulse_live() j, pg_temp.lots() lots, pg_temp.board_but_makes() others;
DO $$ BEGIN
  ASSERT (SELECT count(*) FILTER (WHERE a->>2 = 'SYNTHETIC') > 1 AND count(*) FILTER (WHERE a->>2 IS NULL) > 0
    FROM make_before, jsonb_array_elements(j->'auctions') a), 'the fixture has lots with a make and one without';
  ASSERT (SELECT count(*) FILTER (WHERE j->'native_state' ? (a->>0)) BETWEEN 1 AND count(*) - 1
    FROM make_before, jsonb_array_elements(j->'auctions') a), 'the fixture has snapshot rows and lots read live';
END $$;

\ir ../migrations/20261231001600_live_board_make_names.sql
CREATE TEMP TABLE make_once AS SELECT md5(prosrc) body FROM pg_proc WHERE oid = 'market_pulse_live()'::regprocedure;
\ir ../migrations/20261231001600_live_board_make_names.sql
DO $$ BEGIN
  ASSERT (SELECT o.body = md5(p.prosrc) AND b.body <> o.body AND b.proacl IS NOT DISTINCT FROM p.proacl
    FROM make_once o, make_body b, pg_proc p WHERE p.oid = 'market_pulse_live()'::regprocedure), 'one change, same grants, a second run changes nothing';
  ASSERT (SELECT pg_temp.lots() = lots FROM make_before), 'an unknown make is sent as it was';
END $$;

INSERT INTO public.canonical_makes (id, canonical_name, display_name) VALUES
  ('00000000-0000-4000-8000-0000000000aa', 'Synthetic', 'SynThetic Cars'), ('00000000-0000-4000-8000-0000000000ab', 'OTHER', 'Other');
DO $$ BEGIN
  ASSERT (SELECT array_agg(b.a->>2 ORDER BY b.n) = array_agg(CASE WHEN o.a->>2 = 'SYNTHETIC' THEN 'SynThetic Cars' ELSE o.a->>2 END ORDER BY b.n)
    FROM jsonb_array_elements(pg_temp.lots()) WITH ORDINALITY b(a, n)
    JOIN (SELECT x.a, x.n FROM make_before, jsonb_array_elements(lots) WITH ORDINALITY x(a, n)) o USING (n)), 'every known make is its readable name';
  ASSERT (SELECT pg_temp.board_but_makes() = others FROM make_before), 'nothing else in the payload moved';
END $$;

\ir ../rollbacks/20261231001600_live_board_make_names_down.sql
DO $$ BEGIN
  ASSERT (SELECT b.body = md5(p.prosrc) FROM make_body b, pg_proc p WHERE p.oid = 'market_pulse_live()'::regprocedure), 'the undo restores the body';
END $$;
\echo live board make names: pass
