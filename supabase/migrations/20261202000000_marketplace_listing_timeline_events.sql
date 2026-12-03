-- Marketplace/classifieds listings are not auctions: stop the auction timeline
-- trigger from inventing "Auction Started / Auction Ended" events for them.
--
-- Root cause (traced 2026-12-02): track_auction_transitions, created by
-- 20251128000001_auction_timeline_events.sql, fires on EVERY external_listings
-- insert/update with no platform filter. The finds landing writes
-- external_listings rows for every Facebook Marketplace find, so every
-- Marketplace profile got auction_started (on insert as active) and
-- auction_ended (on the sold landing's active -> ended transition) timeline
-- rows. Anchor case: vehicle 2548fe31-a274-4c0e-aabf-ff25f2b83e47 (1979 K5
-- Blazer, sold $22,000 on Facebook Marketplace) rendered "2026-11-28: Auction
-- Started / 2026-12-02: Auction Ended" for a fixed-price listing.
--
-- Fix: platform-gate track_auction_phase_transitions(). Classifieds platforms
-- (facebook_marketplace, craigslist, blocket) emit no auction_* events; a
-- transition to 'sold' emits one 'sale' event instead ('sale' is an original
-- timeline_events event type and renders as "Sold"). Auction platforms keep
-- the deployed behavior exactly, including the reserve-expression repair from
-- 20261108181926_bound_stale_listing_cleanup.sql
-- ('reserve_met', (NEW.current_bid >= NEW.reserve_price)).
-- Already-written mislabeled rows for the classifieds platforms are relabeled
-- in place below; no rows are deleted.
--
-- Serves the brief: a Marketplace vehicle card must show its real lifecycle —
-- listed, then sold — the same honesty a BaT card shows for an auction.

CREATE OR REPLACE FUNCTION track_auction_phase_transitions()
RETURNS TRIGGER AS $$
DECLARE
  v_previous_status TEXT;
  v_reserve_met BOOLEAN;
BEGIN
  -- Classifieds platforms are not auctions: never write auction_* events.
  IF NEW.platform IN ('facebook_marketplace', 'craigslist', 'blocket') THEN
    IF NEW.listing_status = 'sold'
       AND (TG_OP = 'INSERT' OR OLD.listing_status IS DISTINCT FROM 'sold') THEN
      INSERT INTO timeline_events (
        vehicle_id,
        user_id,
        event_type,
        event_category,
        title,
        description,
        event_date,
        source,
        source_type,
        confidence_score,
        metadata,
        cost_amount,
        image_urls
      ) VALUES (
        NEW.vehicle_id,
        NULL, -- System-generated event
        'sale',
        'ownership',
        'Sold',
        format('Sold for $%s on %s',
          to_char(COALESCE(NEW.final_price, 0), 'FM999,999,999'),
          CASE NEW.platform
            WHEN 'facebook_marketplace' THEN 'Facebook Marketplace'
            WHEN 'craigslist' THEN 'Craigslist'
            ELSE initcap(NEW.platform)
          END
        ),
        COALESCE(NEW.sold_at::date, NEW.end_date::date, CURRENT_DATE),
        CASE NEW.platform
          WHEN 'bat' THEN 'Bring a Trailer'
          ELSE initcap(NEW.platform)
        END,
        'dealer_record',
        95,
        jsonb_build_object(
          'listing_id', NEW.id,
          'platform', NEW.platform,
          'listing_url', NEW.listing_url,
          'affects_value', true
        ),
        NEW.final_price,
        CASE WHEN NEW.listing_url IS NOT NULL
          THEN ARRAY[NEW.listing_url]
          ELSE ARRAY[]::TEXT[]
        END
      );
    END IF;
    RETURN NEW;
  END IF;

  -- Auction platforms: deployed behavior, unchanged.
  -- Track status transitions
  IF OLD.listing_status IS DISTINCT FROM NEW.listing_status THEN
    -- Auction started (draft/upcoming → active)
    IF NEW.listing_status = 'active' AND (OLD.listing_status IS NULL OR OLD.listing_status != 'active') THEN
      PERFORM create_auction_timeline_event(
        NEW.vehicle_id,
        'auction_started',
        NEW.id,
        jsonb_build_object(
          'start_date', NEW.start_date,
          'end_date', NEW.end_date,
          'platform', NEW.platform,
          'previous_status', OLD.listing_status
        )
      );
    END IF;

    -- Auction ended
    IF NEW.listing_status = 'ended' AND OLD.listing_status = 'active' THEN
      PERFORM create_auction_timeline_event(
        NEW.vehicle_id,
        'auction_ended',
        NEW.id,
        jsonb_build_object(
          'final_bid', NEW.current_bid,
          'bid_count', NEW.bid_count,
          'reserve_met', (NEW.current_bid >= NEW.reserve_price)
        )
      );
    END IF;

    -- Auction sold
    IF NEW.listing_status = 'sold' AND OLD.listing_status != 'sold' THEN
      PERFORM create_auction_timeline_event(
        NEW.vehicle_id,
        'auction_sold',
        NEW.id,
        jsonb_build_object(
          'final_price', NEW.final_price,
          'sold_at', NEW.sold_at,
          'bid_count', NEW.bid_count,
          'watcher_count', NEW.watcher_count,
          'view_count', NEW.view_count
        )
      );
    END IF;
  END IF;

  -- Track reserve being met (when current_bid crosses reserve_price)
  IF NEW.current_bid IS NOT NULL
     AND OLD.current_bid IS NOT NULL
     AND NEW.reserve_price IS NOT NULL
     AND OLD.current_bid < NEW.reserve_price
     AND NEW.current_bid >= NEW.reserve_price THEN
    PERFORM create_auction_timeline_event(
      NEW.vehicle_id,
      'auction_reserve_met',
      NEW.id,
      jsonb_build_object(
        'reserve_price', NEW.reserve_price,
        'current_bid', NEW.current_bid,
        'bid_count', NEW.bid_count
      )
    );
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

COMMENT ON FUNCTION track_auction_phase_transitions IS
  'Creates timeline events when an auction listing status changes or reserve is met. Classifieds platforms (facebook_marketplace, craigslist, blocket) are gated out of auction events; their sold transition writes a single sale event.';

-- Correct the already-written mislabeled rows for classifieds platforms.
-- These rows are system-generated trigger artifacts (user_id IS NULL, written
-- by create_auction_timeline_event); they are relabeled, never deleted.
UPDATE timeline_events
SET event_type = 'sale',
    title = 'Sold'
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type = 'auction_sold';

UPDATE timeline_events
SET event_type = 'other',
    title = 'Listed for Sale',
    description = format('Listed on %s',
      CASE metadata->>'platform'
        WHEN 'facebook_marketplace' THEN 'Facebook Marketplace'
        WHEN 'craigslist' THEN 'Craigslist'
      END)
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type IN ('auction_started', 'auction_listed');

UPDATE timeline_events
SET event_type = 'other',
    title = 'Listing Ended',
    description = format('Listing closed on %s',
      CASE metadata->>'platform'
        WHEN 'facebook_marketplace' THEN 'Facebook Marketplace'
        WHEN 'craigslist' THEN 'Craigslist'
      END)
WHERE metadata->>'platform' IN ('facebook_marketplace', 'craigslist')
  AND event_type = 'auction_ended';
