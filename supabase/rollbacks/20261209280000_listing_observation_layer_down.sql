begin;
DO $c$ BEGIN IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname IN ('listing-obs-backfill', 'listing-patterns'); END IF; END $c$;
DROP TRIGGER IF EXISTS trg_listing_snapshot_capture_ins ON public.marketplace_listings;
DROP TRIGGER IF EXISTS trg_listing_snapshot_capture_upd ON public.marketplace_listings;
DROP VIEW IF EXISTS public.v_listing_patterns_ranked, public.v_listing_layer_gauges;
DROP FUNCTION IF EXISTS public.listing_obs_backfill_next(int), public.listing_obs_backfill_fb(int), public.listing_obs_backfill_lots(text, int),
  public.listing_patterns_compute(text, double precision, int), public.trg_listing_snapshot_capture(),
  public.listing_outcome_from_ml(public.marketplace_listings, public.marketplace_listings),
  public.listing_snapshot_capture_row(public.marketplace_listings, text), public.listing_text_observe(text, text), public.listing_bucket(text, numeric);
DROP TABLE IF EXISTS public.listing_patterns, public.listing_obs_cursors, public.listing_embeddings, public.listing_observations,
  public.listing_reads, public.listing_outcomes, public.listing_snapshots, public.listing_observation_rules, public.listing_observation_types;
DROP FUNCTION IF EXISTS public.listing_snapshots_append_only();
commit;
