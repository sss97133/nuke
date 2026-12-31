-- Contract of 20261231182000_retained_analysis_asks_the_registry.sql, on the fixture of the retained analysis (real intake, queue and readers).
\set ON_ERROR_STOP on
\i supabase/sql/test_registered_retained_analysis.sql
-- 20261231182000: which widgets are computed without being asked is a column of the registry, and the two feeders read it. Production has the
-- photo feeder as one trigger a statement (made there without a file); the chain above has the older row trigger, so it is exchanged first.
CREATE TABLE public.job_registry(jobname text PRIMARY KEY,purpose text,purpose_source text
 CONSTRAINT job_registry_purpose_source_check CHECK (purpose_source IN ('stated','function_comment','derived_from_command')));
INSERT INTO public.job_registry VALUES('analysis-retained-drain','Calls an edge function.','derived_from_command'),('another-job','stays','stated');
\i supabase/migrations/20261231182000_retained_analysis_asks_the_registry.sql
DROP TRIGGER image_retained_analysis_change ON public.vehicle_images;
CREATE TRIGGER image_retained_analysis_change_ins AFTER INSERT ON public.vehicle_images REFERENCING NEW TABLE AS new_rows
 FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_retained_analysis_sources_images_stmt();
CREATE TRIGGER image_retained_analysis_change_upd AFTER UPDATE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows NEW TABLE AS new_rows
 FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_retained_analysis_sources_images_stmt();
CREATE TRIGGER image_retained_analysis_change_del AFTER DELETE ON public.vehicle_images REFERENCING OLD TABLE AS old_rows
 FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_retained_analysis_sources_images_stmt();
-- What a change leaves behind: the work asked for and the two rows' expiry. The queue starts empty so the work asked for is only the change's own.
CREATE FUNCTION pg_temp.left_behind() RETURNS text LANGUAGE sql AS $$
 SELECT coalesce((SELECT array_to_string(q.widget_slugs,'+') FROM public.analysis_queue q WHERE q.vehicle_id='11111111-1111-1111-1111-111111111111'),'no work')||' / '||
  coalesce((SELECT string_agg(s.widget_slug,'+' ORDER BY s.widget_slug) FROM public.analysis_signals s
   WHERE s.widget_slug IN ('data-quality','photo-coverage') AND s.stale_at<>'2027-01-01'),'no mark')
$$;
CREATE FUNCTION pg_temp.start_clean() RETURNS void LANGUAGE sql AS $$
 DELETE FROM public.analysis_queue; UPDATE public.analysis_signals SET stale_at='2027-01-01' WHERE widget_slug IN ('data-quality','photo-coverage');
$$;
BEGIN;
SELECT pg_temp.start_clean();
UPDATE public.vehicle_images SET image_vehicle_match_status='mismatch' WHERE id='44444444-4444-4444-4444-000000000001';
INSERT INTO public.vehicle_images(id,vehicle_id,image_url,source,vision_gate_status)
 VALUES('44444444-4444-4444-4444-000000000009','11111111-1111-1111-1111-111111111111','https://bringatrailer.com/wp-content/uploads/late.jpg','bat_import','approved');
DELETE FROM public.vehicle_images WHERE id='44444444-4444-4444-4444-000000000009';
UPDATE public.vehicle_observations SET is_superseded=true WHERE id='55555555-5555-5555-5555-000000000001';
SELECT pg_temp.ok('no widget asks: a changed, added or removed photo and a withdrawn record leave no work and no mark',pg_temp.left_behind()='no work / no mark');
SELECT pg_temp.ok('work asked for by name is still queued',public.enqueue_analysis_work('11111111-1111-1111-1111-111111111111','owner_evaluation','{}',ARRAY['data-quality'],70) IS NOT NULL
 AND pg_temp.left_behind()='data-quality / no mark');
SELECT pg_temp.ok('and the unasked claim takes nothing of it',NOT EXISTS(SELECT FROM public.claim_analysis_queue_batch(20,'retained',NULL,true)));
ROLLBACK;
BEGIN;
SELECT pg_temp.start_clean();
UPDATE public.analysis_widgets SET retained_dispatch_method='filed_photo_state_v1' WHERE slug='photo-coverage';
UPDATE public.vehicle_images SET image_vehicle_match_status='mismatch' WHERE id='44444444-4444-4444-4444-000000000001';
SELECT pg_temp.ok('the registry row alone brings a widget back, and only that widget',pg_temp.left_behind()='photo-coverage / photo-coverage');
SELECT pg_temp.start_clean();
UPDATE public.vehicle_observations SET is_superseded=true WHERE id='55555555-5555-5555-5555-000000000001';
SELECT pg_temp.ok('for a withdrawn record too',pg_temp.left_behind()='photo-coverage / photo-coverage');
ROLLBACK;
SELECT pg_temp.ok('the register says it is off and how to turn it on, and no other job''s row changed',
 (SELECT purpose LIKE 'Off since 2026-12-31.%job_governor_resume.' AND purpose_source='stated' FROM public.job_registry WHERE jobname='analysis-retained-drain')
 AND (SELECT purpose='stays' FROM public.job_registry WHERE jobname='another-job'));
\i supabase/rollbacks/20261231182000_retained_analysis_asks_the_registry_down.sql
BEGIN;
SELECT pg_temp.start_clean();
UPDATE public.vehicle_images SET image_vehicle_match_status='mismatch' WHERE id='44444444-4444-4444-4444-000000000001';
SELECT pg_temp.ok('undone, both widgets are fed again',pg_temp.left_behind()='data-quality+photo-coverage / data-quality+photo-coverage'
 AND (SELECT count(*)=2 FROM public.analysis_widgets WHERE retained_dispatch_method IS NOT NULL));
ROLLBACK;
\i supabase/migrations/20261231182000_retained_analysis_asks_the_registry.sql
\i supabase/migrations/20261231182000_retained_analysis_asks_the_registry.sql
SELECT pg_temp.ok('applied twice it says the same',NOT EXISTS(SELECT FROM public.analysis_widgets WHERE retained_dispatch_method IS NOT NULL));
