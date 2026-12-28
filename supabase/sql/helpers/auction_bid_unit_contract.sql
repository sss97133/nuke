-- Included by test_replay_reader_gaps on the exact opening-plans reader.
\ir ../../migrations/20261228161618_auction_bid_unit.sql
SELECT pg_temp.ok('the currency edit changes only the reader body', pg_temp.at('vehicle_profile_read', '1d141745')
  AND state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';
SELECT pg_temp.state() AS unit_applied \gset
\ir ../../migrations/20261228161618_auction_bid_unit.sql
SELECT pg_temp.ok('a second application changes nothing', :'unit_applied' = pg_temp.state());

-- Run the installed currency CTE against synthetic projections. Replace only
-- its relation and parameter. No application tables or sample data required.
DO $check$
DECLARE
  src text := (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
  fragment text;
  statement text;
  example record;
  result text;
BEGIN
  fragment := split_part(split_part(src, 'price_unit AS MATERIALIZED (', 2), E'\n),\nprice_claim AS (', 1);
  PERFORM pg_temp.ok('the installed reader uses its bound unit and missing-unit label',
    position('FROM public.vehicles q' IN fragment)>0
    AND position($t$'unit', coalesce(p.price_unit, '')$t$ IN src)>0
    AND position($t$CASE WHEN p.price_unit IS NULL THEN ' · currency unrecorded'$t$ IN src)>0);
  statement := $sql$
    WITH price AS (
      SELECT CASE $1 WHEN 'sale' THEN 'sold' WHEN 'ask' THEN 'ask' ELSE 'bid' END AS price_kind,
             $1 <> 'ended' AS price_live, $1 = 'ask' AS classified, 1450::numeric AS price_amount,
             CASE $1 WHEN 'wrong platform' THEN 'elsewhere' WHEN 'alias' THEN 'abc' ELSE 'auction-board' END AS platform,
             CASE WHEN $1 = 'missing URL' THEN NULL ELSE 'https://auction.test/lot/4' END AS source_url
    ), input_car AS (
      SELECT CASE WHEN $1='other vehicle' THEN 2 ELSE 1 END AS id,
             CASE WHEN $1='deleted' THEN now() END AS deleted_at,
             CASE WHEN $1='inactive' THEN 'ended' ELSE 'auction_live' END AS sale_status,
             CASE WHEN $1='other amount' THEN 1200 ELSE 1450 END AS high_bid,
             now() + CASE WHEN $1='expired' THEN '-1 day'::interval ELSE '1 day'::interval END AS auction_end_date,
             CASE WHEN $1='relist' THEN 'https://auction.test/lot/8' ELSE 'https://auction.test/lot/4' END AS listing_url,
             'abc' AS canonical_platform, 'auction-board' AS platform_source,
             jsonb_build_object('platform', CASE WHEN $1='stale source' THEN 'elsewhere' ELSE 'auction-board' END,
                                'currency', $2::text) AS origin_metadata
    ), bound AS (
  $sql$ || replace(replace(fragment, 'public.vehicles q', 'input_car q'), 'p_vehicle_id','1') ||
    ') SELECT price_unit FROM bound';
  FOR example IN SELECT * FROM (VALUES
    ('sterling', 'gbp', 'GBP'), ('alias', 'eur','EUR'), ('franc','CHF','CHF'), ('usd','usd','USD'),
    ('australia',' aud ','AUD'), ('nz','NZD','NZD'), ('relist','GBP',NULL), ('other amount','GBP',NULL),
    ('inactive','GBP',NULL), ('expired','GBP',NULL), ('missing URL','GBP',NULL), ('other vehicle','GBP',NULL),
    ('deleted','GBP',NULL), ('stale source','GBP',NULL), ('wrong platform','GBP',NULL),
    ('missing',NULL,NULL), ('malformed','NZ$',NULL), ('ask','GBP',NULL),
    ('sale','EUR','USD'), ('ended','GBP','USD')
  ) AS samples(label, raw, expected) LOOP
    EXECUTE statement INTO STRICT result USING example.label, example.raw;
    PERFORM pg_temp.ok('live bid unit / '||example.label, result IS NOT DISTINCT FROM example.expected);
  END LOOP;
END
$check$;

\ir profile_active_relist_contract.sql
\ir ../../rollbacks/20261228161618_auction_bid_unit_down.sql
SELECT pg_temp.ok('bid unit rollback restores the original body and attributes', pg_temp.at('vehicle_profile_read', '80354a11')
  AND state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';
