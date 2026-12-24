-- asset_lot_walk_state: where each department's lot walk stands, one small row per (source, method, department).
--
-- FAULT. The walk's place was derived from the lots it landed: asset_lot_walk_cursor reads the furthest ts_page of the newest
-- ts_pass in asset_observations. record_asset_lots writes nothing for a lot whose statement is unchanged, so a page of
-- unchanged lots leaves no stamp and the place does not move. On 2026-12-24, 22:07Z to 22:47Z, every run of
-- asset-lots-bonhams-walk read PIC-EUR pass 1 pages 39-40 of 75: observations_new 0, observations_same 499.
--
-- SHAPE. The place is now what was read, not what was written:
--   asset_lot_walk_mark   after a page was read and its lots were accepted; forward only by (pass, page).
--   asset_lot_walk_place  the row, or, until the department has one, the old derived place (one read, then never again).
--   asset_lot_walk_take   which department goes next: the one tried longest ago, never tried first; stamps tried_at.
-- A page that failed or was refused is not marked, so the next run reads it again.
--
-- WHY THE PICK CHANGES. asset_lot_next_department takes the lowest landed / house_lots. house_lots counts every lot of the
-- department; the walk reads only lots with a published result, so the ratio stops below 1 and the department with the
-- lowest ceiling is picked for ever. tried_at changes on every attempt, also a failed one, so N departments each get a turn in N runs.
--
-- NOT CHANGED: asset_lot_next_department and asset_lot_walk_cursor (bodies untouched), record_asset_lots, the cron job.
-- This file does not resume asset-lots-bonhams-walk. No backfill: a new table, no scan.
-- Ships before the extract-bonhams-typesense that calls it; the deployed function does not use these names.
-- Undo: supabase/sql/revert_20261225015500_asset_lot_walk_state.sql (redeploy the previous edge function first).
-- Contract: supabase/sql/test_asset_lot_walk_state.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

CREATE TABLE IF NOT EXISTS public.asset_lot_walk_state (
  source_slug text NOT NULL REFERENCES public.observation_sources (slug),
  extraction_method text NOT NULL,
  department_code text NOT NULL,
  pass integer CHECK (pass >= 0),
  last_page integer CHECK (last_page >= 1),
  total_pages integer CHECK (total_pages >= 1),
  found integer CHECK (found >= 0),
  read_at timestamptz,
  tried_at timestamptz,
  PRIMARY KEY (source_slug, extraction_method, department_code),
  CONSTRAINT asset_lot_walk_state_place_whole CHECK (num_nulls(pass, last_page, read_at) IN (0, 3))
);
COMMENT ON TABLE public.asset_lot_walk_state IS
  'Where each department''s asset-lot walk stands: the last index page read and accepted (pass, last_page, read_at), the source''s own count then (found, total_pages), and when the walk last took the department (tried_at). One row per department, moved forward only by asset_lot_walk_mark. A position, not testimony.';
COMMENT ON COLUMN public.asset_lot_walk_state.tried_at IS
  'Set when asset_lot_walk_take picks the department, whether or not the page is then read. Later than read_at by many runs = its page keeps failing.';
ALTER TABLE public.asset_lot_walk_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.asset_lot_walk_state FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.asset_lot_walk_state TO service_role;

CREATE OR REPLACE FUNCTION public.asset_lot_walk_place(p_source_slug text, p_department_code text, p_method text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v jsonb;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'asset_lot_walk_place is service-only' USING ERRCODE = '42501';
  END IF;
  SELECT jsonb_build_object('pass', w.pass, 'last_page', w.last_page, 'basis', 'read') INTO v
  FROM public.asset_lot_walk_state w
  WHERE w.source_slug = p_source_slug AND w.extraction_method = p_method AND w.department_code = p_department_code
    AND w.last_page IS NOT NULL;
  IF v IS NULL THEN
    v := public.asset_lot_walk_cursor(p_source_slug, p_department_code, p_method) || jsonb_build_object('basis', 'landed');
  END IF;
  RETURN v;
END $$;
COMMENT ON FUNCTION public.asset_lot_walk_place(text, text, text) IS
  'The last page the walk read for a department: {pass, last_page, basis}. basis read = its asset_lot_walk_state row; landed = no row yet, derived once from the landed lots. last_page 0 = never walked.';

CREATE OR REPLACE FUNCTION public.asset_lot_walk_mark(p_source_slug text, p_department_code text, p_method text,
  p_pass integer, p_page integer, p_found integer, p_total_pages integer)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'asset_lot_walk_mark is service-only' USING ERRCODE = '42501';
  END IF;
  IF p_pass IS NULL OR p_page IS NULL THEN
    RAISE EXCEPTION 'pass and page are required' USING ERRCODE = '22023';
  END IF;
  INSERT INTO public.asset_lot_walk_state AS w (source_slug, extraction_method, department_code, pass, last_page, total_pages, found, read_at)
  VALUES (p_source_slug, p_method, p_department_code, p_pass, p_page, p_total_pages, p_found, now())
  ON CONFLICT (source_slug, extraction_method, department_code) DO UPDATE
    SET pass = excluded.pass, last_page = excluded.last_page, total_pages = excluded.total_pages, found = excluded.found, read_at = excluded.read_at
    WHERE w.last_page IS NULL OR (excluded.pass, excluded.last_page) > (w.pass, w.last_page);
  RETURN FOUND;
END $$;
COMMENT ON FUNCTION public.asset_lot_walk_mark(text, text, text, integer, integer, integer, integer) IS
  'Records that a page was read and its lots accepted, new or not. Forward only by (pass, page): a late or repeated mark returns false and changes nothing.';

CREATE OR REPLACE FUNCTION public.asset_lot_walk_take(p_source_slug text, p_departments text[], p_method text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE v text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'asset_lot_walk_take is service-only' USING ERRCODE = '42501';
  END IF;
  INSERT INTO public.asset_lot_walk_state (source_slug, extraction_method, department_code)
  SELECT DISTINCT p_source_slug, p_method, d FROM unnest(p_departments) d WHERE d <> ''
  ON CONFLICT DO NOTHING;
  -- clock_timestamp, not now(): two picks in one transaction still take two departments. Skip a row another run is taking.
  UPDATE public.asset_lot_walk_state w SET tried_at = clock_timestamp()
  WHERE w.source_slug = p_source_slug AND w.extraction_method = p_method AND w.department_code = (
    SELECT k.department_code FROM public.asset_lot_walk_state k
    WHERE k.source_slug = p_source_slug AND k.extraction_method = p_method AND k.department_code = ANY (p_departments)
    ORDER BY k.tried_at NULLS FIRST, array_position(p_departments, k.department_code)
    LIMIT 1 FOR UPDATE SKIP LOCKED)
  RETURNING w.department_code INTO v;
  RETURN v;
END $$;
COMMENT ON FUNCTION public.asset_lot_walk_take(text, text[], text) IS
  'Picks the department the walk tried longest ago (never tried first, then the caller''s order) and stamps tried_at, so a failing or finished department cannot hold the walk.';

REVOKE ALL ON FUNCTION public.asset_lot_walk_place(text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.asset_lot_walk_mark(text, text, text, integer, integer, integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.asset_lot_walk_take(text, text[], text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.asset_lot_walk_place(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.asset_lot_walk_mark(text, text, text, integer, integer, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.asset_lot_walk_take(text, text[], text) TO service_role;
COMMIT;
