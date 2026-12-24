-- Empty disposable PostgreSQL only. Test the same count and parameter
-- shape as supersede_vehicle_event_episode without disabling seq scans.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.hammer_predictions') IS NOT NULL
  THEN RAISE EXCEPTION 'Requires empty disposable dm_refinement_* database'; END IF;
END $$;
CREATE TABLE public.hammer_predictions(id integer PRIMARY KEY, external_listing_id uuid, note text);
INSERT INTO public.hammer_predictions
SELECT n, CASE WHEN n%6=0 THEN md5((n%12000)::text)::uuid END, repeat('x',96)
  FROM generate_series(1,24000) n;
ANALYZE public.hammer_predictions;

\ir ../migrations/20261222083425_hammer_event_reference.sql
CREATE TEMP TABLE first_build AS SELECT 'public.idx_hammer_predictions_external_listing_id'::regclass::oid AS id;
\ir ../migrations/20261222083425_hammer_event_reference.sql
DO $test$
DECLARE
  target uuid := md5('6')::uuid;
  plan json;
BEGIN
  ASSERT (SELECT id='public.idx_hammer_predictions_external_listing_id'::regclass FROM first_build), 'replay rebuilt a valid index';
  EXECUTE 'EXPLAIN (FORMAT JSON) SELECT count(*) FROM public.hammer_predictions h
            WHERE h.external_listing_id=$1' INTO plan USING target;
  ASSERT position('idx_hammer_predictions_external_listing_id' IN plan::text)>0, 'episode reference count should use the partial index';
  ASSERT (SELECT count(*) FROM public.hammer_predictions WHERE external_listing_id=target)=2, 'both references';
  ASSERT NOT EXISTS (SELECT FROM public.hammer_predictions WHERE external_listing_id=md5('7')::uuid), 'absent listing';
  ASSERT (SELECT count(*) FROM public.hammer_predictions WHERE external_listing_id IS NULL)=20000, 'unlinked predictions';
END $test$;
\ir ../rollbacks/20261222083425_hammer_event_reference_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.idx_hammer_predictions_external_listing_id') IS NULL, 'rollback';
  ASSERT (SELECT count(*) FROM public.hammer_predictions)=24000, 'no prediction changes';
END $$;
