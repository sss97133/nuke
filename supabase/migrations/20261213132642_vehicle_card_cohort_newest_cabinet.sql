-- card_cabinets and the cabinet filter in classified_ask_board_scoped both
-- read the latest cabinet for every vehicle. The existing newest_kind index
-- covers listing_kind for the county fold, but still needs the heap here.
-- Test: supabase/sql/test_vehicle_card_cohort_newest_cabinet.sql
BEGIN;

-- A regular build on this small fold briefly blocks writers. Bound both the
-- lock wait and the whole build, preserving any tighter caller limits.
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'lock_timeout' THEN 350 ELSE 4000 END)::text, true)
FROM pg_settings WHERE name IN ('lock_timeout', 'statement_timeout');

DO $build$
BEGIN
  -- Avoid even the SHARE lock on replay. A failed build rolls back atomically.
  IF to_regclass('public.vehicle_card_cohort_newest_cabinet') IS NULL THEN
    CREATE INDEX IF NOT EXISTS vehicle_card_cohort_newest_cabinet
      ON public.vehicle_card_cohort (vehicle_id, as_of DESC) INCLUDE (cabinet);
  END IF;

  -- IF NOT EXISTS alone accepts an invalid or unrelated same-name index.
  IF NOT EXISTS (
    SELECT FROM pg_index
    WHERE indexrelid = to_regclass('public.vehicle_card_cohort_newest_cabinet')
      AND indisvalid AND indisready
      AND pg_get_indexdef(indexrelid) =
          'CREATE INDEX vehicle_card_cohort_newest_cabinet ' ||
          'ON public.vehicle_card_cohort USING btree (vehicle_id, as_of DESC) INCLUDE (cabinet)'
  ) THEN
    RAISE EXCEPTION 'Unexpected or invalid vehicle_card_cohort_newest_cabinet index';
  END IF;
END
$build$;
COMMIT;
