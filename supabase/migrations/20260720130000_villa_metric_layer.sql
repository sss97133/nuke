-- VILLA METRIC LAYER — views and functions only, no frozen scalar columns (cardinal rule 4).
-- Every metric recomputes from observations. A villa with no calendar returns NULL
-- occupancy, never 0: zero and unknown are different claims.
--
-- SCHEMA_LAW §4: derived surfaces are views; this is soft, reversible expansion.
-- v_villa_canonical is NOT touched — concierge-ground is deployed and TestFlight binaries
-- select base_price/guests_estimate/price_verdict from it. These views are built alongside.
--
-- Verified live before writing:
--   organizations has NO 'category' column (the prior attempt's failure). The real
--   classifier is metadata->>'super_category'. business_type is 94% 'other'.
--   price_observations.entity_type is 'villa' (not 'property') for all 3,260 rows.
--   properties.external_id is 'lebarth:{id}' / 'edenrock:{id}' / 'wimco:{id}' but SIBARTH
--   rows carry a BARE numeric external_id — so agency MUST be derived from source_url host,
--   not from external_id. (Splitting external_id on ':' yields ~360 phantom agencies.)

-- ---------------------------------------------------------------------------
-- SPINE. One row per canonical physical villa. Everything else joins to this.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_villa_listing WITH (security_invoker = true) AS
SELECT p.id AS property_id,
       COALESCE(p.metadata->>'canonical_villa_id', p.id::text) AS villa_key,
       p.name, p.region AS quartier_raw, p.latitude, p.longitude,
       p.source_url, p.price_period,
       CASE
         WHEN p.source_url ILIKE '%wimco.com%'                THEN 'wimco'
         WHEN p.source_url ILIKE '%sibarth.com%'              THEN 'sibarth'
         WHEN p.source_url ILIKE '%edenrockvillarental.com%'  THEN 'edenrock'
         WHEN p.source_url ILIKE '%lebarthvillas.com%'        THEN 'lebarth'
         WHEN p.source_url ILIKE '%elanvillarental%'          THEN 'elan'
         ELSE 'unknown'
       END AS agency,
       p.specs, p.metadata
FROM properties p
WHERE p.property_type = 'villa' AND p.country = 'BL';

CREATE OR REPLACE VIEW v_villa WITH (security_invoker = true) AS
SELECT l.villa_key,
       (array_agg(l.name ORDER BY (l.property_id::text = l.villa_key) DESC, l.name))[1] AS display_name,
       array_agg(DISTINCT l.name)     AS name_variants,
       array_agg(DISTINCT l.agency)   AS agencies,
       count(*)::int                  AS listing_count,
       count(DISTINCT l.agency)::int  AS channel_count,
       -- geo: identity resolution rescues coordinates for Eden Rock, which publishes none.
       avg(l.latitude)  FILTER (WHERE l.latitude  IS NOT NULL) AS latitude,
       avg(l.longitude) FILTER (WHERE l.longitude IS NOT NULL) AS longitude,
       count(*) FILTER (WHERE l.latitude IS NOT NULL)::int     AS geo_witnesses,
       -- max pairwise coordinate disagreement inside the cluster, surfaced not averaged away
       round((111320 * sqrt(
          power(max(l.latitude) - min(l.latitude), 2) +
          power((max(l.longitude) - min(l.longitude)) * cos(radians(avg(l.latitude))), 2)
       ))::numeric, 1) AS geo_spread_m,
       array_agg(DISTINCT l.quartier_raw) FILTER (WHERE l.quartier_raw IS NOT NULL) AS quartier_variants,
       max(COALESCE(NULLIF(l.specs->>'bedrooms_max','')::int,
                    NULLIF(l.specs->>'bedrooms','')::int))     AS bedrooms_max,
       min(COALESCE(NULLIF(l.specs->>'bedrooms_min','')::int,
                    NULLIF(l.specs->>'bedrooms','')::int))     AS bedrooms_min,
       -- REAL capacity only. Never bedrooms x 2 (that fabrication contradicts the observed
       -- number in 20 of 446 comparable cases, worst error 6 guests).
       max(COALESCE(NULLIF(l.specs->>'capacity','')::int,
                    NULLIF(l.specs->>'sleeps','')::int,
                    NULLIF(l.specs->>'max_guests','')::int))   AS sleeps,
       CASE WHEN max(COALESCE(NULLIF(l.specs->>'capacity','')::int,
                              NULLIF(l.specs->>'sleeps','')::int,
                              NULLIF(l.specs->>'max_guests','')::int)) IS NULL
            THEN 'absent' ELSE 'observed' END                  AS sleeps_status,
       array_agg(l.property_id)                                AS property_ids
FROM v_villa_listing l
GROUP BY l.villa_key;

COMMENT ON VIEW v_villa IS
  'One row per canonical physical villa (603), keyed on metadata.canonical_villa_id.
   Replaces v_villa_canonical''s DISTINCT ON (lower(name)) collapse, which silently
   discarded 212 Sibarth listings on name collision. Carries NO scalar price — rates are
   observations (see v_villa_price_shape). sleeps is observed or absent, never derived.';

-- ---------------------------------------------------------------------------
-- COVERAGE. The honesty layer. Must be consulted before any occupancy claim.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_villa_calendar_coverage WITH (security_invoker = true) AS
SELECT v.villa_key,
       v.display_name,
       count(c.id) FILTER (WHERE c.ok)::int AS ok_crawls,
       max(c.observed_at) FILTER (WHERE c.ok) AS last_ok_at,
       array_agg(DISTINCT c.source) FILTER (WHERE c.ok) AS calendar_sources,
       CASE WHEN count(c.id) FILTER (WHERE c.ok) > 0
            THEN 'covered' ELSE 'unknown' END AS calendar_status
FROM v_villa v
LEFT JOIN v_villa_listing l ON l.villa_key = v.villa_key
LEFT JOIN villa_calendar_crawls c ON c.entity_id = l.property_id
GROUP BY v.villa_key, v.display_name;

COMMENT ON VIEW v_villa_calendar_coverage IS
  'THE FRAME made queryable: distinguishes "this villa has no blocked dates" from
   "no agency listing this villa publishes a calendar at all". Sibarth and WIMCO publish
   none, so ~285 of 603 villas are permanently ''unknown'' from current sources. A surface
   that renders unknown as available is lying.';

-- ---------------------------------------------------------------------------
-- M1. OCCUPANCY — parameterised by window, because occupancy is meaningless without one.
-- Interval-UNION via range_agg, never SUM: ranges overlap on 164 of 180 Le Barth villas
-- and naive SUM yields >365-night years.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION villa_occupancy(p_window daterange, p_include_pending boolean DEFAULT false)
RETURNS TABLE (
  villa_key        text,
  display_name     text,
  calendar_status  text,
  nights_in_window int,
  nights_blocked   int,
  occupancy_pct    numeric,
  block_count      int,
  calendar_sources text[]
)
LANGUAGE sql STABLE AS $$
  WITH win AS (SELECT (upper(p_window) - lower(p_window))::int AS n),
  blocks AS (
    SELECT l.villa_key,
           range_agg(a.blocked * p_window) AS mr,
           count(*)::int AS block_count
    FROM villa_availability_observations a
    JOIN v_villa_listing l ON l.property_id = a.entity_id
    WHERE NOT a.is_superseded
      AND a.blocked IS NOT NULL
      AND a.blocked && p_window
      AND (a.kind = 'unavailable' OR (p_include_pending AND a.kind = 'pending'))
    GROUP BY l.villa_key
  ),
  nights AS (
    SELECT b.villa_key, b.block_count,
           (SELECT COALESCE(sum((upper(r) - lower(r))::int), 0)
            FROM unnest(b.mr) r) AS nights_blocked
    FROM blocks b
  )
  SELECT cov.villa_key, cov.display_name, cov.calendar_status,
         win.n,
         CASE WHEN cov.calendar_status = 'covered' THEN COALESCE(n.nights_blocked, 0) END,
         -- NULL, not 0, when we have never successfully read a calendar for this villa.
         CASE WHEN cov.calendar_status = 'covered'
              THEN round(100.0 * COALESCE(n.nights_blocked, 0) / NULLIF(win.n, 0), 1) END,
         CASE WHEN cov.calendar_status = 'covered' THEN COALESCE(n.block_count, 0) END,
         cov.calendar_sources
  FROM v_villa_calendar_coverage cov
  CROSS JOIN win
  LEFT JOIN nights n ON n.villa_key = cov.villa_key;
$$;

COMMENT ON FUNCTION villa_occupancy(daterange, boolean) IS
  'Occupancy for an explicit window. Returns NULL occupancy_pct (not 0) for villas whose
   calendar was never successfully read. CAUTION: blocked != booked — agency blackouts
   conflate paid stays, owner use and maintenance. This is offerability, not demand.
   Example: SELECT * FROM villa_occupancy(daterange(''2026-12-20'',''2026-12-28''));';

-- Festive-week taken-ness, the concierge''s actual question.
CREATE OR REPLACE VIEW v_villa_festive_2026 WITH (security_invoker = true) AS
SELECT o.*, (o.nights_blocked >= 4) AS taken
FROM villa_occupancy(daterange('2026-12-27','2027-01-03')) o;

-- ---------------------------------------------------------------------------
-- M2. PRICE SHAPE — amplitude within a held-constant tier, never across sizes.
-- Synthetic 365-day windows are excluded: they overlap everything and are marked
-- window_derived ("not a published fact") by the ingester itself.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_villa_rate_observation WITH (security_invoker = true) AS
SELECT l.villa_key, l.agency, po.id AS observation_id, po.entity_id AS property_id,
       po.rate, po.rate_unit, po.currency, po.season_label, po.season_start, po.season_end,
       daterange(po.season_start, po.season_end, '[]') AS season_window,
       NULLIF(po.structured_data->>'rooms_quantity','')::int AS rooms_quantity,
       (po.structured_data ? 'window_derived') AS window_synthetic,
       po.source, po.method, po.observed_at, po.trust, po.confidence_score,
       po.structured_data->>'source_url' AS source_url
FROM price_observations po
JOIN v_villa_listing l ON l.property_id = po.entity_id
WHERE po.entity_type = 'villa' AND NOT po.is_superseded;

CREATE OR REPLACE VIEW v_villa_price_shape WITH (security_invoker = true) AS
WITH tiered AS (
  SELECT villa_key, agency, source, rate_unit, currency, rooms_quantity,
         count(*)::int AS window_count,
         min(rate) AS rate_min, max(rate) AS rate_max,
         max(rate) FILTER (WHERE season_window && daterange('2026-12-20','2027-01-05')) AS festive_rate
  FROM v_villa_rate_observation
  WHERE NOT window_synthetic AND rate > 0
  GROUP BY 1,2,3,4,5,6
)
SELECT villa_key, agency, source, rate_unit, currency, rooms_quantity, window_count,
       rate_min, rate_max, festive_rate,
       CASE WHEN window_count >= 2 AND rate_min > 0
            THEN round(rate_max / rate_min, 2) END AS amplitude,
       CASE WHEN window_count < 2 OR rate_min IS NULL THEN NULL
            WHEN rate_max / rate_min >= 3   THEN 'festive'
            WHEN rate_max / rate_min <  1.5 THEN 'flat'
            ELSE 'seasonal' END AS price_shape,
       -- the only cross-size comparable, and only inside one unit
       CASE WHEN rooms_quantity > 0 AND rate_unit = 'per_week'
            THEN round(rate_min / rooms_quantity / 7.0, 0) END AS min_per_bedroom_per_night,
       -- INVARIANT: no window may out-price the festive window for the same villa+tier+source.
       -- Quarantine predicate, never a delete. Currently fires on 2 rows, both visible typos.
       (festive_rate IS NOT NULL AND rate_max > festive_rate) AS suspect_rate
FROM tiered;

COMMENT ON VIEW v_villa_price_shape IS
  'Rate amplitude partitioned by (villa, agency, rate_unit, rooms_quantity) — holding tier
   constant, else villa size masquerades as season. Season LABELS are free text and unusable
   as a key (19 Le Barth variants, 15 Eden Rock); the date window is the only sound key.
   suspect_rate=true is a review queue, not an auto-suppression.';

-- ---------------------------------------------------------------------------
-- M3. CHANNEL — how many houses list this villa, and do they agree on the number.
-- Comparison requires SAME bedroom tier AND overlapping windows (Jaccard >= 0.5).
-- Ignoring tier manufactures dispersion: 3H is $130k at 6BR vs $160k at 9BR, same agency.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_villa_channel_dispersion WITH (security_invoker = true) AS
WITH pairs AS (
  SELECT a.villa_key, a.agency AS agency_a, b.agency AS agency_b,
         a.rooms_quantity, a.rate AS rate_a, b.rate AS rate_b,
         a.season_window AS win_a, b.season_window AS win_b,
         a.season_label AS label_a, b.season_label AS label_b,
         a.source_url AS url_a, b.source_url AS url_b,
         -- interval Jaccard over the two published season windows
         (upper(a.season_window * b.season_window) - lower(a.season_window * b.season_window))::numeric
         / NULLIF((upper(range_merge(a.season_window, b.season_window))
                 - lower(range_merge(a.season_window, b.season_window)))::numeric, 0) AS jaccard
  FROM v_villa_rate_observation a
  JOIN v_villa_rate_observation b
    ON b.villa_key = a.villa_key
   AND b.agency    > a.agency                    -- unordered pairs, cross-agency only
   AND b.rooms_quantity IS NOT DISTINCT FROM a.rooms_quantity
   AND b.rate_unit  = a.rate_unit
   AND b.currency   = a.currency
   AND b.season_window && a.season_window
  WHERE NOT a.window_synthetic AND NOT b.window_synthetic
    AND a.rate > 0 AND b.rate > 0
)
SELECT *,
       round(100.0 * abs(rate_a - rate_b) / GREATEST(rate_a, rate_b), 1) AS gap_pct
FROM pairs
WHERE jaccard >= 0.5;

CREATE OR REPLACE VIEW v_villa_channel WITH (security_invoker = true) AS
SELECT v.villa_key, v.display_name, v.channel_count, v.agencies,
       d.comparisons, d.median_gap_pct, d.max_gap_pct,
       CASE WHEN d.comparisons IS NULL THEN 'not_comparable'
            WHEN d.max_gap_pct < 1     THEN 'agree'
            WHEN d.max_gap_pct < 15    THEN 'minor_disagreement'
            ELSE 'material_disagreement' END AS channel_verdict
FROM v_villa v
LEFT JOIN (
  SELECT villa_key, count(*)::int AS comparisons,
         round(percentile_cont(0.5) WITHIN GROUP (ORDER BY gap_pct)::numeric, 1) AS median_gap_pct,
         max(gap_pct) AS max_gap_pct
  FROM v_villa_channel_dispersion GROUP BY villa_key
) d ON d.villa_key = v.villa_key;

-- ---------------------------------------------------------------------------
-- M4. PLACE — distance to amenity. TWO exclusions are mandatory or the metric lies:
--  (a) 369 VILLA records live inside organizations and match as "nearest amenity";
--  (b) 78% of BL orgs share a coordinate with another (biggest stack: 143 on one point),
--      so anything below address-grade is a quartier centroid wearing a pin.
-- Unfiltered this metric reported ZERO remote villas, erasing the genuinely isolated
-- houses — which are exactly what a concierge must flag.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_place_anchor WITH (security_invoker = true) AS
SELECT o.id, COALESCE(o.business_name, o.name) AS anchor_name,
       o.latitude, o.longitude,
       o.metadata->>'super_category' AS super_category,
       CASE o.metadata->>'super_category'
         WHEN 'restaurants-soiree'    THEN 'dining'
         WHEN 'alimentation-boissons' THEN 'grocery'
         WHEN 'boutiques'             THEN 'retail'
         WHEN 'sante'                 THEN 'health'
       END AS anchor_class,
       o.metadata->'geocode'->>'precision' AS geo_precision
FROM organizations o
WHERE o.country = 'BL'
  AND o.latitude IS NOT NULL AND o.longitude IS NOT NULL
  AND NOT (o.metadata ? 'villa_name')                              -- (a)
  AND o.metadata->'geocode'->>'precision' IN ('address','poi')     -- (b)
  AND o.metadata->>'super_category' IS NOT NULL;

CREATE OR REPLACE VIEW v_villa_place WITH (security_invoker = true) AS
WITH d AS (
  SELECT v.villa_key, a.anchor_class, a.anchor_name,
         111320 * sqrt(power(a.latitude - v.latitude, 2)
                     + power((a.longitude - v.longitude) * cos(radians(v.latitude)), 2)) AS m
  FROM v_villa v JOIN v_place_anchor a ON a.anchor_class IS NOT NULL
  WHERE v.latitude IS NOT NULL
)
SELECT v.villa_key, v.display_name,
       CASE WHEN v.latitude IS NULL THEN 'no_coordinates' ELSE 'scored' END AS place_status,
       (SELECT round(min(m)) FROM d WHERE d.villa_key=v.villa_key AND anchor_class='dining')  AS nearest_dining_m,
       (SELECT anchor_name FROM d WHERE d.villa_key=v.villa_key AND anchor_class='dining'  ORDER BY m LIMIT 1) AS nearest_dining,
       (SELECT round(min(m)) FROM d WHERE d.villa_key=v.villa_key AND anchor_class='grocery') AS nearest_grocery_m,
       (SELECT anchor_name FROM d WHERE d.villa_key=v.villa_key AND anchor_class='grocery' ORDER BY m LIMIT 1) AS nearest_grocery,
       (SELECT round(min(m)) FROM d WHERE d.villa_key=v.villa_key AND anchor_class='retail')  AS nearest_retail_m,
       (SELECT count(*)::int FROM d WHERE d.villa_key=v.villa_key AND m <= 1000)              AS amenities_within_1km,
       (SELECT count(*)=0    FROM d WHERE d.villa_key=v.villa_key AND m <= 1000)              AS is_remote
FROM v_villa v;

COMMENT ON VIEW v_villa_place IS
  'Straight-line metres to the nearest address-grade amenity. NOT walk time — St Barth is
   steep and switchbacked; 364 m straight-line can be a 15-minute climb. Rendering these as
   minutes would be a fabrication of the same class as guests_estimate.';

-- ---------------------------------------------------------------------------
-- M5. EDITORIAL — real at ORG level, near-absent at villa level. Stated, not hidden.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_org_editorial WITH (security_invoker = true) AS
SELECT f.org_id, o.business_name,
       count(*)::int AS features,
       count(*) FILTER (WHERE f.feature_kind='editorial')::int AS editorial,
       count(*) FILTER (WHERE f.feature_kind='ad')::int        AS ads,
       array_agg(DISTINCT f.publication) AS publications,
       array_agg(DISTINCT f.edition)     AS editions,
       jsonb_agg(jsonb_build_object('publication',f.publication,'edition',f.edition,
                 'printed_page',f.printed_page,'kind',f.feature_kind,'confidence',f.confidence)
                 ORDER BY f.printed_page) AS citations
FROM publication_features f
LEFT JOIN organizations o ON o.id = f.org_id
WHERE f.org_id IS NOT NULL
GROUP BY f.org_id, o.business_name;

COMMENT ON VIEW v_org_editorial IS
  'All 368 rows are ONE publication (Saint Barth Guest Book), ONE edition — not L''Officiel.
   THE FRAME: Guest Book is over-surfaced and carries bad data; it is a witness to be
   adjudicated against others, never a prestige badge.';

-- One row per villa: aggregate over the cluster's listings, else a 4-listing villa
-- would emit 4 editorial rows and inflate every count downstream.
CREATE OR REPLACE VIEW v_villa_editorial WITH (security_invoker = true) AS
WITH villa_org AS (
  SELECT DISTINCT l.villa_key, p.owner_org_id
  FROM v_villa_listing l JOIN properties p ON p.id = l.property_id
  WHERE p.owner_org_id IS NOT NULL
)
SELECT v.villa_key, v.display_name,
       COALESCE(sum(e.features), 0)::int AS features,
       jsonb_agg(e.citations) FILTER (WHERE e.citations IS NOT NULL) AS citations,
       CASE WHEN count(e.org_id) = 0 THEN 'no_print_record' ELSE 'in_print' END AS editorial_status
FROM v_villa v
LEFT JOIN villa_org vo      ON vo.villa_key = v.villa_key
LEFT JOIN v_org_editorial e ON e.org_id = vo.owner_org_id
GROUP BY v.villa_key, v.display_name;

-- ---------------------------------------------------------------------------
-- ROLLUP — one row per villa with every metric that is computable, plus the
-- status column that says why each absent one is absent.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_villa_metrics WITH (security_invoker = true) AS
SELECT v.villa_key, v.display_name, v.agencies, v.channel_count,
       v.bedrooms_min, v.bedrooms_max, v.sleeps, v.sleeps_status,
       v.latitude, v.longitude, v.geo_spread_m, v.quartier_variants,
       cov.calendar_status, cov.last_ok_at,
       ch.channel_verdict, ch.comparisons AS rate_comparisons, ch.max_gap_pct,
       pl.place_status, pl.nearest_dining_m, pl.nearest_grocery_m,
       pl.amenities_within_1km, pl.is_remote,
       ps.shapes AS price_shapes,
       ed.editorial_status
FROM v_villa v
LEFT JOIN v_villa_calendar_coverage cov ON cov.villa_key = v.villa_key
LEFT JOIN v_villa_channel ch            ON ch.villa_key  = v.villa_key
LEFT JOIN v_villa_place pl              ON pl.villa_key  = v.villa_key
LEFT JOIN v_villa_editorial ed          ON ed.villa_key  = v.villa_key
LEFT JOIN (
  SELECT villa_key, jsonb_agg(jsonb_build_object('agency',agency,'unit',rate_unit,
           'rooms',rooms_quantity,'min',rate_min,'max',rate_max,'amplitude',amplitude,
           'shape',price_shape,'suspect',suspect_rate)) AS shapes
  FROM v_villa_price_shape GROUP BY villa_key
) ps ON ps.villa_key = v.villa_key;

COMMENT ON VIEW v_villa_metrics IS
  'One row per canonical villa (603). Every metric carries a *_status sibling naming why an
   absent value is absent. Nothing here is stored — all of it recomputes from observations,
   so it cannot rot silently when the next crawl lands (cardinal rule 4).';
