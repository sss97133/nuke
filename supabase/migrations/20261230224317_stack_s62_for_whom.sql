-- Stack registry: S62 version 6. A place says where the work was done, not for whom.
--
-- Defect: versions 1 to 5 ask the place for whom the work was done: "work place to organization key". Read live 2026-12-30: 1,380 of the
-- 1,616 work sessions that have a place are at two places. The photos' own positions make two spots there, 528 m apart (1,107 sessions,
-- half of them within 13 m of the middle). Distance says no more than that: each spot has two organizations on record, one organization is
-- on record at both, and at one spot the two give the same address. A key built on distance would have put one of two names on 85% of the
-- days, with nothing to say it is the right one.
-- Fix: version 6 asks it of the day, "work day to client key", and carries the other fourteen needs word for word. The new block names the
-- fold to extend, the rule that already decides what counts as holding a car, and how far both reach. The old one stays on record with
-- what was found, for whoever takes a place for an answer again.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 7. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stack_substrates (substrate, note, source, registered_by, nearest_table, nearest_lacks, nearest_checked_on) VALUES
  ('work day to client key',
   'Who a day''s work was for: the customer of a work order, the owner or consigner the car was held for that day, or the person themselves when the car was theirs. One answer per session, naming the row that says it and the dates it holds for. Two that disagree show as a conflict; a day nothing speaks for is asked, never guessed.',
   'Measured 2026-12-30', 'claude-code (Opus 5.6), for the owner', 'vehicle_ownerships',
   'The right shape: one row per owner and period, with its proof. It covers a work day on 9 of the 102 cars one library has worked on (343 of 1,594 sessions) and names one owner on 100 of them, several on 243. user_vehicle_possession_at() reads it with the transfers and settles 119 sessions, held or not held. It takes no undated link and no current-owner pointer, rightly: of the 100 it settles on cars whose owner_id is this person, 79 fall outside the time they held it. Not folded in: work_orders names a customer for 11 cars (617 sessions), mostly as text; organization_vehicles an owner or consigner for 24 (477), with a start date on one.',
   '2026-12-30')
ON CONFLICT (substrate) DO NOTHING;
UPDATE public.stack_substrates
   SET nearest_lacks = 'name_rows lists candidate organizations by id. No key says which one it is, and distance cannot: two places hold 85% of one library''s work sessions, each has two organizations on record, one organization is on record at both, and at one place the two give the same address. For whom is asked of the day instead: work day to client key.',
       nearest_checked_on = '2026-12-30'
 WHERE substrate = 'work place to organization key' AND declared_table IS NULL;

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 6, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230224317: asks for whom of the day, not of the place. Version 5 source: ' || s.source,
       5, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 5
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 6, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 5 AND n.object <> 'work place to organization key'
UNION ALL
SELECT s.stack_id, 6, 'key', 'abstract', 'work day to client key', NULL, NULL,
       'for whom: a person or an organization, from the car on that day and the row that says so. The place says where, not for whom'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 6
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
