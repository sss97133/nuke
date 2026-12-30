-- Stack registry: the bid questions read the shared bid record, not one house's copy.
--
-- Defect: S03 (a bidder's record), S09 (coordinated bidding), S21 (the chance of a next bid) and SA (the auction as an
-- order book) were registered 2026-10-07 to 10-13 against bat_bids. On 2026-10-18 external_auction_bids became the one
-- cross-platform bid record (20261018234500, owner ruling 2026-10-17), and since 2026-12-23 the schema is the unit and
-- the house a filter. The registry was never told. Every night it scored finished work as missing: bat_bids names its
-- bidder on 83.1% of rows and its lot on 77.5%; external_auction_bids carries the bidder key on 99.57% and the lot key
-- on 99.63% (planner statistics, 2026-12-29), both with foreign keys.
-- SA also counted its seller and winner keys over every lot. S09 already counts the seller key over the lots that name
-- a seller; SA now does the same for both (99.4% of named sellers and 99.8% of named winners are keyed).
-- Fix: a new version of each, one need for one need, so the registry still holds 229 needs. The registry is append-only:
-- earlier versions stay, and a mistake here is corrected by the next version, so there is no rollback file.
-- This moves the reading, not the data. v_stack_need_changes shows no gain for it: a replaced need starts a new series.
-- Depends on 20261230004000 for the bid clock.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TEMP TABLE reaimed (stack_id text, was integer, now integer) ON COMMIT DROP;
INSERT INTO reaimed VALUES ('S03', 1, 2), ('S09', 1, 2), ('S21', 1, 2), ('SA', 3, 4);

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, r.now, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230004500: bids are read from external_auction_bids, the shared record of every house (owner rulings 2026-10-17 and 2026-12-23), in place of bat_bids. Version '
         || r.was || ' source: ' || s.source,
       r.was, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s JOIN reaimed r ON r.stack_id = s.stack_id AND r.was = s.version
ON CONFLICT (stack_id, version) DO NOTHING;

WITH moved (kind, object, new_object, note) AS (VALUES
  ('column', 'bat_bids.external_identity_id', 'external_auction_bids.bidder_external_identity_id', 'each bid tied to the bidder''s identity, every house'),
  ('column', 'bat_bids.auction_event_id', 'external_auction_bids.auction_event_id', 'each bid tied to its lot, every house'),
  ('intake', 'bat_bids.bid_timestamp', 'external_auction_bids.bid_timestamp', 'bids arriving, every house, at the second precision the house posts')
)
INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, r.now, n.layer, n.kind, coalesce(m.new_object, n.object),
       CASE WHEN n.stack_id = 'SA' AND n.object = 'auction_events.seller_external_identity_id' THEN 'auction_events.seller_name'
            WHEN n.stack_id = 'SA' AND n.object = 'auction_events.winning_bidder_external_identity_id' THEN 'auction_events.winning_bidder'
            ELSE n.denominator END,
       n.fresh_within,
       CASE WHEN m.note IS NOT NULL THEN m.note
            WHEN n.stack_id = 'SA' AND n.object = 'auction_events.seller_external_identity_id' THEN 'the lot''s seller key, over lots that name a seller'
            WHEN n.stack_id = 'SA' AND n.object = 'auction_events.winning_bidder_external_identity_id' THEN 'the lot''s winner key, over lots that name a winner'
            ELSE n.note END
  FROM public.stack_needs n
  JOIN reaimed r ON r.stack_id = n.stack_id AND r.was = n.version
  LEFT JOIN moved m ON m.kind = n.kind AND m.object = n.object
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;

DO $check$
BEGIN
  IF EXISTS (
    SELECT 1 FROM reaimed r
     WHERE (SELECT count(*) FROM public.stack_needs n WHERE n.stack_id = r.stack_id AND n.version = r.now)
        <> (SELECT count(*) FROM public.stack_needs n WHERE n.stack_id = r.stack_id AND n.version = r.was)) THEN
    RAISE EXCEPTION 'a new version does not carry one need for each need of the version it replaces';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.stack_needs n
      JOIN (SELECT DISTINCT ON (stack_id) stack_id, version FROM public.stacks ORDER BY stack_id, version DESC) c USING (stack_id, version)
     WHERE n.object LIKE 'bat\_bids.%') THEN
    RAISE EXCEPTION 'a current question still reads bat_bids';
  END IF;
END $check$;
COMMIT;
