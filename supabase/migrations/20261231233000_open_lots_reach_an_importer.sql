-- Every open lot on a house's schedule is offered to the house's importer within a day.
--
-- monitored_auctions holds a house's whole open list, a lot a row (source_id, external_auction_id). A lot has a page and a place on the auctions
-- board only once its car exists, and the car comes from the house's importer. 2026-12-31 15:25Z: 108 open Hagerty lots, 79 without a car, 76 of
-- them never offered: the importer read the first of four search pages. It takes its links from the schedule too since this change
-- (poll-listing-feeds/scheduledLots.ts). Nothing had counted the lots nobody was asked to bring in; this does, once a day.
--
-- Left over: open, no car, on the schedule for over a day, no import_queue row, and not set aside by its feed (Purple Wave names the lots it cannot
-- or may not make a car of in listing_feeds.search_criteria.native_aside). A lot the importer tried and could not land is the queue's to raise.
-- Measured on production: 1.2 s, 0 of 765 at a day, 76 of 765 at an hour. Tables changed: one row of done_checks.

SET lock_timeout = '5s';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('open-lots-reach-an-importer',
        'An open lot on an auction house''s schedule that has no car here has been offered to the house''s importer within a day.',
$q$with open_lot as (
  select m.external_auction_id, m.external_auction_url, m.vehicle_id, m.created_at, s.slug
    from public.monitored_auctions m join public.live_auction_sources s on s.id = m.source_id
   where m.is_live and m.auction_end_time > now())
select count(*) filter (where o.vehicle_id is null and o.created_at < now() - interval '1 day'
         and not exists (select 1 from public.import_queue q where q.listing_url = o.external_auction_url)
         and not exists (select 1 from public.listing_feeds f, jsonb_each(f.search_criteria -> 'native_aside') a where f.source_slug = o.slug and a.value ? o.external_auction_id)) as left_n,
       count(*) as of_n
  from open_lot o$q$, '20261231233000', 2)
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  stall_days = EXCLUDED.stall_days, closed_at = NULL, closed_reason = NULL;
