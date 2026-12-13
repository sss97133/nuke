-- Extend only the org-page wrapper. Existing auction callers keep their scoped
-- overload. No new grants, registry access, account or vehicle relationships.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.organization_source_inventory_read(uuid,text)') IS NULL OR
     NOT EXISTS (
       SELECT FROM pg_proc WHERE oid='public.organization_source_inventory_read(uuid)'::regprocedure
         AND (regexp_replace(prosrc,'[[:space:]]','','g') =
           'SELECTpublic.organization_source_inventory_read(p_organization_id,NULL::text);'
           OR md5(prosrc)='4811a0f7560cc3e9f789f53c1a45406b')
     ) THEN RAISE EXCEPTION 'Unexpected organization inventory reader'; END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.organization_source_inventory_read(p_organization_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public
AS $reader$
-- direct_dealer_history_v1. Closed public adapters, keyed by profile AND the
-- public listing observation's source FK. Also require the current public
-- website, slug and channel alias. Neither a shared domain nor a name is a key.
-- observation_sources is not anonymous. No registry or snapshot body lookup.
WITH publisher AS MATERIALIZED (
  SELECT g.id, g.slug, a.source_id, a.channel, a.website
  FROM (VALUES
    ('cdb28fbb-0d1c-43e9-af06-81bbac2f301c'::uuid, 'f599d16a-1382-452d-92d6-ddcbee1d2c3e'::uuid,
     'gateway-classic-cars', 'https://www.gatewayclassiccars.com', 'www.gatewayclassiccars.com'),
    ('cdb28fbb-0d1c-43e9-af06-81bbac2f301c', 'f599d16a-1382-452d-92d6-ddcbee1d2c3e',
     'gateway-classic-cars', 'https://www.gatewayclassiccars.com', 'gatewayclassiccars'),
    ('a2e9d8a9-ce2c-4f56-a30f-ba606325e6e6', 'd8e52419-5a7f-4a86-910a-8593077441aa',
     'streetside-classics', 'https://www.streetsideclassics.com', 'Streetside Classics')
  ) a(org_id,source_id,slug,website,channel)
  JOIN public.organizations g ON g.id=a.org_id AND g.slug=a.slug AND g.website=a.website
  WHERE g.id=p_organization_id AND g.is_public AND g.is_active AND g.status='active'
    AND g.business_type='dealer' AND public.resolve_platform_slug(a.channel)=g.slug
), recent AS MATERIALIZED (
  -- Limit on (source_platform, created_at) before visibility and receipt checks.
  SELECT p.*, e.*
  FROM publisher p CROSS JOIN LATERAL (
    SELECT x.id AS event_id, x.vehicle_id, x.source_url, x.source_listing_id AS stock,
      x.metadata, x.source_organization_id, x.duplicate_of_event_id, x.identity_check,
      x.source_suspect, x.event_type, x.event_status
    FROM public.vehicle_events x WHERE x.source_platform=p.channel
    ORDER BY x.created_at DESC LIMIT 12
  ) e
), offers AS MATERIALIZED (
  SELECT r.*, v.year, v.make,
    CASE WHEN pg_input_is_valid(r.metadata->>'source_observed_at','timestamptz')
      THEN (r.metadata->>'source_observed_at')::timestamptz END AS observed_at
  FROM recent r JOIN public.vehicles v ON v.id=r.vehicle_id
    AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    AND v.status IS DISTINCT FROM 'merged' AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  WHERE r.event_type='listing' AND r.event_status IN ('unknown','active','ended','sold')
    AND r.duplicate_of_event_id IS NULL AND r.identity_check IS DISTINCT FROM 'mismatch'
    AND coalesce(cardinality(r.source_suspect),0)=0
    AND (r.source_organization_id IS NULL OR r.source_organization_id=r.id)
    AND r.metadata->>'source'='ingest' AND NOT (r.metadata ?| ARRAY['withdrawn_at','privacy_redactions'])
    AND r.metadata->>'source_observed_at' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+]00:00)$'
    AND starts_with(r.source_url,r.website||'/vehicles/')
    AND CASE WHEN r.slug='gateway-classic-cars' THEN
      r.source_url ~ '^https://www[.]gatewayclassiccars[.]com/vehicles/[a-z]{2,4}/[0-9]+/[a-z0-9-]+$'
      AND r.stock=split_part(r.source_url,'/',5)||':'||split_part(r.source_url,'/',6)
    ELSE r.source_url ~ '^https://www[.]streetsideclassics[.]com/vehicles/[0-9]+-[a-z]{2,4}/[a-z0-9-]+$'
      AND r.stock=split_part(r.source_url,'/',5) END
    AND NOT EXISTS (SELECT FROM public.organization_vehicles x WHERE x.vehicle_id=r.vehicle_id AND x.organization_id=r.id
      AND (x.hidden_from_public OR x.user_rejected))
    AND NOT EXISTS (
      SELECT FROM (SELECT x.id FROM public.vehicle_events x WHERE x.source_url=r.source_url LIMIT 2) same_url
      WHERE same_url.id<>r.event_id
    )
    -- Reject competing parents and duplicate keys, including the other spelling.
    AND NOT EXISTS (
      SELECT FROM publisher p CROSS JOIN LATERAL (
        SELECT x.id FROM public.vehicle_events x
        WHERE x.source_platform=p.channel AND x.source_listing_id=r.stock LIMIT 2
      ) other WHERE other.id<>r.event_id
    )
), history AS (
  SELECT e.slug, e.stock, e.vehicle_id, e.year, e.make, e.source_url,
    h.model, h.last_seen, h.readings
  FROM offers e CROSS JOIN LATERAL (
    SELECT (array_agg(q.model ORDER BY q.seen DESC))[1] AS model, max(q.seen) AS last_seen,
      jsonb_agg(jsonb_build_object('observed_at',q.seen,'ask_usd',q.amount) ORDER BY q.seen DESC) readings
    FROM (
      SELECT o.observed_at AS seen, o.structured_data->>'model' AS model,
        CASE WHEN o.structured_data->>'price_currency'='USD'
          AND jsonb_typeof(o.structured_data->'asking_price')='number'
          AND (o.structured_data->'asking_price')>'0'::jsonb
          THEN o.structured_data->'asking_price' END AS amount
      FROM (
        SELECT source_url,source_id,observed_at,kind,is_superseded,extraction_method,
          structured_data,extraction_metadata,raw_source_ref,submitted_by_user_id
        -- Seek to the event's source clock. Later unrelated vehicle work
        -- cannot push the dealer receipt out of this bounded window.
        FROM public.vehicle_observations WHERE vehicle_id=e.vehicle_id AND observed_at<=e.observed_at
        ORDER BY observed_at DESC LIMIT 6
      ) o
      WHERE o.source_id=e.source_id AND o.source_url=e.source_url AND o.kind='listing'
        AND o.is_superseded=false AND o.submitted_by_user_id IS NULL AND o.observed_at<=now()
        AND public.observation_is_public(o.kind,o.structured_data)
        AND NOT (o.extraction_metadata ?| ARRAY['privacy_redactions','withdrawn_at'])
        AND NOT (o.structured_data ?| ARRAY['privacy_redactions','withdrawn_at'])
        AND o.structured_data->>'stock_id'=e.stock AND o.structured_data->>'source_claims_only'='true'
        AND o.structured_data->>'year'=e.year::text AND lower(o.structured_data->>'make')=lower(e.make)
        AND jsonb_typeof(o.structured_data->'model')='string'
        AND length(btrim(o.structured_data->>'model')) BETWEEN 1 AND 100
        AND o.extraction_metadata->>'snapshot_id' ~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
        AND o.raw_source_ref='listing_page_snapshots:'||(o.extraction_metadata->>'snapshot_id')
        AND o.extraction_metadata->>'source_capture_sha256' ~ '^[a-f0-9]{64}$'
        AND CASE WHEN e.slug='gateway-classic-cars' THEN o.extraction_method='gateway_jsonld_v1'
          ELSE o.extraction_method IN ('dealer_microdata_v1','dealer_microdata_v2')
            AND o.structured_data->>'platform'='streetside_classics' END
    ) q
    HAVING count(q.seen)=count(DISTINCT q.seen) AND count(DISTINCT q.model)=1
  ) h
  -- Withhold a missing or superseded head instead of reviving a prior price.
  WHERE h.last_seen=e.observed_at
)
SELECT coalesce((
  SELECT jsonb_build_object('source',slug,'organization_id',p_organization_id,
    'contract','direct_dealer_history_v1','listings',
    jsonb_agg(jsonb_build_object('stock',stock,'vehicle_id',vehicle_id,'year',year,
      'make',make,'model',model,'source_url',source_url,'readings',readings)
      ORDER BY last_seen DESC, stock))
  FROM history GROUP BY slug
), public.organization_source_inventory_read(p_organization_id,NULL::text));
$reader$;
COMMIT;
