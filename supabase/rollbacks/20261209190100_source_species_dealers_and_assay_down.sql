-- Clears the species set by 20261209190100 (only rows still carrying its 2026-12-09 evidence), drops the assay and removes it from the hourly watch.
BEGIN;
UPDATE public.observation_sources
   SET species = NULL, species_set = NULL, species_evidence = NULL, updated_at = now()
 WHERE slug IN ('111-motorcars','4-wheel-classics','advantage-auto-direct','affordable-classics','american-supercars','autosport-designs','bond-group-usa','cantech-automotive','city-of-cars','dna-autohaus','garage-kept-motors','hartek','hillbank-motorsports','motorcars-international','motor-vault','otto-markt','p1-motorcars','sweet-cars','tbtfw','the-shop-clubs','throttle-stop','worldwide-vintage-autos','crown-concepts','griots-motors','colombo-co','historics')
   AND species_evidence ->> 'examined_at' = '2026-12-09';
DO $cron$
DECLARE c text;
BEGIN
  SELECT command INTO c FROM cron.job WHERE jobname = 'cron-notice-risk-watch';
  IF c IS NOT NULL AND position('; SELECT public.assay_source_species_unlabelled()' in c) > 0 THEN
    PERFORM cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'cron-notice-risk-watch'),
                           command := replace(c, '; SELECT public.assay_source_species_unlabelled()', ''));
  END IF;
END
$cron$;
DROP FUNCTION IF EXISTS public.assay_source_species_unlabelled(interval, interval, boolean);
COMMIT;
