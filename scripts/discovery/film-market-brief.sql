-- Two completed UTC months per read. Count auction outcomes, never infer
-- a paid price or distinct car from sold status. A missing venue stays absent.
WITH anchor AS (
  SELECT :month::date AS lo
  WHERE current_setting('TimeZone') IN ('UTC','Etc/UTC')
    AND :month::date < date_trunc('month',current_date)::date
    AND extract(day FROM :month::date) = 1
), periods AS MATERIALIZED (
  SELECT s.* FROM anchor a
  CROSS JOIN LATERAL (VALUES ((a.lo - interval '1 month')::date), (a.lo)) m(start_on)
  CROSS JOIN LATERAL public.auction_sell_through(m.start_on, (m.start_on + interval '1 month')::date) s
), rollup AS (
  SELECT p.period_start, grouping(e.source) AS overall, e.source,
    count(*) AS lots, count(*) FILTER (WHERE e.outcome='sold') AS sold,
    count(*) FILTER (WHERE e.outcome IN ('sold','reserve_not_met','no_sale')) AS resolved,
    count(DISTINCT e.auction_end_date::date) AS days_observed,
    min(e.auction_end_date) AS first_close, max(e.auction_end_date) AS last_close
  FROM periods p JOIN public.auction_events e
    ON e.auction_end_date >= p.period_start AND e.auction_end_date < p.period_end
  WHERE e.duplicate_of IS NULL
  GROUP BY GROUPING SETS ((p.period_start), (p.period_start,e.source))
), readings AS (
  SELECT p.period_start, p.period_end, p.period_end-p.period_start AS days,
    r.overall, r.source, r.lots, r.sold, r.resolved, r.lots-r.resolved AS unresolved,
    r.days_observed,r.first_close,r.last_close,
    round(r.sold::numeric/(p.period_end-p.period_start),1) AS sold_per_calendar_day,
    round(100.0*r.sold/nullif(r.resolved,0),2) AS sell_through_pct,
    CASE WHEN r.overall=1 THEN
      r.sold=p.sold_count AND r.resolved=p.resolved_count AND
      r.lots-r.resolved=p.unresolved_count AND
      round(100.0*r.sold/nullif(r.resolved,0),2) IS NOT DISTINCT FROM p.sell_through_pct
    END AS matches_reader
  FROM periods p JOIN rollup r USING (period_start)
)
SELECT statement_timestamp() AS observed_at, r.*,
  r.sold-prior.sold AS sold_change,
  round((r.sold::numeric/r.days)-(prior.sold::numeric/prior.days),1) AS daily_change,
  r.sell_through_pct-prior.sell_through_pct AS point_change
FROM readings r LEFT JOIN readings prior
  ON prior.period_end=r.period_start AND prior.overall=r.overall
  AND prior.source IS NOT DISTINCT FROM r.source
ORDER BY r.period_start,r.overall DESC,r.source COLLATE "C" NULLS LAST;
