-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_frame_repeats(p_frame text)
 RETURNS TABLE(zone_key text, layers text[])
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  -- A zone placed by two live data layers of one frame prints its datums twice. Layers that only dress a zone
  -- (foil over the art window, a mark beside its line) are material 'foil' or 'mark' and are not counted.
  SELECT l.zone_key, array_agg(l.layer_key ORDER BY l.ord)
  FROM card_frame_layers l
  WHERE l.frame_key = p_frame AND l.retired_at IS NULL AND l.zone_key IS NOT NULL
    AND l.material NOT IN ('foil','mark')
  GROUP BY l.zone_key
  HAVING count(*) > 1;
$function$
