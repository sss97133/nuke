-- A role's start date is what somebody said, or it is empty. It is never the day the row was typed.
--
-- Defect: organization_contributors.start_date had DEFAULT CURRENT_DATE, and no writer sends a date (web, phone, edge functions and
-- scripts, read 2026-12-30; the one trigger that does sends the date of the work). So 8 of 10 rows say the role began the day the row
-- was entered, which created_at already holds. The career map repeats that date beside photographed work days that begin years
-- earlier, and two web cards print it as the start.
-- Fix: no default. The eight dates that only repeat the entry day are cleared; the two that somebody gave stay.
-- Unknown stays unknown: the first photographed day at a place is on the career map and is a different claim, so it is not copied here.
-- ANALYZE: the need gauge (stack_coverage) reads the planner's statistics, and ten rows never trigger an automatic one.
-- Access does not change: ownershipService.ts asks whether today is on or after the start, which held for every row and holds when empty.
-- Contract: supabase/sql/test_role_start_is_said.sql. Undo: supabase/rollbacks/20261230083500_role_start_is_said_down.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.organization_contributors ALTER COLUMN start_date DROP DEFAULT;
UPDATE public.organization_contributors
   SET start_date = NULL
 WHERE start_date = (created_at AT TIME ZONE 'UTC')::date
   AND created_at < timestamptz '2026-12-30 08:35:00+00';
COMMENT ON COLUMN public.organization_contributors.start_date IS
  'When the role began, as somebody said it, or the date of the first work recorded for it. Empty when nobody said: never the day the row was typed (created_at).';
ANALYZE public.organization_contributors;

RESET lock_timeout;
RESET statement_timeout;
