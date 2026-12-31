-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '15s'
AS $function$
BEGIN
  IF p_live_ids IS NULL AND coalesce(p_hours, 720) = 720 THEN
    RETURN QUERY
      SELECT b.cabinet, b.cabinet_label, b.tier_key, cardinality(b.live_ids), b.asks, b.live_ids
        FROM public.card_cabinet_board b
       WHERE b.as_of > now() - interval '50 minutes'
       ORDER BY CASE WHEN b.cabinet = 0 THEN 9 ELSE b.cabinet END;
    IF FOUND THEN RETURN; END IF;
  END IF;
  RETURN QUERY SELECT * FROM public.card_cabinets_count(p_hours, p_live_ids);
END
$function$
