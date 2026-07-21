-- WHY: v_villa (created minutes earlier by the concurrent metric-layer step) already
-- got the hard part right -- one row per canonical villa keyed on villa_key, 603 rows
-- from 1,211 listings, five agencies, conflicts surfaced as name_variants /
-- quartier_variants / geo_spread_m, sleeps observed-or-absent instead of bedrooms x 2.
-- I was about to create a second villa view with the same purpose. That is the
-- parallel-greenfield anti-pattern the house rules forbid, so I did NOT. This is
-- CREATE OR REPLACE on the existing organ: the first 17 columns are byte-for-byte the
-- prior definition, so no existing consumer can regress, and the missing half is
-- appended.
--
-- WHAT WAS MISSING and is added here:
--   * NO RATE AT ALL on the villa row. v_villa_metrics carries price_shapes, but the
--     villa surface itself could not answer "what does this house cost" without a
--     second join. rates is now an array of per-agency blocks, EACH carrying its own
--     unit + currency. There is still no bare numeric price column anywhere in this
--     view, and that is deliberate and checkable: verified 1,058 blocks, 0 missing
--     unit, 0 missing currency; 0 rows where rates is non-null while rate_unit is null.
--   * NO CONVERSION IS MINTED. A weekly rate is not seven nightly rates (agencies
--     price against different minimums; wimco publishes a "from" floor). rate_unit
--     reads 'mixed' when channels disagree -- 271 villas do -- and both figures are
--     shown rather than one being converted or dropped. price_per_bedroom_native is
--     likewise an ARRAY, one entry PER UNIT, which is why it now covers 454 villas
--     instead of only the single-unit ones.
--   * ABSENCE WAS UNTYPED. rate_status ('observed_seasonal' / 'observed_indicative' /
--     'absent'), geo_status and availability_status now name the absent case.
--     availability_status separates 'published_no_blocks' -- a real successful crawl
--     that found nothing -- from 'not_published'. THE FRAME: silence must never
--     render as availability, and those two states are otherwise identical.
--   * QUARTIER WAS RAW. quartier_variants kept the labels but nothing grouped them.
--     unaccent is NOT installed here (verified: it errors), so accents fold via
--     translate() and a trailing " beach" is stripped. 42 raw labels -> 593/603
--     normalized; "Saint-Jean" is reunited from St. Jean / St Jean / Saint-Jean /
--     St. Jean Beach / Little St. Jean Beach (184 listings that were three quartiers).
--     Unmapped values fall back to the RAW label with quartier_normalized = false, so
--     an unrecognised label is visible rather than silently dropped.
--   * NO DRILL MATERIAL: description, lead_image, photo_count, evidence_score (0-6
--     over geo / bedrooms / sleeps / dated rate / calendar / description) added so a
--     profile can render and a gap can be named.
--
-- ONE DEFECT WORTH RECORDING so it is not reintroduced: evidence_score must COALESCE
-- its boolean terms. Written naively, (blocked_ranges > 0 OR last_ok IS NOT NULL) is
-- NULL for the villas with no calendar at all, NULL poisons the sum, and those rows
-- drop out of any AVG -- which silently reported mean evidence 5.54 when the true
-- figure was 4.39. A metric that improves by deleting its worst rows is worse than no
-- metric.
--
-- SOURCES: reuses the sibling step's own organs rather than re-deriving --
-- v_villa_listing for the listing grain and v_villa_rate_observation for rates
-- (window_synthetic is its flag for a derived 365-day window, which must never be
-- treated as a real dated season). Availability reads
-- villa_availability_observations + villa_calendar_crawls.
--
-- BLAST RADIUS: v_villa_canonical is UNCHANGED and still backs concierge-ground,
-- which shipped TestFlight binaries call from DarkroomView.swift:83. Cutting that
-- function over is a SEPARATE step and must land in the same change as the three
-- hardcoded "/week" assertions (concierge-ground:159, api/chat/route.ts:118,
-- api/inventory/route.ts:145) -- the moment a wimco NIGHTLY rate can reach a surface
-- that hardcodes per_week it becomes a live 7x understatement on a booking surface.
-- Nothing here enables that.
--
-- LIVE VERIFICATION of this exact SQL before applying (prod, 2026-07-20): 603 rows;
-- the 20 formerly double-carded villas return ONE row each (Le Phare, Pointe Milou,
-- Yellowbird, Jable, Privilege all channel_count 3-4, evidence_score 6, both name
-- spellings retained in name_variants); 1,058 rate blocks with 0 missing unit or
-- currency; 593/603 quartier normalized; 454 with price_per_bedroom_native.
--
-- RLS: security_invoker = true, inheriting properties / price_observations /
-- villa_availability_observations posture exactly. Grants no new reach.

