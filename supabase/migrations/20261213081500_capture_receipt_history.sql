-- Reuse the live private upload assessor on a finite earlier generation of
-- receipts. The June path scheme is different. The newest page was already
-- assessed by 20261213043410. No source photo, stage, clock, vehicle, role,
-- storage object or grant changes. No scheduled job.
--
-- Do not create a second root where a file library already carries this SHA.
-- A client-reported SHA and a Storage ETag are different evidence. Without a
-- trusted comparison of the bytes, leave those historical receipts as they are.
-- This check is confined to the fixed, already received population. A client
-- cannot submit a hash to this migration or query another user's receipts.
-- Each ten-row page commits separately. Replaying only visits unassessed rows.
-- To stop, cancel between pages. No ledger entries are deleted on rollback.
SET statement_timeout = '9s';
SET lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
    WHERE t.tgrelid='public.capture_upload_status'::regclass
      AND t.tgfoid='public.capture_upload_appearance()'::regprocedure
      AND t.tgenabled IN ('A','O') AND p.prosecdef
      AND md5(p.prosrc)='378cca451799f52cb13352206ca0d284'
  ) THEN RAISE EXCEPTION 'check the current iPhone receipt assessor'; END IF;
END $guard$;

CREATE TEMP TABLE earlier_capture_receipts AS
SELECT image_id, created_at, row_number() OVER (ORDER BY created_at, image_id) AS ordinal
FROM public.capture_upload_status
WHERE created_at >= timestamptz '2026-10-01 00:00:00+00'
  AND created_at < timestamptz '2026-12-08 15:03:51+00'
  AND appearance_id IS NULL AND appearance_basis IS NULL
ORDER BY created_at, image_id LIMIT 5653;
DO $$ BEGIN
  IF EXISTS (SELECT FROM pg_temp.earlier_capture_receipts WHERE ordinal > 5652) THEN
    RAISE EXCEPTION 'earlier iPhone receipt population exceeds observed bound';
  END IF;
END $$;
CREATE UNIQUE INDEX ON earlier_capture_receipts(ordinal);

-- Only ordinals enter the emitted SQL. A changed receipt wins over this replay.
SELECT format($stmt$
DO $page$
DECLARE
  r record;
  basis text;
BEGIN
  FOR r IN
    SELECT p.image_id, p.created_at, split_part(s.storage_path,'/',4) digest
    FROM pg_temp.earlier_capture_receipts p
    JOIN public.capture_upload_status s USING(image_id, created_at)
    WHERE p.ordinal BETWEEN %s AND %s AND s.appearance_id IS NULL AND s.appearance_basis IS NULL
    ORDER BY p.ordinal FOR UPDATE OF s
  LOOP
    IF r.digest ~ '^[0-9a-f]{64}$' THEN
      -- Share the lock of the service's exact-file intake.
      PERFORM pg_advisory_xact_lock(hashtextextended('identity-first-sha:' || r.digest, 0));
      IF EXISTS (SELECT FROM public.image_identities WHERE content_hash_sha256 = r.digest) THEN
        CONTINUE;
      END IF;
    END IF;
    UPDATE public.capture_upload_status s SET appearance_basis='assess'
      WHERE s.image_id=r.image_id AND s.created_at=r.created_at
        AND s.appearance_id IS NULL AND s.appearance_basis IS NULL
      RETURNING s.appearance_basis INTO basis;
    IF FOUND AND (basis IS NULL OR basis IN ('assess','projection_error','identity_race')) THEN
      RAISE EXCEPTION 'receipt assessment did not settle. Recheck before retrying this page.';
    END IF;
  END LOOP;
END $page$;
$stmt$, min(ordinal), max(ordinal))
FROM pg_temp.earlier_capture_receipts
GROUP BY (ordinal-1)/10 ORDER BY min(ordinal)
\gexec

DROP TABLE pg_temp.earlier_capture_receipts;
RESET lock_timeout;
RESET statement_timeout;
