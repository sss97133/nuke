-- Undo 20261231051500_listing_seller_held.sql: no lane, no rule, no reading of how long a seller held a car; the bucket function, the job's entry and the view as
-- they were. The columns stay (empty, and dropping them would lock 3.2 million rows' table for nothing it frees).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';
CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(p_limit int DEFAULT 800)
RETURNS text LANGUAGE plpgsql SET search_path = public SET statement_timeout = '170s' AS $fn$
DECLARE v_src text; v_n int;
BEGIN
  SELECT source INTO v_src FROM public.listing_obs_cursors WHERE NOT done
  -- Keep the v3 baseline first. Alternate the two remaining lanes on the existing
  -- five-minute schedule even if the previous transaction rolled back its cursor.
  ORDER BY CASE WHEN source = 'v3bt' THEN 0
                WHEN source = 'fb' AND mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 0 THEN 1
                WHEN source = 'sales' THEN 2 ELSE 3 END
  LIMIT 1;
  IF v_src IS NULL THEN RETURN 'all done'; END IF;
  IF v_src = 'fb' THEN v_n := public.listing_obs_backfill_fb(p_limit);
  ELSE v_n := public.listing_obs_backfill_lots(v_src, p_limit); END IF;
  RETURN v_src || ':' || v_n;
END $fn$;
DROP FUNCTION IF EXISTS public.listing_obs_read_held(integer);
DROP FUNCTION IF EXISTS public.listing_stated_start(text, date, integer);
CREATE OR REPLACE FUNCTION public.listing_bucket(p_type text, p_n numeric) RETURNS text LANGUAGE sql IMMUTABLE AS $fn$
  SELECT CASE p_type
    WHEN 'listing.desc_len' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'none' WHEN p_n < 300 THEN 'short' WHEN p_n < 1500 THEN 'medium' ELSE 'long' END
    WHEN 'photo.count' THEN CASE WHEN p_n IS NULL OR p_n < 1 THEN 'p0' WHEN p_n < 10 THEN 'p1_9' WHEN p_n < 40 THEN 'p10_39' WHEN p_n < 100 THEN 'p40_99' ELSE 'p100_plus' END
    WHEN 'market.days_on_market' THEN CASE WHEN p_n < 8 THEN 'd0_7' WHEN p_n < 31 THEN 'd8_30' WHEN p_n < 91 THEN 'd31_90' ELSE 'd90_plus' END
  END
$fn$;
DROP VIEW IF EXISTS public.v_vehicle_owner_periods;
CREATE OR REPLACE VIEW public.v_vehicle_owner_periods WITH (security_invoker = true) AS
SELECT vo.id, vo.vehicle_id, vo.role, vo.is_current, vo.basis, vo.ownership_type, vo.authority_score,
       vo.owner_profile_id, vo.owner_identity_id,
       coalesce(vo.owner_profile_id, ei.claimed_by_user_id) AS resolved_profile_id,
       ei.claim_confidence, ei.platform AS owner_platform, ei.handle AS owner_handle,
       vo.start_at, vo.end_at, vo.start_date, vo.end_date, vo.start_unknown, vo.end_unknown,
       vo.start_clock_source, vo.end_clock_source, vo.acquired_via_lot_id, vo.disposed_via_lot_id,
       vo.proof_event_id, vo.chain_flag, vo.chain_peer_lot_id, vo.verification_id, vo.fold_run_at
  FROM public.vehicle_ownerships vo
  LEFT JOIN public.external_identities ei ON ei.id = vo.owner_identity_id
 WHERE vo.superseded_at IS NULL;
COMMENT ON VIEW public.v_vehicle_owner_periods IS
  'Every current (not superseded) owner period of a vehicle, user-keyed and identity-keyed together, with the claimed user resolved (resolved_profile_id; claim_confidence says how sure) and the handle shown as the platform shows it. Order by start_at with start_unknown first, never by guessing a start. Read as the sold lots of one platform say, not as title. Granted to service_role only: fold rows are private by default (vehicle_ownerships_fold_rows_read_guard); publishing the stewardship chain is a product decision.';
REVOKE ALL ON public.v_vehicle_owner_periods FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_vehicle_owner_periods TO service_role;
DELETE FROM public.listing_observations WHERE type_key = 'seller.held';
DELETE FROM public.listing_observation_types WHERE type_key = 'seller.held';
DELETE FROM public.listing_obs_cursors WHERE source = 'held';
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') - 'listing-obs-backfill')
 WHERE config_key = 'auction_close_yield' AND (config_value -> 'jobs') ? 'listing-obs-backfill';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'listings-read-for-how-long-the-seller-held' AND closed_at IS NULL;
COMMIT;
