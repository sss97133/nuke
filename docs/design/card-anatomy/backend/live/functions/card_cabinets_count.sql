-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_cabinets_count(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '15s'
AS $function$
  WITH shelf AS MATERIALIZED (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC
  ), live AS (
    -- The lots the caller's live board holds, else every open lot on record (auction_events closing in the next 30
    -- days; idx_auction_events_end_date, ~0.2 s, where market_pulse_live takes ~2 s).
    -- Both arms keep public cars only: this function runs as its owner and hands the ids out.
    SELECT v.id AS vehicle_id FROM public.vehicles v WHERE v.id = ANY (p_live_ids) AND v.is_public = true AND v.deleted_at IS NULL
    UNION
    SELECT e.vehicle_id
      FROM public.auction_events e
      JOIN public.vehicles v ON v.id = e.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
     WHERE p_live_ids IS NULL AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL
       AND e.auction_end_date > now() AND e.auction_end_date < now() + interval '30 days'
  ), asks AS (
    SELECT DISTINCT f.vehicle_id
      FROM public.classified_asks_live f
     WHERE f.seen_at >= now() - make_interval(hours => least(greatest(coalesce(p_hours, 720), 1), 2160))
       AND f.live_until > now()
  ), board AS (
    SELECT coalesce(s.cabinet, 0)::smallint AS cabinet, 'live' AS kind, l.vehicle_id FROM live l LEFT JOIN shelf s USING (vehicle_id)
    UNION ALL
    SELECT coalesce(s.cabinet, 0)::smallint, 'ask', a.vehicle_id FROM asks a LEFT JOIN shelf s USING (vehicle_id)
  ), cabinets AS (
    (SELECT DISTINCT ON (t.cabinet) t.cabinet, t.cabinet_label, t.tier_key FROM public.card_dress_tiers t ORDER BY t.cabinet, t.min_points DESC)
    UNION ALL
    SELECT 0::smallint, 'Not shelved yet', NULL
  )
  SELECT c.cabinet, c.cabinet_label, c.tier_key,
         count(*) FILTER (WHERE b.kind = 'live')::integer AS live,
         count(*) FILTER (WHERE b.kind = 'ask')::integer AS asks,
         coalesce(array_agg(b.vehicle_id) FILTER (WHERE b.kind = 'live'), '{}') AS live_ids
    FROM cabinets c
    LEFT JOIN board b ON b.cabinet = c.cabinet
   GROUP BY c.cabinet, c.cabinet_label, c.tier_key
   ORDER BY CASE WHEN c.cabinet = 0 THEN 9 ELSE c.cabinet END
$function$
