-- CI calls the SQL entry directly. Read the production layer's definitions from
-- the repository, using the same fixture as the command-line wrapper.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000 <> 17
    OR EXISTS (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
   RAISE EXCEPTION 'Need an empty PG17 dm_refinement_* test db';
 END IF;
END $$;
\set fixture `bash supabase/sql/test_listing_backfill_missing_parent.sh --print-fixture`
:fixture
\ir ../migrations/20261213030445_listing_backfill_missing_parent.sql
-- Disposable Postgres 17 fixture only, after the listing observation layer and repair.
-- Backfill page has one good FK, one absent FK and one historical dangling FK.
INSERT INTO public.vehicles(id) VALUES ('10000000-0000-0000-0000-000000000001');
INSERT INTO public.marketplace_listings (id,vehicle_id,url,title,current_price,status,last_seen_at)
SELECT ('20000000-0000-0000-0000-00000000000'||i)::uuid,
       CASE WHEN i < 3 THEN ('10000000-0000-0000-0000-00000000000'||i)::uuid END,
       'https://example.invalid/'||i, 'Project car with rust', 5000, 'sold', now()
FROM generate_series(1,3) i;

BEGIN;
SELECT public.listing_obs_backfill_fb(3);
ROLLBACK;
DO $$
BEGIN
  ASSERT (SELECT last_key = '' FROM public.listing_obs_cursors WHERE source = 'fb');
  ASSERT NOT EXISTS (SELECT FROM public.listing_observations);
END $$;

SELECT public.listing_obs_backfill_fb(3);
DO $$
BEGIN
  ASSERT (SELECT last_key = '20000000-0000-0000-0000-000000000003' FROM public.listing_obs_cursors WHERE source = 'fb');
  ASSERT (SELECT count(*) = 3 AND count(vehicle_id) = 1 FROM public.listing_snapshots);
  ASSERT (SELECT count(*) = 3 AND count(vehicle_id) = 1 FROM public.listing_outcomes);
  ASSERT (SELECT count(DISTINCT marketplace_listing_id) = 3 AND count(DISTINCT vehicle_id) = 1 FROM public.listing_observations);
  ASSERT EXISTS (SELECT FROM public.listing_observations WHERE evidence_kind = 'text_span' AND vehicle_id IS NULL);
  ASSERT EXISTS (SELECT FROM public.marketplace_listing_event_log l JOIN public.marketplace_listings m
                 ON m.id=l.listing_id AND m.vehicle_id=l.vehicle_id WHERE l.action='skipped_missing_vehicle');
END $$;

-- Repeat with an unchanged page and then update the unresolved listing via the live trigger.
CREATE TEMP TABLE before_retry AS SELECT count(*) n FROM public.listing_observations;
UPDATE public.listing_obs_cursors SET last_key='' WHERE source='fb';
SELECT public.listing_obs_backfill_fb(3);
UPDATE public.marketplace_listings SET current_price=4000 WHERE id='20000000-0000-0000-0000-000000000002';
DO $$
BEGIN
  ASSERT (SELECT count(*) FROM public.listing_observations) = (SELECT n FROM before_retry);
  ASSERT (SELECT count(*) = 4 AND count(vehicle_id) = 1 FROM public.listing_snapshots);
  ASSERT (SELECT count(*) = 4 AND count(vehicle_id) = 1 FROM public.listing_outcomes);
  ASSERT EXISTS (SELECT FROM public.listing_outcomes WHERE outcome_kind='price_cut' AND vehicle_id IS NULL);
END $$;

-- Exhausted page. The remaining branch can run when it is the only one due.
SELECT public.listing_obs_backfill_fb(3);
CREATE FUNCTION listing_obs_backfill_lots(text, int) RETURNS int LANGUAGE sql AS $$ SELECT $2 $$;
UPDATE public.listing_obs_cursors SET done = true WHERE source = 'v3bt';
DO $$
BEGIN
  ASSERT (SELECT done FROM public.listing_obs_cursors WHERE source = 'fb');
  ASSERT public.listing_obs_backfill_next(8) = 'sales:8';
END $$;
