-- Reverts 20261231004000_chevrolet_model_aliases.sql: stamps its retirements restored and puts each touched Chevrolet row's alias
-- list back as read on 2026-12-30.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:chevrolet-model-aliases', restore_basis = 'revert of 20261231004000_chevrolet_model_aliases'
 WHERE retired_by = 'agent:chevrolet-model-aliases' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = v.aliases::text[]
  FROM (VALUES
  ('3f3e7278-f47c-412f-b6fc-0ab5d8485924', '{"corvette","CORVETTE","vette","Vette","corvette base"}'),
  ('0db0d4e5-da39-4ddb-8f95-3aef3021cf79', '{"ss"}'),
  ('59a2ef49-c5f1-4d8f-93f5-f335051796a1', '{"corvair","cosworth vega","monza","vega"}'),
  ('af3eac23-02a6-47d3-8776-4288afdbe97e', '{"bel air","belair","bel air convertible","bel air coupe","bel air hardtop","bel air nomad","bel air sedan","bel air wagon","brookwood","delray","el morocco","handyman","independence","townsman","yeoman","deluxe"}')
  ) v(id, aliases)
 WHERE cm.id = v.id::uuid;
COMMIT;
