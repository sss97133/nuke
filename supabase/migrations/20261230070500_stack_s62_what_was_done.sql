-- Stack registry: S62 version 3. What was done on a work day is measured where it is written.
--
-- Defect: version 2 waits for an image fold to say "what was done in a session". The session already has a place for it:
-- work_sessions.work_description holds a written account of 1,255 of 2,087 days (read live 2026-12-30), 949 of them from
-- scripts/daily-receipt/synthesize-day.mjs, last run 2026-08-02. The list showed a block nobody has built and hid 832 days
-- anybody could read.
-- Fix: version 3 measures that column (met at 90% filled) in place of the image fold, which S33 still waits for. Two notes carry
-- what was learned: a refusal has a writer now (20261230070000), and 75 of those readings already say some or all of the photos show something else.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 4. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 3, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230070500: measures what was done on a work day where it is written. Version 2 source: ' || s.source,
       2, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 2
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 3, n.layer, n.kind, n.object, n.denominator, n.fresh_within,
       CASE n.object
         WHEN 'work day refused by the person' THEN
           'the person says a work day is wrong: refuse_work_sessions(), from the Photos tab. Met at the first one'
         WHEN 'library photo to vehicle key' THEN
           n.note || '. Ask first about the days whose own reading (work_sessions.metadata.synthesis) says so: 75 of 949 say some or all of the photos show something else, about 50 of them all'
         ELSE n.note END
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 2 AND n.object <> 'image fold'
UNION ALL
SELECT 'S62', 3, 'feature', 'column', 'work_sessions.work_description', NULL, NULL,
       'what was done that day, read from its photos. scripts/daily-receipt/synthesize-day.mjs writes it; nothing has run it since 2026-08-02'
 WHERE EXISTS (SELECT 1 FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 3)
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
