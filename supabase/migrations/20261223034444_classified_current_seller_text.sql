-- Read the public report for the same Craigslist offer the price came from.
-- Revert with supabase/rollbacks/20261223034444_classified_current_seller_text_down.sql
-- Reader only. No listing, feed, saved search, access or price changes.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $patch$
DECLARE
  target regprocedure := 'public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean, timestamptz, boolean)'::regprocedure;
  initial constant text := 'f17d6537652bf3a39c703b21aa7e9929';
  expected constant text := 'ddc5feae988150d4aef9a24b1750708a';
  original text;
  replacement text;
  masking text;
  terms text;
  previous_acl aclitem[];
  previous_owner oid;
  settings constant text[] := ARRAY['search_path=pg_catalog, public', 'plan_cache_mode=force_custom_plan'];
BEGIN
  SELECT p.prosrc, p.proacl, p.proowner INTO STRICT original, previous_acl, previous_owner
  FROM pg_proc p JOIN pg_language l ON p.prolang = l.oid
  WHERE p.oid = target AND l.lanname = 'plpgsql' AND p.provolatile = 's'
    AND NOT p.prosecdef AND p.prokind = 'f' AND p.proretset AND p.proconfig = settings;
  IF md5(original) = expected THEN RETURN; END IF;
  IF md5(original) IS DISTINCT FROM initial THEN
    RAISE EXCEPTION 'Classified reader has changed. Check its current text before patching.';
  END IF;

  replacement := original;
  replacement := replace(replacement,
    $before$      s.display_price AS ad_ask, v.listing_title AS headline,
      CASE WHEN v.description_generated_at IS NULL THEN v.description END AS description$before$,
    $after$      s.display_price AS ad_ask, seller.headline, seller.description, capture.bound$after$);
  replacement := replace(replacement,
    $before$      SELECT x.event_id, x.witnessed_at FROM public.classified_asks_live x$before$,
    $after$      SELECT x.event_id, x.witnessed_at, x.observation_id FROM public.classified_asks_live x$after$);
  replacement := replace(replacement,
    $before$    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = s.vehicle_id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.display_price
      LIMIT 1
    ) e ON true
    JOIN LATERAL (
      SELECT x.id, x.listing_title, x.description, x.description_generated_at
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.display_price
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
      LIMIT 1
    ) v ON true
    WHERE s.classified
      AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
        OR concat_ws(' ',v.listing_title, left(v.description, 20000)) ~* '\y(runs|running|drives|starts)\y')$before$,
    $after$    -- The writer can reuse an observation when post ID, words and structured
    -- fields are unchanged. A new snapshot ID alone does not mean new text.
    -- The folded ask and the active event must name the SAME public report.
    LEFT JOIN LATERAL (
      SELECT nullif(o.content_text, '') AS body, o.source_identifier
      FROM public.vehicle_observations o
      WHERE s.discovery_source = 'craigslist' AND o.id = f.observation_id
        AND o.vehicle_id = s.vehicle_id
        AND o.source_id = (SELECT source.observation_source_id FROM public.classified_ask_sources source
                           WHERE source.source_platform = 'craigslist' AND source.admitted)
        AND o.source_url = s.listing_url
        AND o.kind = 'listing' AND o.extraction_method = 'html_parse' AND o.is_superseded IS FALSE
        AND o.subject_type = 'vehicle' AND (o.subject_id IS NULL OR o.subject_id = o.vehicle_id)
        AND coalesce(o.structured_data->>'subject_type','vehicle') = 'vehicle'
        AND o.structured_data->'listing_asking_price' = to_jsonb(s.display_price)
        AND o.observed_at <= f.witnessed_at AND f.witnessed_at <= now() AND o.ingested_at <= now()
        AND public.observation_is_public(o.kind, o.structured_data)
      LIMIT 1
    ) report ON true
    JOIN LATERAL (
      SELECT x.id, x.listing_title, x.description, x.description_generated_at
      FROM public.vehicles x
      WHERE x.id = s.vehicle_id AND x.is_public IS TRUE AND x.deleted_at IS NULL
        AND x.merged_into_vehicle_id IS NULL AND x.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND x.is_for_sale IS TRUE AND x.asking_price = s.display_price
        -- Preserve the case of the opaque Craigslist /view token.
        AND CASE WHEN s.discovery_source = 'craigslist' THEN
          regexp_replace(x.listing_url, '^https://www\.', 'https://') =
          regexp_replace(s.listing_url, '^https://www\.', 'https://')
          ELSE public.canonical_listing_url(x.listing_url) = public.canonical_listing_url(s.listing_url) END
        -- Check the matching words before fetching an event for every card
        -- in an all-years search. The event must still confirm the report.
        AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
          OR CASE WHEN s.discovery_source = 'craigslist' AND f.observation_id IS NOT NULL
            THEN left(report.body, 20000)
            ELSE concat_ws(' ', x.listing_title, CASE WHEN x.description_generated_at IS NULL THEN left(x.description, 20000) END)
          END ~* '\y(runs|running|drives|starts)\y')
      LIMIT 1
    ) v ON true
    JOIN LATERAL (
      SELECT a.id, a.event_status, a.source_listing_id,
        a.metadata->>'observation_id' AS origin, a.metadata->>'snapshot_id' AS snapshot
      FROM public.vehicle_events a
      WHERE a.id = f.event_id AND a.vehicle_id = v.id AND a.event_type = 'listing'
        AND a.source_platform = s.discovery_source AND a.source_url = s.listing_url
        AND a.event_status = 'active' AND a.ended_at IS NULL AND a.sold_at IS NULL
        AND a.current_price = s.display_price
      LIMIT 1
    ) e ON true
    -- A missing, private or superseded report must not resurrect old vehicle
    -- prose. Keep the prior reader only for ads without a capture pointer.
    CROSS JOIN LATERAL (
      SELECT s.discovery_source = 'craigslist' AND
        (f.observation_id IS NOT NULL OR e.origin IS NOT NULL OR e.snapshot IS NOT NULL) AS bound
    ) capture
    CROSS JOIN LATERAL (
      SELECT CASE WHEN NOT capture.bound THEN v.listing_title END AS headline,
        CASE WHEN capture.bound THEN
               CASE WHEN f.observation_id::text = e.origin AND report.source_identifier = e.source_listing_id
                    THEN report.body END
             WHEN v.description_generated_at IS NULL THEN v.description END AS description
      OFFSET 0
    ) seller
    WHERE s.classified
      AND (NOT (coalesce(p_require_running, false) OR coalesce(p_require_driving, false))
        OR NOT capture.bound OR seller.description IS NOT NULL)$after$);
  replacement := replace(replacement,
    $before$      ep.page_id, coalesce(ep.post_id,ep.page_id) AS native_id,$before$,
    $after$      ep.page_id, coalesce(ep.post_id,ep.page_id) AS native_id, ep.bound, (nullif(btrim(ep.description),'') IS NOT NULL) AS has_body,$after$);
  replacement := replace(replacement,
    $before$    WHERE ep.page_id IS NOT NULL$before$,
    $after$    WHERE ep.page_id IS NOT NULL
      -- The ask may buy two vehicles while the running claim describes
      -- only one. Compare the explicit package amount. A different amount
      -- for a pair or optional parts does not invalidate the single ask.
      AND CASE WHEN strpos(ad.words, '$') = 0 THEN true
          WHEN ad.words ~* '\y(?:package deal|for both)\y'
           AND ad.words ~* '\y(?:sell (?:them )?separately|pair or separate|both (?:cars|vehicles|trucks)|two [[:alnum:] -]{1,48} for sale)\y'
          THEN NOT EXISTS (
            SELECT FROM regexp_matches(ad.words,
              '(?i)(?:\ypackage deal[[:space:]:-]*[$] *((?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8}))(?:[.]00)?\y(?![,.][0-9])'
              '|[$] *((?:[0-9]{1,3}(?:,[0-9]{3}){1,2}|[0-9]{3,8}))(?:[.]00)?(?: +obo)? +for both\y)', 'g') AS cost(part)
            WHERE replace(coalesce(cost.part[1], cost.part[2]), ',', '')::numeric = ep.ad_ask
          )
          ELSE true END$after$);
  replacement := replace(replacement,
    $before$        THEN 'vehicles.listing_title' ELSE 'vehicles.description' END AS cited_from$before$,
    $after$        THEN 'vehicles.listing_title'
        WHEN i.bound THEN 'vehicle_observations.content_text'
        ELSE 'vehicles.description' END AS cited_from,
      CASE WHEN i.bound THEN i.has_body END AS has_capture_text$after$);
  replacement := replace(replacement,
    $before$      ep.driving, ep.terms, ep.repair, ep.caution,$before$,
    $after$      ep.driving, ep.terms, ep.repair, ep.caution, ep.has_capture_text,$after$);
  replacement := replace(replacement,
    $before$    c.condition_text_present,$before$,
    $after$    coalesce(c.has_capture_text, c.condition_text_present),$after$);
  -- Move the two existing expressions intact. A wide price range can
  -- encounter many more seller reports than qualifying running vehicles.
  masking := substring(replacement FROM strpos(replacement, $anchor$    CROSS JOIN LATERAL (
      -- Mask just$anchor$)
      FOR strpos(replacement, $anchor$    ) reported
$anchor$) + length($anchor$    ) reported
$anchor$) - strpos(replacement, $anchor$    CROSS JOIN LATERAL (
      -- Mask just$anchor$));
  terms := substring(replacement FROM strpos(replacement, '      -- A listing can have')
      FOR strpos(replacement, ' AS caution') + length(' AS caution')
        - strpos(replacement, '      -- A listing can have'));
  replacement := replace(replacement,
    terms || E',\n',
    E'      ad.words AS seller_words,\n');
  replacement := replace(replacement,
    masking || '    WHERE ep.page_id IS NOT NULL',
    '    WHERE ep.page_id IS NOT NULL');
  replacement := replace(replacement,
    'i.driving, i.terms, i.repair, i.caution,',
    'i.driving, i.seller_words,');
  replacement := replace(replacement,
    'ep.driving, ep.terms, ep.repair, ep.caution,',
    'ep.driving, ep.seller_words,');
  replacement := replace(replacement,
    $step$  cand AS MATERIALIZED (
    SELECT c.*, ARRAY[upper(c.make),upper(c.model)] AS model_key
    FROM candidates c
    WHERE c.copy = 1 AND c.same_page = 1 AND (NOT c.classified OR NOT coalesce(p_require_running, false) OR c.claim IS NOT NULL)
      AND (NOT coalesce(p_require_driving, false) OR c.claim IS NOT NULL AND c.driving IS NOT NULL)
      AND (NOT coalesce(p_exclude_needs_work, false) OR c.repair IS NULL)
  ),
$step$,
    $step$  qualified AS MATERIALIZED (
    SELECT c.*, c.display_price AS ad_ask, ARRAY[upper(c.make),upper(c.model)] AS model_key
    FROM candidates c
    WHERE c.copy = 1 AND c.same_page = 1 AND (NOT c.classified OR NOT coalesce(p_require_running, false) OR c.claim IS NOT NULL)
      AND (NOT coalesce(p_require_driving, false) OR c.claim IS NOT NULL AND c.driving IS NOT NULL)
  ),
  -- Attach price terms and repair quotes only to the listings that survive
  -- identity, copy and condition checks. Keep the repair filter before totals.
  cand AS MATERIALIZED (
    SELECT ep.*, detail.*
    FROM qualified ep
    CROSS JOIN LATERAL (SELECT ep.seller_words AS words) ad
$step$ || masking || $step$    CROSS JOIN LATERAL (
      SELECT
$step$ || terms || $step$
      OFFSET 0
    ) detail
    WHERE NOT coalesce(p_exclude_needs_work, false) OR detail.repair IS NULL
  ),
$step$);
  IF md5(replacement) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected seller evidence body';
  END IF;

  EXECUTE replace(pg_get_functiondef(target), original, replacement);
  IF NOT EXISTS (
    SELECT FROM pg_proc p WHERE p.oid = target AND p.prosrc = replacement
      AND p.proconfig = settings AND p.provolatile = 's' AND NOT p.prosecdef
      AND p.proowner = previous_owner AND p.proacl IS NOT DISTINCT FROM previous_acl
  ) THEN RAISE EXCEPTION 'Reader or access changed unexpectedly'; END IF;
END
$patch$;
COMMIT;
