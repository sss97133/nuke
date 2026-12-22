-- Keep the source, collection date and precise listing sentence together.
-- Repeated captures of that exact page share one independent source.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.vehicle_facet_items(uuid,text)'::regprocedure;
  d text := pg_get_functiondef(target);
  selected constant text := E'\ntd AS (\n  SELECT DISTINCT ON (key, indep, norm) *';
  ranked constant text := E'\nranked AS (\n  SELECT td.*,';
  addition constant text := $citation$
-- facet_gear_listing_excerpt_v1. Only enrich witnesses already selected
-- under this viewer's policies, current verdict and source grouping.
gear_quotes AS MATERIALIZED (
  SELECT d.key, d.indep, d.norm, d.src, o.sd->>'source_value' AS sentence,
         jsonb_build_object('text', o.sd->>'source_value', 'captured_at', o.sd->>'source_observed_at',
           'property_key', o.pk, 'observation_id', o.id, 'source_observation_id', o.source_observation_id) AS excerpt
  FROM gear_selected d JOIN obs_w o ON o.id::text = d.src#>>'{witness,id}'
  WHERE d.cls = 'claim' AND d.src#>>'{witness,kind}' = 'observation'
    AND (d.key, o.pk) IN (('transmission.current.type','transmission_type'),
                         ('drivetrain.current.layout','drivetrain_layout'))
    AND o.kind = 'specification' AND o.role = 'listing_claim' AND o.source_observation_id IS NOT NULL
    AND d.src->>'slug' = 'bat' AND d.src->>'url' ~ '^https://bringatrailer[.]com/listing/[a-zA-Z0-9-]+/?$'
    AND o.method = 'retained_listing_property_projection_v1'
    AND o.sd->>'source_extraction_method' = 'html_description_capture'
    AND o.sd->>'source_capture_sha256' ~ '^[0-9a-f]{64}$'
    AND o.sd->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T'
    AND o.sd->'independent_source' = 'false'::jsonb
    AND o.sd->>'factory_configuration_status' = 'unknown' AND o.sd->>'current_configuration_status' = 'unknown'
    AND jsonb_typeof(o.sd->'source_value') = 'string' AND length(btrim(o.sd->>'source_value')) BETWEEN 1 AND 500
),
gear_sources AS (
  SELECT g.key, g.indep, g.norm, g.src || jsonb_build_object('listing_quote',g.excerpt) AS src
  FROM gear_quotes g
  UNION ALL
  -- A drive sentence can also name the exact recorded gearbox. In the
  -- absence of a typed transmission citation on that page, attach the
  -- sentence as context only. Keep the record class and zero new votes.
  SELECT r.key, r.indep, r.norm, (array_agg(r.src || jsonb_build_object(
      'slug',g.src->>'slug','label',g.src->>'label','url',g.src->>'url',
      'listing_quote',g.excerpt || '{"context":true}'::jsonb)))[1]
  FROM gear_selected r CROSS JOIN gear_quotes g
  CROSS JOIN LATERAL (SELECT regexp_match(lower(g.sentence),
    '^power is (?:sent|routed) to the rear wheels (?:through|via) a ((?:(?:zf|tremec) )?)(four|five|six|seven)(-speed (?:m[ -]dct )?(?:dual-clutch automatic|dual-clutch|manual|automatic)) (?:gearbox|transaxle|transmission)(?: and [^.]+)?[.]$') AS parts) m
  WHERE r.key='transmission.current.type' AND r.cls='record' AND r.src->>'method'='vehicles.transmission'
    AND g.key='drivetrain.current.layout' AND g.src->>'value'='RWD'
    AND lower(r.val) = m.parts[1] || CASE m.parts[2] WHEN 'four' THEN '4' WHEN 'five' THEN '5'
                                     WHEN 'six' THEN '6' WHEN 'seven' THEN '7' END || m.parts[3]
    AND NOT EXISTS (SELECT FROM gear_quotes x WHERE x.key=r.key
                      AND rtrim(x.src->>'url','/')=rtrim(g.src->>'url','/'))
  GROUP BY r.key, r.indep, r.norm HAVING count(*)=1
),
-- An older scraper may have read this very same listing. Preserve both
-- dates, values and witness IDs (including disagreements), but count
-- their common publication once. Never expose free-text extraction context.
gear_repeats AS (
  SELECT d.key, d.indep, d.norm, min(g.src->>'url') AS url
  FROM gear_selected d
  JOIN public.field_evidence f ON f.vehicle_id = p_vehicle_id
    AND f.id = CASE WHEN d.src#>>'{witness,kind}' = 'field_evidence'
                    THEN (d.src#>>'{witness,id}')::uuid END
  JOIN gear_sources g ON g.key = d.key
    AND f.extraction_context IN (rtrim(g.src->>'url','/'), rtrim(g.src->>'url','/') || '/')
  WHERE d.cls = 'claim' AND d.src->>'slug' = 'scraped_listing' AND f.source_type = 'scraped_listing'
    AND d.key IN ('transmission.current.type','drivetrain.current.layout')
  GROUP BY d.key, d.indep, d.norm HAVING count(DISTINCT rtrim(g.src->>'url','/')) = 1
),
td AS (
  SELECT d.key,d.val,d.nk,d.cls,
         CASE WHEN r.url IS NOT NULL THEN 'src:bat' ELSE d.indep END AS indep,
         CASE WHEN r.url IS NOT NULL THEN 'src:bat' ELSE d.family END AS family,
         d.observed_at,d.pref,
         CASE WHEN r.url IS NOT NULL THEN d.src || jsonb_build_object(
           'url',r.url,'label','Bring a Trailer','same_listing',true)
         ELSE coalesce(q.src,d.src) END AS src,d.rule,d.norm
  FROM gear_selected d LEFT JOIN gear_sources q USING (key,indep,norm)
  LEFT JOIN gear_repeats r USING (key,indep,norm)
),
$citation$;
BEGIN
  IF (SELECT prosecdef FROM pg_proc WHERE oid=target) IS DISTINCT FROM false
  THEN RAISE EXCEPTION 'Expected the invoker facet reader'; END IF;
  IF position('facet_gear_listing_excerpt_v1' IN d)>0 THEN RETURN; END IF;
  IF length(d)-length(replace(d,selected,'')) <> length(selected)
     OR length(d)-length(replace(d,ranked,'')) <> length(ranked)
     OR position('retained_listing_property_result_matches' IN d)=0
  THEN RAISE EXCEPTION 'Facet testimony reader changed since review'; END IF;
  d := replace(d,selected,replace(selected,'td AS','gear_selected AS MATERIALIZED'));
  EXECUTE replace(d,ranked,addition || ranked);
END
$patch$;
COMMIT;
