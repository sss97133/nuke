-- St Barth's taxi stands: the places show, the number waits for proof (20261230181500, 20261230203000).
--
-- WHY. A number shows only when a second page read now agrees with the directory. The directory has one line for both stands. The map
-- agrees at the ferry dock, in entries of 2020, and has another line at the airport. The tourist office, read on 30 December 2026 in
-- English and in French, prints the same last six digits with a mobile prefix at the airport and another line at the dock. The numbering
-- plan has room for both forms. So no page settles it, and one call would.
--
-- WHAT.
--   island.place_phone_check  the row of the stands' line: own_no 0, with the page that disagrees.
--   island.service_point      the two taxi rows: a line that says so, and where in the list to find a driver.
--   public.done_checks        one row that counts the stands without a number and rings when nobody settles it for a week.
-- public.v_island_service keeps its columns and its 91 rows, and shows 62 numbers instead of 64. No organization changes, and no row of
-- v_island_place. This repository is public: no number here.
-- Contract: supabase/sql/test_island_practical_places.sql. Terms: docs/library/reference/dictionary/island-practical-places.md
-- ONCE SETTLED, and UNDO: own_no 1 with the day's read_on and its source brings the line back on both rows; then change their about line.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE island.place_phone_check SET own_no = 0, source_url = 'https://www.saintbarth-tourisme.com/travel', read_on = DATE '2026-12-30'
 WHERE org_id = '449c53fa-3978-4bc4-81c2-2d468bb776ff';
UPDATE island.service_point SET about = 'No confirmed number yet. For a car with a driver, see Private drivers.' WHERE slug IN ('taxi-airport', 'taxi-gustavia');

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('sbh-practical-taxi-line',
   'Both taxi stands of St Barth show a number in v_island_service that a page or a call has confirmed.',
   $q$SELECT count(*) FILTER (WHERE phone IS NULL) AS left_n, count(*) AS of_n FROM public.v_island_service WHERE place_id LIKE 'service:taxi-%'$q$,
   'supabase/migrations/20261230213000_island_taxi_line_unsettled.sql', 7);

-- both stands are still listed, without a number, and the drivers they point to are there with one
DO $check$
BEGIN
  IF (SELECT count(*) FROM public.v_island_service WHERE place_id LIKE 'service:taxi-%' AND phone IS NULL AND about LIKE 'No confirmed number yet.%') <> 2
     OR NOT EXISTS (SELECT FROM public.v_island_service WHERE label = 'Private drivers' AND phone IS NOT NULL) THEN
    RAISE EXCEPTION 'taxi stands: a number shows, a stand is missing, or there is no driver to call';
  END IF;
END
$check$;

COMMIT;