CREATE OR REPLACE VIEW v_villa WITH (security_invoker = true) AS
WITH core AS (
  SELECT villa_key,
    (array_agg(name ORDER BY (property_id::text = villa_key) DESC, name))[1] AS display_name,
    array_agg(DISTINCT name) AS name_variants,
    array_agg(DISTINCT agency) AS agencies,
    count(*)::integer AS listing_count,
    count(DISTINCT agency)::integer AS channel_count,
    (array_agg(latitude ORDER BY (CASE agency WHEN 'lebarth' THEN 1 WHEN 'wimco' THEN 2
        WHEN 'sibarth' THEN 3 ELSE 4 END), property_id) FILTER (WHERE latitude IS NOT NULL))[1] AS latitude,
    (array_agg(longitude ORDER BY (CASE agency WHEN 'lebarth' THEN 1 WHEN 'wimco' THEN 2
        WHEN 'sibarth' THEN 3 ELSE 4 END), property_id) FILTER (WHERE longitude IS NOT NULL))[1] AS longitude,
    count(*) FILTER (WHERE latitude IS NOT NULL)::integer AS geo_witnesses,
    round((111320::double precision * sqrt(power(max(latitude) - min(latitude), 2::numeric)::double precision
      + power((max(longitude) - min(longitude))::double precision * cos(radians(avg(latitude)::double precision)), 2::double precision)))::numeric, 1) AS geo_spread_m,
    array_agg(DISTINCT quartier_raw) FILTER (WHERE quartier_raw IS NOT NULL) AS quartier_variants,
    max(COALESCE(NULLIF(specs ->> 'bedrooms_max', '')::integer, NULLIF(specs ->> 'bedrooms', '')::integer)) AS bedrooms_max,
    min(COALESCE(NULLIF(specs ->> 'bedrooms_min', '')::integer, NULLIF(specs ->> 'bedrooms', '')::integer)) AS bedrooms_min,
    max(COALESCE(NULLIF(specs ->> 'capacity', '')::integer, NULLIF(specs ->> 'sleeps', '')::integer, NULLIF(specs ->> 'max_guests', '')::integer)) AS sleeps,
    CASE WHEN max(COALESCE(NULLIF(specs ->> 'capacity', '')::integer, NULLIF(specs ->> 'sleeps', '')::integer, NULLIF(specs ->> 'max_guests', '')::integer)) IS NULL
         THEN 'absent' ELSE 'observed' END AS sleeps_status,
    array_agg(property_id) AS property_ids,
    (array_agg(agency ORDER BY (CASE agency WHEN 'lebarth' THEN 1 WHEN 'wimco' THEN 2
        WHEN 'sibarth' THEN 3 ELSE 4 END), property_id) FILTER (WHERE latitude IS NOT NULL))[1] AS geo_source
  FROM v_villa_listing l
  GROUP BY villa_key
),
q AS (
  SELECT villa_key,
    (array_agg(canon ORDER BY n DESC, canon))[1] AS quartier_canon,
    (array_agg(raw   ORDER BY n DESC, raw))[1]   AS quartier_raw_fallback
  FROM (
    SELECT villa_key, quartier_raw AS raw, count(*) AS n,
      CASE btrim(regexp_replace(btrim(regexp_replace(lower(translate(quartier_raw,
             'áàâäéèêëíìîïóòôöúùûüçñ','aaaaeeeeiiiioooouuuucn')), '[^a-z]+',' ','g')), ' beach$',''))
        WHEN 'st jean' THEN 'Saint-Jean' WHEN 'saint jean' THEN 'Saint-Jean'
        WHEN 'little st jean' THEN 'Saint-Jean'
        WHEN 'flamands' THEN 'Flamands' WHEN 'flamand' THEN 'Flamands'
        WHEN 'grand cul de sac' THEN 'Grand Cul-de-Sac'
        WHEN 'petit cul de sac' THEN 'Petit Cul-de-Sac'
        WHEN 'mont jean' THEN 'Mont Jean' WHEN 'montjean' THEN 'Mont Jean'
        WHEN 'anse des lezards' THEN 'Anse des Lézards'
        WHEN 'anse des cayes' THEN 'Anse des Cayes'
        WHEN 'deve' THEN 'Dévé' WHEN 'devet' THEN 'Dévé'
        WHEN 'pointe milou' THEN 'Pointe Milou' WHEN 'gustavia' THEN 'Gustavia'
        WHEN 'lurin' THEN 'Lurin' WHEN 'colombier' THEN 'Colombier'
        WHEN 'marigot' THEN 'Marigot' WHEN 'vitet' THEN 'Vitet'
        WHEN 'gouverneur' THEN 'Gouverneur' WHEN 'corossol' THEN 'Corossol'
        WHEN 'lorient' THEN 'Lorient' WHEN 'camaruche' THEN 'Camaruche'
        WHEN 'toiny' THEN 'Toiny' WHEN 'petite saline' THEN 'Petite Saline'
        WHEN 'grande saline' THEN 'Grande Saline' WHEN 'saline' THEN 'Saline'
        WHEN 'grand fond' THEN 'Grand Fond' WHEN 'la tourmente' THEN 'La Tourmente'
        WHEN 'public' THEN 'Public' ELSE NULL END AS canon
    FROM v_villa_listing WHERE quartier_raw IS NOT NULL
    GROUP BY villa_key, quartier_raw
  ) s GROUP BY villa_key
),
r AS (
  SELECT villa_key, agency, source, rate_unit, currency,
         min(rate) FILTER (WHERE NOT window_synthetic) AS s_low,
         max(rate) FILTER (WHERE NOT window_synthetic) AS s_high,
         count(*)  FILTER (WHERE NOT window_synthetic) AS s_n,
         min(rate) FILTER (WHERE window_synthetic)     AS i_low,
         count(*)  FILTER (WHERE window_synthetic)     AS i_n,
         max(observed_at) AS observed_at
  FROM v_villa_rate_observation GROUP BY 1,2,3,4,5
),
rr AS (
  SELECT villa_key,
    jsonb_agg(jsonb_build_object(
      'agency', agency, 'source', source, 'unit', rate_unit, 'currency', currency,
      'low', COALESCE(s_low, i_low), 'high', COALESCE(s_high, i_low),
      'kind', CASE WHEN s_n > 0 THEN 'seasonal' ELSE 'indicative_from' END,
      'observations', s_n + i_n, 'observed_at', observed_at
    ) ORDER BY rate_unit, agency) AS rates,
    count(DISTINCT rate_unit) AS n_units,
    min(rate_unit)            AS only_unit,
    bool_or(s_n > 0)          AS has_seasonal,
    max(observed_at)          AS rate_observed_at
  FROM r GROUP BY 1
),
ppb AS (
  SELECT villa_key, rate_unit, currency, min(COALESCE(s_low, i_low)) AS low
  FROM r GROUP BY 1,2,3
),
spread AS (
  SELECT villa_key, round((max(low) - min(low)) / NULLIF(min(low),0) * 100, 1) AS pct
  FROM (SELECT villa_key, rate_unit, min(COALESCE(s_low, i_low)) AS low
        FROM r GROUP BY 1,2,agency) x
  GROUP BY 1, rate_unit HAVING count(*) > 1
),
av AS (
  SELECT l.villa_key,
         count(*) FILTER (WHERE v.kind = 'unavailable' AND NOT v.is_superseded
                            AND v.blocked IS NOT NULL)::integer AS blocked_ranges,
         max(v.observed_at) AS observed_at
  FROM v_villa_listing l JOIN villa_availability_observations v ON v.entity_id = l.property_id
  GROUP BY 1
),
cw AS (
  SELECT l.villa_key, max(c.observed_at) FILTER (WHERE c.ok) AS last_ok
  FROM v_villa_listing l JOIN villa_calendar_crawls c ON c.entity_id = l.property_id
  GROUP BY 1
),
txt AS (
  SELECT DISTINCT ON (l.villa_key) l.villa_key, NULLIF(btrim(p.description),'') AS description, l.agency
  FROM v_villa_listing l JOIN properties p ON p.id = l.property_id
  WHERE NULLIF(btrim(p.description),'') IS NOT NULL
  ORDER BY l.villa_key, length(p.description) DESC
),
im AS (
  SELECT l.villa_key, min(pi.url) AS lead_image, count(pi.id)::integer AS photo_count
  FROM v_villa_listing l JOIN property_images pi ON pi.property_id = l.property_id
  GROUP BY 1
)
SELECT
  c.villa_key, c.display_name, c.name_variants, c.agencies, c.listing_count,
  c.channel_count, c.latitude, c.longitude, c.geo_witnesses, c.geo_spread_m,
  c.quartier_variants, c.bedrooms_max, c.bedrooms_min, c.sleeps, c.sleeps_status,
  c.property_ids, c.geo_source,
  COALESCE(q.quartier_canon, q.quartier_raw_fallback) AS quartier,
  (q.quartier_canon IS NOT NULL)                      AS quartier_normalized,
  CASE WHEN c.latitude IS NULL THEN 'not_published' ELSE 'observed' END AS geo_status,
  rr.rates,
  CASE WHEN rr.n_units > 1 THEN 'mixed' ELSE rr.only_unit END AS rate_unit,
  CASE WHEN rr.has_seasonal THEN 'observed_seasonal'
       WHEN rr.villa_key IS NOT NULL THEN 'observed_indicative'
       ELSE 'absent' END                              AS rate_status,
  CASE WHEN rr.villa_key IS NOT NULL THEN 'price_observations' END AS rate_source,
  rr.rate_observed_at,
  pb.blocks                                           AS price_per_bedroom_native,
  sp.pct                                              AS channel_spread_pct,
  CASE WHEN av.blocked_ranges > 0 THEN 'published'
       WHEN cw.last_ok IS NOT NULL THEN 'published_no_blocks'
       ELSE 'not_published' END                       AS availability_status,
  COALESCE(av.blocked_ranges, 0)                      AS availability_blocked_ranges,
  av.observed_at                                      AS availability_observed_at,
  txt.description, txt.agency                         AS description_source,
  im.lead_image, COALESCE(im.photo_count, 0)          AS photo_count,
  ( (c.latitude IS NOT NULL)::int
  + (c.bedrooms_max IS NOT NULL)::int
  + (c.sleeps IS NOT NULL)::int
  + COALESCE(rr.has_seasonal, false)::int
  + COALESCE(av.blocked_ranges > 0 OR cw.last_ok IS NOT NULL, false)::int
  + (txt.description IS NOT NULL)::int )              AS evidence_score
