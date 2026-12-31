-- Append the existing count of high bids missing from each converted reading.
-- Keep the first six positional values, earlier readings, lot counts and sampling rules unchanged.
-- No table, writer, access, schedule, or historical data changes.
-- Reverse with supabase/rollbacks/20261228184611_market_share_coverage_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.live_board_share(integer)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint='f40573e09f4783e894172f03e855ea87' THEN RETURN; END IF;
  IF fingerprint IS DISTINCT FROM '778a23108521656907198c975a4d5104' THEN
    RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint;
  END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$s.lots_with_bid, s.bid_usd_converted$a$, $b$s.lots_with_bid, s.bid_usd_converted, s.lots_unconverted$b$),
    ($a$'lots_with_bid', 'bid_usd_converted')$a$, $b$'lots_with_bid', 'bid_usd_converted', 'lots_unconverted')$b$),
    ($a$lots_with_bid, bid_usd_converted) ORDER BY taken_at$a$, $b$lots_with_bid, bid_usd_converted, lots_unconverted) ORDER BY taken_at$b$),
    ($a$'bid_usd_converted', bid_usd_converted)) FROM wk$a$, $b$'bid_usd_converted', bid_usd_converted, 'lots_unconverted', lots_unconverted)) FROM wk$b$)
  ) AS edits(was, replacement) LOOP
    body := replace(body, edit.was, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM 'f40573e09f4783e894172f03e855ea87' THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;
