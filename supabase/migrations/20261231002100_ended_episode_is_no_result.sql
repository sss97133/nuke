-- create_missing_bat_auction_events: an episode that only says it ended is "no result".
--
-- Why: the 2026-10-06 run read 'ended' with a bid as "did not sell" and wrote 'bid_to'. The episodes came from
--   extract-auction-comments (2026-01/02), which wrote 'ended' whether or not the lot sold. 11,746 of the 14,608 lots written
--   that way sold on the day (Bring a Trailer's catalog and lot pages, 2026-12-30): 20 of 20 re-read pages say sold, and 400 of
--   400 sampled evidence rows name a buyer.
-- What, in all three sources of the function:
--   'ended' alone is skipped and counted as no_result, whatever bid it carries (outcome is NOT NULL, so no row is written);
--   an episode that says 'reserve_not_met' is written as that, with its high bid (it was skipped before);
--   a closed-lot feed row that is 'ended' and whose own text says "Bid to" keeps 'bid_to': there the source states the result.
-- 'sold' is unchanged. No cron calls this function. No row is changed here; the written rows get their own cited repair.
-- The live body (read 2026-12-30 17:49Z) is edited in place: each term must be there the stated number of times, or this stops.
-- Contract: supabase/sql/test_ended_episode_is_no_result.sql   Undo: supabase/rollbacks/20261231002100_ended_episode_is_no_result_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
DO $mig$
DECLARE
  v_fn constant regprocedure := 'public.create_missing_bat_auction_events(integer,bigint,text,integer,boolean)'::regprocedure;
  v_def text := pg_get_functiondef(v_fn);
  v_note text := obj_description(v_fn);
  r record;
BEGIN
  IF strpos(v_def, $x$s.status = 'ended' THEN 'no_result'$x$) > 0 THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, 1, $t$               WHEN c.status = 'ended' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'ended' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS DISTINCT FROM 'sold' AND c.status IS DISTINCT FROM 'ended' THEN 'no_result'
               WHEN (coalesce(c.feed_end_at,$t$,
      $t$               WHEN c.status = 'ended' AND coalesce(c.feed_sold_text, '') !~* '^\s*bid to' THEN 'no_result'
               WHEN c.status IN ('ended', 'reserve_not_met') AND c.high IS NULL THEN 'no_result'
               WHEN c.status IN ('ended', 'reserve_not_met') AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS NULL OR c.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
               WHEN (coalesce(c.feed_end_at,$t$),
    (2, 1, $t$               WHEN c.status = 'ended' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'ended' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS DISTINCT FROM 'sold' AND c.status IS DISTINCT FROM 'ended' THEN 'no_result'
$t$,
      $t$               WHEN c.status = 'ended' THEN 'no_result'
               WHEN c.status = 'reserve_not_met' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'reserve_not_met' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS NULL OR c.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
$t$),
    (3, 1, $t$               WHEN s.status = 'ended' AND s.high IS NULL THEN 'no_result'
               WHEN s.status = 'ended' AND s.high < 500 THEN 'implausible_price'
               WHEN s.status IS DISTINCT FROM 'sold' AND s.status IS DISTINCT FROM 'ended' THEN 'no_result'
$t$,
      $t$               WHEN s.status = 'ended' THEN 'no_result'
               WHEN s.status = 'reserve_not_met' AND s.high IS NULL THEN 'no_result'
               WHEN s.status = 'reserve_not_met' AND s.high < 500 THEN 'implausible_price'
               WHEN s.status IS NULL OR s.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
$t$),
    (4, 1, $t$WHEN s.status = 'ended' AND s.bl_sale IS NOT NULL THEN$t$,
      $t$WHEN s.status = 'reserve_not_met' AND s.bl_sale IS NOT NULL THEN$t$),
    (5, 1, $t$WHEN s.status = 'ended' AND s.bl_final IS NOT NULL$t$,
      $t$WHEN s.status = 'reserve_not_met' AND s.bl_final IS NOT NULL$t$),
    (6, 3, $t$CASE WHEN r.status = 'sold' THEN 'sold' ELSE 'bid_to' END$t$,
      $t$CASE WHEN r.status IN ('sold', 'reserve_not_met') THEN r.status ELSE 'bid_to' END$t$)
  ) AS x(ord, times, was, is_now) ORDER BY ord
  LOOP
    IF length(v_def) - length(replace(v_def, r.was, '')) <> r.times * length(r.was) THEN
      RAISE EXCEPTION 'create_missing_bat_auction_events is not the body this file was built on (term %)', r.ord;
    END IF;
    v_def := replace(v_def, r.was, r.is_now);
  END LOOP;
  EXECUTE v_def;
  EXECUTE format('COMMENT ON FUNCTION %s IS %L', v_fn, replace(v_note,
    'or bid_to (ended with a high bid, no sale price)',
    'or reserve_not_met (the episode says so), or bid_to (a closed-lot feed row whose own text says "Bid to"); an episode that only says ended is skipped as no_result'));
END $mig$;
RESET statement_timeout;
RESET lock_timeout;
