-- Internal, read-only review of the current attachment of evidence to a vehicle.
-- psql -v vehicle_ids='{uuid,...}' with a trusted search_path. No reader grants.
-- A case is a display decision. This query deliberately does not award grades.
WITH requested AS MATERIALIZED (
  SELECT DISTINCT id FROM unnest(:'vehicle_ids'::uuid[]) WITH ORDINALITY AS r(id, seq)
  WHERE seq <= 4 AND id IS NOT NULL
), subject AS MATERIALIZED (
  SELECT v.id, v.year, nullif(btrim(v.vin), '') AS vin
  FROM requested k JOIN vehicles v ON v.id = k.id
  WHERE v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
), events AS MATERIALIZED (
  SELECT s.id AS vehicle_id, e.id, e.canonical_listing_url AS lot_key,
         e.updated_at, e.comments_count, e.unique_bidders, e.total_bids,
         e.price_basis_conflict,
         EXISTS (
           SELECT FROM auction_events_canonical other
           WHERE other.canonical_listing_url = e.canonical_listing_url
             AND other.vehicle_id IS DISTINCT FROM s.id
         ) AS conflicting_vehicle
  FROM subject s
  CROSS JOIN LATERAL (
    SELECT a.id, a.canonical_listing_url, a.updated_at, a.comments_count, a.unique_bidders,
           a.total_bids, a.price_basis_conflict
    FROM auction_events_canonical a WHERE a.vehicle_id = s.id
    ORDER BY a.id LIMIT 129
  ) e
), grouped AS (
  -- One lot can have multiple captures. Never combine a bid count on one
  -- event with comments on another. Missing keys cannot corroborate a sale.
  SELECT vehicle_id, lot_key, count(*) AS captures,
         bool_or(conflicting_vehicle) AS crossed,
         bool_or(price_basis_conflict IS TRUE) AS price_conflict,
         bool_or(total_bids >= unique_bidders AND unique_bidders >= 2
                 AND comments_count > 0) AS has_discussion
  FROM events GROUP BY vehicle_id, lot_key
), lots AS (
  SELECT vehicle_id, sum(captures) AS event_rows,
         count(*) FILTER (WHERE nullif(btrim(lot_key),'') IS NOT NULL) AS lot_keys,
         count(*) FILTER (WHERE nullif(btrim(lot_key),'') IS NULL OR crossed OR price_conflict) AS unresolved,
         count(*) FILTER (WHERE nullif(btrim(lot_key),'') IS NOT NULL
                            AND NOT crossed AND NOT price_conflict AND has_discussion) AS activity_keys
  FROM grouped GROUP BY vehicle_id
), inventory AS (
  SELECT s.id AS vehicle_id, g.grade AS legacy_value, g.is_gradeable AS legacy_eligible,
         g.confidence AS legacy_confidence, g.calculated_at AS legacy_at,
         CASE WHEN labels.label_count > 1 OR labels.disagrees THEN 'identity_conflict'
              WHEN labels.label_count = 1 THEN 'early_chassis_label'
              WHEN s.vin IS NOT NULL THEN 'identifier_on_record'
              ELSE 'no_identifier_in_review' END AS identity_basis,
         labels.label_ids, evidence.document_images,
         facts.listing_captures, facts.listing_urls, facts.latest_capture,
         coalesce(l.event_rows,0) AS event_rows, coalesce(l.lot_keys,0) AS lot_keys,
         coalesce(l.unresolved,0) AS unresolved, coalesce(l.activity_keys,0) AS activity_keys,
         (SELECT array_agg(e.id ORDER BY e.id) FROM events e WHERE e.vehicle_id = s.id) AS event_ids,
         (SELECT max(e.updated_at) FROM events e WHERE e.vehicle_id = s.id) AS last_event_read
  FROM subject s LEFT JOIN lots l ON l.vehicle_id = s.id
  LEFT JOIN vehicle_grades g ON g.vehicle_id = s.id
  CROSS JOIN LATERAL (
    SELECT count(DISTINCT upper(btrim(e.vin_value))) AS label_count,
           bool_or(s.vin IS NOT NULL AND upper(btrim(e.vin_value)) <> upper(s.vin)) AS disagrees,
           array_agg(e.id ORDER BY e.id) AS label_ids
    FROM vehicle_vin_evidence e
    WHERE e.vehicle_id = s.id AND s.year < 1981 AND e.retired_at IS NULL
      AND e.vin_class = 'labeled_chassis_pre1981'
      AND nullif(btrim(e.vin_value),'') IS NOT NULL
  ) labels
  CROSS JOIN LATERAL (
    SELECT count(DISTINCT d.image_id) AS document_images
    FROM vehicle_listing_documents d
    WHERE d.vehicle_id = s.id AND d.revoked_at IS NULL
      AND d.doc_type IN ('service_record','receipt_invoice')
  ) evidence
  CROSS JOIN LATERAL (
    SELECT count(*) AS listing_captures, count(DISTINCT origin) AS listing_urls,
           max(ingested_at) AS latest_capture
    FROM (
      SELECT coalesce(nullif(btrim(o.original_source_url),''), nullif(btrim(o.source_url),'')) AS origin,
             o.ingested_at
      FROM vehicle_observations o
      WHERE o.vehicle_id = s.id AND o.kind = 'listing' AND o.is_superseded IS NOT TRUE
      LIMIT 5001
    ) q
  ) facts
)
SELECT vehicle_id, legacy_value, legacy_eligible, legacy_confidence, legacy_at,
       identity_basis, label_ids, document_images,
       CASE WHEN listing_captures <= 5000 THEN listing_captures END AS listing_captures,
       CASE WHEN listing_captures <= 5000 THEN listing_urls END AS listing_urls,
       CASE WHEN listing_captures <= 5000 THEN latest_capture END AS latest_capture,
       CASE WHEN event_rows <= 128 THEN event_ids END AS event_ids,
       CASE WHEN event_rows <= 128 THEN lot_keys END AS lot_keys,
       CASE WHEN event_rows <= 128 THEN activity_keys END AS activity_keys,
       CASE WHEN event_rows <= 128 THEN last_event_read END AS last_event_read,
       CASE WHEN event_rows > 128 OR listing_captures > 5000 THEN 'over_review_limit'
            WHEN identity_basis = 'identity_conflict' THEN 'resolve_identity'
            WHEN unresolved > 0 THEN 'resolve_lot'
            WHEN lot_keys = 0 THEN 'no_direct_lot'
            WHEN activity_keys = 0 THEN 'no_measured_discussion'
            WHEN identity_basis = 'no_identifier_in_review' THEN 'check_identity'
            ELSE 'review_public_activity' END AS next_check
FROM inventory ORDER BY vehicle_id;
