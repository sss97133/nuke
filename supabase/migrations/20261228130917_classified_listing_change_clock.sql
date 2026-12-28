-- classified_asks_live_refold_stage reads listing changes by (updated_at, id).
-- The Craigslist search-card writer and Marketplace lander can change an offer
-- without moving that cursor key. Signal material changes on the row they write.
-- A check alone must not put every sighting back through the fold.
-- Schema only. No replay, schedule, grant or source-clock change.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '4s';
DO $guard$
DECLARE
  expected constant text := 'be0d684bc1c8b529998b3aa60d68028e';
  existing text;
  enabled "char";
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_language l ON l.oid = p.prolang
    WHERE p.oid = 'public.update_updated_at_column()'::regprocedure
      AND l.lanname = 'plpgsql' AND p.prorettype = 'trigger'::regtype
      AND NOT p.prosecdef AND p.proconfig IS NULL
      AND md5(p.prosrc) = 'ef6b2d76360a727c9d6479352655b7ba'
  ) THEN RAISE EXCEPTION 'Recheck the shared update clock'; END IF;

  SELECT md5(pg_get_triggerdef(oid)), tgenabled INTO existing, enabled FROM pg_trigger
    WHERE tgrelid = 'public.vehicle_events'::regclass
      AND tgname = 'trg_vehicle_events_classified_change_clock';
  IF FOUND THEN
    IF existing <> expected OR enabled <> 'O' THEN
      RAISE EXCEPTION 'Recheck the existing classified change clock';
    END IF;
    RETURN;
  END IF;

  CREATE TRIGGER trg_vehicle_events_classified_change_clock
    BEFORE UPDATE OF current_price, ended_at, event_status ON public.vehicle_events
    FOR EACH ROW WHEN (
      OLD.event_type = 'listing' AND NEW.event_type = 'listing'
      AND OLD.source_platform IN ('craigslist', 'facebook_marketplace')
      AND NEW.source_platform = OLD.source_platform
      AND OLD.ended_at IS NULL AND OLD.event_status NOT IN ('ended', 'sold', 'removed')
      AND (NEW.current_price IS DISTINCT FROM OLD.current_price
           OR NEW.ended_at IS NOT NULL OR NEW.event_status IN ('ended', 'sold', 'removed'))
      AND NEW.updated_at IS NOT DISTINCT FROM OLD.updated_at
      AND (OLD.updated_at IS NULL OR OLD.updated_at < now())
      AND NEW.id = OLD.id AND NEW.vehicle_id = OLD.vehicle_id
      AND NEW.source_listing_id = OLD.source_listing_id AND NEW.source_url = OLD.source_url
      AND (
        (NEW.source_platform = 'craigslist' AND NEW.source_listing_id LIKE 'card:%'
         AND NEW.current_price IS DISTINCT FROM OLD.current_price
         AND NEW.metadata->>'last_checked_via' = 'craigslist_search_card'
         AND nullif(NEW.metadata->>'card_snapshot_id', '') IS NOT NULL)
        OR
        (NEW.source_platform = 'facebook_marketplace'
         AND NEW.metadata->>'source' = 'marketplace_listings'
         AND nullif(NEW.metadata->>'marketplace_listing_id', '') IS NOT NULL)
      )
    )
    EXECUTE FUNCTION public.update_updated_at_column();

  IF NOT EXISTS (
    SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicle_events'::regclass
      AND tgname = 'trg_vehicle_events_classified_change_clock' AND tgenabled = 'O'
      AND md5(pg_get_triggerdef(oid)) = expected
  ) THEN RAISE EXCEPTION 'Unexpected classified change clock definition'; END IF;
END;
$guard$;
COMMIT;
