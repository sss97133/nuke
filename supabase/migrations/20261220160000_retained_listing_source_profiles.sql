-- data-backfill 2026-12-20: listing specification fields enter the retained property projection by profile rows.
-- Defect (rows): Cars & Bids listing observations (extraction_method cab_v2_api, confidence 0.85) carry colour,
-- interior colour, engine, gearbox, year, make, model and VIN as named fields; none ever reached
-- retained_listing_property_work. 1,039 Corvettes alone (2026-12-20).
-- Cause: admission was hard-coded. enqueue_retained_listing_properties, validate_retained_listing_property_source,
-- retained_listing_identity_*_matches and retained_listing_property_result_matches all admit BaT or
-- retained_native_listing_source(p), whose body named McCormick, Mecum and Barrett-Jackson by uuid and URL regex.
-- cars-and-bids also lacked 'specification' in observation_sources.supported_observations.
-- Fix: retained_listing_source_profiles holds (source, extraction method, URL pattern) rows. retained_native_listing_source
-- admits a stored row that matches an enabled profile (same trust floor 0.6, public vehicle, listing kind, stored tuple),
-- so every existing consumer of that function admits it with no other change. ingest-observation asks
-- retained_listing_profile_admits for sources without their own custody path. Sources whose base trust is under 0.6
-- (eBay 0.50, Craigslist 0.40, Barn Finds 0.55, Facebook listings 0.40-0.45) stay out by the trust rule, not by omission.
-- Existing rows heal through the standing sweep retained-listing-profile-enqueue, which calls the same enqueue.
-- Install paused: profiles land disabled and no sweep is scheduled. supabase-deploy.yml calls
-- activate_retained_listing_source_profiles() after it deploys ingest-observation, so no work row is queued for a
-- function that would refuse it.
-- Revert: UPDATE retained_listing_source_profiles SET enabled=false; unschedule the sweep.
SET lock_timeout = '3s';
SET statement_timeout = '110s';

CREATE TABLE IF NOT EXISTS public.retained_listing_source_profiles (
  source_slug       text NOT NULL,
  extraction_method text NOT NULL,
  url_pattern       text NOT NULL,
  basis             text NOT NULL,
  enabled           boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (source_slug, extraction_method)
);
COMMENT ON TABLE public.retained_listing_source_profiles IS 'Rule rows: a listing observation from this source and extraction method, at a URL matching url_pattern, may project its named structured fields (color, interior_color, engine_size, transmission, drivetrain, year, make, model, vin) through retained_listing_property_work. Read by retained_listing_profile_source (and so retained_native_listing_source). Added 2026-12-20 (data-backfill).';
COMMENT ON COLUMN public.retained_listing_source_profiles.source_slug IS 'observation_sources.slug.';
COMMENT ON COLUMN public.retained_listing_source_profiles.extraction_method IS 'vehicle_observations.extraction_method of the listing capture.';
COMMENT ON COLUMN public.retained_listing_source_profiles.url_pattern IS 'POSIX regex the listing source_url must match (anchored, no query).';
COMMENT ON COLUMN public.retained_listing_source_profiles.basis IS 'Why the extractor''s named fields are trusted as listing claims (sample, date).';
COMMENT ON COLUMN public.retained_listing_source_profiles.enabled IS 'false stops new admissions; rows already projected stay.';
COMMENT ON COLUMN public.retained_listing_source_profiles.created_at IS 'When the profile landed.';

INSERT INTO public.retained_listing_source_profiles (source_slug, extraction_method, url_pattern, basis, enabled) VALUES
  ('cars-and-bids', 'cab_v2_api', '^https://carsandbids[.]com/auctions/[A-Za-z0-9]+/[^/?#]+/?$',
   'C&B API listing capture, confidence 0.85, named spec fields from the publisher''s own fact table; 5 Corvette samples read 2026-12-20 (colour, interior, 6.2L V8, Manual, 17-character VIN)', false)
ON CONFLICT (source_slug, extraction_method) DO NOTHING;

