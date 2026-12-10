-- v_unit_rates named every rate row's agency by joining island.host on rate_period.source,
-- which holds the parser name ('listing_rate_json', 'sibarth_rate_row'), not a host code:
-- 0 of 106,699 rate rows matched, so the concierge app showed agency = 'listing_rate_json'
-- on 78,759 of 81,879 rows. The agency is the listing's host: properties.listing_host,
-- which already has a foreign key to island.host(code). Join on it and expose the host
-- code and its organization id, so readers group and link by id, not by a label.
--
-- The newest read per listing and source is now one grouped join instead of a correlated
-- max() per row; anon's count over the old view hit the statement timeout.
--
-- v_unit_listing gains listed_by_org_ids and listed_by_hosts beside listed_by (names, kept
-- for the iOS decoder), so "which agencies list this villa" is answerable by id.
-- Columns are only appended; grants are unchanged. No owner fields are read.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_unit_rates AS
SELECT v.villa_key AS unit_id,
       coalesce(h.name, p.listing_host) AS agency,
       rp.amount AS rate,
       rp.currency,
       coalesce(rp.per, 'week') AS rate_unit,
       round(CASE WHEN coalesce(rp.per, 'week') = 'week' THEN rp.amount / 7 ELSE rp.amount END, 0) AS rate_per_night,
       rp.label AS season_label,
       rp.start_on AS season_start,
       rp.end_on AS season_end,
       rp.bedrooms::int AS bedrooms,
       rp.min_nights::int AS min_nights,
       p.source_url,
       rp.fetched_at AS observed_at,
       h.organization_id AS org_id,
       p.listing_host AS host
  FROM island.villa v
  JOIN island.listing_villa lv ON lv.villa_id = v.id AND lv.superseded_by IS NULL
  JOIN public.properties p ON p.id = lv.property_id
  LEFT JOIN island.host h ON h.code = p.listing_host
  JOIN (SELECT r.property_id, r.source, max(r.fetched_at) AS fetched_at
          FROM island.rate_period r
         GROUP BY r.property_id, r.source) lr ON lr.property_id = lv.property_id
  JOIN island.rate_period rp
    ON rp.property_id = lr.property_id AND rp.source = lr.source AND rp.fetched_at = lr.fetched_at
 WHERE rp.amount IS NOT NULL AND rp.amount > 0
   AND (rp.end_on IS NULL OR rp.end_on >= (now() AT TIME ZONE 'America/St_Barthelemy')::date);

COMMENT ON VIEW public.v_unit_rates IS
  'Per villa, the published rate periods still running from the newest read of each listing and source. '
  'agency = the listing''s host (properties.listing_host -> island.host), with its code (host) and organization id (org_id).';

CREATE OR REPLACE VIEW public.v_unit_listing AS
SELECT v.villa_key AS unit_id,
       v.canonical_name AS name,
       initcap(replace(v.area, '-', ' ')) AS area,
       v.bedrooms::int AS bedrooms,
       vv.sleeps AS guests,
       CASE WHEN vv.lead_image !~* '(airbnb|muscache)' THEN vv.lead_image END AS lead_image,
       CASE WHEN vv.lead_image !~* '(airbnb|muscache)'
            THEN regexp_replace(substring(vv.lead_image FROM '//([^/]+)/'), '^(www|cms|backend|media)\.', '') END AS lead_image_source,
       ag.listed_by,
       NULL::uuid AS org_id,
       ag.listed_by_org_ids,
       ag.listed_by_hosts
  FROM island.villa v
  LEFT JOIN LATERAL (
    SELECT array_agg(DISTINCT coalesce(h.name, p.listing_host)) AS listed_by,
           array_agg(DISTINCT h.organization_id) FILTER (WHERE h.organization_id IS NOT NULL) AS listed_by_org_ids,
           array_agg(DISTINCT p.listing_host) AS listed_by_hosts
      FROM island.listing_villa lv
      JOIN public.properties p ON p.id = lv.property_id
      LEFT JOIN island.host h ON h.code = p.listing_host
     WHERE lv.villa_id = v.id AND lv.superseded_by IS NULL
  ) ag ON true
  LEFT JOIN LATERAL (
    SELECT x.lead_image, x.sleeps FROM public.v_villa x WHERE x.villa_key = v.legacy_property_id::text
  ) vv ON true;

COMMENT ON VIEW public.v_unit_listing IS
  'Per villa: name, area, bedrooms, sleeps, the agency lead image and its host (never Airbnb), and the listing agencies '
  'as names (listed_by), organization ids (listed_by_org_ids) and host codes (listed_by_hosts). No owner fields.';
