-- Reverts 20261231007200_mg_tb_ford_crestline_rows.sql: takes out its four rows, stamps its retirements restored and puts "crestline",
-- "sunliner" and "skyliner" back at the end of both Galaxie rows' lists (their order decides nothing).
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.canonical_models WHERE id IN (md5('canonical_models:mg:tb')::uuid, md5('canonical_models:ford:crestline')::uuid,
  md5('canonical_models:ford:fairlane:1955-1958')::uuid, md5('canonical_models:ford:galaxie:1959-1964')::uuid);
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:mg-tb-ford-crestline-rows', restore_basis = 'revert of 20261231007200_mg_tb_ford_crestline_rows'
 WHERE retired_by = 'agent:mg-tb-ford-crestline-rows' AND restored_at IS NULL;
UPDATE public.canonical_models cm
   SET aliases = cm.aliases || ARRAY(SELECT x FROM unnest('{crestline,skyliner,sunliner}'::text[]) x WHERE x <> ALL (cm.aliases))
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849');
COMMIT;
