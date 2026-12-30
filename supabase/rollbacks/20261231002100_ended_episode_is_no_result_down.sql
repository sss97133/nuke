-- Undo of supabase/migrations/20261231002100_ended_episode_is_no_result.sql: the same terms, put back.
SET lock_timeout = '5s';
DO $mig$
DECLARE
  v_fn constant regprocedure := 'public.create_missing_bat_auction_events(integer,bigint,text,integer,boolean)'::regprocedure;
  v_def text := pg_get_functiondef(v_fn);
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 3, $t$CASE WHEN r.status IN ('sold', 'reserve_not_met') THEN r.status ELSE 'bid_to' END$t$,
      $t$CASE WHEN r.status = 'sold' THEN 'sold' ELSE 'bid_to' END$t$),
    (2, 1, $t$WHEN s.status = 'reserve_not_met' AND s.bl_final IS NOT NULL$t$,
      $t$WHEN s.status = 'ended' AND s.bl_final IS NOT NULL$t$),
    (3, 1, $t$WHEN s.status = 'reserve_not_met' AND s.bl_sale IS NOT NULL THEN$t$,
      $t$WHEN s.status = 'ended' AND s.bl_sale IS NOT NULL THEN$t$),
    (4, 1, $t$               WHEN s.status = 'ended' THEN 'no_result'
               WHEN s.status = 'reserve_not_met' AND s.high IS NULL THEN 'no_result'
               WHEN s.status = 'reserve_not_met' AND s.high < 500 THEN 'implausible_price'
               WHEN s.status IS NULL OR s.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
$t$,
      $t$               WHEN s.status = 'ended' AND s.high IS NULL THEN 'no_result'
               WHEN s.status = 'ended' AND s.high < 500 THEN 'implausible_price'
               WHEN s.status IS DISTINCT FROM 'sold' AND s.status IS DISTINCT FROM 'ended' THEN 'no_result'
$t$),
    (5, 1, $t$               WHEN c.status = 'ended' AND coalesce(c.feed_sold_text, '') !~* '^\s*bid to' THEN 'no_result'
               WHEN c.status IN ('ended', 'reserve_not_met') AND c.high IS NULL THEN 'no_result'
               WHEN c.status IN ('ended', 'reserve_not_met') AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS NULL OR c.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
               WHEN (coalesce(c.feed_end_at,$t$,
      $t$               WHEN c.status = 'ended' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'ended' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS DISTINCT FROM 'sold' AND c.status IS DISTINCT FROM 'ended' THEN 'no_result'
               WHEN (coalesce(c.feed_end_at,$t$),
    (6, 1, $t$               WHEN c.status = 'ended' THEN 'no_result'
               WHEN c.status = 'reserve_not_met' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'reserve_not_met' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS NULL OR c.status NOT IN ('sold', 'ended', 'reserve_not_met') THEN 'no_result'
$t$,
      $t$               WHEN c.status = 'ended' AND c.high IS NULL THEN 'no_result'
               WHEN c.status = 'ended' AND c.high < 500 THEN 'implausible_price'
               WHEN c.status IS DISTINCT FROM 'sold' AND c.status IS DISTINCT FROM 'ended' THEN 'no_result'
$t$)
  ) AS x(ord, times, was, is_now) ORDER BY ord
  LOOP
    IF length(v_def) - length(replace(v_def, r.was, '')) <> r.times * length(r.was) THEN
      RAISE EXCEPTION 'create_missing_bat_auction_events is not the body this undo was built on (term %)', r.ord;
    END IF;
    v_def := replace(v_def, r.was, r.is_now);
  END LOOP;
  EXECUTE v_def;
  EXECUTE format('COMMENT ON FUNCTION %s IS %L', v_fn, replace(obj_description(v_fn),
    'or reserve_not_met (the episode says so), or bid_to (a closed-lot feed row whose own text says "Bid to"); an episode that only says ended is skipped as no_result',
    'or bid_to (ended with a high bid, no sale price)'));
END $mig$;
RESET lock_timeout;
