-- ax_mark + ax_story repoint (closeout 2026-07-20, owed item 2).
-- APPLIED LIVE 2026-07-20 via execute_sql; this file kills the repo drift.
--
-- ax_mark: o.logo_url IS NOT NULL credited 320 villas whose "mark" is their
--   AGENCY's favicon mirrored onto them (the borrowed-"S" class). The map
--   serve path already nulls villa logos; the measure now agrees — a villa's
--   agency mark is never its authentication. Measured: 600 -> 280.
-- ax_story: read only metadata.description while ~525 real descriptions sit
--   in organizations.description. Now either counts. Measured: 144 -> 669.
-- Net: orgs above the absent floor 773 -> 849.

CREATE OR REPLACE VIEW v_org_authentication AS
 WITH base AS (
         SELECT s.org_id,
            s.name,
            s.concierge_category,
            s.relevance_tier,
            ((o.metadata -> 'geocode') -> 'conflict') IS NOT NULL AS geo_conflict,
            COALESCE((((o.metadata -> 'geocode') ->> 'source') = ANY (ARRAY['field_survey','applemaps_localsearch','osm_poi_name_match'])) OR ((o.metadata -> 'geocode') ->> 'apple_confirmed_m') IS NOT NULL OR ((o.metadata -> 'geocode') -> 'corroborated') IS NOT NULL, false) AND ((o.metadata -> 'geocode') -> 'conflict') IS NULL AS ax_location,
            o.logo_url IS NOT NULL AND s.concierge_category <> 'villa' AS ax_mark,
            (EXISTS ( SELECT 1
                   FROM concierge_products p
                  WHERE p.org_id = s.org_id AND p.status = 'live' AND p.is_superseded = false)) AS ax_catalogue,
            (EXISTS ( SELECT 1
                   FROM concierge_partner_connections c
                  WHERE c.org_id = s.org_id AND c.channel = 'instagram' AND c.status = 'connected')) AS ax_feed,
            (EXISTS ( SELECT 1
                   FROM publication_features pf
                  WHERE pf.org_id = s.org_id)) AS ax_editorial,
            (NULLIF(o.metadata ->> 'description', '') IS NOT NULL OR NULLIF(o.description, '') IS NOT NULL) AS ax_story
           FROM concierge_supply_stbarth s
             JOIN organizations o ON o.id = s.org_id
        )
 SELECT org_id,
    name,
    concierge_category,
    relevance_tier,
    ax_location,
    ax_mark,
    ax_catalogue,
    ax_feed,
    ax_editorial,
    ax_story,
    ax_location::integer + ax_mark::integer + ax_catalogue::integer + ax_feed::integer + ax_editorial::integer + ax_story::integer AS score,
        CASE
            WHEN (ax_location::integer + ax_mark::integer + ax_catalogue::integer + ax_feed::integer + ax_editorial::integer + ax_story::integer) >= 5 THEN 'embedded'
            WHEN (ax_location::integer + ax_mark::integer + ax_catalogue::integer + ax_feed::integer + ax_editorial::integer + ax_story::integer) >= 3 THEN 'established'
            WHEN (ax_location::integer + ax_mark::integer + ax_catalogue::integer + ax_feed::integer + ax_editorial::integer + ax_story::integer) >= 1 THEN 'emerging'
            ELSE 'absent'
        END AS band,
    array_remove(ARRAY[
        CASE
            WHEN geo_conflict THEN 'storefront survey (Apple conflict)'
            WHEN NOT ax_location THEN 'storefront survey'
            ELSE NULL
        END,
        CASE
            WHEN NOT ax_mark THEN 'capture mark'
            ELSE NULL
        END,
        CASE
            WHEN NOT ax_catalogue THEN 'ingest catalogue'
            ELSE NULL
        END,
        CASE
            WHEN NOT ax_feed THEN 'instagram connect'
            ELSE NULL
        END,
        CASE
            WHEN NOT ax_story THEN 'read profile'
            ELSE NULL
        END], NULL) AS dispatch_gaps
   FROM base;
