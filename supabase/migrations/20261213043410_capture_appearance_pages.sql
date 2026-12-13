-- The DDL in 20261213031954 committed. Its separate 400-row assessment timed out at
-- 9 seconds. Freeze exactly that page before filtering. Keep each ten-row slice
-- in its own psql statement and transaction. A rerun skips every assessed receipt.
-- The driver changes no source images, arrival clocks, stages or jobs.
SET statement_timeout = '9s';
SET lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_trigger
                  WHERE tgrelid='public.capture_upload_status'::regclass
                    AND tgfoid='public.capture_upload_appearance()'::regprocedure
                    AND tgenabled IN ('A','O')) THEN
    RAISE EXCEPTION 'Missing live receipt assessor';
  END IF;
END $guard$;

CREATE TEMP TABLE capture_appearance_pages AS
SELECT image_id, row_number() OVER (ORDER BY created_at, image_id) AS ordinal
FROM (
  SELECT image_id, created_at FROM public.capture_upload_status
  WHERE created_at >= timestamptz '2026-12-08 15:03:51+00' AND created_at < timestamptz '2026-12-13 03:20:00+00'
  ORDER BY created_at DESC, image_id LIMIT 400
) fixed;

-- Process arrivals in order. Concurrent receipt progress wins over an assessment.
-- Emit only integer offsets in the SQL text. No private source keys in the plan.
SELECT format($stmt$
DO $page$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT image_id FROM pg_temp.capture_appearance_pages
    WHERE ordinal BETWEEN %s AND %s ORDER BY ordinal
  LOOP
    UPDATE public.capture_upload_status s SET appearance_basis = 'assess'
    WHERE s.image_id = r.image_id AND s.appearance_id IS NULL AND s.appearance_basis IS NULL;
  END LOOP;
END $page$;
$stmt$, min(ordinal), max(ordinal))
FROM pg_temp.capture_appearance_pages
GROUP BY (ordinal-1)/10 ORDER BY min(ordinal)
\gexec

DROP TABLE pg_temp.capture_appearance_pages;
RESET lock_timeout;
RESET statement_timeout;
