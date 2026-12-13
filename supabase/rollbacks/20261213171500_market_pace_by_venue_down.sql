-- Restore the guarded 20261213103700 function. Existing payloads refresh as usual.
SET statement_timeout = '9s';
SET lock_timeout = '1s';

DO $restore$
DECLARE
  target regprocedure := 'public.market_pace_series(text,text)'::regprocedure;
  current_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = target);
  original_hash constant text := '901d9c44b0f4d020aefe58cb948ef4de';
  def text := pg_get_functiondef(target);
  lo integer := strpos(def, $anchor$    'by_venue', ($anchor$);
  hi integer := strpos(def, $anchor$    'ranges', coalesce((
      SELECT jsonb_object_agg(rr.key$anchor$);
  price_lo integer := strpos(def, $anchor$    'price_windows', ($anchor$);
  price_hi integer := strpos(def, $anchor$    'days', coalesce(($anchor$);
  array_lo integer := strpos(def, $anchor$sum(s.usd) AS usd,$anchor$);
  array_hi integer := strpos(def, $anchor$    FROM public.v_family_sales_by_venue s$anchor$);
BEGIN
  IF current_hash = original_hash THEN RETURN; END IF;
  IF current_hash IS DISTINCT FROM '58e64b547e34f1cd0737ff54a93d94f9' OR lo = 0 OR hi <= lo
      OR price_lo = 0 OR price_hi <= price_lo OR array_lo = 0 OR array_hi <= array_lo THEN
    RAISE EXCEPTION 'market_pace_series changed. Review before undoing venue series.';
  END IF;
  def := overlay(def placing '' from lo for hi - lo);
  def := overlay(def placing '' from price_lo for price_hi - price_lo);
  def := overlay(def placing $price$sum(s.usd) AS usd
$price$ from array_lo for array_hi - array_lo);
  def := replace(def, $usd$           coalesce(sum(b.usd) FILTER (WHERE b.d BETWEEN v_last - 29 AND v_last), 0) AS recent_usd,
           coalesce(sum(b.usd) FILTER (WHERE b.d BETWEEN r.start_d - 29 AND r.start_d), 0) AS base_usd,
$usd$, '');
  def := replace(def, $range$        'usd30_start', rr.ps_usd30, 'usd30_end', rr.pe_usd30,
$range$, '');
  EXECUTE replace(def, $empty$      'price_windows', v_out->'price_windows', 'by_venue', v_out->'by_venue',
$empty$, '');
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = target) IS DISTINCT FROM original_hash THEN
    RAISE EXCEPTION 'Failed to restore the previous market pace snapshot reader.';
  END IF;
END
$restore$;