UPDATE public.observation_sources
   SET supported_observations = array_append(supported_observations, 'specification')
 WHERE slug = 'cars-and-bids' AND NOT ('specification' = ANY (supported_observations));

CREATE OR REPLACE FUNCTION public.retained_listing_profile_source(p public.vehicle_observations)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 SELECT coalesce(EXISTS (
   SELECT FROM public.retained_listing_source_profiles f
   JOIN public.observation_sources s ON s.slug = f.source_slug AND s.id = p.source_id AND 'specification' = ANY (s.supported_observations)
   JOIN public.vehicle_observations q ON q.id = p.id
   JOIN public.vehicles v ON v.id = q.vehicle_id
   WHERE f.enabled AND s.slug NOT IN ('bat', 'mecum', 'barrett-jackson', 'mccormicks', 'craigslist')
     AND q.vehicle_id = p.vehicle_id AND q.source_id = p.source_id AND q.source_url = p.source_url AND q.kind = p.kind
     AND q.extraction_method = p.extraction_method AND q.structured_data = p.structured_data
     AND q.observed_at IS NOT DISTINCT FROM p.observed_at AND q.ingested_at = p.ingested_at
     AND q.confidence_score = p.confidence_score AND q.is_superseded IS FALSE
     AND p.extraction_method = f.extraction_method AND p.kind::text = 'listing' AND p.is_superseded IS FALSE
     AND p.property_id IS NULL AND p.subject_type = 'vehicle' AND p.subject_id IS NULL
     AND p.confidence_score BETWEEN 0.6 AND 1
     AND isfinite(p.ingested_at) AND p.ingested_at <= statement_timestamp()
     AND (p.observed_at IS NULL OR (isfinite(p.observed_at) AND p.observed_at <= statement_timestamp()))
     AND p.source_url ~ f.url_pattern
     AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'), false);
$function$;
COMMENT ON FUNCTION public.retained_listing_profile_source(public.vehicle_observations) IS 'True when the stored listing observation p matches an enabled retained_listing_source_profiles row (source, extraction method, URL pattern), with trust 0.6-1, a public vehicle and the stored tuple unchanged. Sources with their own custody path (bat, mecum, barrett-jackson, mccormicks, craigslist) never match. 2026-12-20.';

CREATE OR REPLACE FUNCTION public.retained_listing_profile_admits(p_source uuid)
 RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' SET statement_timeout TO '3s'
AS $function$
 SELECT coalesce((SELECT public.retained_listing_profile_source(o) FROM public.vehicle_observations o WHERE o.id = p_source), false);
$function$;
COMMENT ON FUNCTION public.retained_listing_profile_admits(uuid) IS 'ingest-observation asks this before projecting a listing observation from a source without its own custody path. 2026-12-20.';
REVOKE ALL ON FUNCTION public.retained_listing_profile_admits(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retained_listing_profile_admits(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.retained_listing_profile_source(public.vehicle_observations) FROM PUBLIC, anon, authenticated;

-- retained_native_listing_source: a profile match is a native source. Patched in place so its existing branches stay
-- byte-identical; the migration fails if the anchor moved.
DO $do$
DECLARE d text := pg_get_functiondef('public.retained_native_listing_source(public.vehicle_observations)'::regprocedure);
        anchor text := E'BEGIN\n -- mccormick_retained_identity_v1.';
BEGIN
  IF position('retained_listing_profile_source' IN d) > 0 THEN RETURN; END IF;
  IF position(anchor IN d) = 0 THEN RAISE EXCEPTION 'retained_native_listing_source anchor not found'; END IF;
  d := replace(d, anchor, E'BEGIN\n -- retained_listing_source_profiles (2026-12-20): profile rows admit sources without their own custody path.\n IF public.retained_listing_profile_source(p) THEN RETURN true; END IF;\n -- mccormick_retained_identity_v1.');
  EXECUTE d;
END $do$;

-- Standing sweep: existing listing observations of every enabled profile enter the same enqueue the insert trigger calls.
CREATE OR REPLACE FUNCTION public.retained_listing_profile_enqueue_tick(p_batch integer DEFAULT 400)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'retained-listing-profile-enqueue'; r record; v_cur jsonb; v_after text; v_ids uuid[];
        v_last text; v_seen int; v_queued int := 0; v_out jsonb := '{}'::jsonb; v_done boolean;
BEGIN
  IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'batch 1..500'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep, last_result) VALUES (c_sweep, '{}'::jsonb) ON CONFLICT DO NOTHING;
  SELECT coalesce(last_result, '{}'::jsonb) INTO v_cur FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  v_done := true;
  FOR r IN SELECT f.source_slug, f.extraction_method, s.id AS source_id FROM public.retained_listing_source_profiles f
             JOIN public.observation_sources s ON s.slug = f.source_slug WHERE f.enabled LOOP
    v_after := coalesce(v_cur->'after'->>(r.source_slug || '/' || r.extraction_method), '');
    SELECT array_agg(o.id) FILTER (WHERE o.extraction_method = r.extraction_method AND o.kind::text = 'listing' AND o.is_superseded IS FALSE),
           count(*), max(o.source_identifier)
      INTO v_ids, v_seen, v_last
      FROM (SELECT o.id, o.extraction_method, o.kind, o.is_superseded, o.source_identifier
              FROM public.vehicle_observations o
             WHERE o.source_id = r.source_id AND o.source_identifier > v_after
             ORDER BY o.source_identifier LIMIT p_batch) o;
    IF v_ids IS NOT NULL AND cardinality(v_ids) > 0 THEN
      v_queued := v_queued + public.enqueue_retained_listing_properties(v_ids);
    END IF;
    IF v_seen < p_batch THEN v_last := ''; ELSE v_done := false; END IF;
    v_out := jsonb_set(v_out, ARRAY[r.source_slug || '/' || r.extraction_method], to_jsonb(coalesce(v_last, '')));
  END LOOP;
  UPDATE public.standing_sweep_cursors
     SET last_result = jsonb_build_object('after', v_out, 'queued', v_queued),
         passes = passes + CASE WHEN v_done THEN 1 ELSE 0 END, updated_at = now()
   WHERE sweep = c_sweep;
  RETURN jsonb_build_object('queued', v_queued, 'after', v_out, 'pass_done', v_done);
END $function$;
COMMENT ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) IS 'Standing sweep: walks each enabled retained_listing_source_profiles source by source_identifier and hands listing observations to enqueue_retained_listing_properties (the same call the insert trigger makes). Idempotent: work rows are ON CONFLICT DO NOTHING. 2026-12-20.';

CREATE OR REPLACE FUNCTION public.activate_retained_listing_source_profiles()
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE v_n int;
BEGIN
  UPDATE public.retained_listing_source_profiles SET enabled = true WHERE NOT enabled;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  PERFORM cron.schedule('retained-listing-profile-enqueue', '* * * * *',
    $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.retained_listing_profile_enqueue_tick(200);$c$);
  PERFORM public.job_registry_register('retained-listing-profile-enqueue', 'data-backfill',
    'Hands listing observations of every enabled retained_listing_source_profiles source to enqueue_retained_listing_properties; standing sweep.',
    50000, 60, 0.2, interval '1 hour', 0.05, 'enqueue is capped at 500 ids and 5 s per call', 'data-backfill thread', false, 3,
    'supabase/migrations/20261220160000_retained_listing_source_profiles.sql');
  RETURN jsonb_build_object('profiles_enabled', v_n, 'sweep', 'retained-listing-profile-enqueue');
END $function$;
COMMENT ON FUNCTION public.activate_retained_listing_source_profiles() IS 'Called by supabase-deploy.yml after ingest-observation is deployed: enables the profile rows and schedules their standing enqueue sweep. Idempotent. 2026-12-20.';
REVOKE ALL ON FUNCTION public.activate_retained_listing_source_profiles() FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.retained_listing_profile_enqueue_tick(integer) FROM PUBLIC, anon, authenticated, service_role;
