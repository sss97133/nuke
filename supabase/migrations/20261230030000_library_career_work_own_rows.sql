-- v_library_career_work: a signed-in person reads their own work and nobody else's.
--
-- Defect: the view left who sees what to row level security on work_sessions. Two of that table's SELECT policies also admit
-- sessions on a vehicle the caller owns or can reach, so on a shared car the view returned another person's days as rows
-- under that person's user_id, with place and area NULL (library_places is owner-only, so no place leaked). Read live
-- 2026-12-30 as signed-in users: a stranger got 0 rows; the owner of the one built map read 2,077 sessions, 2,076 theirs.
-- A career map that holds someone else's days is wrong before it is private.
-- Fix: the view keeps rows whose user_id is the caller. With no caller (service_role, jobs) it returns every person, as before.
-- Columns, grants and security_invoker are unchanged. Reads of work_sessions itself keep their policies.
-- Contract: supabase/sql/test_work_session_places.sql. Undo: supabase/rollbacks/20261230030000_library_career_work_own_rows_down.sql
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
 WHERE (SELECT auth.uid()) IS NULL OR w.user_id = (SELECT auth.uid())
 GROUP BY w.user_id, extract(year FROM w.session_date), w.place_id, p.name, p.area;

COMMENT ON COLUMN public.v_library_career_work.user_id IS 'The person whose work it is: the caller, for a signed-in reader.';
COMMIT;
