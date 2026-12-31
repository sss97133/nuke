-- A lot we followed has its result on file eight days after it closed.
--
-- vehicle_events holds one record a lot. While the lot is open its event_status is active, live, listed, upcoming, pending or open; its result closes
-- it (sold, unsold, ended). Nothing counted the records that stayed open after the close. 2026-12-31 16:00Z: 742 of the 7,538 lots that closed
-- between 8 and 38 days ago had no result, 527 of them Purple Wave's, none of whose 924 closed lots had a price, although the house publishes one
-- for 919. sync-live-auctions reads them from its results list since this change (purplewaveResults.ts). The other 215 are Hagerty
-- (166 of its 169), Mecum (38 of 691), RM Sotheby's (5), Bonhams (4), Collecting Cars and Cars & Bids (1 each).
--
-- A Purple Wave record has no ended_at while it is open; its close is metadata.auction_end_date. Eight days, because the readers ask a second and
-- a third time up to a week after the close. Measured on production: 1.8 to 2.3 s. Tables changed: one row of done_checks, and what the job's
-- register row says it does.

SET lock_timeout = '5s';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('closed-lots-have-a-result',
        'A lot we followed at an auction house has its result on file, sold or not, eight days after it closed.',
$q$with closed as (
  select e.event_status from public.vehicle_events e
   where e.ended_at >= now() - interval '38 days' and e.ended_at < now() - interval '8 days'
     and e.event_type = 'auction' and e.duplicate_of_event_id is null
  union all
  select e.event_status from public.vehicle_events e
   where e.source_platform = 'purplewave' and e.event_type = 'auction' and e.event_status = 'active' and e.duplicate_of_event_id is null
     and e.metadata->>'auction_end_date' < to_char(now() - interval '8 days', 'YYYY-MM-DD'))
select count(*) filter (where event_status in ('active', 'live', 'listed', 'upcoming', 'pending', 'open')) as left_n, count(*) as of_n
  from closed$q$, '20261231235500', 7)
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  stall_days = EXCLUDED.stall_days, closed_at = NULL, closed_reason = NULL;

UPDATE public.job_registry SET purpose = 'Reads every open vehicle lot of Purple Wave in one request, for the live board, its schedule and the lots'' own records, and what its closed lots sold for from the house''s results.'
 WHERE jobname = 'sync-live-purplewave';
