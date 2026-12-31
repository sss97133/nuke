-- Attach the dated counts from the public make map to the existing badge read.
-- Match treemap_brand_market's public marque gate, without computing its trailing
-- venue series. The stored count, model list and sampled plot keep their own
-- population. No new grants, writes, schedules or changes to sample selection.
-- Undo with supabase/rollbacks/20261230024400_make_market_counts_down.sql
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $make$
DECLARE
  target constant regprocedure := 'public.popup_make_intel(text)';
  src text;
  settings jsonb;
  definition text;
  revised text;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc', pg_get_functiondef(p.oid)
    INTO STRICT src, settings, definition FROM pg_proc p
    WHERE p.oid=target AND p.prolang=(SELECT oid FROM pg_language WHERE lanname='sql')
      AND NOT p.prosecdef AND p.provolatile='s' AND pg_get_userbyid(p.proowner)='postgres';
  IF md5(src)='d3b3d7ce30ab2152ac182a1a3fee91ed' THEN RETURN; END IF;
  IF md5(src)<>'1dc8ae93da8b99fdcd50280bd0542bc5' THEN
    RAISE EXCEPTION 'Unexpected % definition, review the changed reader', target;
  END IF;

  revised := replace(src,
    $before$    'counted_at', (SELECT s.computed_at$before$,
    $after$    'market_outcomes', (
      SELECT jsonb_build_object(
        'name', m.name, 'priced', m.sold, 'sold', m.sold_any,
        'outcomes', m.offered, 'as_of', m.as_of
      )
      FROM public.mv_brand_market m
      WHERE m.name = p_make AND m.sold >= 5
        AND m.sold <= m.sold_any AND m.sold_any <= m.offered
        AND isfinite(m.as_of) AND m.as_of <= now()
        AND EXISTS (SELECT FROM public.canonical_makes c WHERE c.display_name = m.name)
    ),
    'price_sampled_at', (
      SELECT s.computed_at FROM public.popup_make_stats s
      WHERE s.make = p_make AND s.price_scatter IS NOT NULL AND isfinite(s.computed_at)
        AND s.computed_at <= now()
    ),
    'counted_at', (SELECT s.computed_at$after$);
  IF md5(revised) IS DISTINCT FROM 'd3b3d7ce30ab2152ac182a1a3fee91ed' THEN
    RAISE EXCEPTION 'Incomplete % replacement', target;
  END IF;
  EXECUTE replace(definition,src,revised);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=revised AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected % body, permissions or execution settings', target;
  END IF;
END
$make$;

COMMIT;
