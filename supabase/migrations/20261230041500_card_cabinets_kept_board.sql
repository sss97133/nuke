-- The Nuke app's cases menu (card_cabinets) answers from a kept board.
--
-- Missing link: the read counts every live lot and ask into its case each time it is called. Signed out on 2026-12-30 it
-- took 11.78 s cold, then 1.65 s and 1.22 s. The app gives it 2 s and then shows "Cases unavailable", so the first person
-- after a quiet spell never saw the menu. The answer is six rows and changes slowly.
--
-- card_cabinets_count: the same query under a new name, no longer called by phones.
-- card_cabinet_board:  its six rows, rewritten in one statement by cron card-cabinet-board every five minutes.
-- card_cabinets:       same name, arguments and columns. The ordinary call (720 hours, no lots given) reads the board and
--                      drops a lot whose car is no longer public, checked at read time (47 ms for 3,558 lots, 2026-12-30). A board older than 30 minutes, any
--                      other window, or a caller's own lots are counted as before.
SET lock_timeout = '5s';
SET statement_timeout = '60s';
BEGIN;

ALTER FUNCTION public.card_cabinets(integer, uuid[]) RENAME TO card_cabinets_count;
COMMENT ON FUNCTION public.card_cabinets_count(integer, uuid[]) IS
  'Counts live lots and asks into their cases (card_dress_tiers.cabinet; 0 = not shelved yet). About 1.3 s warm, 12 s cold: card_cabinet_board_keep runs it, phones read card_cabinets.';
REVOKE ALL ON FUNCTION public.card_cabinets_count(integer, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_cabinets_count(integer, uuid[]) TO service_role;

CREATE TABLE public.card_cabinet_board (
  cabinet       smallint PRIMARY KEY,
  cabinet_label text NOT NULL,
  tier_key      text,
  asks          integer NOT NULL CHECK (asks >= 0),
  live_ids      uuid[] NOT NULL,
  as_of         timestamptz NOT NULL
);
COMMENT ON TABLE public.card_cabinet_board IS
  'Last count of each case for the 720 hour board: one row per case, rewritten by card_cabinet_board_keep. Read through card_cabinets, which checks each lot''s car is still public.';
ALTER TABLE public.card_cabinet_board ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.card_cabinet_board FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.card_cabinet_board TO service_role;

CREATE FUNCTION public.card_cabinet_board_keep() RETURNS integer
LANGUAGE sql SET search_path TO 'pg_catalog', 'public'
AS $$
  WITH counted AS MATERIALIZED (SELECT * FROM public.card_cabinets_count(720, NULL)),
  gone AS (DELETE FROM public.card_cabinet_board b WHERE NOT EXISTS (SELECT 1 FROM counted c WHERE c.cabinet = b.cabinet)),
  kept AS (
    INSERT INTO public.card_cabinet_board (cabinet, cabinet_label, tier_key, asks, live_ids, as_of)
    SELECT c.cabinet, c.cabinet_label, c.tier_key, c.asks, c.live_ids, now() FROM counted c
    ON CONFLICT (cabinet) DO UPDATE SET cabinet_label = EXCLUDED.cabinet_label, tier_key = EXCLUDED.tier_key,
      asks = EXCLUDED.asks, live_ids = EXCLUDED.live_ids, as_of = EXCLUDED.as_of
    RETURNING 1)
  SELECT count(*)::integer FROM kept
$$;
COMMENT ON FUNCTION public.card_cabinet_board_keep() IS 'Rewrites card_cabinet_board from card_cabinets_count(720). Cron card-cabinet-board.';
REVOKE ALL ON FUNCTION public.card_cabinet_board_keep() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_cabinet_board_keep() TO service_role;

CREATE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '15s'
AS $function$
BEGIN
  IF p_live_ids IS NULL AND coalesce(p_hours, 720) = 720 THEN
    RETURN QUERY
      SELECT b.cabinet, b.cabinet_label, b.tier_key, cardinality(o.ids), b.asks, o.ids
        FROM public.card_cabinet_board b
       CROSS JOIN LATERAL (
         SELECT coalesce(array_agg(v.id), '{}') AS ids FROM public.vehicles v
          WHERE v.id = ANY (b.live_ids) AND v.is_public = true AND v.deleted_at IS NULL) o
       WHERE b.as_of > now() - interval '30 minutes'
       ORDER BY CASE WHEN b.cabinet = 0 THEN 9 ELSE b.cabinet END;
    IF FOUND THEN RETURN; END IF;
  END IF;
  RETURN QUERY SELECT * FROM public.card_cabinets_count(p_hours, p_live_ids);
END
$function$;
COMMENT ON FUNCTION public.card_cabinets(integer, uuid[]) IS
  'The feed''s cases (card_dress_tiers.cabinet; 0 = not shelved yet): per case the live lots with their vehicle ids and the asks on the board. The ordinary call reads card_cabinet_board (at most 30 minutes old, public cars checked now); any other call counts through card_cabinets_count.';
REVOKE ALL ON FUNCTION public.card_cabinets(integer, uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_cabinets(integer, uuid[]) TO anon, authenticated, service_role;

SELECT public.card_cabinet_board_keep();

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'card-cabinet-board';
  PERFORM cron.schedule('card-cabinet-board', '2-59/5 * * * *', $cmd$SET statement_timeout = '60s'; SELECT public.card_cabinet_board_keep()$cmd$);
END
$job$;
SELECT public.job_registry_register('card-cabinet-board', 'ios',
  'Counts live lots and asks into the six cases the Nuke app opens on, so card_cabinets answers from a table.',
  45000, 12, 0.2, interval '1 day', 0.02,
  'Twelve runs an hour of one count, 1.29 s warm by EXPLAIN ANALYZE on production, 2026-12-30, and six rows written. Cold it can pass the role''s 10 s, so the job sets 60 s. A run that fails leaves the last board, and after 30 minutes the reader counts for itself.',
  'migration 20261230041500_card_cabinets_kept_board', false, 3,
  'supabase/migrations/20261230041500_card_cabinets_kept_board.sql');

COMMIT;
