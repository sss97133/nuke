-- Revert 20261209210000. Drops the CLIP findings (their rollup rows in vehicle_condition_index stay, keyed by run).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
DROP FUNCTION IF EXISTS public.pricing_v2_clone_run(text, text);
DROP FUNCTION IF EXISTS public.pricing_condition_clip_rollup(text, text, text);
DROP TABLE IF EXISTS public.condition_findings;
DROP FUNCTION IF EXISTS public.condition_findings_append_only();
ALTER TABLE public.vehicle_condition_index DROP COLUMN IF EXISTS clip_n_photos;
ALTER TABLE public.vehicle_condition_index DROP COLUMN IF EXISTS clip_badness;
commit;
