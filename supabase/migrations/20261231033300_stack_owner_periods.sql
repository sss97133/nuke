-- Stack registry: version 2 of S02, S16 and S48. Three questions about owners ask the table that holds the owners.
--
-- Defect, read live on 2026-12-30. S02 (resales) and S16 (the chain of owners) wait for ownership_transfers.auction_event_id, a column nobody built: the owners went
-- into vehicle_ownerships, one row per owner with the lot the car came by, the lot it went by, the owner's identity and both clocks. S02 reads 0% while 4,211 of its
-- rows stand there. S48 (short and long ownerships) reads 100% on ownership_transfers.sale_date, a single day from which no holding time follows.
-- Fix: each names that table, how fresh it is, and its one large hole, the day an owner got the car, with where that day is written.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 3. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 2, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261231033300: owners are read from vehicle_ownerships. Version 1 source: ' || s.source,
       1, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id IN ('S02', 'S16', 'S48') AND s.version = 1
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
-- what does not name ownership_transfers is carried word for word
SELECT n.stack_id, 2, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n
 WHERE n.stack_id IN ('S02', 'S16', 'S48') AND n.version = 1 AND n.object NOT LIKE 'ownership\_transfers.%'
UNION ALL
SELECT s.stack_id, 2, x.layer, x.kind, x.object, NULL, x.fresh_within::interval, x.note
  FROM public.stacks s
  JOIN (VALUES
    ('{S02,S16,S48}'::text[], 'log', 'table', 'vehicle_ownerships', NULL,
     'one row per owner of a car between two of its lots: the lot it came by (acquired_via_lot_id), the lot it went by (disposed_via_lot_id), who (owner_identity_id), both clocks. A resale is a row with both lots: 4,211 on 4,067 cars on 2026-12-30, held 576 days in the middle. Read it where superseded_at is null. The only writer is fold_vehicle_ownership_periods(), its rule is ownership_fold_plan(), what it refuses is in ownership_fold_flags'),
    ('{S02,S16,S48}', 'log', 'intake', 'vehicle_ownerships.fold_run_at', '2 days',
     'the job fold-ownership-periods folds the lots that just ended every ten minutes and walks over all the others. Run by hand until 2026-12-30, the table had stood still since 2026-10-20'),
    ('{S02,S16,S48}', 'feature', 'column', 'vehicle_ownerships.start_at', NULL,
     'the day this owner got the car. Empty on 174,574 of 353,511 rows on 2026-12-30: the seller at the first lot a car is known by. The listing often says it ("acquired by the seller in 2019"): in 229 of 900 such cars, by a text search. The full texts are in vehicle_description_restorations and vehicle_listing_description. The rule belongs in ownership_fold_plan(), with the text named as the clock''s source (start_clock_source); an estimate or a year alone stays marked as one'),
    ('{S16}', 'key', 'column', 'vehicle_ownerships.owner_identity_id', NULL,
     'who held the car, by the name they buy and sell under. One person under two names is two owners until those names are claimed'),
    ('{S02}', 'dimension', 'table', 'platform_fee_schedule', NULL,
     'what each house takes from the buyer and from the seller, with the dates it applied and the page that says so. The spread after fees is worked out from it, not typed')
  ) AS x (stacks, layer, kind, object, fresh_within, note) ON s.stack_id = ANY (x.stacks)
 WHERE s.version = 2
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
