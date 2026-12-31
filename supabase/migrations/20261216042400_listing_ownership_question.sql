-- Attach a source-keyed ownership date question to an exact live auction.
-- Rollback: supabase/rollbacks/20261216042400_listing_ownership_question_down.sql
-- Scoped to the existing public description history and current vehicle.
-- No writes to testimony, new attributes on vehicles, grants or role changes.
-- Contract: supabase/sql/test_listed_engine_reported_state.sql (PG17)
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 500 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.get_vehicle_specs(uuid)'::regprocedure))
        NOT IN ('ca3f1183d2b27871b3a1db576eaa6d9e','324b8c734589ab9b64cf38782f2d3838') THEN
    RAISE EXCEPTION 'get_vehicle_specs(uuid) changed. Rebuild on the current reader.';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH engine_grammar(pattern) AS (VALUES ($engine$^((replacement|rebuilt|refurbished|modified|supercharged|turbocharged|turbo|fuel[ -]injected|carbureted|numbers[ -]matching|matching[ -]numbers|dohc|sohc|ohv|ohc|flathead|big[ -]block|small[ -]block|hi[ -]po|high[ -]performance|a[ -]code)[ -]+)*([0-9]{1,4}([.][0-9]{1,3})?[ -]?(ci|cc|l|liters?|litres?|cubic[ -](inch|inches))([ -]+(hi[ -]po|high[ -]performance|coyote))?([ -]+(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))?|(v[ -]?(2|4|6|8|10|12|16)|inline[ -]?(3|4|5|6|three|four|five|six)|flat[ -]?(2|4|6|two|four|six)|straight[ -]?(4|6|8|four|six|eight)|single[ -]cylinder|twin[ -]cylinder|v[ -]twin))([ -]+engine)?$$engine$)),
  gate AS MATERIALIZED (
    SELECT v.* FROM public.vehicles v WHERE v.id = p_vehicle_id
      AND v.deleted_at IS NULL AND coalesce(v.listing_kind,'') <> 'non_vehicle_item'
      AND (v.is_public = true OR auth.uid() IN (v.user_id,v.owner_id,v.uploaded_by))
  ), fields(ord,label,fld) AS (VALUES
    (1,'VIN','vin'),(2,'Mileage','mileage'),(3,'Transmission','transmission'),
    (4,'Drivetrain','drivetrain'),(5,'Body','body_style'),(6,'Color','color'),
    (7,'Interior','interior_color'),(8,'Engine','engine_type'),(9,'Fuel','fuel_type'),
    (10,'Listed engine claim','engine_size')
  ), reports AS MATERIALIZED (
    SELECT c.*,o.source_id,o.observed_at,o.ingested_at,o.extraction_method,o.source_url,s.slug
    FROM public.vehicle_field_consensus c
    JOIN public.vehicle_observations o ON o.id = c.source_observation_id
    LEFT JOIN public.observation_sources s ON s.id = o.source_id
    CROSS JOIN engine_grammar eg
    WHERE c.vehicle_id = p_vehicle_id AND EXISTS (SELECT 1 FROM gate)
      AND o.vehicle_id = c.vehicle_id AND o.is_superseded IS NOT TRUE
      AND (o.kind = 'listing' OR (c.field_name = 'engine_size'
        AND o.kind IN ('sale_result','specification')))
      AND o.subject_type = 'vehicle'
      AND (c.field_name <> 'engine_size' OR (jsonb_typeof(o.structured_data->'engine_size') = 'string'
        AND length(btrim(c.consensus_value)) BETWEEN 1 AND 120
        AND btrim(c.consensus_value) ~* eg.pattern
        AND s.id IS NOT NULL AND o.source_url ~ '^https?://[^[:space:]]+$'))
      AND o.structured_data->>c.field_name IS NOT DISTINCT FROM c.consensus_value
      AND o.confidence_score IS NOT DISTINCT FROM c.consensus_confidence
      AND public.observation_is_public(o.kind,o.structured_data)
      AND o.observed_at <= c.as_of_at AND o.ingested_at <= c.as_of_at
  )
  , description_captures AS MATERIALIZED (
    -- Five most recent recorded listing prose observations, scoped through the existing
    -- vehicle/time index. This is source history, never a current-value verdict.
    SELECT o.* FROM public.vehicle_observations o
    WHERE o.vehicle_id = p_vehicle_id AND o.kind = 'listing' AND o.subject_type = 'vehicle'
      AND coalesce(o.structured_data->>'subject_type','vehicle') = 'vehicle'
      AND o.is_superseded IS NOT TRUE
      AND EXISTS (SELECT 1 FROM gate g WHERE g.is_public = true)
      AND public.observation_is_public(o.kind,o.structured_data)
      AND greatest(coalesce(length(o.content_text),0),
        CASE WHEN jsonb_typeof(o.structured_data->'description')='string'
          THEN length(o.structured_data->>'description') ELSE 0 END,
        CASE WHEN jsonb_typeof(o.structured_data->'raw_description')='string'
          THEN length(o.structured_data->>'raw_description') ELSE 0 END) >= 100
      AND o.observed_at <= statement_timestamp() AND o.ingested_at <= statement_timestamp()
    ORDER BY o.observed_at DESC,o.ingested_at DESC,o.id DESC LIMIT 5
  ), description_history AS MATERIALIZED (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'source_observation_id',o.id,'source_url',o.source_url,'text',
        CASE WHEN length(p.text) BETWEEN 100 AND 32000 AND o.source_url ~ '^https?://' THEN p.text END,
      'status',CASE WHEN o.source_url IS NULL OR o.source_url !~ '^https?://' THEN 'source_unknown'
        WHEN length(p.text) > 32000 THEN 'oversized'
        WHEN length(p.text) >= 100 THEN 'preserved' ELSE 'prose_unavailable' END,
      'source_text_field',p.field,'preserved_characters',coalesce(length(p.text),0),
      'reader_truncated',false,'source_completeness','unknown',
      'recorded_observed_at',o.observed_at,'ingested_at',o.ingested_at,
      'source_event_at',NULL,'source_event_time_status','unknown',
      'observation_time_basis',CASE WHEN o.structured_data->>'observation_time_basis'='source_capture'
        THEN 'source_capture' ELSE 'recorded_observation' END,
      'source_captured_at',CASE WHEN o.structured_data->>'observation_time_basis'='source_capture'
        AND o.structured_data->>'source_captured_at' ~ '^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}(:?\d{2})?)$'
        AND pg_catalog.pg_input_is_valid(o.structured_data->>'source_captured_at','timestamptz')
        THEN CASE WHEN (o.structured_data->>'source_captured_at')::timestamptz=o.observed_at
          THEN o.observed_at END END,
      'extraction_method',o.extraction_method,'confidence',o.confidence_score
    ) ORDER BY o.observed_at DESC,o.ingested_at DESC,o.id DESC),'[]'::jsonb) AS entries
    FROM description_captures o
    LEFT JOIN LATERAL (
      SELECT t.field,t.text FROM (VALUES
        (1,'structured_data.raw_description',CASE WHEN jsonb_typeof(o.structured_data->'raw_description')='string'
          THEN o.structured_data->>'raw_description' END),
        (2,'content_text',o.content_text),
        (3,'structured_data.description',CASE WHEN jsonb_typeof(o.structured_data->'description')='string'
          THEN o.structured_data->>'description' END)
      ) t(ord,field,text) WHERE nullif(btrim(t.text),'') IS NOT NULL
      ORDER BY length(t.text) DESC,t.ord LIMIT 1
    ) p ON true
  ), titled_lot AS MATERIALIZED (
    -- Compare two claims only within the SAME open lot. These are the
    -- vehicles fields used by market_pulse_live_build for its snapshot.
    -- updated_at dates the row, not the purchase or the original title.
    SELECT g.id, g.year, g.make, g.model, g.title, g.listing_url, g.updated_at,
      substring(g.title FROM '^([1-9][0-9]?)-Years-Owned\M')::integer AS stated_years,
      CASE WHEN g.auction_end_date ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+-][0-9]{2}:[0-9]{2})$'
        AND pg_catalog.pg_input_is_valid(g.auction_end_date,'timestamptz')
        THEN g.auction_end_date::timestamptz END AS ends_at
    FROM gate g
    WHERE g.is_public = true AND g.sale_status = 'auction_live'
      AND g.updated_at <= statement_timestamp()
      AND g.listing_url ~ '^https://bringatrailer[.]com/listing/[^/?#]+/?$'
      AND length(g.title) <= 256 AND g.title ~ '^[1-9][0-9]?-Years-Owned\M'
      AND g.year BETWEEN 1880 AND 2100 AND strpos(g.title,g.year::text)>0
      AND length(btrim(g.make))>0 AND length(btrim(g.model))>0
  ), account AS MATERIALIZED (
    -- Reuse the reader's exact bounded, permission-checked history.
    -- Pick the latest same-lot entry BEFORE testing the text. A new
    -- account must be able to withdraw a previous question.
    SELECT l.*, item, extract(year FROM l.ends_at AT TIME ZONE 'UTC')::integer AS auction_year,
      regexp_match(left(btrim(item->>'text'),240),
        '^(This ([^.,!?]{3,110}) was (?:purchased|acquired|bought) by the (?:seller|current owner) in ((?:18|19|20)[0-9]{2}))(?=[,.]| and )','i') AS m
    FROM titled_lot l CROSS JOIN description_history h
    CROSS JOIN LATERAL (
      SELECT entry AS item FROM jsonb_array_elements(h.entries) WITH ORDINALITY AS d(entry,n)
      WHERE rtrim(entry->>'source_url','/')=rtrim(l.listing_url,'/')
      ORDER BY n LIMIT 1
    ) latest
    WHERE l.ends_at > statement_timestamp() AND item->>'status'='preserved'
      AND item->>'extraction_method'='html_description_capture'
      AND (item->>'recorded_observed_at')::timestamptz <= (item->>'ingested_at')::timestamptz
  ), ownership AS (
    -- A question, never a new ownership interval. Confirm the subject
    -- before comparing years. A purchase of the engine is not the car.
    SELECT jsonb_build_object('ownership_check',jsonb_build_object(
      'basis','auction_title_purchase_v1','vehicle_id',a.id,
      'source_observation_id',item->>'source_observation_id',
      'title',a.title,'vehicle_updated_at',a.updated_at,'ends_at',a.ends_at,
      'title_years',stated_years,'purchase_year',m[3]::integer,
      'auction_year',auction_year,'purchase_prefix',m[1])) AS finding
    FROM account a
    CROSS JOIN LATERAL (SELECT a.year::text || ' ' || lower(btrim(a.make)) || ' ' AS prefix) identity
    WHERE m IS NOT NULL AND starts_with(lower(m[2]),prefix)
      AND (substr(lower(m[2]),length(prefix)+1)=lower(btrim(a.model))
        OR regexp_replace(regexp_replace(substr(lower(m[2]),length(prefix)+1),
             '^[a-z]{1,3}[0-9]{1,4} ',''),' (pickup|sedan|coupe|convertible|roadster|wagon)$','') =
           regexp_replace(lower(btrim(a.model)),'( 4[x×'']4)? (pickup|sedan|coupe|convertible|roadster|wagon)$',''))
      AND m[3]::integer BETWEEN a.year - 1 AND auction_year
      AND abs(auction_year - m[3]::integer - stated_years)>1
  )
  SELECT CASE WHEN NOT EXISTS (SELECT 1 FROM gate) THEN NULL ELSE coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'field',f.fld,'label',f.label,'value',cv.value,
      'inline_source',to_jsonb(g)->>(f.fld||'_source'),
      'reported_value',CASE WHEN cv.value IS NULL
        AND r.resolution_method <> 'unresolved' THEN r.consensus_value END,
      'reported_conflict',r.source_observation_id IS NOT NULL AND coalesce(r.resolution_method = 'unresolved' OR (
        cv.value IS NOT NULL AND
        lower(btrim(to_jsonb(g)->>f.fld)) IS DISTINCT FROM lower(btrim(r.consensus_value))),false),
      'reported_count',coalesce(r.supporting_count+r.conflicting_count,0),
      'reported_source',r.slug,'source_observation_id',r.source_observation_id,
      'reported_observed_at',r.observed_at,'reported_ingested_at',r.ingested_at,
      'reported_confidence',r.consensus_confidence,'reported_method',r.extraction_method,
      'as_of_at',r.as_of_at,
      'rooted',cv.value IS NOT NULL AND coalesce((
        lower(btrim(to_jsonb(g)->>f.fld)) = lower(btrim(r.consensus_value))
        OR EXISTS (SELECT 1 FROM public.vehicle_images i
          WHERE i.vehicle_id = p_vehicle_id
            AND i.id = CASE WHEN to_jsonb(g)->>(f.fld||'_source_image_id')
              ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
              THEN (to_jsonb(g)->>(f.fld||'_source_image_id'))::uuid END
            AND i.is_sensitive IS NOT TRUE AND i.is_superseded IS NOT TRUE
            AND i.is_duplicate IS NOT TRUE
            AND (i.vision_gate_status IS NULL OR i.vision_gate_status::text = 'approved')
            AND coalesce(i.image_vehicle_match_status,'') NOT IN ('mismatch','unrelated'))
        OR EXISTS (SELECT 1 FROM public.vehicle_field_sources fs
          WHERE fs.vehicle_id = p_vehicle_id AND fs.field_name = f.fld
            AND lower(btrim(fs.field_value)) = lower(btrim(to_jsonb(g)->>f.fld))
            AND coalesce(fs.source_type,'') NOT IN ('computed',''))
        OR EXISTS (SELECT 1 FROM public.field_evidence fe
          WHERE fe.vehicle_id = p_vehicle_id AND fe.field_name = f.fld
            AND lower(btrim(fe.proposed_value)) = lower(btrim(to_jsonb(g)->>f.fld))
            AND fe.status IN ('pending','accepted'))
      ),false),'evidence_count',coalesce(r.supporting_count+r.conflicting_count,0))
      || CASE WHEN f.fld = 'engine_size' THEN jsonb_build_object(
        'field_meaning','listed_engine_phrase_not_parsed_architecture_or_displacement',
        'sale_episode_binding','unestablished','reported_time_basis','stored_observation_clock',
        'listed_engine_context',CASE WHEN r.source_observation_id IS NOT NULL
          THEN 'latest_eligible_claim_by_stored_observation_clock'
          ELSE 'canonical_vehicle_field_without_selected_testimony' END)
        ELSE '{}'::jsonb END ORDER BY f.ord)
    FROM fields f CROSS JOIN gate g CROSS JOIN engine_grammar eg
    CROSS JOIN LATERAL (SELECT CASE WHEN f.fld <> 'engine_size'
      OR (length(btrim(to_jsonb(g)->>f.fld)) BETWEEN 1 AND 120
        AND btrim(to_jsonb(g)->>f.fld) ~* eg.pattern)
      THEN nullif(btrim(to_jsonb(g)->>f.fld),'') END AS value) cv
    LEFT JOIN reports r ON r.field_name = f.fld
    WHERE cv.value IS NOT NULL OR r.source_observation_id IS NOT NULL
  ),'[]'::jsonb) || coalesce((
    SELECT jsonb_build_array(jsonb_build_object(
      'field','description','label','Description','value',nullif(btrim(g.description),''),
      'inline_source',g.description_source,'rooted',false,
      'source_descriptions',h.entries,'source_descriptions_limit',5,
      'source_descriptions_scope','latest_recorded_public_listing_prose_observations',
      'as_of_at',statement_timestamp()) || coalesce((SELECT finding FROM ownership),'{}'::jsonb))
    FROM gate g CROSS JOIN description_history h
    WHERE nullif(btrim(g.description),'') IS NOT NULL OR jsonb_array_length(h.entries)>0
  ),'[]'::jsonb) END
$function$;

DO $verify$
BEGIN
  IF md5(pg_get_functiondef('public.get_vehicle_specs(uuid)'::regprocedure))
        IS DISTINCT FROM '324b8c734589ab9b64cf38782f2d3838' THEN
    RAISE EXCEPTION 'Unexpected get_vehicle_specs(uuid) definition';
  END IF;
END
$verify$;
COMMIT;
