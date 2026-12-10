-- v_unit_listing listed every island.villa row, including villas superseded into a keeper
-- (island_supersede_villas, 2026-12-10: avelarmor-cb2db2 -> avelarmor-b3 and
-- lapetitesereine-7361f4 -> lapetitesereine-b5). A superseded villa has no current listing
-- edges, so the app got an empty duplicate villa page. List current villas only; a reader
-- holding an old unit_id follows island.villa.superseded_by server-side. Same columns and grants.

SET lock_timeout = '5s';
SET statement_timeout = '60s';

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
  ) vv ON true
 WHERE v.superseded_by IS NULL;

COMMENT ON VIEW public.v_unit_listing IS
  'Per villa: name, area, bedrooms, sleeps, the agency lead image and its host (never Airbnb), and the listing agencies '
  'as names (listed_by), organization ids (listed_by_org_ids) and host codes (listed_by_hosts). Current villas only (superseded_by IS NULL). No owner fields.';
