-- Record two live definitions edited on production after 20261224010000 and 20261224235830 were written, and one function
-- they need that no migration creates.
--
--   popup_vehicle_intel(uuid). Where a car has no supported cohort, its comparable sales now come straight from
--      public_eligible_sales_by_model_year; before, it listed every public car of that model year and then looked each
--      one up. The cohort branch and the output keys are unchanged. A comment's text is read once, not three times.
--   public_eligible_sales_by_model_year(text, integer, text[], uuid). Created here only if it is missing. It runs with
--      the owner's rights, as public_vehicles_by_model_year does and for the same reason (20261014052500), and it returns
--      only public, undeleted vehicles that have a sale date and a price.
--   retained_listing_property_result_matches(uuid, uuid, uuid). It reads the source, method and property once and calls
--      the one matcher that can accept a Bring a Trailer description or listing-field reading, instead of trying all six
--      in turn. Every other source still goes through all six, once the check below has passed.
--
-- Not compared: old and new answers of either function on production rows, and their speed. What reading the text shows:
--   retained_listing_property_result_matches now answers false first unless the caller's own row policies let it read
--      both observations and the result carries the property asked about. The older text read both rows through
--      viewer_text.observation, which has the owner's rights, so its six matchers could accept a row the caller cannot
--      read, and they did not look at the property argument.
--   popup_vehicle_intel's new branch uses the same public, sale, date and price conditions, word for word, as the cohort
--      branch, and the same make, year and model match as public_vehicles_by_model_year.
--
-- On production this writes nothing: a function whose md5 is already the recorded one is skipped. One that still has the
-- last migrated definition is brought to the recorded one. Anything else stops the file. The matcher has two starting
-- md5s: with and without the plan_cache_mode setting that 20261223060500_record_reader_plan_edits adds.
-- Contract: supabase/sql/test_record_popup_and_retained_match_readers.sql. Undo: supabase/sql/revert_20261225002500_record_popup_and_retained_match_readers.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
-- pg_get_functiondef qualifies a type name only when the search path does not reach it; the md5s depend on this path.
SET LOCAL search_path = "$user", public, extensions;

CREATE OR REPLACE FUNCTION pg_temp.swap_definition(p_fn text, p_from text, p_to text, p_definition text) RETURNS void
LANGUAGE plpgsql AS $swap$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
BEGIN
  IF v_now = p_to THEN RETURN; END IF;  -- already there: write nothing
  IF v_now IS DISTINCT FROM p_from AND NOT coalesce(v_now = ANY (string_to_array(p_from, ' ')), false) THEN
    RAISE EXCEPTION '% changed since this file was written (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  EXECUTE p_definition;
  IF md5(pg_get_functiondef(to_regprocedure(p_fn))) IS DISTINCT FROM p_to THEN
    RAISE EXCEPTION '% did not become the reviewed definition', p_fn;
  END IF;
END $swap$;

-- The function popup_vehicle_intel(uuid) calls. The grants are production's: the three API roles, not PUBLIC.
DO $create$
BEGIN
  IF to_regprocedure('public.public_eligible_sales_by_model_year(text,integer,text[],uuid)') IS NULL THEN
    EXECUTE $live$
CREATE OR REPLACE FUNCTION public.public_eligible_sales_by_model_year(p_make text, p_year integer, p_models text[], p_exclude_id uuid)
 RETURNS TABLE(id uuid, year integer, model text, thumbnail text, mileage integer, sold_on_key date)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  RETURN QUERY EXECUTE format(
    $q$SELECT v.id, v.year, v.model, v.primary_image_url AS thumbnail, v.mileage,
           coalesce(v.sale_date, v.bat_sale_date,
                    CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' AND pg_input_is_valid(left(v.auction_end_date, 10), 'date')
                         THEN left(v.auction_end_date, 10)::date END) AS sold_on_key
      FROM public.vehicles v
      WHERE lower(v.make) = lower(%L) AND v.year = %L::integer AND lower(v.model) = ANY (%L::text[])
        AND v.id <> %L::uuid
        AND v.is_public IS TRUE AND v.deleted_at IS NULL
        AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold'
          OR (v.created_at >= '2026-09-27 00:00:00+00'::timestamptz) IS NOT TRUE)
        AND (v.sale_date IS NOT NULL OR v.bat_sale_date IS NOT NULL OR v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}')
        AND (coalesce(v.sale_price_usd, v.sale_price) > 0 OR v.winning_bid > 0
          OR v.bat_sold_price > 0 OR v.sold_price > 0)$q$,
    p_make, p_year, p_models, p_exclude_id);
