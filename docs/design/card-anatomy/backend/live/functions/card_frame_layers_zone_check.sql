-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_frame_layers_zone_check()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.zone_key IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.card_frame_zones z
    WHERE z.zone_key = NEW.zone_key AND z.frame_key IN (NEW.frame_key, '*') AND z.retired_at IS NULL) THEN
    RAISE EXCEPTION 'card_frame_layers %.%: zone % is not a zone of that frame (card_frame_zones)',
      NEW.frame_key, NEW.layer_key, NEW.zone_key;
  END IF;
  IF NEW.frame_key <> '*' AND NOT EXISTS (SELECT 1 FROM public.card_frames f WHERE f.key = NEW.frame_key) THEN
    RAISE EXCEPTION 'card_frame_layers: frame % is not in card_frames', NEW.frame_key;
  END IF;
  RETURN NEW;
END $function$
