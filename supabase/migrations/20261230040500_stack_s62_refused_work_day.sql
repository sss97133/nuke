-- Stack registry: S62 version 2. A person has to be able to say a work day is wrong.
--
-- Defect: the outcome layer of S62 waits on the person's answers, and only one answer can be given. confirm_work_session and
-- confirm_work_sessions_bulk set or clear a confirmation; nothing records "this is not right", so the phone keeps a refused day to
-- itself and the ledger goes on counting it. With no refusals on file, the share of right entries (S62's own scoring) cannot be
-- worked out either: 4 of 2,087 sessions are confirmed and none can be called wrong (read live 2026-12-30).
-- Fix: version 2 carries version 1's twelve needs unchanged and adds the refusal as a building block, not built yet.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 3. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stack_substrates (substrate, note, source, registered_by)
VALUES ('work day refused by the person',
  'The person''s own word that a derived work session is wrong, with the reason: another car, not a work day, another date. Testimony: kept, superseded, never deleted. It is done when the readers that total hours or money leave a refused day out and derive_work_sessions does not make it again; 72 functions and views name work_sessions (2026-12-30).',
  'Asked for by the iPhone work on the Photos tab, 2026-12-29', 'claude-code (Opus 5.6), for the owner')
ON CONFLICT (substrate) DO NOTHING;

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 2, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230040500: adds the person''s refusal of a work day to the outcome layer. Version 1 source: ' || s.source,
       1, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 1
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 2, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 1
UNION ALL
SELECT 'S62', 2, 'outcome', 'abstract', 'work day refused by the person', NULL, NULL,
       'the person says a work day is wrong. Today a cleared confirmation is all that can be stored, and the phone keeps the refusal to itself'
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
