-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_face_fold_forget()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  DELETE FROM public.vehicle_card_face_fold WHERE vehicle_id = OLD.id;
  UPDATE public.card_cabinet_board b SET live_ids = array_remove(b.live_ids, OLD.id)
   WHERE b.cabinet IN (SELECT c.cabinet FROM public.card_cabinet_board c WHERE OLD.id = ANY (c.live_ids) FOR UPDATE SKIP LOCKED);
  RETURN NULL;
END;
$function$
