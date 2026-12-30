-- Remove only descriptions matching 20261230113518. Keep later edits.
BEGIN;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';
LOCK TABLE public.job_governor_ledger IN SHARE UPDATE EXCLUSIVE MODE;

DO $docs$
DECLARE r record; prior text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('id', 'e69565ddf0d175aa09de6c5a5a3f4f22'),
    ('at', 'f8804ea6e74c17f3f8613fd83ef46531'),
    ('jobname', '929766655cac2981f7145212c2741155'),
    ('jobid', 'd5e5b981429f4258d93f4c175f6dacb9'),
    ('action', '6f325591b3269d39c63f0c1d3205e88a'),
    ('mode', '56a0287105e3db6cef685ad6a0112f65'),
    ('breaches', 'cbea17c7d4b6b248c8ebf7166e718063'),
    ('evidence', 'cc6b9dda363b6b97b654da6f297e75f9'),
    ('actor', '9b5bf86835ecb7a21748ef982c91e520'),
    ('reason', '675ff56058dfe12d144b15cc699dc8cf')
  ) AS fields(col, digest)
  LOOP
    SELECT col_description(a.attrelid, a.attnum) INTO STRICT prior
      FROM pg_attribute a
     WHERE a.attrelid = 'public.job_governor_ledger'::regclass
       AND a.attname = r.col AND NOT a.attisdropped;
    IF md5(prior) = r.digest THEN
      EXECUTE format('COMMENT ON COLUMN public.job_governor_ledger.%I IS NULL', r.col);
    END IF;
  END LOOP;
END $docs$;
COMMIT;
