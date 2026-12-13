-- Add one optional sales attribution to the existing measured sample.
-- Revert by restoring the function body of 20261213050022.
SET statement_timeout = '9s';
SET lock_timeout = '1s';
DO $patch$
DECLARE
  target regprocedure := 'public.market_pace_series(text,text)'::regprocedure;
  before_hash text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  after_hash constant text := 'd6eab8bbaacd47b36665b9a329210527';
BEGIN
  IF before_hash=after_hash THEN RETURN; END IF;
  IF before_hash IS DISTINCT FROM '3760f273666916b8caf10a86ccffb237' THEN
    RAISE EXCEPTION 'Review market pace window definitions before adding house changes';
  END IF;
  EXECUTE replace(pg_get_functiondef(target), $old$          'by_house', (SELECT jsonb_agg(jsonb_build_object($old$, $new$          'movement', CASE WHEN rr.key <> 'all' AND rr.ps_n30 >= 10 AND rr.pe_n30 >= 10
                                AND rr.ps_n30 <> rr.pe_n30 THEN (
            -- Only the handful of rows already computed for the house table.
            -- The largest contributor in the net direction and the other
            -- venues combined add back to the exact change in counted sales.
            SELECT jsonb_build_object('house', t.house, 'change', t.delta, 'others', t.net - t.delta)
            FROM (
              SELECT c.house, c.recent - c.base AS delta, rr.pe_n30 - rr.ps_n30 AS net,
                     sum(c.recent) OVER () AS latest, sum(c.base) OVER () AS earlier,
                     count(*) OVER () AS houses,
                     count(*) OVER (PARTITION BY c.recent - c.base) AS ties
              FROM composition c WHERE c.key = rr.key
              ORDER BY sign(rr.pe_n30 - rr.ps_n30) * (c.recent - c.base) DESC
              LIMIT 1
            ) t
            WHERE t.houses > 1 AND t.ties = 1 AND t.latest = rr.pe_n30 AND t.earlier = rr.ps_n30
          ) END,
          'by_house', (SELECT jsonb_agg(jsonb_build_object($new$);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM after_hash THEN
    RAISE EXCEPTION 'Market pace definition did not receive expected house attribution';
  END IF;
END
$patch$;
