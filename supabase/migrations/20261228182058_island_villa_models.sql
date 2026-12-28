-- A version is the reviewed reconstruction of one villa from one active listing.
-- File addresses are content hashes in the existing concierge-media bucket.
-- A later hold or a changed identity must hide the model, never revive an older one.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '10s';

CREATE TABLE island.villa_model (
  document_id uuid PRIMARY KEY REFERENCES island.document(id),
  villa_id uuid NOT NULL REFERENCES island.villa(id),
  listing_id uuid NOT NULL REFERENCES island.listing_villa(id),
  photos_used integer NOT NULL CHECK (photos_used >= 2),
  reference_documents uuid[] NOT NULL CHECK (cardinality(reference_documents) = photos_used),
  reference_digest bytea NOT NULL CHECK (octet_length(reference_digest) = 32),
  revision integer NOT NULL CHECK (revision > 0),
  status text NOT NULL CHECK (status IN ('attached','held')),
  status_reason text,
  model_sha256 text NOT NULL CHECK (model_sha256 ~ '^[0-9a-f]{64}$'),
  model_bytes integer NOT NULL CHECK (model_bytes > 0),
  web_sha256 text NOT NULL CHECK (web_sha256 ~ '^[0-9a-f]{64}$'),
  web_bytes integer NOT NULL CHECK (web_bytes > 0),
  preview_sha256 text NOT NULL CHECK (preview_sha256 ~ '^[0-9a-f]{64}$'),
  span_x_m numeric(8,3) NOT NULL CHECK (span_x_m > 0 AND span_x_m < 10000),
  span_y_m numeric(8,3) NOT NULL CHECK (span_y_m > 0 AND span_y_m < 10000),
  span_z_m numeric(8,3) NOT NULL CHECK (span_z_m > 0 AND span_z_m < 10000),
  yaw numeric(8,5) NOT NULL CHECK (yaw BETWEEN -3.14160 AND 3.14160),
  elevation numeric(8,5) NOT NULL CHECK (elevation BETWEEN 0 AND 1.57080),
  landed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (villa_id, revision),
  CHECK (status <> 'held' OR nullif(btrim(status_reason),'') IS NOT NULL)
);
CREATE INDEX villa_model_listing_idx ON island.villa_model (listing_id);
COMMENT ON TABLE island.villa_model IS 'Append-only exterior model versions. Delivery is derived from the latest review, current villa, active source listing and distinct photograph witnesses.';
COMMENT ON COLUMN island.villa_model.document_id IS 'Content-addressed manifest for one review, including the scene and output fingerprints.';
COMMENT ON COLUMN island.villa_model.villa_id IS 'Stable villa identity, independent of coordinates or display name.';
COMMENT ON COLUMN island.villa_model.listing_id IS 'Exact island.listing_villa match under which the source views were verified.';
COMMENT ON COLUMN island.villa_model.photos_used IS 'Distinct image documents verified against the source at admission. The review manifest retains their paths and hashes.';
COMMENT ON COLUMN island.villa_model.reference_documents IS 'Sorted private island.document keys of the reviewed source images. Revalidated at display time.';
COMMENT ON COLUMN island.villa_model.reference_digest IS 'SHA256 of the sorted source document fingerprints. A replay must present the same exhibits.';
COMMENT ON COLUMN island.villa_model.revision IS 'Sequential per villa. The latest review wins, including a hold.';
COMMENT ON COLUMN island.villa_model.status IS 'attached or held. An attached review still needs current identity and witnesses.';
COMMENT ON COLUMN island.villa_model.status_reason IS 'Required for a hold. Private review note.';
COMMENT ON COLUMN island.villa_model.model_sha256 IS 'Native USDZ digest and object basename.';
COMMENT ON COLUMN island.villa_model.model_bytes IS 'USDZ download size in bytes.';
COMMENT ON COLUMN island.villa_model.web_sha256 IS 'Browser GLB digest and object basename.';
COMMENT ON COLUMN island.villa_model.web_bytes IS 'GLB download size in bytes.';
COMMENT ON COLUMN island.villa_model.preview_sha256 IS 'Rendered WebP digest and object basename.';
COMMENT ON COLUMN island.villa_model.span_x_m IS 'Mesh extent along local X, including terrain. Not a measured property dimension.';
COMMENT ON COLUMN island.villa_model.span_y_m IS 'Mesh extent along local Y, including terrain.';
COMMENT ON COLUMN island.villa_model.span_z_m IS 'Mesh extent along local Z, including terrain.';
COMMENT ON COLUMN island.villa_model.yaw IS 'Initial model rotation around the upright axis, radians.';
COMMENT ON COLUMN island.villa_model.elevation IS 'Initial camera elevation above the horizon, radians.';
COMMENT ON COLUMN island.villa_model.landed_at IS 'Time this review reached Postgres.';

