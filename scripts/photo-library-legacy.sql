-- Vehicle is the write boundary of supersede_untyped_cached_image_properties.
-- Discover by the account's covering index and idx_vehicle_observations_property.
-- Keep *all* candidate rows for each vehicle in the scope check, even when the
-- user, arrival interval or privacy gate would exclude them from this report.
WITH library AS MATERIALIZED (
  SELECT id,vehicle_id FROM public.vehicle_images
  WHERE user_id=:owner::uuid AND created_at>=:since::timestamptz AND created_at<:cutoff::timestamptz
    AND vehicle_id IS NOT NULL LIMIT 50001
), cars AS MATERIALIZED (
  SELECT DISTINCT vehicle_id FROM library LIMIT 501
), keys AS MATERIALIZED (
  SELECT id FROM public.observation_properties
  WHERE property_key IN ('image_visible_rust_severity','image_visible_paint_stage','image_visible_assembly_state')
), pool AS MATERIALIZED (
  SELECT c.vehicle_id,o.* FROM cars c CROSS JOIN LATERAL (
    SELECT o.id, o.structured_data->>'image_id' AS frame
    FROM keys k CROSS JOIN LATERAL (
      SELECT x.id,x.structured_data FROM public.vehicle_observations x
      WHERE x.vehicle_id=c.vehicle_id AND x.property_id=k.id AND x.is_superseded=false
        AND x.extraction_method='cached_byok_property_projection_v1' AND x.source_observation_id IS NULL
      OFFSET 0
    ) o
    WHERE EXISTS (SELECT FROM public.vehicle_observations p
                  WHERE p.id=public.cached_image_projection_parent_id(o.structured_data) AND p.is_superseded IS NOT TRUE)
    LIMIT 501
  ) o
), footprint AS MATERIALIZED (
  SELECT vehicle_id,count(*) AS n,
    CASE WHEN count(*)<=500 THEN encode(sha256(convert_to(string_agg(id::text,',' ORDER BY id),'UTF8')),'hex') END AS fingerprint
  FROM pool GROUP BY vehicle_id
), targets AS MATERIALIZED (
  SELECT DISTINCT l.vehicle_id,l.id FROM library l JOIN pool p ON p.vehicle_id=l.vehicle_id AND p.frame=l.id::text
    JOIN footprint f ON f.vehicle_id=l.vehicle_id AND f.n<=500
  UNION ALL
  -- More than one maximum call's worth of candidates: held as a whole. Find
  -- the account's frames via the image index, never walk a large external set.
  SELECT l.vehicle_id,l.id FROM (
    SELECT i.* FROM library i JOIN footprint f ON i.vehicle_id=f.vehicle_id AND f.n>500 OFFSET 0
  ) l CROSS JOIN LATERAL (
    SELECT 1 FROM (
      SELECT x.vehicle_id,x.is_superseded,x.source_observation_id,x.extraction_method,x.property_id
      FROM public.vehicle_observations x WHERE x.structured_data->>'image_id'=l.id::text
        AND x.structured_data->>'analysis_kind'='image_property_projection' OFFSET 0
    ) o
    WHERE o.vehicle_id=l.vehicle_id AND o.is_superseded IS FALSE AND o.source_observation_id IS NULL
      AND o.extraction_method='cached_byok_property_projection_v1' AND o.property_id IN (SELECT id FROM keys)
    LIMIT 1
  ) candidate
)
SELECT statement_timestamp() AS checked_at, (SELECT count(*) FROM library) AS owned,
  (SELECT count(*) FROM cars) AS vehicles, (SELECT count(*) FROM keys) AS properties,
  (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.supersede_untyped_cached_image_properties(uuid,integer)'::regprocedure) AS writer,
  (SELECT count(*) FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid
    WHERE t.tgrelid='public.vehicle_observations'::regclass AND t.tgenabled IN ('O','A')
    AND (t.tgname,md5(p.prosrc)) IN (('trg_project_observation_image_witness','07ac550af036ec382dbe8fd43cda2762'),
      ('trg_retained_listing_property_source_insert','e0d8d0cc5350dbf69d0157e0a29468f5'))) AS guards,
  EXISTS(SELECT FROM pg_trigger t WHERE t.tgrelid='public.vehicle_observations'::regclass
    AND t.tgname='trigger_notify_subscribers_on_observation' AND t.tgenabled IN ('O','A')) AS notifies,
  coalesce((SELECT jsonb_agg(jsonb_build_object('vehicle',f.vehicle_id,'candidate_rows',f.n,'fingerprint',f.fingerprint,
      'images',ARRAY(SELECT t.id FROM targets t WHERE t.vehicle_id=f.vehicle_id ORDER BY t.id)) ORDER BY f.vehicle_id)
    FROM footprint f WHERE EXISTS (SELECT FROM targets t WHERE t.vehicle_id=f.vehicle_id)),'[]') AS scopes;
