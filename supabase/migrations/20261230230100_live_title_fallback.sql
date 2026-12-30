-- market_pulse_live, market_pulse_live_build: a live lot's title falls back to vehicles.listing_title.
--
-- Why: 95 of 461 live Bring a Trailer lots came back with no title (2026-12-30 15:50 UTC, anon). All 95 rows have the
-- title in listing_title and bat_listing_title; both readers look only at vehicles.title. scripts/market/live-bands.mjs
-- skips a lot with no title, so none of the 95 had a listing-time value (band_p50): 277 of the 366 titled lots did.
--
-- What: one expression in each body, coalesce(v.title, v.listing_title). Same columns, order, grants and settings.
-- The live bodies are edited in place: each must hold the old term exactly once, or the migration stops. Safe to re-run.
-- Contract: supabase/sql/test_live_title_fallback.sql
-- Undo: supabase/rollbacks/20261230230100_live_title_fallback_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $mig$
DECLARE
  r record;
  v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.market_pulse_live()'::regprocedure,
     'coalesce(bound.title,v.title) title', 'coalesce(bound.title,v.title,v.listing_title) title'),
    ('public.market_pulse_live_build()'::regprocedure,
     E'           v.title,\n', E'           COALESCE(v.title, v.listing_title) AS title,\n')
  ) AS x(fn, old_text, new_text)
  LOOP
    v_def := pg_get_functiondef(r.fn);
    CONTINUE WHEN strpos(v_def, r.new_text) > 0;
    IF length(v_def) - length(replace(v_def, r.old_text, '')) <> length(r.old_text) THEN
      RAISE EXCEPTION '%: the title term is not there exactly once', r.fn;
    END IF;
    EXECUTE replace(v_def, r.old_text, r.new_text);
  END LOOP;
END $mig$;
COMMIT;