END
$function$
$live$;
    REVOKE ALL ON FUNCTION public.public_eligible_sales_by_model_year(text,integer,text[],uuid) FROM PUBLIC;
    GRANT EXECUTE ON FUNCTION public.public_eligible_sales_by_model_year(text,integer,text[],uuid) TO anon, authenticated, service_role;
  END IF;
  IF md5(pg_get_functiondef(to_regprocedure('public.public_eligible_sales_by_model_year(text,integer,text[],uuid)'))) <> 'b6d71ddbdf8fc0dd8e04ccf60b26e918' THEN
    RAISE EXCEPTION 'public_eligible_sales_by_model_year is not the reviewed definition';
  END IF;
END $create$;

SELECT pg_temp.swap_definition('public.popup_vehicle_intel(uuid)', '16d3ab982fb3513037b6759d56345dff', '23afb78361ef3348efb4bbeeef33fa9e', $live$
CREATE OR REPLACE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
-- popup_public_cohort_v1
  -- popup_comps_head_v1 (20261125234500)
  WITH ref AS MATERIALIZED (
    SELECT v.id, v.year, v.make, v.model
    FROM public.vehicles v
    WHERE v.id = p_vehicle_id AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), registry_scopes AS MATERIALIZED (
    SELECT p.subject_id, p.canonical_model, p.comparison_scope_basis, p.year_start, p.year_end
    FROM public.make_model_profiles p CROSS JOIN ref r
    WHERE p.comparison_scope_status = 'supported'
      AND p.grain = 'generation'
      AND lower(p.canonical_make) = lower(r.make)
      AND r.year BETWEEN p.year_start AND p.year_end
  ), supported_scopes AS MATERIALIZED (
    -- The viewed vehicle belongs to a scope when its model satisfies the scope's rule (registry_scopes already holds
    -- its make and model year). Same test as cohort_members(), made on this one row instead of by listing the cohort.
    SELECT p.* FROM registry_scopes p CROSS JOIN ref r
    WHERE lower(r.model) ~ (SELECT cr.pattern FROM public.cohort_scope_rule(p.subject_id) cr)
  ), canonical_candidates AS MATERIALIZED (
    SELECT cm.id, cm.canonical_model, cm.aliases
    FROM public.canonical_models cm CROSS JOIN ref r
    WHERE lower(cm.make) = lower(r.make)
      AND (cm.year_start IS NULL OR r.year >= cm.year_start)
      AND (cm.year_end IS NULL OR r.year <= cm.year_end)
      AND (lower(cm.canonical_model) = lower(r.model)
        OR lower(r.model) = ANY (SELECT lower(a) FROM unnest(cm.aliases) a))
  ), scope AS MATERIALIZED (
    SELECT r.*,
      (SELECT count(*) FROM supported_scopes) AS supported_scope_count,
      (SELECT count(*) FROM canonical_candidates) AS canonical_model_count,
      CASE WHEN (SELECT count(*) FROM supported_scopes) = 1
        THEN (SELECT subject_id FROM supported_scopes) END AS subject_id,
      CASE WHEN (SELECT count(*) FROM canonical_candidates) = 1
        THEN (SELECT canonical_model FROM canonical_candidates) END AS canonical_model,
      CASE WHEN (SELECT count(*) FROM canonical_candidates) = 1
        THEN (SELECT aliases FROM canonical_candidates) END AS aliases
    FROM ref r
  ), eligible AS MATERIALIZED (
    -- W89A: Single-pass BitmapAnd scan for the model-year fallback branch via public_eligible_sales_by_model_year
    -- (eliminates 600-3,000+ random vehicles_pkey B-tree lookups per call); supported-scope branch unchanged.
    SELECT v.id, v.year, v.model, v.primary_image_url AS thumbnail, v.mileage,
           coalesce(v.sale_date, v.bat_sale_date,
                    CASE WHEN v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' AND pg_input_is_valid(left(v.auction_end_date, 10), 'date')
                         THEN left(v.auction_end_date, 10)::date END) AS sold_on_key
    FROM public.vehicles v
    WHERE v.id = ANY (ARRAY(
      SELECT m.vehicle_id
      FROM scope s CROSS JOIN LATERAL public.cohort_members_public(s.subject_id) m
      WHERE s.subject_id IS NOT NULL
    ))
      AND v.id <> p_vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND (v.sale_status = 'sold' OR v.auction_outcome = 'sold'
        OR (v.created_at >= '2026-09-27 00:00:00+00'::timestamptz) IS NOT TRUE)
      AND (v.sale_date IS NOT NULL OR v.bat_sale_date IS NOT NULL OR v.auction_end_date ~ '^\d{4}-\d{2}-\d{2}')
      AND (coalesce(v.sale_price_usd, v.sale_price) > 0 OR v.winning_bid > 0
        OR v.bat_sold_price > 0 OR v.sold_price > 0)
    UNION ALL
    SELECT m.id, m.year, m.model, m.thumbnail, m.mileage, m.sold_on_key
    FROM scope s CROSS JOIN LATERAL public.public_eligible_sales_by_model_year(
      s.make, s.year,
      ARRAY[lower(s.model)]
      || CASE WHEN s.canonical_model IS NOT NULL
           THEN ARRAY[lower(s.canonical_model)] || ARRAY(SELECT lower(a) FROM unnest(s.aliases) a)
           ELSE ARRAY[]::text[] END,
      p_vehicle_id
    ) m
    WHERE s.subject_id IS NULL AND s.year IS NOT NULL AND nullif(btrim(s.model), '') IS NOT NULL
  ), comps_head AS MATERIALIZED (
    -- popup_comps_head_v1: price the 48 newest members first. A member that passes has f.sold_on = sold_on_key, so
    -- when six of these pass they are the six the full pass below would return (same order, every member ahead of
    -- them priced); a member with no key can never pass. The full pass ran on every call before and priced every
    -- member (430 of a 2,931-member cohort).
    SELECT e.id, e.year, e.model, e.thumbnail, e.mileage, f.sold_amount AS sale_price, f.sold_on AS sale_date,
           f.sold_basis, f.sold_amount_from, f.platform, f.source_url,
           false AS condition_matched
    FROM eligible e
    JOIN public.vehicle_price_facts(ARRAY(SELECT id FROM eligible WHERE sold_on_key IS NOT NULL
                                          ORDER BY sold_on_key DESC, id LIMIT 48)) f
      ON f.vehicle_id = e.id
    WHERE f.sold_basis IS NOT NULL AND f.sold_amount > 0 AND f.sold_on IS NOT NULL
    ORDER BY f.sold_on DESC, e.id
    LIMIT 6
  ), comps AS MATERIALIZED (
    SELECT * FROM comps_head
    WHERE (SELECT count(*) FROM comps_head) = 6 OR (SELECT count(*) FROM eligible) <= 48
    UNION ALL
    SELECT * FROM (
      SELECT e.id, e.year, e.model, e.thumbnail, e.mileage, f.sold_amount AS sale_price, f.sold_on AS sale_date,
             f.sold_basis, f.sold_amount_from, f.platform, f.source_url,
             false AS condition_matched
      FROM eligible e
      JOIN public.vehicle_price_facts(ARRAY(SELECT id FROM eligible)) f ON f.vehicle_id = e.id
      WHERE f.sold_basis IS NOT NULL AND f.sold_amount > 0 AND f.sold_on IS NOT NULL
      ORDER BY f.sold_on DESC, e.id
      LIMIT 6
    ) full_pass
    WHERE (SELECT count(*) FROM comps_head) < 6 AND (SELECT count(*) FROM eligible) > 48
  )
  SELECT jsonb_build_object(
    'comment_evidence', (
      WITH source_page AS MATERIALIZED (
        SELECT c.id, c.auction_event_id, c.posted_at, c.is_seller, c.comment_type,
               c.external_identity_id, c.source_url, c.comment_text
        FROM public.auction_comments c
        JOIN public.auction_events_canonical e ON e.id = c.auction_event_id AND e.vehicle_id = c.vehicle_id
        JOIN public.vehicles v ON v.id = c.vehicle_id AND v.is_public IS TRUE
        WHERE c.vehicle_id = p_vehicle_id AND c.bid_amount IS NULL
          AND c.comment_type IS DISTINCT FROM 'bid' AND c.posted_at IS NOT NULL
          AND nullif(btrim(c.comment_text), '') IS NOT NULL
        ORDER BY c.posted_at DESC, c.id DESC LIMIT 21
      ), sources AS MATERIALIZED (
        SELECT * FROM source_page ORDER BY posted_at DESC, id DESC LIMIT 20
      ), atom_page AS MATERIALIZED (
        SELECT o.id, o.source_comment_id, ot.content_text, o.structured_data,
               o.confidence_score, o.observed_at, o.ingested_at, o.agent_model,
               o.extraction_method
        FROM public.vehicle_observations o
        JOIN sources c ON c.id = o.source_comment_id
        CROSS JOIN LATERAL (SELECT viewer_text.observation_text(o.id) AS content_text) ot
        WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'comment'::public.observation_kind
          AND o.is_superseded IS NOT TRUE AND o.observed_at = c.posted_at
          AND o.confidence_score BETWEEN 0 AND 0.6
          AND o.structured_data->'is_inferred' = 'true'::jsonb
          AND nullif(btrim(ot.content_text), '') IS NOT NULL
          AND strpos(c.comment_text, ot.content_text) > 0
        ORDER BY o.ingested_at DESC, o.id DESC LIMIT 201
      ), atoms AS MATERIALIZED (
        SELECT * FROM atom_page ORDER BY ingested_at DESC, id DESC LIMIT 200
      )
      SELECT jsonb_build_object(
        'source_limit', 20, 'atom_limit', 200,
        'sources_returned', (SELECT count(*) FROM sources),
        'atoms_returned', (SELECT count(*) FROM atoms),
        'sources_truncated', (SELECT count(*) > 20 FROM source_page),
        'atoms_truncated', (SELECT count(*) > 200 FROM atom_page),
        'scope', 'Latest 20 non-bid public source comments; at most 200 qualified atoms linked to those sources. Inferred source testimony, not verified vehicle facts.',
        'source_comments', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'comment_id', c.id, 'auction_event_id', c.auction_event_id,
            'posted_at', c.posted_at, 'source_url', c.source_url,
            'is_seller', c.is_seller, 'comment_type', c.comment_type,
            'author_identity_id', c.external_identity_id,
            'excerpt', left(c.comment_text, 1200),
            'excerpt_truncated', length(c.comment_text) > 1200,
            'processed', coalesce(p.llm_processed IS TRUE
              AND p.extraction_version = 'public_comment_atoms_v1', false),
            'extraction_version', p.extraction_version,
            'processed_at', p.processed_at
          ) ORDER BY c.posted_at DESC, c.id DESC)
          FROM sources c LEFT JOIN public.comment_claims_progress p ON p.comment_id = c.id
        ), '[]'::jsonb),
        'atoms', coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'observation_id', a.id, 'source_comment_id', a.source_comment_id,
            'quote', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.content_text ELSE public.text_redact_contact(a.content_text) END,
            'data', CASE WHEN (SELECT public.vehicle_viewer_tied(p_vehicle_id)) THEN a.structured_data ELSE public.jsonb_redact_contact(a.structured_data) END,
            'confidence', a.confidence_score, 'is_inferred', true,
            'observed_at', a.observed_at, 'ingested_at', a.ingested_at,
            'agent_model', a.agent_model, 'extraction_method', a.extraction_method
          ) ORDER BY a.ingested_at DESC, a.id DESC) FROM atoms a
        ), '[]'::jsonb)
      )
    ),
    'comment_intel', (
      SELECT jsonb_build_object(
        'sentiment', raw_extraction->'sentiment',
        'key_quotes', raw_extraction->'key_quotes',
        'expert_insights', raw_extraction->'expert_insights',
        'community_concerns', raw_extraction->'community_concerns',
        'price_sentiment', raw_extraction->'price_sentiment',
        'market_signals', raw_extraction->'market_signals',
        'seller_disclosures', raw_extraction->'seller_disclosures',
        'authenticity', raw_extraction->'authenticity_discussion',
        'overall_sentiment', overall_sentiment,
        'sentiment_score', sentiment_score,
        'comment_count', comment_count,
        'analyzed_at', discovered_at,
        'model_used', model_used,
        'prompt_version', prompt_version,
        'comments_analyzed', raw_extraction->'comments_analyzed',
        'quotes_dropped_not_verbatim', raw_extraction->'key_quotes_dropped_not_verbatim'
      )
      FROM comment_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    ),
    'description_intel', (
      SELECT jsonb_build_object(
        'red_flags', raw_extraction->'flags',
        'mods', raw_extraction->'mods',
        'work_history', raw_extraction->'work',
        'condition', raw_extraction->'cond',
        'condition_note', raw_extraction->'cond_note',
        'title_status', raw_extraction->'title',
        'owner_count', raw_extraction->'owners',
        'matching_numbers', raw_extraction->'matching',
        'documentation', raw_extraction->'docs',
        'option_codes', raw_extraction->'codes',
        'equipment', raw_extraction->'equip',
        'price_positive', raw_extraction->'price_pos',
        'price_negative', raw_extraction->'price_neg'
      )
      FROM description_discoveries
      WHERE vehicle_id = p_vehicle_id
      ORDER BY discovered_at DESC
      LIMIT 1
    ),
    'scores', (
      -- Estimate and deal come from the gated feed row (vehicle_valuation_feed, 20261202010100):
      -- the same model selection and deal gate the feed and hero deals use. Confidence is shown only
      -- when calibrated (v2: share of held-out sales within 20%); v1 confidence is not calibrated.
      SELECT jsonb_build_object(
        'nuke_estimate', f.nuke_estimate,
        'nuke_estimate_low', f.nuke_estimate_low,
        'nuke_estimate_high', f.nuke_estimate_high,
        'nuke_confidence', CASE WHEN f.estimate_model = 'v2' THEN f.nuke_estimate_confidence END,
        'estimate_model', f.estimate_model,
        'heat_score', v.heat_score,
        'deal_score', CASE WHEN f.deal_gate_reason IS NULL THEN f.deal_score END,
        'deal_score_label', CASE WHEN f.deal_gate_reason IS NULL THEN f.deal_score_label END,
        'deal_gate_reason', f.deal_gate_reason
      )
      FROM vehicles v
      LEFT JOIN public.vehicle_feed_estimates f ON f.vehicle_id = v.id
      WHERE v.id = p_vehicle_id
    ),
    'apparitions', COALESCE((
      SELECT jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.event_date DESC NULLS LAST)
      FROM (
        SELECT source_platform as platform, source_url as url,
               event_type, COALESCE(sold_at, ended_at, started_at) as event_date,
               COALESCE(final_price, current_price) as price
        FROM vehicle_events
        WHERE vehicle_id = p_vehicle_id
        ORDER BY COALESCE(sold_at, ended_at, started_at) DESC NULLS LAST
        LIMIT 10
      ) sub
    ), '[]'::jsonb),
    'recent_comps_scope', (
      SELECT jsonb_build_object(
        'method', CASE WHEN s.subject_id IS NOT NULL THEN 'supported_registered_cohort'
          WHEN s.year IS NULL OR nullif(btrim(s.model), '') IS NULL THEN 'blocked'
          WHEN s.canonical_model_count = 1 THEN 'same_year_canonical_model'
          ELSE 'same_year_exact_model' END,
        'subject_id', s.subject_id,
        'label', CASE WHEN s.subject_id IS NOT NULL
          THEN (SELECT p.year_start || '-' || p.year_end || ' ' || p.canonical_model FROM supported_scopes p)
          ELSE s.year::text || ' ' || coalesce(s.canonical_model, s.model) END,
        'basis', CASE WHEN s.subject_id IS NOT NULL
          THEN (SELECT comparison_scope_basis FROM supported_scopes)
          ELSE 'Same recorded model year; canonical aliases only when the canonical model resolves uniquely.' END,
        'fallback_reason', CASE WHEN s.subject_id IS NOT NULL THEN NULL
          WHEN s.year IS NULL THEN 'missing_model_year'
          WHEN nullif(btrim(s.model), '') IS NULL THEN 'missing_model'
          WHEN s.supported_scope_count > 1 THEN 'overlapping_supported_scopes'
          WHEN s.canonical_model_count > 1 THEN 'ambiguous_canonical_model'
          ELSE 'no_supported_registered_scope' END,
        'supported_scope_count', s.supported_scope_count,
        'condition_matched', false,
        'condition_note', 'Sold context only. Condition, restoration and build class have not been matched.',
        'sale_rule', 'vehicle_price_facts / vehicle_sale_basis',
        'date_rule', 'Recorded sold date required; ingest time is never a sale date.',
        'grain', 'one current recorded sale per public vehicle; not a historical transaction ledger'
      ) FROM scope s
    ),
    'recent_comps', COALESCE((
      SELECT jsonb_agg(to_jsonb(c) ORDER BY c.sale_date DESC, c.id) FROM comps c
    ), '[]'::jsonb)
  )
  WHERE EXISTS (SELECT 1 FROM ref)
  ) AS _sub(_val);
  RETURN _res;
