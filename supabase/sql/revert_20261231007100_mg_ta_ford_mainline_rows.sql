-- Reverts 20261231007100_mg_ta_ford_mainline_rows.sql: takes out its two rows, stamps its retirements restored and puts "mainline" back on both
-- Galaxie rows where it stood on 2026-12-31.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.canonical_models WHERE id IN (md5('canonical_models:mg:ta')::uuid, md5('canonical_models:ford:mainline')::uuid);
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:mg-ta-ford-mainline-rows', restore_basis = 'revert of 20261231007100_mg_ta_ford_mainline_rows'
 WHERE retired_by = 'agent:mg-ta-ford-mainline-rows' AND restored_at IS NULL;
UPDATE public.canonical_models cm
   SET aliases = ARRAY(SELECT y FROM (SELECT x AS y, o * 2 AS o FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                                      UNION ALL SELECT 'mainline', array_position(cm.aliases, 'ranch wagon') * 2 - 1) s ORDER BY o)
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849') AND NOT ('mainline' = ANY (cm.aliases));
COMMIT;
