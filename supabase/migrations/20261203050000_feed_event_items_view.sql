-- feed_event_items (20261203050000): the event-grain segment of the one feed.
--
-- WHY. The home feed (FeedPage -> feed-query -> vehicle_valuation_feed) is
-- vehicle-grain: a new listing, a price change, or a sale only mutates the
-- vehicle's MV row at the next 2 h refresh, so no listing event ever appears
-- as a feed item for any source. The one event-grain view ever built,
-- feed_items_view, unioned only user-owned vehicles, never had listing-event
-- types, lost its refresh triggers in Oct 2026, froze at 2025-11-08, and has
-- no remaining consumer. Meanwhile vehicle_events is now written uniformly by
-- every source's landing path (BaT/CL extractors, extract-facebook-marketplace,
-- the finds landing writer) — it is the onboarding contract. Full inventory
-- and design: feed-consolidation-design-2026-12-02.md, step 1 of 5.
--
-- WHAT. One additive view over vehicle_events, one item shape for ALL
-- sources, joined to the vehicle's vehicle_valuation_feed row for the card
-- identity/price/image fields feed-query already returns. The emitter is a
-- reader-side fold, not a new writer: no table, no trigger, no cron. A
-- source's cars appear in the event stream by landing.
--
-- ITEM TYPES in this step (only what a single vehicle_events row evidences):
--   new_listing — event_status='active': first sight of a listing episode
--     (classifieds listing or auction alike; event_type carries which).
--   sold — event_status='sold', with final_price / sold_at on the row.
-- Deliberately NOT in this step:
--   price_change — price movement is applied in place on the episode row
--     (updated_at moves, no prior price survives on the row), so a change
--     cannot be derived from vehicle_events alone; it needs the
--     vehicle_price_history join scoped in step 2 of the design.
--   new_images — a first-image item is a vehicle_images fold (66.9 M rows);
--     a per-read group-by over it is a read-cost hazard that needs its own
--     design, not a branch smuggled into this view.
-- event_status='unknown' rows (e.g. 114 k facebook_marketplace shells from
-- the older saved-listings writer) are excluded: they are unqualified
-- episodes, and flooding the stream with them is the failure mode the
-- natural-landing work exists to fix. 'ended' is excluded too — an ended
-- listing is not a sale.
--
-- security_invoker: callers see rows only if they can read vehicle_events
-- and vehicle_valuation_feed (same posture as comp_eligible_vehicle_events).
-- Grants mirror the MV's public read. Verify with the logged-out live check
-- after deploy (repo rule for public-read changes).
-- REVERT: drop view public.feed_event_items;

set local lock_timeout = '5s';
set local statement_timeout = '60s';

create or replace view public.feed_event_items
with (security_invoker = true) as
select
  e.id as event_id,
  case e.event_status
    when 'sold' then 'sold'
    else 'new_listing'
  end as item_type,
  e.vehicle_id,
  e.source_platform,
  e.source_listing_id,
  e.source_url,
  e.event_type,
  e.event_status,
  e.price_kind,
  e.current_price,
  e.buy_now_price,
  e.final_price,
  e.currency_code,
  case
    when e.event_status = 'sold' then coalesce(e.sold_at, e.ended_at, e.created_at)
    else coalesce(e.started_at, e.created_at)
  end as event_at,
  e.created_at,
  f.year,
  f.make,
  f.model,
  f.series,
  f.trim,
  f.primary_image_url,
  f.thumbnail_url,
  f.display_price
from public.vehicle_events e
left join public.vehicle_valuation_feed f
  on f.vehicle_id = e.vehicle_id
where e.event_status in ('active', 'sold')
  and e.duplicate_of_event_id is null;

revoke all on public.feed_event_items from anon, authenticated;
grant select on public.feed_event_items to anon, authenticated, service_role;

comment on view public.feed_event_items is
  'Event-grain feed segment: one item per qualified vehicle_events episode (new_listing = event_status active, sold = event_status sold), all sources in one shape, joined to vehicle_valuation_feed for card identity/price/image. Reader-side fold — no writer, no cron. Step 1 of the feed consolidation (feed-consolidation-design-2026-12-02.md); price_change and new_images are follow-ups. security_invoker.';
