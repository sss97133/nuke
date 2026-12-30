-- Stack registry: S62 version 7. For whom starts with whose car it was, and that is a column now.
--
-- Defect: version 6 asks one abstract key, "work day to client key", for the whole of "for whom", so the half that can be worked out from what is on
-- record has no gauge of its own. 20261231031500 folds it: work_sessions.own_car is true, false or empty.
-- Fix: version 7 asks for that column, measured by its fill, and carries the other fifteen needs word for word. The block that stays says what is still
-- missing for the days on somebody else's car, and where the list is that says what to look for next.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 8. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

UPDATE public.stack_substrates
   SET nearest_lacks = 'Half of it stands: work_sessions.own_car says whether the car was the person''s own that day. person_car_spans() works it out from transfers, periods, sales under a name they claimed and the deal papers of those, titles, statements and what they say in the app: 284 of one library''s 1,594 sessions, 222 theirs and 62 somebody else''s. work_days_open_owner(person) lists the one missing date per car that would settle the rest, most work first. Still missing is the other party by key: a title names them in words, work_orders names a customer for 11 cars (617 sessions), mostly as text, organization_vehicles an owner or consigner for 24 (477), with a start date on one. vehicle_ownerships is the shape to fill: one row per owner and period, with its proof.',
       nearest_checked_on = '2026-12-30'
 WHERE substrate = 'work day to client key' AND declared_table IS NULL;

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 7, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261231031700: whose car it was is measured by itself. Version 6 source: ' || s.source,
       6, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 6
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 7, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 6
UNION ALL
SELECT s.stack_id, 7, 'feature', 'column', 'work_sessions.own_car', NULL, NULL,
       'whose car it was that day: the person''s own, or somebody else''s. Empty while nothing on record settles it: work_days_open_owner(person) lists the one missing date per car that would, most work first. File what a record says as ownership evidence that names the person, and ask them only for what is left'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 7
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
