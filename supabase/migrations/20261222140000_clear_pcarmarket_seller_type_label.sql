-- data-backfill 2026-12-22: 70 PCarMarket lots carry the page label "Type" as their seller.
-- Cause: scripts/pcarmarket-proper-extract.js matched /(?:Seller|Listed by)[:\s]+([^\n]+)/i, which reads the
-- "Seller Type" label row and keeps the word after "Seller". All 70 rows were written in one run
-- (2026-01-25 18:04-19:04 UTC) and none is linked to an external identity. PCarMarket pages show no seller handle,
-- so the true value is unknown: clear it and keep the old text in raw_data. The script no longer reads a seller.
-- Revert: UPDATE auction_events SET seller_name = raw_data->'seller_name_cleared'->>'was'
--          WHERE raw_data ? 'seller_name_cleared' AND raw_data->'seller_name_cleared'->>'rule' = '20261222140000';
SET lock_timeout = '3s';
SET statement_timeout = '110s';

DO $clear$
DECLARE v_selected int; v_changed int;
BEGIN
  SELECT count(*) INTO v_selected FROM public.auction_events
   WHERE source = 'pcarmarket' AND seller_name = 'Type' AND seller_external_identity_id IS NULL
     AND created_at >= timestamptz '2026-01-25 18:00:00+00' AND created_at < timestamptz '2026-01-25 19:10:00+00';
  IF v_selected = 0 THEN RETURN; END IF;  -- already applied
  IF v_selected > 70 THEN RAISE EXCEPTION 'expected at most 70 PCarMarket "Type" sellers, found %', v_selected; END IF;
  UPDATE public.auction_events
     SET seller_name = NULL,
         raw_data = coalesce(raw_data, '{}'::jsonb) || jsonb_build_object('seller_name_cleared', jsonb_build_object(
           'was', seller_name, 'rule', '20261222140000', 'at', now(),
           'why', 'page label "Seller Type" read as the seller by pcarmarket-proper-extract'))
   WHERE source = 'pcarmarket' AND seller_name = 'Type' AND seller_external_identity_id IS NULL
     AND created_at >= timestamptz '2026-01-25 18:00:00+00' AND created_at < timestamptz '2026-01-25 19:10:00+00';
  GET DIAGNOSTICS v_changed = ROW_COUNT;
  IF v_changed <> v_selected THEN RAISE EXCEPTION 'rows changed during the update (% of %)', v_changed, v_selected; END IF;
END
$clear$;
