-- Add the contribution of each measured sale venue to the existing market line.
-- Same public, nondeleted vehicle fold, clock and prices, one point per existing
-- day/week. The all-source sample can include unmeasured sources. Never expose
-- their names or add them to the lines. Older snapshots age out on normal refresh.
-- Reverse with supabase/rollbacks/20261213171500_market_pace_by_venue_down.sql.
SET statement_timeout = '9s';
SET lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.market_pace_series(text,text)'::regprocedure;
  before_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = target);
  after_hash constant text := '36d45563513ded65cd91ba03e9b7800e';
  def text := pg_get_functiondef(target);
BEGIN
  IF before_hash = after_hash THEN RETURN; END IF;
  IF before_hash IS DISTINCT FROM '901d9c44b0f4d020aefe58cb948ef4de' OR
     NOT EXISTS (SELECT FROM pg_proc WHERE oid = target AND prosecdef AND provolatile = 's') THEN
    RAISE EXCEPTION 'market_pace_series changed. Review venue scope, snapshot and settlement.';
  END IF;

  -- Keep amounts only for the two rolling endpoints of the named ranges.
  -- Reuse the same venue attribution and scope. No second sales scan.
  def := replace(def, $old$sum(s.usd) AS usd
    FROM public.v_family_sales_by_venue s$old$, $new$sum(s.usd) AS usd,
           array_agg(s.usd) FILTER (WHERE s.source = ANY(v_houses) AND (
             s.sale_date BETWEEN v_last - 59 AND v_last
          OR s.sale_date BETWEEN v_last - 120 AND v_last - 91
          OR s.sale_date BETWEEN v_last - 394 AND v_last - 365
          OR s.sale_date BETWEEN v_last - 1855 AND v_last - 1826)) AS prices
    FROM public.v_family_sales_by_venue s$new$);
  -- Null house = all measured venues together. Omit small samples.
  def := replace(def, $old$    'days', coalesce(($old$, $new$    'price_windows', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'through', w.d, 'house', w.house, 'n', w.n, 'usd', w.usd,
        'median', w.median, 'without_two', w.usd - w.high[1] - w.high[2]
      ) ORDER BY w.d, w.house), '[]'::jsonb)
      FROM (
        SELECT e.d, b.source AS house, count(*) AS n, sum(p.usd) AS usd,
               percentile_cont(0.5) WITHIN GROUP (ORDER BY p.usd) AS median,
               (array_agg(p.usd ORDER BY p.usd DESC))[1:2] AS high
        FROM (VALUES (v_last), (v_last - 7), (v_last - 30),
                     (v_last - 91), (v_last - 365), (v_last - 1826)) AS e(d)
        JOIN by_house b ON b.d BETWEEN e.d - 29 AND e.d AND b.source = ANY(v_houses)
        CROSS JOIN LATERAL unnest(b.prices) AS p(usd)
        GROUP BY GROUPING SETS ((e.d, b.source), (e.d))
        HAVING count(*) >= 10 AND count(p.usd) = count(*)
      ) w
    ),
    'days', coalesce(($new$);

  -- Exact endpoint amounts travel with counts. Do not recover totals by
  -- multiplying a rounded dollar pace. Composition and rr have the same keys.
  def := replace(def, $old$    SELECT r.key, h.house,$old$, $new$    SELECT r.key, h.house,
           coalesce(sum(b.usd) FILTER (WHERE b.d BETWEEN v_last - 29 AND v_last), 0) AS recent_usd,
           coalesce(sum(b.usd) FILTER (WHERE b.d BETWEEN r.start_d - 29 AND r.start_d), 0) AS base_usd,$new$);
  def := replace(def, $old$        'n30_start', rr.ps_n30, 'n30_end', rr.pe_n30,$old$, $new$        'n30_start', rr.ps_n30, 'n30_end', rr.pe_n30,
        'usd30_start', rr.ps_usd30, 'usd30_end', rr.pe_usd30,$new$);

  -- Reuse the aggregate's dense date spine p and its materialized by_house
  -- day totals. Window across every calendar day before sampling either series.
  def := replace(def, $old$    'ranges', coalesce(($old$, $new$    'by_venue', (
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'house', h.house, 'days', coalesce(line.days, '[]'::jsonb), 'weeks', coalesce(line.weeks, '[]'::jsonb),
        'ranges', coalesce((
          SELECT jsonb_object_agg(c.key, jsonb_build_object(
            'n30_start', CASE WHEN rr.ps_n30 IS NOT NULL THEN c.base END,
            'n30_end', CASE WHEN rr.pe_n30 IS NOT NULL THEN c.recent END,
            'usd30_start', CASE WHEN rr.ps_usd30 IS NOT NULL THEN c.base_usd END,
            'usd30_end', CASE WHEN rr.pe_usd30 IS NOT NULL THEN c.recent_usd END,
            'change_n', CASE WHEN c.key <> 'all' AND c.base > 0 AND rr.pe_n30 IS NOT NULL
                             THEN round(c.recent / c.base - 1, 4) END,
            'change_usd', CASE WHEN c.key <> 'all' AND c.base_usd > 0 AND rr.pe_usd30 IS NOT NULL
                               THEN round(c.recent_usd::numeric / c.base_usd - 1, 4) END,
            'enough', rr.ps_n30 IS NOT NULL AND rr.pe_n30 IS NOT NULL AND c.base >= 10 AND c.recent >= 10
          ))
          FROM composition c JOIN rr ON rr.key = c.key
          WHERE c.house = h.house AND (SELECT first_day FROM first_sale) IS NOT NULL
        ), '{}'::jsonb)
      ) ORDER BY h.ord), '[]'::jsonb)
      FROM unnest(v_houses) WITH ORDINALITY AS h(house, ord)
      CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_array(t.d, t.n, t.usd, t.pace_n, t.pace_usd) ORDER BY t.d)
                 FILTER (WHERE t.d >= least(current_date - 366, v_last - 365)) AS days,
               jsonb_agg(jsonb_build_array(t.d, t.n7, t.usd7, t.pace_n, t.pace_usd) ORDER BY t.d)
                 FILTER (WHERE t.d <= v_last AND ((v_last - t.d) % 7 = 0 OR t.d = v_last - 1826)) AS weeks
        FROM (
          SELECT p.d, coalesce(b.n, 0) AS n, coalesce(b.usd, 0) AS usd,
                 coalesce(sum(b.n) OVER w7, 0) AS n7,
                 coalesce(sum(b.usd) OVER w7, 0) AS usd7,
                 CASE WHEN p.d <= v_last THEN round(coalesce(sum(b.n) OVER w30, 0) / 30.0, 2) END AS pace_n,
                 CASE WHEN p.d <= v_last THEN round(coalesce(sum(b.usd) OVER w30, 0) / 30.0) END AS pace_usd
          FROM p LEFT JOIN by_house b ON b.d = p.d AND b.source = h.house
          WINDOW w7 AS (ORDER BY p.d ROWS BETWEEN 6 PRECEDING AND CURRENT ROW),
                 w30 AS (ORDER BY p.d ROWS BETWEEN 29 PRECEDING AND CURRENT ROW)
        ) t
      ) line
    ),
    'ranges', coalesce(($new$);
  -- Even an empty scope retains the measured house order with empty arrays.
  def := replace(def, $old$      'days', '[]'::jsonb, 'weeks', '[]'::jsonb, 'ranges', '{}'::jsonb$old$,
                      $new$      'price_windows', v_out->'price_windows', 'by_venue', v_out->'by_venue',
      'days', '[]'::jsonb, 'weeks', '[]'::jsonb, 'ranges', '{}'::jsonb$new$);
  EXECUTE def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = target) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Expected both market pace series venue anchors to match.';
  END IF;
END
$patch$;
