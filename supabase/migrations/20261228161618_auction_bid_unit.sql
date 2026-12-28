-- The live board records the native currency in vehicles.origin_metadata.
-- A profile used to print USD for all auction bids, including sterling and
-- euro amounts. Require the exact vehicle, active lot, source and bid amount.
-- With no match, expose the existing unknown-currency state. No conversion.
-- No stored vehicle, observation, transaction, or historical sale changes.
-- Reverse with supabase/rollbacks/20261228161618_auction_bid_unit_down.sql.
-- Only the stored reader changes. Keep its identity, policy, other claims and privileges.
BEGIN;
SET LOCAL lock_timeout = '2s';
DO $profile$
DECLARE
  fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = fn);
  body text := pg_get_functiondef(fn);
  edit record;
BEGIN
  IF fingerprint = '1d141745de510444a2af12ea0f4b6cbe' THEN RETURN; END IF;
  IF fingerprint <> '80354a11a669cc884282d948d9b0d830' THEN
    RAISE EXCEPTION 'vehicle_profile_read is not the body this file edits (md5 %)', fingerprint;
  END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($t$price_claim AS (
  SELECT jsonb_build_object($t$,
     $t$price_unit AS MATERIALIZED (
  -- A live bid has the currency of this listing and this amount. Keep the
  -- profile's existing price choice, aliases, trust, and source clock.
  SELECT p.*,
    CASE WHEN p.price_kind = 'bid' AND p.price_live IS TRUE THEN (
      SELECT upper(btrim(q.origin_metadata->>'currency'))
      FROM public.vehicles q
      WHERE q.id = p_vehicle_id AND q.deleted_at IS NULL
        AND q.sale_status = 'auction_live' AND q.high_bid = p.price_amount
        AND q.auction_end_date::timestamptz > now()
        AND q.listing_url = p.source_url AND p.source_url ~ '^https?://[^/]+/.+'
        AND p.platform IN (q.canonical_platform, q.platform_source)
        AND (q.origin_metadata->>'platform' IS NULL
          OR q.origin_metadata->>'platform' IN (q.canonical_platform, q.platform_source))
        AND btrim(q.origin_metadata->>'currency') ~ '^[A-Za-z]{3}$'
    ) WHEN p.classified THEN NULL ELSE 'USD' END AS price_unit
  FROM price p
),
price_claim AS (
  SELECT jsonb_build_object($t$),
    ($t$'unit', CASE WHEN p.classified THEN '' ELSE 'USD' END,$t$,
     $t$'unit', coalesce(p.price_unit, ''),$t$),
    ($t$|| CASE WHEN p.classified THEN ' · currency unrecorded' ELSE '' END AS label
  FROM price p
  LEFT JOIN LATERAL$t$,
     $t$|| CASE WHEN p.price_unit IS NULL THEN ' · currency unrecorded' ELSE '' END AS label
  FROM price_unit p
  LEFT JOIN LATERAL$t$)
  ) AS edits(previous_fragment, next_fragment) LOOP
    IF cardinality(string_to_array(body, edit.previous_fragment)) <> 2 THEN
      RAISE EXCEPTION 'vehicle_profile_read requires exactly one match per edit';
    END IF;
    body := replace(body, edit.previous_fragment, edit.next_fragment);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = fn) <> '1d141745de510444a2af12ea0f4b6cbe' THEN
    RAISE EXCEPTION 'Unexpected profile after live bid currency edit';
  END IF;
END
$profile$;
COMMIT;
