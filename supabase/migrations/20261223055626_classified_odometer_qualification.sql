-- Carry the exact native odometer warning beside the seller's condition
-- quote. Keep the saved search and 10-argument projection unchanged.
-- Revert with supabase/rollbacks/20261223055626_classified_odometer_qualification_down.sql
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $patch$
DECLARE
  signature constant text := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)';
  target regprocedure := signature::regprocedure;
  initial constant text := '67e343eb08e2f012821f4f1acc737054';
  expected constant text := '067b004c8f1b47a8d983999f528e9a0a';
  original text;
  replacement text;
  definition text := pg_get_functiondef(target);
  note text := obj_description(target, 'pg_proc');
  previous_acl text[];
  previous_owner oid;
  settings constant text[] := ARRAY['search_path=pg_catalog, public', 'plan_cache_mode=force_custom_plan'];
BEGIN
  SELECT p.prosrc, ARRAY(SELECT a::text FROM unnest(p.proacl) a ORDER BY 1), p.proowner
    INTO STRICT original, previous_acl, previous_owner
  FROM pg_proc p JOIN pg_language l ON p.prolang = l.oid
  WHERE p.oid = target AND l.lanname = 'plpgsql' AND p.provolatile = 's'
    AND NOT p.prosecdef AND p.prokind = 'f' AND p.proretset AND p.proconfig = settings;
  IF md5(original) = expected AND strpos(definition, 'negotiation_phrase text, concern_phrase text, odometer_phrases text[])') > 0 THEN RETURN; END IF;
  IF md5(original) IS DISTINCT FROM initial OR pg_get_userbyid(previous_owner) <> current_user
    OR length(definition)-length(replace(definition,original,'')) <> length(original)
    OR strpos(definition,'negotiation_phrase text, concern_phrase text)') = 0 THEN
    RAISE EXCEPTION 'Classified reader changed. Review before changing output.';
  END IF;

  replacement := original;
  replacement := replace(replacement,
    $before$      s.ad_ask, seller.headline, seller.description, capture.bound$before$,
    $after$      s.ad_ask, seller.headline, seller.description, capture.bound,
      CASE WHEN capture.bound AND seller.description IS NOT NULL THEN f.observation_id END AS report_id$after$);
  replacement := replace(replacement,
    $before$    SELECT ep.vehicle_id, ep.listing_event_id, ep.listing_status, ep.last_recorded_at,$before$,
    $after$    SELECT ep.vehicle_id, ep.listing_event_id, ep.listing_status, ep.last_recorded_at, ep.report_id,$after$);
  replacement := replace(replacement,
    $before$    SELECT i.vehicle_id, i.listing_event_id, i.listing_status, i.last_recorded_at,$before$,
    $after$    SELECT i.vehicle_id, i.listing_event_id, i.listing_status, i.last_recorded_at, i.report_id,$after$);
  replacement := replace(replacement,
    $before$      ep.driving, ep.seller_words, ep.has_capture_text,$before$,
    $after$      ep.driving, ep.seller_words, ep.has_capture_text, ep.report_id,$after$);
  replacement := replace(replacement,
    $before$  total AS MATERIALIZED (SELECT count(*) AS total_count FROM cand)$before$,
    $after$  total AS MATERIALIZED (SELECT count(*) AS total_count FROM cand),
  -- Page first. The retained-attribute check reads the original capture,
  -- which is unnecessary for rows outside the requested page.
  page AS MATERIALIZED (
    SELECT c.* FROM cand c
    ORDER BY
      CASE WHEN p_sort = 'newest' AND c.listing_clock_source IN
        ('vehicles.listing_posted_at','marketplace_listings.listing_created_at','vehicle_events.metadata.listing_posted_at')
        THEN c.listing_started_at END DESC NULLS LAST,
      CASE WHEN p_sort = 'lowest' THEN c.ad_ask END,
      c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id
    LIMIT least(greatest(coalesce(p_limit, 100), 1), 500)
    OFFSET greatest(coalesce(p_offset, 0), 0)
  )$after$);
  replacement := replace(replacement,
    $before$    c.vehicle_id, c.year, c.make, c.model, c."trim", c.mileage,$before$,
    $after$    c.vehicle_id, c.year, c.make, c.model, c."trim",
    CASE WHEN c.has_capture_text IS NULL THEN c.mileage
         WHEN meter.evidence->'value'=to_jsonb(c.mileage)
          AND meter.listed=to_jsonb(c.mileage)
          AND meter.evidence->'odometer_broken'='false'::jsonb
          AND meter.evidence->'odometer_rolled_over'='false'::jsonb
          AND note.words IS NULL THEN c.mileage END,$after$);
  replacement := replace(replacement,
    $before$    CASE WHEN c.claim IS NOT NULL THEN c.driving END, c.terms, coalesce(c.repair, c.caution)
  FROM cand c
  JOIN cohort co ON co.model_key = c.model_key
  CROSS JOIN total t$before$,
    $after$    CASE WHEN c.claim IS NOT NULL THEN c.driving END, c.terms, coalesce(c.repair, c.caution),
    -- Keep source labels distinct from the separate condition quote, even
    -- when the ad also describes a repair. No free-form metadata leaves here.
    array_remove(ARRAY[
      CASE WHEN meter.evidence->'odometer_broken'='true'::jsonb
            AND lower(meter.broken)='odometer broken' THEN meter.broken END,
      CASE WHEN meter.evidence->'odometer_rolled_over'='true'::jsonb
            AND lower(meter.rolled)='odometer rolled over' THEN meter.rolled END,
      note.words
    ],NULL::text) AS odometer_phrases
  FROM page c
  JOIN cohort co ON co.model_key = c.model_key
  CROSS JOIN total t
  -- report_id comes only from the public, exact-post binding above, in the
  -- same statement snapshot. An absent witness never licenses a feed value.
  LEFT JOIN LATERAL (
    SELECT public.retained_craigslist_odometer_witness(o) AS evidence,
      o.structured_data->'mileage' AS listed,
      btrim(o.extraction_metadata#>>'{raw,attributes,raw,odometer_broken}') AS broken,
      btrim(o.extraction_metadata#>>'{raw,attributes,raw,odometer_rolled_over}') AS rolled
    FROM public.vehicle_observations o
    WHERE c.report_id IS NOT NULL AND o.id=c.report_id
      AND o.vehicle_id=c.vehicle_id AND o.source_identifier=c.native_id
      AND o.source_url=c.listing_url
    LIMIT 1
  ) meter ON true
  -- The checkbox can be clear while the seller calls the reading a guess.
  -- Match a bounded, literal qualification, never a number from the prose.
  LEFT JOIN LATERAL (
    SELECT substring(c.seller_words FROM '(?i)(?:^|[\n.!?;:,*][[:space:]]*)(?:- )?(?:the )?('
        '(?:(?:total|actual|true|original) )?(?:mileage|miles) (?:is |are )?(?:unknown|not known|exempt|unverified)'
          '(?:, reads [0-9]{1,3}k on the dash)?|'
        '(?:mileage: )?TMU|'
        'odometer (?:number is a (?:pure )?guess|(?:is )?(?:broken|inaccurate)|(?:has )?(?:stopped working|rolled over)|does(?: not|n[''’]t) work)|'
        'odometer (?:reads|says|shows) (?:[0-9]{1,3}(?:, ?[0-9]{3}){1,2}|[0-9]{1,7}) (?:probably rolled over|approx(?:imately)?)'
        ')(?=$|[[:space:]]*(?:[.,!?;:\n]|$|as the car\y))') AS words
    WHERE c.report_id IS NOT NULL
    OFFSET 0
  ) note ON true$after$);
  replacement := replace(replacement,
    $before$    c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id
  LIMIT least(greatest(coalesce(p_limit, 100), 1), 500)
  OFFSET greatest(coalesce(p_offset, 0), 0);$before$,
    $after$    c.feed_rank_score DESC NULLS LAST, c.listing_started_at DESC NULLS LAST, c.vehicle_id;$after$);
  IF md5(replacement) IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Unexpected odometer reader'; END IF;
  definition := replace(replace(definition,'negotiation_phrase text, concern_phrase text)','negotiation_phrase text, concern_phrase text, odometer_phrases text[])'),original,replacement);

  -- PostgreSQL requires recreation for a change to OUT columns. Only
  -- replace this read-only overload. RESTRICT protects any new dependencies.
  DROP FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) RESTRICT;
  EXECUTE definition;
  REVOKE ALL ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) FROM PUBLIC;
  GRANT EXECUTE ON FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean) TO anon, authenticated, service_role;
  EXECUTE format('COMMENT ON FUNCTION %s IS %L',signature,note);
  target := signature::regprocedure;
  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=replacement
      AND p.proconfig=settings AND p.provolatile='s' AND NOT p.prosecdef
      AND p.proowner=previous_owner
      AND ARRAY(SELECT a::text FROM unnest(p.proacl) a ORDER BY 1)=previous_acl
      AND obj_description(target,'pg_proc') IS NOT DISTINCT FROM note
  ) THEN RAISE EXCEPTION 'Classified reader or access changed unexpectedly'; END IF;
END
$patch$;
NOTIFY pgrst, 'reload schema';
COMMIT;
