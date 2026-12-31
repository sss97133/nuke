-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_zone_coverage(p_vehicle_ids uuid[])
 RETURNS TABLE(zone_key text, cards integer, ready integer, ready_pct numeric, top_missing jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH r AS (SELECT * FROM public.card_zone_readiness(p_vehicle_ids)),
  m AS (
    SELECT r.zone_key, x.item, count(*) AS n
    FROM r CROSS JOIN LATERAL unnest(r.missing) AS x(item)
    GROUP BY 1, 2
  ),
  top AS (
    SELECT m.zone_key, jsonb_agg(jsonb_build_object('missing', m.item, 'cards', m.n) ORDER BY m.n DESC) AS top_missing
    FROM (SELECT m.*, row_number() OVER (PARTITION BY m.zone_key ORDER BY m.n DESC) AS rn FROM m) m
    WHERE m.rn <= 5
    GROUP BY 1
  )
  SELECT r.zone_key, count(*)::int, count(*) FILTER (WHERE r.status = 'ready')::int,
         round(100.0 * count(*) FILTER (WHERE r.status = 'ready') / nullif(count(*), 0), 1),
         coalesce(top.top_missing, '[]'::jsonb)
  FROM r LEFT JOIN top ON top.zone_key = r.zone_key
  GROUP BY r.zone_key, top.top_missing
  ORDER BY r.zone_key
$function$
