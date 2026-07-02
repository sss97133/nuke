-- Closure quarantine — concierge_supply_stbarth (L'Officiel Concierge).
--
-- Origin: first live archetype test, 2026-07-02. An on-island operator caught
-- LE SERENO AL MARE in the catalog — closed since April. A concierge that
-- recommends a dead restaurant is lying; staleness is a data-layer problem,
-- not a UI problem (same doctrine as the price bind gate).
--
-- Mechanic: operating-status testimony lands in user_observations
-- (kind='availability', structured_data: {org_id, status:'closed', …}) with
-- full source DNA. The supply view excludes any org carrying a fresh,
-- non-superseded closed-status observation. Soft quarantine — the org row is
-- untouched; a reopening is a NEW observation that supersedes the closure.

create or replace view public.concierge_supply_stbarth as
 SELECT id AS org_id,
    name,
    city,
    country,
    metadata ->> 'super_category' AS super_category,
    COALESCE(metadata ->> 'subcategory_slug', array_to_string(services_offered, ',')) AS subcategory,
        CASE
            WHEN 'villa-rental' = ANY (COALESCE(services_offered, '{}'::text[])) THEN 'villa'
            WHEN (metadata ->> 'super_category') = 'villas' THEN 'villa'
            WHEN (metadata ->> 'super_category') = 'restaurants-soiree' THEN 'dining_nightlife'
            WHEN (metadata ->> 'super_category') = 'tourisme' THEN 'experience'
            WHEN (metadata ->> 'super_category') = 'boutiques' THEN 'retail'
            WHEN (metadata ->> 'super_category') = 'maison' THEN 'home_services'
            WHEN (metadata ->> 'super_category') = 'alimentation-boissons' THEN 'provisioning'
            WHEN (metadata ->> 'super_category') = 'vehicules' THEN 'transport'
            ELSE 'infrastructure'
        END AS concierge_category,
        CASE
            WHEN (metadata ->> 'super_category') = 'villas' OR ('villa-rental' = ANY (COALESCE(services_offered, '{}'::text[]))) THEN 1
            WHEN (metadata ->> 'super_category') = ANY (ARRAY['restaurants-soiree', 'tourisme', 'boutiques', 'maison']) THEN 2
            WHEN (metadata ->> 'super_category') = ANY (ARRAY['alimentation-boissons', 'vehicules', 'communication']) THEN 3
            ELSE 4
        END AS relevance_tier,
    metadata ->> 'agency' AS villa_agency,
    (metadata ->> 'price_low')::numeric AS price_low,
    (metadata ->> 'price_high')::numeric AS price_high,
    COALESCE(phone, metadata ->> 'phone') AS phone,
    metadata ->> 'instagram' AS instagram,
    website,
    COALESCE((metadata -> 'images') ->> 0, (metadata -> 'photos') ->> 0) AS lead_image,
    metadata ->> 'source' AS source,
    metadata ->> 'scraped_at' AS scraped_at
   FROM organizations o
  WHERE (metadata ->> 'project') = 'lofficiel-concierge'
    -- the closure quarantine: no org with live closed-status testimony
    AND NOT EXISTS (
      SELECT 1
      FROM user_observations uo
      WHERE uo.kind = 'availability'
        AND COALESCE(uo.is_superseded, false) = false
        AND uo.structured_data ->> 'org_id' = o.id::text
        AND uo.structured_data ->> 'status' = 'closed'
    );
