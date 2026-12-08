-- The classified converter requires a declared ISO currency for a numeric ask.
-- GR also publishes an explicitly labelled cash offer with an unqualified "$".
-- Read the dated source quotation on demand. Keep financing and comparison
-- amounts outside this projection. Signed-in members and visitors use the
-- same event; this reader neither requires nor records personal activity.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='8s';

-- A repeated visit may reuse an old URL/hash archive. Its current clock is
-- on the service visit, so index just those receipts for an exact public URL.
CREATE INDEX idx_extraction_runs_gr_dealer_url_completed
  ON public.extraction_runs ((metadata->>'url'), completed_at DESC)
  WHERE source='dealer-direct' AND status='completed'
    AND metadata->>'profile'='public_dealer_direct_v1' AND metadata->>'platform'='gr_auto_gallery';

CREATE SCHEMA IF NOT EXISTS private;
CREATE FUNCTION private.gr_dealer_cash_quotation(p_event_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $quote$
  WITH event AS MATERIALIZED (
    SELECT e.id,e.vehicle_id,e.source_url,e.source_listing_id,
      e.metadata->>'source_observed_at' AS source_clock
    FROM public.vehicle_events e JOIN public.vehicles v ON v.id=e.vehicle_id
    WHERE e.id=p_event_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND e.event_type='listing' AND e.source_platform='GR Auto Gallery'
      AND e.extraction_method='ingest:classified' AND e.ended_at IS NULL AND e.sold_at IS NULL AND e.final_price IS NULL
      AND coalesce(e.event_status,'unknown') IN ('active','open','live','listed','unknown')
      AND e.source_url ~ '^https://www[.]grautogallery[.]com/vehicles/[a-z]{1,3}[0-9]{3,5}(-[a-z0-9]+)?/[a-z0-9-]+$'
      AND split_part(e.source_url,'/',5)=e.source_listing_id
  ), source AS (
    SELECT id FROM public.observation_sources WHERE slug='gr-auto-gallery' AND species='dealer'
  ), candidate AS MATERIALIZED (
    SELECT e.*,o.id AS observation_id,o.observed_at,o.structured_data AS fields,o.extraction_metadata AS proof,
           o.raw_source_ref,o.source_identifier,o.source_id
    FROM event e CROSS JOIN source
    JOIN public.vehicle_observations o ON o.source_id=source.id
    WHERE o.vehicle_id=e.vehicle_id AND o.source_url=e.source_url AND o.kind='listing'
      AND o.extraction_method='dealer_microdata_v2' AND o.analysis_deferred IS TRUE
      AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
      AND o.observed_at=CASE WHEN pg_input_is_valid(e.source_clock,'timestamptz') THEN e.source_clock::timestamptz END
    LIMIT 2
  ), matched AS (
    SELECT c.*,s.id AS snapshot_id,
      (regexp_match(c.fields->>'source_price_text',
        '^Offered at: (\$(?:[1-9][0-9]{0,2}(?:,[0-9]{3}){1,3}|[1-9][0-9]{0,8})(?:[.][0-9]{2})?)(?: From \$[0-9][0-9,]*(?:[.][0-9]{2})? / Month Click Here For More Info)?$'))[1] AS ask_display
    FROM candidate c CROSS JOIN LATERAL (
      SELECT body.id,body.listing_url,body.platform,body.success,body.fetch_method,body.http_status,body.html_sha256,body.fetched_at
      FROM public.listing_page_snapshots body WHERE body.id=
        CASE WHEN pg_input_is_valid(c.proof->>'snapshot_id','uuid') THEN (c.proof->>'snapshot_id')::uuid END
      LIMIT 1
    ) s
    WHERE (SELECT count(*) FROM candidate)=1
      AND c.fields->>'url'=c.source_url AND c.fields->>'stock_id'=c.source_listing_id
      AND c.fields->>'platform'='gr_auto_gallery' AND c.fields->'source_claims_only'='true'::jsonb
      AND c.fields->>'price_currency' IS NULL AND c.fields->>'asking_price' IS NULL
      AND length(c.fields->>'source_price_text') BETWEEN 1 AND 180
      AND s.listing_url=c.source_url AND s.platform='gr_auto_gallery' AND s.success IS TRUE
      AND s.fetch_method='direct' AND s.http_status=200 AND s.html_sha256 ~ '^[a-f0-9]{64}$'
      AND s.html_sha256=c.proof->>'source_capture_sha256'
      -- A later official visit may remove a listing or capture a changed offer
      -- before a new observation reaches the event. Never reattach the older quote.
      AND NOT EXISTS (SELECT FROM public.listing_page_snapshots newer
        WHERE newer.listing_url=s.listing_url AND newer.platform=s.platform AND newer.fetch_method='direct'
          AND newer.fetched_at>c.observed_at AND (newer.http_status IN (404,410) OR
              (newer.success IS TRUE AND newer.http_status=200 AND newer.html_sha256 IS DISTINCT FROM s.html_sha256)))
      -- The dealer parser rejects sold/pending pages before issuing a visit
      -- receipt. Reuse of an older unparsed body or removal is therefore
      -- indistinguishable from no new visit. Only a prior successful admission
      -- of those exact bytes establishes that an older variant was parseable.
      AND NOT EXISTS (
        WITH earlier_bodies AS MATERIALIZED (
          SELECT old.id,old.html_sha256,old.success,old.http_status,old.fetched_at
          FROM public.listing_page_snapshots old
          WHERE old.listing_url=s.listing_url AND old.platform=s.platform AND old.fetch_method='direct'
            AND old.fetched_at<=c.observed_at AND old.id<>s.id
            AND (old.http_status IN (404,410) OR (old.http_status=200 AND old.html_sha256 IS DISTINCT FROM s.html_sha256))
        )
        SELECT FROM earlier_bodies old WHERE old.http_status IN (404,410) OR old.success IS NOT TRUE OR NOT EXISTS (
          SELECT FROM public.vehicle_observations parsed
          WHERE parsed.vehicle_id=c.vehicle_id AND parsed.source_id=c.source_id AND parsed.kind='listing'
            AND parsed.extraction_method='dealer_microdata_v2' AND parsed.analysis_deferred IS TRUE
            AND parsed.source_url=c.source_url AND parsed.raw_source_ref='listing_page_snapshots:'||old.id::text
            AND parsed.extraction_metadata->>'snapshot_id'=old.id::text
            AND parsed.extraction_metadata->>'source_capture_sha256'=old.html_sha256
            AND parsed.structured_data->>'url'=c.source_url AND parsed.structured_data->>'stock_id'=c.source_listing_id
            AND parsed.structured_data->>'platform'=s.platform AND parsed.structured_data->'source_claims_only'='true'::jsonb
            AND parsed.observed_at BETWEEN old.fetched_at AND c.observed_at))
      -- A→B→A reuses A's original snapshot. The later official visit is the
      -- evidence of the change, even when the archive predates B's observation.
      AND NOT EXISTS (
        WITH later_visits AS MATERIALIZED (
          SELECT r.metadata,r.started_at,r.completed_at FROM public.extraction_runs r
          WHERE r.source='dealer-direct' AND r.status='completed' AND r.metadata->>'profile'='public_dealer_direct_v1'
            AND r.metadata->>'platform'='gr_auto_gallery' AND r.metadata->>'url'=s.listing_url
            AND r.metadata->>'source_id'=c.source_id::text
            AND r.completed_at>c.observed_at AND r.completed_at<=statement_timestamp()
        )
        SELECT FROM later_visits visit JOIN public.listing_page_snapshots body ON body.id=
          CASE WHEN pg_input_is_valid(visit.metadata->>'snapshot_id','uuid') THEN (visit.metadata->>'snapshot_id')::uuid END
        CROSS JOIN LATERAL (SELECT
          CASE WHEN pg_input_is_valid(visit.metadata->>'observed_at','timestamptz')
            THEN (visit.metadata->>'observed_at')::timestamptz END AS visit_at,
          CASE WHEN pg_input_is_valid(visit.metadata->>'original_snapshot_fetched_at','timestamptz')
            THEN (visit.metadata->>'original_snapshot_fetched_at')::timestamptz END AS original_at) clocks
        WHERE clocks.visit_at>c.observed_at AND clocks.visit_at BETWEEN visit.started_at AND visit.completed_at
          AND body.listing_url=s.listing_url AND body.platform=s.platform
          AND body.fetch_method='direct' AND body.success IS TRUE AND body.http_status=200
          AND body.fetched_at=clocks.original_at AND body.fetched_at<=clocks.visit_at
          AND body.html_sha256=visit.metadata->>'html_sha256' AND body.html_sha256 ~ '^[a-f0-9]{64}$'
          AND body.html_sha256<>s.html_sha256)
      AND c.raw_source_ref='listing_page_snapshots:'||s.id::text
      AND c.source_identifier='dealer_microdata_v2:'||s.id::text||':'||c.source_clock
      AND ((c.proof->>'clock_basis'='retained_body_capture' AND c.proof->>'acquisition'='retained_direct'
            AND c.proof->>'visit_run_id' IS NULL AND s.fetched_at=c.observed_at)
        OR (c.proof->>'clock_basis'='public_visit' AND c.proof->>'acquisition'='public_direct'
            AND EXISTS (SELECT FROM public.extraction_runs r WHERE r.id=
               CASE WHEN pg_input_is_valid(c.proof->>'visit_run_id','uuid') THEN (c.proof->>'visit_run_id')::uuid END
              AND r.source='dealer-direct' AND r.status='completed'
              AND r.metadata->>'profile'='public_dealer_direct_v1' AND r.metadata->>'platform'=s.platform
              AND r.metadata->>'url'=s.listing_url AND r.metadata->>'source_id'=c.source_id::text
              AND r.metadata->>'snapshot_id'=s.id::text AND r.metadata->>'html_sha256'=s.html_sha256
              AND r.metadata->>'observed_at'=c.source_clock)))
  )
  SELECT jsonb_build_object('event_id',id,'vehicle_id',vehicle_id,'source_url',source_url,'ask_display',ask_display,
    'currency_code',NULL,'observed_at',observed_at,'snapshot_id',snapshot_id,'source_observation_id',observation_id)
  FROM matched WHERE ask_display IS NOT NULL
$quote$;
REVOKE ALL ON FUNCTION private.gr_dealer_cash_quotation(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.gr_dealer_cash_quotation(uuid) TO anon,authenticated;

-- The caller's normal event and vehicle policies must admit this exact row.
-- SQL-standard binding permits the private helper without granting schema use.
CREATE FUNCTION public.dealer_listing_quoted_ask(p_event_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER
RETURN (
  SELECT private.gr_dealer_cash_quotation(e.id)
  FROM public.vehicle_events e JOIN public.vehicles v ON v.id=e.vehicle_id
  WHERE e.id=p_event_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
    AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
);
REVOKE ALL ON FUNCTION public.dealer_listing_quoted_ask(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.dealer_listing_quoted_ask(uuid) TO anon,authenticated;
COMMENT ON FUNCTION public.dealer_listing_quoted_ask(uuid) IS
  'Exact public classified event: dated GR dealer cash offer as printed; ISO currency undeclared. NULL when the retained source/clock cannot establish a single quotation. Does not produce a numeric valuation or a sale.';
COMMIT;
