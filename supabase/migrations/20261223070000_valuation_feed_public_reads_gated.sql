-- The valuation feed and mv_finds stop answering the public key; the popups read estimates through a gated view.
--
-- vehicle_valuation_feed and mv_finds are materialized views. Row-level security does not apply to one, and Supabase's
-- default privileges had granted anon and authenticated everything on both, so each served private cars. Measured
-- 2026-12-22 with the public key on 100 sampled is_public = false cars: vehicles returned 0 rows,
-- vehicle_valuation_feed 95 (43 with a VIN, 38 with a city, 53 with an asking price, 54 with an estimate), mv_finds 17.
--
-- What changes:
--   * all grants to PUBLIC, anon and authenticated are revoked on vehicle_valuation_feed, mv_finds, and the two
--     caller-run views over the feed, vehicle_search_feed and feed_event_items. service_role keeps its grants.
--   * vehicle_feed_estimates (new view): the feed's nine estimate and deal columns, for a car that is public and not
--     deleted, or that the caller is tied to (vehicle_viewer_tied). It runs as its owner because the caller can no
--     longer read the feed; anon and authenticated hold SELECT only.
--   * popup_vehicle_intel(uuid), popup_model_intel and popup_make_intel read that view. Each live body is edited where
--     it names the feed and nowhere else, so an edit made outside the repository is kept; the migration refuses when a
--     body does not name the feed the expected number of times.
--   * private_row_probes gets both matviews, so private-row-exposure-watch (hourly) fails if a grant comes back.
-- Consumers checked 2026-12-22: feed-query and system-health-monitor use the service key; hero_deals, hero_finds and
--   nuke_estimate_current are SECURITY DEFINER; feed_public_page_read is granted to neither role; no web or iOS source
--   reads the four relations; 24 h of edge logs show no successful read of them with the public key except the probes.
-- Unchanged: every row, every refresh job, mv_vehicle_search_feed (public cars only by definition).
-- Contract: supabase/sql/test_valuation_feed_public_reads_gated.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE VIEW public.vehicle_feed_estimates AS
SELECT f.vehicle_id, f.nuke_estimate, f.nuke_estimate_low, f.nuke_estimate_high, f.nuke_estimate_confidence,
       f.estimate_model, f.deal_score, f.deal_score_label, f.deal_gate_reason
  FROM public.vehicle_valuation_feed f
 WHERE EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = f.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL)
    OR public.vehicle_viewer_tied(f.vehicle_id);
REVOKE ALL ON public.vehicle_feed_estimates FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_feed_estimates TO anon, authenticated, service_role;
COMMENT ON VIEW public.vehicle_feed_estimates IS
  'Estimate and deal columns of vehicle_valuation_feed, one row per car the caller may see: public and not deleted, or the caller is tied to it. The feed itself is service-only.';

DO $r$
DECLARE r record; def text; n int;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('public.popup_vehicle_intel(uuid)', 1), ('public.popup_model_intel(text,text)', 2),
                                 ('public.popup_make_intel(text)', 1)) x(sig, reads) LOOP
    def := pg_get_functiondef(r.sig::regprocedure);
    n := regexp_count(def, '(FROM|JOIN) (public\.)?vehicle_valuation_feed f\M');
    IF n = 0 AND regexp_count(def, '(FROM|JOIN) public\.vehicle_feed_estimates f\M') = r.reads THEN CONTINUE; END IF;
    IF n <> r.reads THEN
      RAISE EXCEPTION '% names the feed % times, expected %; review its live body', r.sig, n, r.reads;
    END IF;
    EXECUTE regexp_replace(def, '(FROM|JOIN) (public\.)?vehicle_valuation_feed f\M', '\1 public.vehicle_feed_estimates f', 'g');
  END LOOP;
END $r$;

REVOKE ALL ON public.vehicle_valuation_feed, public.mv_finds, public.vehicle_search_feed, public.feed_event_items
  FROM PUBLIC, anon, authenticated;

DO $w$
BEGIN
  IF to_regclass('public.private_row_probes') IS NOT NULL THEN
    INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note)
    VALUES (36, 'vehicle_valuation_feed', 'vehicle_id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'the feed matview is service-only; its private cars must not answer the public key (20261223070000)'),
           (37, 'mv_finds', 'vehicle_id', 'vehicle', 'vehicle_id', 'profile-backfill',
            'the finds matview is service-only; its private cars must not answer the public key (20261223070000)')
    ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;
  END IF;
END $w$;

COMMIT;
