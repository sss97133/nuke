-- Revert of 20261204221500_model_fold_stage_rules: put the pre-patch model_fold_one body back by undoing the
-- eleven replacements is not attempted here. The safe revert is one statement: retire every rule row, after
-- which model_fold_stages_for returns every stage and the fold behaves as before (the timing columns stay).
--   UPDATE public.model_fold_stage_rules SET retired_at = now() WHERE retired_at IS NULL;
-- Run it as a migration, not by hand. The table, the three model_fold_tick_runs columns and the gate function
-- are additive and are left in place.
UPDATE public.model_fold_stage_rules SET retired_at = now() WHERE retired_at IS NULL;
