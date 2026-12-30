-- Two more done_checks rows: what two finished pull requests said they left, counted every day.
--
-- bat-sales-on-the-kept-car (#5671). The BaT sale custody assay now follows a vehicle merge. Its own reading of all 127,622 done rows named
--   716 sales still sitting on a merged record, with no survivor or a non-public one, "logged for the merge lane and not repaired here".
--   This counts the part a merge can mend: a done BaT archived-sale row whose source car was merged into another, and whose sale observation
--   is still on a record that is merged, deleted or missing. Read only on production 2026-12-30: 697 of 2,369, 196 ms warm.
--   Nobody is on it, so stall_days 0.
-- sbh-villa-calendars-read-again (#5629). A villa whose calendar has not been read for 60 hours says unknown. When it merged, 49 of 528
--   villas had last been read on 8 December. Their calendars are landed by scripts/island, not by a job, so no job health reading sees
--   them. Counted from a fixed day, so a villa leaves the count only when its calendar is read again. Read only on production 2026-12-30:
--   49 of 528, two of them never read, 218 ms. Nobody is on it, so stall_days 0.
-- Undo: supabase/rollbacks/20261230121700_done_checks_merged_sales_villa_calendars_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('bat-sales-on-the-kept-car', 'The BaT sale of a car that was merged into another is on a record that still stands.', '#5671', 0,
   $q$WITH x AS MATERIALIZED (
        SELECT q.source_sale_observation_id AS obs FROM public.derivation_queue q
         WHERE q.evidence_type = 'listing_page_snapshot' AND q.extractor_slug = 'bat-archived-sale-v1' AND q.status = 'done'
           AND EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = q.source_vehicle_id AND m.merged_into_vehicle_id IS NOT NULL))
      SELECT count(*) FILTER (WHERE h.id IS NULL OR h.deleted_at IS NOT NULL OR h.status IS NOT DISTINCT FROM 'merged'
                                 OR h.merged_into_vehicle_id IS NOT NULL) AS left_n, count(*) AS of_n
        FROM x LEFT JOIN LATERAL (SELECT v.id, v.deleted_at, v.status, v.merged_into_vehicle_id
                                    FROM public.vehicle_observations o JOIN public.vehicles v ON v.id = o.vehicle_id
                                   WHERE o.id = x.obs) h ON true$q$),
  ('sbh-villa-calendars-read-again', 'Every St Barth villa on the map has had its calendar read since 10 December 2026.', '#5629', 0,
   $q$SELECT count(*) FILTER (WHERE p.as_of IS NULL OR p.as_of < timestamptz '2026-12-10 00:00+00') AS left_n, count(*) AS of_n
        FROM public.v_island_pin p WHERE p.kind = 'villa'$q$)
ON CONFLICT (key) DO NOTHING;
COMMIT;
