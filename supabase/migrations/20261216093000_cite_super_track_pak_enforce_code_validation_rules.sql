-- Super Track Pak / Dana 60 (d70a77b7): a readable source now supports the rule, so it is cited and re-enabled.
-- It was disabled by 20261216090000 only because no source read then supported it.
-- Every code_validation_rules row is then cited, so the table is registered enforced.
-- Reference data only: no vehicle, listing or extraction row is touched.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

UPDATE public.code_validation_rules
   SET citation = 'https://web.de/magazine/auto/1971-plymouth-gtx-beinhaltet-a34-paket-42255648 (read 2026-12-16, secondary): "Das A34 Super Track Pak war eine der begehrtesten Optionen für Performance-Enthusiasten der frühen 1970er Jahre. Es beinhaltete ein Dana-60-Differenzial mit Sure Grip-Technologie und einer Übersetzung von 4.10:1, was für eine optimale Kraftübertragung sorgte."',
       provenance_kind = 'source_document',
       disabled_reason = NULL
 WHERE id = 'd70a77b7-d459-4dc4-acac-eb908d53b6f3'
   AND citation IS NULL
   AND disabled_reason LIKE 'Disabled: no source read supports it.%';

DO $$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM public.code_validation_rules WHERE citation IS NULL OR btrim(citation) = '';
  IF n <> 0 THEN RAISE EXCEPTION 'code_validation_rules still has % uncited rows', n; END IF;
  SELECT count(*) INTO n FROM public.code_validation_rules WHERE disabled_reason IS NOT NULL AND citation IS NULL;
  IF n <> 0 THEN RAISE EXCEPTION 'disabled rows without citation: %', n; END IF;
END $$;

SELECT public.register_reference_table('code_validation_rules', 'enforced', 'world_fact', 'citation',
  'enforced 2026-12-16: all 63 rows cited from readable sources; 10 contradicted rows are disabled with a reason and kept for audit, and the evaluators skip them.');

COMMIT;
