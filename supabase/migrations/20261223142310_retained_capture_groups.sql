-- Multiple extractor versions and a typed projection can cite one archived
-- page. Keep all readable records, their order, and each clock. Annotate
-- only a shared capture backed by the same snapshot and matching claim.
-- The group key is an already visible listing observation ID.
-- Revert with supabase/rollbacks/20261223142310_retained_capture_groups_down.sql.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
DO $patch$
DECLARE
  target regprocedure := 'public.get_field_provenance(uuid,text)'::regprocedure;
  body text;
  def text;
  expected text;
  a constant text := $a$  ), readable_image_rows as materialized ($a$;
  b constant text := $b$  ), capture_listings as materialized (
    -- retained_capture_group_v1. Only group reports already admitted above.
    -- The snapshot proves the capture, never the identity of the vehicle or
    -- an independent witness. Different values and quotations stay apart.
    select o.id, o.source_id, o.source_url, o.observed_at, o.ingested_at,
           o.structured_data->p_field as reading,
           coalesce(nullif(o.structured_data->'source_value','null'::jsonb),o.structured_data->p_field) as quoted,
           s.html_sha256,
           min(o.id::text) over (partition by s.id,o.source_id,o.structured_data->p_field,
             o.structured_data->'source_value',o.content_text) as group_id
    from readable_observation_rows o
    join lateral (
      select s.id,s.fetched_at,s.created_at,s.platform,s.listing_url,s.html_sha256
      from public.listing_page_snapshots s
      where s.id=case when o.raw_source_ref ~ '^listing_page_snapshots:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
                      then split_part(o.raw_source_ref,':',2)::uuid end
        and s.success is true and s.http_status=200 and s.metadata->'vehicle_matched'='true'::jsonb
      limit 1
    ) s on true
    where p_field in ('year','make','model','trim','body_style','color','interior_color','exterior_color',
                      'engine_size','engine_configuration','engine_displacement_l','transmission','transmission_type','drivetrain_layout')
      and o.kind='listing' and o.extraction_method='retained_native_fields_v1'
      and o.is_superseded is false and o.source_observation_id is null
      and o.structured_data->>'source_observation_id' is null
      and o.structured_data->>'source_profile'='retained_native_fields_v1'
      and o.structured_data->>'extractor'='batch-extract-snapshots'
      and o.structured_data->>'claim_role'='extractor_claim'
      and o.source_identifier in ('retained-native-fields:'||s.id::text||':v1',
                                  'retained-native-fields:'||s.id::text||':publisher-style-v2')
      and o.source_slug in ('barrett-jackson','mecum') and s.platform=o.source_slug
      and o.source_url=s.listing_url and o.source_url<>''
      and s.html_sha256 ~ '^[0-9a-f]{64}$' and s.html_sha256=o.structured_data->>'source_capture_sha256'
      and isfinite(s.fetched_at) and s.fetched_at=o.observed_at
      and s.created_at between s.fetched_at and o.ingested_at and isfinite(o.ingested_at)
      and case when pg_catalog.pg_input_is_valid(o.structured_data->>'source_captured_at','timestamptz')
                and pg_catalog.pg_input_is_valid(o.structured_data->>'source_archive_ingested_at','timestamptz')
               then (o.structured_data->>'source_captured_at')::timestamptz=s.fetched_at
                and (o.structured_data->>'source_archive_ingested_at')::timestamptz=s.created_at end
      and jsonb_typeof(o.structured_data->p_field) in ('string','number')
      and btrim(o.structured_data->>p_field)<>''
  ), capture_members as (
    select a.id,a.group_id,a.observed_at from capture_listings a
    union all
    -- The field gate already checks the typed result. Require its original
    -- in the same readable set. Recording a reading cannot re-date the page.
    select o.id,a.group_id,a.observed_at
    from capture_listings a join readable_observation_rows o on o.source_observation_id=a.id
    where o.kind='specification' and o.extraction_method='retained_listing_property_projection_v1'
      and o.structured_data->>'source_extraction_method'='retained_native_fields_v1'
      and o.structured_data->>'source_observation_id'=a.id::text
      and o.structured_data->'independent_source'='false'::jsonb
      and o.structured_data->>'property_key'=p_field and o.structured_data->>'claim_role'='listing_claim'
      and o.source_id=a.source_id and o.source_url=a.source_url and o.observed_at=a.ingested_at
      and o.ingested_at>=o.observed_at and isfinite(o.ingested_at)
      and o.structured_data->p_field=a.reading
      and coalesce(nullif(o.structured_data->'source_value','null'::jsonb),o.structured_data->p_field)=a.quoted
      and coalesce(o.structured_data->>'source_capture_sha256',a.html_sha256)=a.html_sha256
      and case when pg_catalog.pg_input_is_valid(o.structured_data->>'source_observed_at','timestamptz')
                and pg_catalog.pg_input_is_valid(o.structured_data->>'source_recorded_at','timestamptz')
               then (o.structured_data->>'source_observed_at')::timestamptz=a.observed_at
                and (o.structured_data->>'source_recorded_at')::timestamptz=a.ingested_at end
  ), capture_groups as (
    select m.*,count(*) over (partition by m.group_id) as record_count from capture_members m
  ), readable_image_rows as materialized ($b$;
  c constant text := $c$            order by o.confidence_score desc nulls last,o.observed_at desc nulls last,o.ingested_at desc,o.id)
        from readable_observation_rows o$c$;
  d constant text := $d$            || case when cg.record_count>1 then jsonb_build_object('capture_group',
                 jsonb_build_object('id',cg.group_id,'captured_at',cg.observed_at,'record_count',cg.record_count))
               else '{}'::jsonb end
            order by o.confidence_score desc nulls last,o.observed_at desc nulls last,o.ingested_at desc,o.id)
        from readable_observation_rows o left join capture_groups cg on cg.id=o.id$d$;
BEGIN
  SELECT p.prosrc,pg_get_functiondef(p.oid) INTO STRICT body,def FROM pg_proc p WHERE p.oid=target;
  -- Current production reader (including contact redaction), then its
  -- contract baseline. Both have the same two anchors and keep their gates.
  IF md5(body) IN ('a019cfc1d7361d1d993ea4757332b49c','853a7d58ff6971181fef8a53e0f3eb89') THEN RETURN; END IF;
  expected := CASE md5(body)
    WHEN '86ff21ca882593f49afd4cdd3a45c25a' THEN 'a019cfc1d7361d1d993ea4757332b49c'
    WHEN 'ec6bcba93b576041eb85f8b642a48197' THEN '853a7d58ff6971181fef8a53e0f3eb89' END;
  IF expected IS NULL OR length(body)-length(replace(body,a,''))<>length(a)
     OR length(body)-length(replace(body,c,''))<>length(c) THEN
    RAISE EXCEPTION 'Unreviewed field reader before retained capture patch';
  END IF;
  EXECUTE replace(replace(def,a,b),c,d);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM expected THEN
    RAISE EXCEPTION 'Unexpected field reader after retained capture patch';
  END IF;
END
$patch$;
COMMIT;
