-- Read-only operator assay for PCarMarket lot identity (source -> episode -> vehicle).
-- Serves the Sources inspector: one listing address must not silently name multiple
-- public vehicles, and a raw source ID must not be used as a global join key if
-- it names multiple canonical addresses. Source IDs may be fallback slug tokens.
-- Do not infer the correct car from a collision; compare retained source evidence,
-- then use the existing identity revision / relink path. No merges or data writes.
WITH base AS MATERIALIZED (
  SELECT e.id, e.vehicle_id, e.source_listing_id, e.source_url,
         public.canonical_listing_url(e.source_url) AS listing_key,
         nullif(upper(btrim(v.vin)), '') AS vin,
         v.listing_kind
    FROM public.vehicle_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
   WHERE e.source_platform = 'pcarmarket'
     AND nullif(btrim(e.source_url), '') IS NOT NULL
     AND e.duplicate_of_event_id IS NULL
     AND v.is_public AND v.deleted_at IS NULL
     AND v.merged_into_vehicle_id IS NULL
), url_groups AS (
  SELECT listing_key, count(*) AS event_rows,
         count(DISTINCT vehicle_id) AS vehicles,
         count(DISTINCT vin) AS distinct_recorded_vins,
         array_agg(DISTINCT source_url ORDER BY source_url) AS raw_urls,
         array_agg(DISTINCT vehicle_id ORDER BY vehicle_id) AS vehicle_ids,
         array_agg(id ORDER BY id) AS event_ids
    FROM base GROUP BY listing_key
), source_id_groups AS (
  SELECT source_listing_id, count(*) AS event_rows,
         count(DISTINCT listing_key) AS canonical_addresses
    FROM base
   WHERE nullif(btrim(source_listing_id), '') IS NOT NULL
   GROUP BY source_listing_id
), conflicts AS MATERIALIZED (
  SELECT g.*, EXISTS (
    SELECT 1 FROM public.import_queue q
     WHERE q.listing_url = ANY(g.raw_urls || ARRAY[
       g.listing_key, g.listing_key || '/',
       replace(g.listing_key, 'https://', 'https://www.'),
       replace(g.listing_key, 'https://', 'https://www.') || '/',
       replace(g.listing_key, 'https://', 'http://'),
       replace(g.listing_key, 'https://', 'http://') || '/',
       replace(g.listing_key, 'https://', 'http://www.'),
       replace(g.listing_key, 'https://', 'http://www.') || '/'
     ])
       AND q.status = 'revision' AND q.outcome IS NULL
       AND 'identity_match' = ANY(q.revision_missing)
  ) AS open_identity_revision_at_address
    FROM url_groups g WHERE g.vehicles > 1
), candidates AS (
  SELECT * FROM conflicts
   ORDER BY (distinct_recorded_vins > 1) DESC,
            open_identity_revision_at_address ASC, listing_key
   LIMIT 25
), with_snapshot AS (
  SELECT c.listing_key, c.vehicles, c.distinct_recorded_vins, c.vehicle_ids, c.event_ids,
         c.open_identity_revision_at_address, s.id AS retained_snapshot_id,
         s.fetched_at AS retained_snapshot_at
    FROM candidates c
    LEFT JOIN LATERAL (
      SELECT p.id, p.fetched_at
        FROM public.listing_page_snapshots p
       WHERE p.listing_url = ANY(c.raw_urls || ARRAY[
         c.listing_key, c.listing_key || '/',
         replace(c.listing_key, 'https://', 'https://www.'),
         replace(c.listing_key, 'https://', 'https://www.') || '/',
         replace(c.listing_key, 'https://', 'http://'),
         replace(c.listing_key, 'https://', 'http://') || '/',
         replace(c.listing_key, 'https://', 'http://www.'),
         replace(c.listing_key, 'https://', 'http://www.') || '/'
       ]) AND p.success
       ORDER BY p.fetched_at DESC NULLS LAST, p.id
       LIMIT 1
    ) s ON true
)
SELECT clock_timestamp() AS measured_at,
       (SELECT count(*) FROM base) AS admitted_event_rows,
       (SELECT count(*) FROM url_groups) AS canonical_addresses,
       (SELECT count(*) FROM base WHERE listing_kind = 'non_vehicle_item') AS marked_nonvehicle_event_rows,
       (SELECT count(*) FROM source_id_groups WHERE canonical_addresses > 1) AS colliding_source_ids,
       (SELECT sum(event_rows) FROM source_id_groups WHERE canonical_addresses > 1) AS event_rows_with_colliding_id,
       (SELECT max(canonical_addresses) FROM source_id_groups) AS max_addresses_per_source_id,
       (SELECT count(*) FROM conflicts) AS multi_vehicle_addresses,
       (SELECT count(*) FROM conflicts WHERE distinct_recorded_vins > 1) AS conflicting_recorded_vin_addresses,
       (SELECT count(*) FROM conflicts WHERE open_identity_revision_at_address) AS multi_vehicle_addresses_with_revision,
       (SELECT count(*) FROM conflicts WHERE distinct_recorded_vins > 1 AND open_identity_revision_at_address) AS conflicting_vin_addresses_with_revision,
       coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY (s.distinct_recorded_vins > 1) DESC, s.open_identity_revision_at_address ASC, s.listing_key) FROM with_snapshot s), '[]'::jsonb) AS next_candidates;
-- A retained snapshot pointer is not a passed identity test, and no pointer is
-- not evidence that no source exists. Match the page's actual VIN and lot first.
-- Revision coverage uses exact normalized address variants only, not a census of
-- all revisions. Equal VIN strings are not proof that the records may be merged.
