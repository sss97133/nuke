-- Stack registry: S62 version 5. A career has hours and days in it, and neither was asked for.
--
-- Defect: versions 1 to 4 ask who, what, where and what was done, never how long or how many days. So nothing measured either one,
-- and for six months the hours on record counted nights as work (20261230095317 fixes the writer).
-- Fix: version 5 adds two needs and carries the other thirteen word for word.
--   work_sessions.minutes_by  the share of work days whose minutes name the rule that made them. Met at 90%.
--   work_days                 the days worked, each counted once. Missing until it is built. Its note holds what it has to get right,
--                             read live 2026-12-30.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 6. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 5, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230095347: asks for hours by a named rule and for days counted once. Version 4 source: ' || s.source,
       4, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 4
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 5, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 4
UNION ALL
SELECT x.stack_id, 5, x.layer, x.kind, x.object, NULL, NULL, x.note
  FROM (VALUES
    ('S62', 'feature', 'column', 'work_sessions.minutes_by',
     'how long, by a named rule: photo_burst_minutes() (photos no more than 45 minutes apart are one stretch of work), or hours the person stated. An empty one means nobody worked it out'),
    ('S62', 'fold', 'function', 'work_days',
     'the days worked, one per person, surviving car and local day. A session is one car and one UTC day, so 306 of 2,087 hold an evening and the next morning, 612 fall wholly on another local day, and 303 sit on cars merged away, most repeating a day of the surviving car. Local day: UTC time plus longitude x 240 seconds, as in library_career_map()')
  ) AS x (stack_id, layer, kind, object, note)
 WHERE EXISTS (SELECT 1 FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 5)
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;