END;
$function$
$live$);

SELECT pg_temp.swap_definition('public.retained_listing_property_result_matches(uuid,uuid,uuid)', 'fbce2c170df7a790c36b93b06d3f5e29 b0d152c1d813a287e1e27bc325f7328e', '115edf6755abb0e864e54ad0b559eebd', $live$
CREATE OR REPLACE FUNCTION public.retained_listing_property_result_matches(p_source uuid, p_property uuid, p_result uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '3s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  v_src_id uuid;
  v_src_method text;
  v_pk text;
  pr public.vehicle_observations;
  orw public.vehicle_observations;
  v_is_native boolean;
BEGIN
  -- w106a (2026-12-23): Single invoker-scoped PK check + direct dispatch by (source_id, extraction_method, property_key)
  -- avoids redundant Branch 1 joins and 5-way failed matcher fallthroughs on BaT description/identity projections.
  SELECT p.source_id, p.extraction_method, o.structured_data->>'property_key'
    INTO v_src_id, v_src_method, v_pk
  FROM public.vehicle_observations p
  JOIN public.vehicle_observations o ON o.id = p_result
  WHERE p.id = p_source AND o.property_id = p_property;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  -- Fast path 1: BaT html_description_capture (never satisfies Branch 1 or Craigslist/listing_identity)
  IF v_src_id = '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
     AND v_src_method = 'html_description_capture' THEN
    pr := viewer_text.observation(p_source);
    orw := viewer_text.observation(p_result);
    IF v_pk = 'year' THEN
      RETURN public.retained_description_year_matches(pr, orw);
    ELSIF v_pk IN ('make', 'model') THEN
      RETURN public.retained_description_identity_matches(pr, orw);
    ELSE
      RETURN public.retained_description_property_matches(pr, orw);
    END IF;
  END IF;

  -- Fast path 2: BaT html_match identity keys (never satisfy Branch 1's 6 powertrain/color keys)
  IF v_src_id = '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid
     AND v_src_method = 'html_match'
     AND v_pk IN ('year', 'make', 'model', 'vin') THEN
    RETURN public.retained_listing_identity_matches(
      viewer_text.observation(p_source),
      viewer_text.observation(p_result)
    );
  END IF;

  -- Branch 1 (fast projection branch for the 6 powertrain/color keys; compute native once)
  IF v_pk IN ('interior_color','exterior_color','engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') THEN
    pr := viewer_text.observation(p_source);
    v_is_native := (v_src_id <> '4cdc735c-f117-42f2-889f-ba33805639a5'::uuid)
                   AND public.retained_native_listing_source(pr);
    IF EXISTS(
      SELECT 1 FROM public.vehicle_observations o
      JOIN public.vehicle_observations p ON p.id=p_source
      JOIN public.vehicles v ON v.id=p.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
        AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      JOIN public.observation_sources s ON s.id=p.source_id AND (s.slug='bat' OR v_is_native)
      JOIN public.observation_properties r ON r.id=p_property AND r.namespace='core' AND r.deprecated_at IS NULL
      WHERE o.id=p_result AND o.id<>p.id AND o.source_observation_id=p.id AND o.property_id=r.id
        AND o.vehicle_id=p.vehicle_id AND o.source_id=p.source_id AND o.source_url=p.source_url
        AND (((p.kind='listing' OR (p.kind='sale_result' AND p.source_id='4cdc735c-f117-42f2-889f-ba33805639a5'::uuid AND public.observation_is_public(p.kind,p.structured_data))) AND p.extraction_method='html_match') OR v_is_native) AND p.is_superseded IS FALSE
        AND p.property_id IS NULL AND p.subject_type='vehicle' AND p.subject_id IS NULL
        AND (p.source_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$' OR v_is_native)
        AND p.confidence_score BETWEEN 0.6 AND 1 AND isfinite(p.ingested_at)
        AND (p.observed_at IS NULL OR isfinite(p.observed_at))
        AND o.kind='specification' AND o.is_superseded IS FALSE AND o.subject_type='vehicle' AND o.subject_id IS NULL
        AND o.extraction_method='retained_listing_property_projection_v1' AND o.observed_at=p.ingested_at
        AND o.raw_source_ref='vehicle_observations:'||p.id::text AND o.confidence_score BETWEEN 0 AND 0.6
        AND o.agent_cost_cents=0 AND o.content_hash IS NOT NULL
        AND r.property_key IN('interior_color','exterior_color','engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout') AND 'specification'=ANY(r.applies_to_kinds)
        AND o.source_identifier='retained_listing_'||r.property_key||'_v1:'||p.id::text
        AND o.structured_data->>'source_observation_id'=p.id::text
        AND o.structured_data->>'property_key'=r.property_key AND o.structured_data->>'claim_role'='listing_claim'
        AND o.structured_data->>'observed_at_basis'='source_testimony_recorded_at'
        AND o.structured_data->>'source_field'=CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
         WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END
        AND ((r.property_key IN('interior_color','exterior_color') AND o.structured_data->r.property_key=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
         WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)) OR
         (r.property_key IN('engine_configuration','engine_displacement_l','transmission_type','drivetrain_layout')
          AND o.structured_data->r.property_key=public.retained_powertrain_value(r.property_key,p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
         WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END))
          AND o.structured_data->'source_value'=p.structured_data->(CASE r.property_key WHEN 'exterior_color' THEN 'color' WHEN 'interior_color' THEN 'interior_color'
         WHEN 'transmission_type' THEN 'transmission' WHEN 'drivetrain_layout' THEN 'drivetrain' ELSE 'engine_size' END)
          AND o.structured_data->>'normalization_version'='retained_powertrain_v1'))
        AND o.structured_data->>'projection_version'='retained_listing_'||r.property_key||'_v1'
        AND o.structured_data->>'analysis_kind'='retained_listing_property_projection'
        AND (o.structured_data->>'source_recorded_at')::timestamptz=p.ingested_at
        AND (o.structured_data->>'source_observed_at')::timestamptz IS NOT DISTINCT FROM p.observed_at
        AND o.structured_data->'source_confidence_score'=to_jsonb(p.confidence_score)
        AND o.structured_data->>'source_extraction_method'=p.extraction_method
        AND o.structured_data->>'factory_configuration_status'='unknown'
        AND o.structured_data->>'current_configuration_status'='unknown'
        AND o.structured_data->'independent_source'='false'::jsonb
    ) THEN
      RETURN true;
    END IF;
  ELSE
    pr := viewer_text.observation(p_source);
  END IF;

  -- Branch 2 fallback for all remaining combinations (Craigslist, Mecum, native, non-BaT)
  orw := viewer_text.observation(p_result);
  RETURN (
    public.retained_description_property_matches(pr,orw)
    OR public.retained_listing_identity_matches(pr,orw)
    OR public.retained_craigslist_odometer_matches(pr,orw)
    OR public.retained_craigslist_year_matches(pr,orw)
    OR public.retained_description_year_matches(pr,orw)
    OR public.retained_description_identity_matches(pr,orw)
  );
END;
$function$
$live$);

COMMIT;