ALTER TABLE island.villa_model ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.villa_model FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.villa_model TO service_role;

CREATE FUNCTION public.island_land_villa_model(p jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
  v_id uuid;
  l_id uuid;
  d_id uuid := (p->>'document_id')::uuid;
  rev integer := (p->>'revision')::integer;
  photos uuid[];
  matches integer;
  fingerprint bytea;
  prior integer;
  item island.villa_model%ROWTYPE;
  old island.villa_model%ROWTYPE;
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR jsonb_typeof(p->'photo_ids') IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'expected one villa review with photo_ids' USING ERRCODE = '22023';
  END IF;
  PERFORM set_config('app.writer','island_land_villa_model',true);
  SELECT v.id INTO v_id FROM island.villa v
    WHERE v.villa_key = p->>'villa_key' AND v.superseded_by IS NULL AND v.superseded_at IS NULL
    FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'unknown or superseded villa' USING ERRCODE = '23503'; END IF;

  SELECT lv.id INTO STRICT l_id FROM island.listing_villa lv JOIN public.properties pr ON pr.id = lv.property_id
    WHERE lv.villa_id = v_id AND lv.superseded_by IS NULL AND lv.superseded_at IS NULL
      AND lv.confidence = 'high' AND pr.listing_key = p->>'listing_key'
    FOR SHARE OF lv;
  IF NOT EXISTS (SELECT FROM island.document d
                 WHERE d.id = d_id AND d.origin_url = p->>'listing_key' AND d.byte_size > 0) THEN
    RAISE EXCEPTION 'manifest does not match the listing' USING ERRCODE = '22023';
  END IF;
  SELECT array_agg(x::uuid ORDER BY x::uuid) INTO photos FROM jsonb_array_elements_text(p->'photo_ids') x;
  SELECT count(DISTINCT d.sha1), sha256(convert_to(string_agg(d.sha1, ',' ORDER BY d.sha1), 'UTF8'))
    INTO matches, fingerprint FROM island.document d
    WHERE d.id = ANY(photos) AND d.origin_url = p->>'listing_key' AND d.byte_size > 0 AND d.id <> d_id;
  IF matches < 2 OR matches <> cardinality(photos) THEN
    RAISE EXCEPTION 'two or more distinct photographs from this listing are required' USING ERRCODE = '22023';
  END IF;

  item := jsonb_populate_record(NULL::island.villa_model, p);
  item.villa_id := v_id;
  item.listing_id := l_id;
  item.photos_used := matches;
  item.reference_documents := photos;
  item.reference_digest := fingerprint;
  -- jsonb_populate_record casts the input but does not enforce NOT NULL or
  -- CHECK. Validate the actual typed row before either an upload or a write.
  IF (item.status IN ('attached','held')
      AND (item.status <> 'held' OR nullif(btrim(item.status_reason),'') IS NOT NULL)
      AND item.revision > 0
      AND item.model_sha256 ~ '^[0-9a-f]{64}$' AND item.model_bytes > 0
      AND item.web_sha256 ~ '^[0-9a-f]{64}$' AND item.web_bytes > 0
      AND item.preview_sha256 ~ '^[0-9a-f]{64}$'
      AND item.span_x_m > 0 AND item.span_x_m < 10000
      AND item.span_y_m > 0 AND item.span_y_m < 10000
      AND item.span_z_m > 0 AND item.span_z_m < 10000
      AND item.yaw BETWEEN -3.14160 AND 3.14160
      AND item.elevation BETWEEN 0 AND 1.57080) IS NOT TRUE THEN
    RAISE EXCEPTION 'invalid model metadata' USING ERRCODE = '22023';
  END IF;
  SELECT m.* INTO old FROM island.villa_model m WHERE m.document_id = d_id;
  IF FOUND THEN
    item.landed_at := old.landed_at;
    IF item IS DISTINCT FROM old THEN
      RAISE EXCEPTION 'manifest already bound to another review' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('written',false,'revision',rev,'photos',matches);
  END IF;
  SELECT coalesce(max(m.revision),0) INTO prior FROM island.villa_model m WHERE m.villa_id = v_id;
  IF rev IS DISTINCT FROM prior+1 THEN
    RAISE EXCEPTION 'expected revision %', prior+1 USING ERRCODE = '22023';
  END IF;
  -- Check identity and evidence before the loader publishes any new objects.
  IF p->'check_only' = 'true'::jsonb THEN
    RETURN jsonb_build_object('checked',true,'revision',rev,'photos',matches);
  END IF;
  item.landed_at := now();
  INSERT INTO island.villa_model SELECT item.*;
  RETURN jsonb_build_object('written',true,'revision',rev,'photos',matches);
END
$$;
COMMENT ON FUNCTION public.island_land_villa_model(jsonb) IS 'Service-only, one review at a time. Resolves villa and listing keys, checks document witnesses, serializes revisions and accepts exact replays.';
REVOKE ALL ON FUNCTION public.island_land_villa_model(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.island_land_villa_model(jsonb) TO service_role;

-- Only the approved projection can read private evidence. The exposed wrapper
-- runs as its caller. No client receives island schema usage or base-table rights.
CREATE VIEW island.villa_model_visible WITH (security_barrier = true) AS
SELECT v.villa_key AS unit_id, v.canonical_name AS name, initcap(replace(v.area,'-',' ')) AS area,
       v.bedrooms::integer AS bedrooms,
       coalesce(v.point_precision <> 'yes' OR v.parcel_confidence = 'disagree', true) AS approximate,
       m.revision, m.model_sha256, m.model_bytes, m.web_sha256, m.web_bytes, m.preview_sha256,
       m.yaw, m.elevation, m.photos_used
FROM island.villa_model m
JOIN island.villa v ON v.id = m.villa_id AND v.superseded_by IS NULL AND v.superseded_at IS NULL
JOIN island.listing_villa l ON l.id = m.listing_id AND l.villa_id = m.villa_id
  AND l.superseded_by IS NULL AND l.superseded_at IS NULL AND l.confidence = 'high'
JOIN public.properties pr ON pr.id = l.property_id
JOIN island.document d ON d.id = m.document_id AND d.origin_url = pr.listing_key AND d.byte_size > 0
-- A registry correction (including an origin URL change on the same document)
-- withdraws the affected review without exposing reference keys to clients.
JOIN LATERAL (
  SELECT count(DISTINCT source.sha1) AS n,
         sha256(convert_to(string_agg(source.sha1, ',' ORDER BY source.sha1), 'UTF8')) AS digest
  FROM island.document source
  WHERE source.id = ANY(m.reference_documents) AND source.id <> m.document_id
    AND source.origin_url = pr.listing_key AND source.byte_size > 0
) evidence ON evidence.n = m.photos_used AND evidence.digest = m.reference_digest
WHERE m.status = 'attached'
  AND NOT EXISTS (SELECT 1 FROM island.villa_model newer WHERE newer.villa_id = v.id AND newer.revision > m.revision);
COMMENT ON VIEW island.villa_model_visible IS 'Approved model assets only. The villa, listing and review manifest must still agree. No source paths, parcel, owner or location data.';
REVOKE ALL ON island.villa_model_visible FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.villa_model_visible TO anon, authenticated, service_role;

CREATE VIEW public.v_island_villa_model WITH (security_invoker = true) AS
SELECT unit_id, name, area, bedrooms, approximate, revision, model_sha256, model_bytes,
       web_sha256, web_bytes, preview_sha256, yaw, elevation, photos_used
FROM island.villa_model_visible;
COMMENT ON VIEW public.v_island_villa_model IS 'One photo-based exterior per current villa. Object names in concierge-media/villas/models are the digests plus .usdz, .glb and .webp. Approximate locations are not surveyed plots.';
REVOKE ALL ON public.v_island_villa_model FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_villa_model TO anon, authenticated, service_role;
COMMIT;
NOTIFY pgrst, 'reload schema';
