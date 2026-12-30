-- The Nuke app's cases menu (card_cabinets) reads its six kept rows and looks up no car.
--
-- Missing link: every read checked the ~3,500 cars on the board one by one for is_public. Signed out on 2026-12-30, 14 minutes
-- after the last read, that took 2.29 s; asked again at once, 0.72 s. The app gives it 2 s and then shows "Cases unavailable".
--
-- card_face_fold_forget:   already takes a car out of the card fold when it stops being public or is deleted; now out of this
--                          board too. A row another writer holds is left for the next count, so hiding a car never waits here.
-- card_cabinet_board_keep: after writing, takes out the cars hidden while it was counting, as card_face_fold_run does.
-- card_cabinets:           same name, arguments and columns. The ordinary call is a read of card_cabinet_board.
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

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
$function$;
COMMENT ON FUNCTION public.card_face_fold_forget() IS
  'Trigger on vehicles: a car that stops being public, or is deleted, leaves vehicle_card_face_fold and card_cabinet_board at once.';

CREATE OR REPLACE FUNCTION public.card_cabinet_board_keep() RETURNS integer
LANGUAGE sql SET search_path TO 'pg_catalog', 'public'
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
$function$;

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
$function$;
COMMENT ON FUNCTION public.card_cabinets(integer, uuid[]) IS
  'The feed''s cases (card_dress_tiers.cabinet; 0 = not shelved yet): per case the live lots with their vehicle ids and the asks on the board. The ordinary call reads card_cabinet_board (at most 50 minutes old; a car that stops being public leaves it by trigger). Another window, a caller''s own live lots or an older board are counted by card_cabinets_count.';
COMMENT ON TABLE public.card_cabinet_board IS
  'Last count of each case for the 720 hour board: one row per case, rewritten by card_cabinet_board_keep. card_face_fold_forget takes a car out when it stops being public. Read through card_cabinets.';

COMMIT;
