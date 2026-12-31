-- A live Craigslist ad has the currency its own page states for its price.
--
-- vehicle_events holds one record an ad: current_price is what the ad asks, currency_code the unit its page states for that amount. The car's
-- page shows the unit since 20261231235940. No Craigslist record had one: 0 of 600 live ads read on 2026-12-31 17:12Z, although every page we
-- keep states it beside the amount (Product.offers.priceCurrency: 65 of 65 pages sampled at 17:40Z, all USD). From this change an ad gets it when
-- it is first read (ingest/craigslistCapture.ts), and an ad that is up already gets it on its next repeat visit (poll-listing-feeds/removal.ts, 12
-- ads every five minutes). The same visit lands the price the page asks now: 51 of 370 ads visited again asked another price than the car's page.
--
-- Counted on one sixteenth of the cars: 1,215 of 1,215 at 17:41Z, in 1.0 s cold. Two in a hundred may be without: a page that could not be
-- stored, or whose amount stands in the heading only. Search cards are left out: a card that no list item was paired with states no unit.
-- Tables changed: one row of done_checks, and what the job's register row says it does.

SET lock_timeout = '5s';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in)
VALUES ('craigslist-asks-have-a-currency',
        'At least 98 in 100 live Craigslist ads we read as full pages have the currency of their price on file.',
$q$with ad as (
  select e.currency_code from public.classified_asks_live q join public.vehicle_events e on e.id = q.event_id
   where q.source_platform = 'craigslist' and q.vehicle_id < '10000000-0000-0000-0000-000000000000' and q.current_price > 0
     and e.source_listing_id !~ '^card:')
select greatest(0, count(*) filter (where currency_code is null) - count(*) / 50) as left_n, count(*) as of_n from ad$q$, '20261231235950')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  closed_at = NULL, closed_reason = NULL;

UPDATE public.job_registry SET purpose = 'Reads the Craigslist searches we follow for new ads, and visits 12 ads that are up already: whether each still is, and what it asks now. Every ad gets a visit about once in six days.'
 WHERE jobname = 'poll-craigslist';
