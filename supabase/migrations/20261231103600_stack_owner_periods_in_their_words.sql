-- Stack registry: version 3 of S02, S16 and S48. The three questions about owners say where a start no sale shows stands now.
--
-- 20261231103500 folds what people say about when they had a car into vehicle_ownerships. Version 2 still tells whoever takes up the open need
-- (vehicle_ownerships.start_at, half empty) that the rule is to be written in ownership_fold_plan(). It is written: the need stays open, because start_at
-- holds only what a sale shows, and its note now says what the words fill, where, and what is left that no text will fill.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 4. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 3, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261231103600: a start no sale shows is read from what people say. Version 2 source: ' || s.source,
       2, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id IN ('S02', 'S16', 'S48') AND s.version = 2
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
-- the same needs; three of them with a new note
SELECT n.stack_id, 3, n.layer, n.kind, n.object, n.denominator, n.fresh_within, coalesce(x.note, n.note)
  FROM public.stack_needs n
  LEFT JOIN (VALUES
    ('vehicle_ownerships',
     'one row per owner of a car between two of its lots: the lot it came by (acquired_via_lot_id), the lot it went by (disposed_via_lot_id), who (owner_identity_id), both clocks. A resale is a row with both lots: 4,211 on 4,067 cars on 2026-12-30, held 576 days in the middle. basis says where a row comes from: auction_sale, a sold lot shows it; stated, a person no sale names says in public they had it (a past owner, a family, a shop: role), with the days between which they got it and let it go and no sale day. Read it where superseded_at is null. The only writer is fold_vehicle_ownership_periods(), its rule is ownership_fold_plan_with_words() on top of ownership_fold_plan(), what it refuses or doubts is in ownership_fold_flags'),
    ('vehicle_ownerships.fold_run_at',
     'the job fold-ownership-periods folds the lots that just ended and the cars somebody just said they had every ten minutes, and walks over all the others. Run by hand until 2026-12-30, the table had stood still since 2026-10-20'),
    ('vehicle_ownerships.start_at',
     'the day this owner got the car, where a sale shows it. Where none does (the seller at the first lot a car is known by: 174,574 of 353,511 rows on 2026-12-30), what people say stands in start_earliest .. start_latest, from the listing (stated_by_listing_id) or the seller''s own comment (stated_by_claim_id): had it by = coalesce(start_date, start_latest). Of the first 18,377 listings read, on 2026-12-31, the text dates it in 58 of 100 on Bring a Trailer, 88 on Cars & Bids and fewer than 1 at Mecum and Barrett-Jackson. The rest have no such words: a title history would close them, another look at the text would not')
  ) AS x (object, note) USING (object)
 WHERE n.stack_id IN ('S02', 'S16', 'S48') AND n.version = 2
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
