-- vehicle_model_strip_repeated_make: test the cheap text match before the canonical-make lookup.
--
-- Measured 2026-12-13 05:30 UTC on production: the SQL form ran the canonical-make lookup (a pass over canonical_makes)
-- for every row, 3,222 ms over a 790-row key range against 4 ms for vehicle_model_strip_listing_noise on the same rows.
-- That made a 10,000-row vehicle_parse_repair_sweep take 25 to 45 s (2 of 5 calls hit the 45 s timeout), and it ran on
-- every vehicles insert through trg_03_model_listing_noise. Same result, same signature; the lookup now runs only for
-- a model that does start with its make.
-- Reversal: restore the body from 20261213061100_vehicle_parse_repair_identity_rules.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_model_strip_repeated_make(p_make text, p_model text)
RETURNS text LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE v_make text := btrim(p_make); v_model text := btrim(p_model); v_rest text;
BEGIN
  IF v_make IS NULL OR v_model IS NULL OR length(v_make) < 2 THEN RETURN NULL; END IF;
  IF lower(left(v_model, length(v_make) + 1)) <> lower(v_make) || ' ' THEN RETURN NULL; END IF;
  v_rest := btrim(substr(v_model, length(v_make) + 1));
  IF length(v_rest) < 1 THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.vehicle_text_make_prefix(v_make) k WHERE k.consumed = length(v_make)) THEN RETURN NULL; END IF;
  RETURN v_rest;
END $fn$;
COMMENT ON FUNCTION public.vehicle_model_strip_repeated_make(text, text) IS
  'A model string without its leading copy of the make ("MAZDA MAZDA6" under Mazda reads "MAZDA6"), only when the make is a canonical make; NULL otherwise.';
