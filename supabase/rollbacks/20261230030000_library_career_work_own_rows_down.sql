-- Reverse 20261230030000_library_career_work_own_rows: the view as 20261230021000 made it, where a shared car's other sessions show.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
CREATE OR REPLACE VIEW public.v_library_career_work WITH (security_invoker = true) AS
SELECT w.user_id,
       extract(year FROM w.session_date)::integer AS year,
       w.place_id,
       p.name AS place,
       p.area,
       count(*)::integer AS sessions,
       count(DISTINCT w.vehicle_id)::integer AS vehicles,
       array_agg(DISTINCT w.vehicle_id) AS vehicle_ids,
       min(w.session_date) AS first_day,
       max(w.session_date) AS last_day,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'own_photos'))::integer AS placed_by_own_photos,
       (count(*) FILTER (WHERE w.evidence #>> '{place,by}' = 'library_window'))::integer AS placed_by_library
  FROM public.work_sessions w
  LEFT JOIN public.library_places p ON p.place_id = w.place_id
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;
COMMENT ON COLUMN public.v_library_career_work.user_id IS NULL;
COMMIT;
