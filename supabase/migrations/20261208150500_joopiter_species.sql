-- joopiter: the one source holding data with no species. The deploy gate ("Every source holding data declares its
-- species with evidence") failed run 48080614419 (2026-12-08 14:26Z) on `joopiter | auction | observations`, after
-- 20261208 mig.sql (#4567) registered it and extract-joopiter landed its first rows (14:07Z).
-- What we hold (measured 2026-12-08): 6 vehicle_observations (kind listing) and 6 vehicle_events with
-- source_platform joopiter, every source_url https://www.joopiter.com/auctions/<sale>/<lot>; 6 of 6 events carry an end
-- time and 4 of 6 carry bids. A lot page carries Basta live-bidding state: bids [{amount, date}], currentBid and
-- dates {openDate, closingEnd}; lot closes sit two minutes apart (2026-12-09 01:06Z and 01:08Z in the saved pages).
-- A listing with an end time and bids is the rule's own words for timed with soft close. Whether the close extends on
-- late bids is not shown in the saved pages; the end time and the bids are. Idempotent.
-- CURATED (dealer) holds no row yet, so the gate does not name it and it keeps no species until one lands.
SET statement_timeout = '30s';
SET lock_timeout = '5s';
BEGIN;
UPDATE public.observation_sources
   SET species = 'timed_auction', species_set = '{timed_auction}', updated_at = now(),
       species_evidence = '{"examined_at": "2026-12-08", "examined": ["vehicle_events source_platform joopiter: 6 rows, 6 with an end time, 4 with bids, e.g. https://www.joopiter.com/auctions/icons-rare-and-extraordinary-automobiles/acura-1999-acura-nsx-zanardi-edition", "vehicle_observations joopiter: 6 listing rows, observed 2026-12-08 14:07Z", "supabase/functions/extract-joopiter/fixtures/lot_slr.flight.txt and lot_512tr.flight.txt: Basta preSubscriptionData with bids and dates {openDate 2026-11-19T17:00Z, closingEnd 2026-12-09T01:06Z / 01:08Z}"], "seen": "Each lot has an open date, a closing end time and a ledger of bids with amounts and timestamps; lots close two minutes apart. No room, no hammer on video, no seller post, no inventory on a seller site.", "doc": "docs/ledger/theory/data-machine-cases.md §6 names timed with soft close as an end time and bids; Joopiter is not named there", "listing_rule": "car lots only (productType Vehicle); held rows are lots with an end time and bids"}'::jsonb
 WHERE slug = 'joopiter' AND species IS NULL;
COMMIT;