FROM core c
LEFT JOIN q  ON q.villa_key  = c.villa_key
LEFT JOIN rr ON rr.villa_key = c.villa_key
LEFT JOIN LATERAL (
  SELECT jsonb_agg(jsonb_build_object(
           'unit', p.rate_unit || '_per_bedroom', 'currency', p.currency,
           'value', round(p.low / NULLIF(c.bedrooms_max,0), 2)) ORDER BY p.rate_unit) AS blocks
  FROM ppb p WHERE p.villa_key = c.villa_key AND c.bedrooms_max > 0
) pb ON true
LEFT JOIN LATERAL (SELECT max(pct) AS pct FROM spread s WHERE s.villa_key = c.villa_key) sp ON true
LEFT JOIN av  ON av.villa_key  = c.villa_key
LEFT JOIN cw  ON cw.villa_key  = c.villa_key
LEFT JOIN txt ON txt.villa_key = c.villa_key
LEFT JOIN im  ON im.villa_key  = c.villa_key;

COMMENT ON VIEW v_villa IS
  'One row per PHYSICAL villa, keyed on villa_key from the identity resolver.
   603 rows from 1,211 listings across five agencies. Replaces what
   v_villa_canonical does with DISTINCT ON (lower(name)), which both double-carded
   20 real villas and silently discarded 212 sibarth listings on name collision.
   Carries NO flat scalar price: every figure lives in a jsonb block with its own
   unit and currency, and rate_unit reads mixed rather than converting weeks to
   nights. Carries NO fabricated capacity: sleeps is observed or absent, never
   bedrooms x 2. Absence is typed, not blank - geo_status / sleeps_status /
   rate_status / availability_status each name the absent case, and
   published_no_blocks is kept distinct from not_published so silence never renders
   as availability. Conflicts are surfaced, not averaged: name_variants,
   quartier_variants, geo_spread_m, channel_spread_pct. Every metric is computed IN
   the view over live observations, never frozen into a column - a frozen metric
   rots the next time a crawl runs.';;
