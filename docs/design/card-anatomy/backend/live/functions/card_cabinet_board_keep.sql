-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_cabinet_board_keep()
 RETURNS integer
 LANGUAGE sql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH counted AS MATERIALIZED (SELECT * FROM public.card_cabinets_count(720, NULL)),
  gone AS (DELETE FROM public.card_cabinet_board b WHERE NOT EXISTS (SELECT 1 FROM counted c WHERE c.cabinet = b.cabinet))
  INSERT INTO public.card_cabinet_board (cabinet, cabinet_label, tier_key, asks, live_ids, as_of)
  SELECT c.cabinet, c.cabinet_label, c.tier_key, c.asks, c.live_ids, now() FROM counted c
  ON CONFLICT (cabinet) DO UPDATE SET cabinet_label = EXCLUDED.cabinet_label, tier_key = EXCLUDED.tier_key,
    asks = EXCLUDED.asks, live_ids = EXCLUDED.live_ids, as_of = EXCLUDED.as_of;

  -- The count takes seconds. A car hidden meanwhile is still in it; this statement sees the car as it is now.
  UPDATE public.card_cabinet_board b SET live_ids = k.ids
    FROM (SELECT c.cabinet, coalesce(array_agg(u.id) FILTER (WHERE v.id IS NOT NULL), '{}') AS ids, bool_or(v.id IS NULL) AS hidden
            FROM public.card_cabinet_board c
           CROSS JOIN LATERAL unnest(c.live_ids) AS u(id)
            LEFT JOIN public.vehicles v ON v.id = u.id AND v.is_public = true AND v.deleted_at IS NULL
           GROUP BY c.cabinet) k
   WHERE k.cabinet = b.cabinet AND k.hidden;

  SELECT count(*)::integer FROM public.card_cabinet_board;
$function$
