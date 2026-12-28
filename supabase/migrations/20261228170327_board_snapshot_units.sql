-- Future readings use the same published rate rule for every board listing.
-- Missing units and missing rates count as unconverted. Existing snapshots are untouched.
-- The quarter-hour key, write target, security policy and schedule stay unchanged.
-- Reverse with supabase/rollbacks/20261228170327_board_snapshot_units_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.record_live_board_snapshot()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '920ef17b554b596f4d751df3de128116' THEN '40b873e71a1b9718a4b8636991fc9e1b'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('40b873e71a1b9718a4b8636991fc9e1b') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$  WITH bat AS (
    SELECT 'bringatrailer'::text AS house, count(*)::int AS lots,
           count(*) FILTER (WHERE a->>4 IS NOT NULL)::int AS lots_with_bid,
           coalesce(sum((a->>4)::numeric), 0) AS bid_usd,
           coalesce(sum((a->>4)::numeric), 0) AS bid_usd_converted,
           0 AS lots_unconverted, '{}'::jsonb AS fx
    FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a
  ),
  h AS MATERIALIZED (
$a$,
     $b$  WITH board AS MATERIALIZED (
    SELECT public.market_pulse_live() AS p
  ), h AS MATERIALIZED (
    SELECT 'bringatrailer'::text AS house,
           coalesce(p->'bid_units'->>rtrim(a->>10,'/'), 'unknown') AS cur, (a->>4)::numeric AS bid
    FROM board CROSS JOIN LATERAL jsonb_array_elements(p->'auctions') a
    UNION ALL
$b$),
    ($a$FROM (SELECT DISTINCT cur FROM h WHERE cur <> 'USD') c$a$,
     $b$FROM (SELECT DISTINCT cur FROM h WHERE cur <> 'USD' AND cur ~ '^[A-Z]{3}$') c$b$),
    ($a$  others AS (
    SELECT o.*,$a$,
     $b$  rows AS (
    SELECT o.*,$b$),
    ($a$    LEFT JOIN fx ON fx.house = o.house
  ),
  rows AS (
    SELECT * FROM bat WHERE lots > 0
    UNION ALL SELECT * FROM others
  )
$a$,
     $b$    LEFT JOIN fx ON fx.house = o.house
  )
$b$)
  ) AS changes(previous, replacement) LOOP
    IF cardinality(string_to_array(body, edit.previous)) <> 2 THEN
      RAISE EXCEPTION 'Ambiguous or missing edit in %', target;
    END IF;
    body := replace(body, edit.previous, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) <> expected THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;
