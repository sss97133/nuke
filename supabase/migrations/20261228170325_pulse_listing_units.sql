-- The open board lost the unit on the way from the inventory listing to the bid.
-- Bind it to the exact lot URL, including on an identity correction. Keep all existing positional slots.
-- The normal scheduled refresh populates the optional map. No snapshot, grant or job is edited here.
-- Reverse with supabase/rollbacks/20261228170325_pulse_listing_units_down.sql.
-- Fingerprints cover the deployed plpgsql reader and its original SQL form in the disposable contracts.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_pulse_live_build()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '08e19437ef1d401aa962305c7ebc4731' THEN '8745ac2f09edd07b061799ec044bbf0d'
    WHEN 'd12dd460a66d6dc625e860b9cb81300f' THEN 'd3286ea3ccff7fb4e74d6eddc975dc51'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('8745ac2f09edd07b061799ec044bbf0d', 'd3286ea3ccff7fb4e74d6eddc975dc51') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$v.listing_url,
           v.title,$a$,
     $b$v.listing_url,
           upper(btrim(v.origin_metadata->>'currency')) AS bid_unit,
           v.title,$b$),
    ($a$    'synced_at', (SELECT max(updated_at) FROM live),$a$,
     $b$    -- The source URL survives a change of vehicle identity. Do not mix
    -- units between two appearances of one car or choose a conflicting code.
    'bid_units', COALESCE((
      SELECT jsonb_object_agg(lot_url, unit) FROM (
        SELECT rtrim(listing_url,'/') lot_url, min(bid_unit) AS unit
        FROM live WHERE listing_url IS NOT NULL GROUP BY 1
        HAVING count(bid_unit)=count(*) AND min(bid_unit)=max(bid_unit)
           AND min(bid_unit) ~ '^[A-Z]{3}$'
      ) u), '{}'::jsonb),
    'synced_at', (SELECT max(updated_at) FROM live),$b$)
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

DO $patch$
DECLARE
  target constant regprocedure := 'public.market_pulse_live()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '13021cd820f76dd79970158a61a32e89' THEN '801143b6cfd0379226f0650119ace6f3'
    WHEN 'c8443e835d3b8bbdf649ea7255481b83' THEN '5ee3bea436d8fa3453e9d8d85b08fefb'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('801143b6cfd0379226f0650119ace6f3', '5ee3bea436d8fa3453e9d8d85b08fefb') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$o.id observation_id,o.observed_at source_observed_at,o.ingested_at,$a$,
     $b$o.id observation_id,o.observed_at source_observed_at,o.ingested_at,
   public.external_auction_bid_currency(NULL,o.structured_data#>>'{public_live_frame,data,comment,content}') AS receipt_unit,$b$),
    ($a$UNION ALL SELECT a FROM native_rows$a$,
     $b$UNION ALL SELECT a FROM native_rows
), listing_units AS MATERIALIZED (
  -- An older snapshot can be served until the first regular refresh. Keep
  -- its cars and clocks. Look up only exact inventory IDs and public URLs.
  SELECT coalesce(b.p->'bid_units', (
    SELECT jsonb_object_agg(lot_url,unit) FROM (
      SELECT i.lot_url, min(upper(btrim(v.origin_metadata->>'currency'))) AS unit
      FROM stable_inventory i
      JOIN public.vehicles v ON v.id=i.locator_id AND rtrim(v.listing_url,'/')=i.lot_url
      GROUP BY i.lot_url HAVING count(*)=1
    ) u
  )) AS units FROM base b
), active_units AS MATERIALIZED (
  -- Keep only listings which survived all the normal reader checks.
  -- A newer native bid can arrive between two catalog reads.
  SELECT urls.lot_url, CASE WHEN min(k.unit)=max(k.unit) AND min(k.unit) ~ '^[A-Z]{3}$'
                             THEN min(k.unit) END AS unit
  FROM (SELECT DISTINCT rtrim(a->>10,'/') AS lot_url FROM rows WHERE a->>10 IS NOT NULL) urls
  CROSS JOIN listing_units b LEFT JOIN native n ON rtrim(n.listing_url,'/')=urls.lot_url
  CROSS JOIN LATERAL (VALUES (b.units->>urls.lot_url), (n.receipt_unit)) k(unit)
  GROUP BY urls.lot_url$b$),
    ($a$||jsonb_build_object('native_state',$a$,
     $b$||jsonb_build_object('bid_units',coalesce((SELECT jsonb_object_agg(lot_url,unit) FROM active_units),'{}'::jsonb))
  ||jsonb_build_object('native_state',$b$),
    ($a$'currency','USD','source_listing_claims',$a$,
     $b$'currency',(SELECT u.unit FROM active_units u WHERE u.lot_url=rtrim(n.listing_url,'/')),'source_listing_claims',$b$)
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
