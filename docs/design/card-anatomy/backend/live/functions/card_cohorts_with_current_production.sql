-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_cohorts_with_current_production(p_vehicle_ids uuid[])
 RETURNS SETOF vehicle_card_cohort
 LANGUAGE sql
 STABLE
BEGIN ATOMIC
 WITH latest AS MATERIALIZED (
          SELECT i.id,
             c_1.snapshot
            FROM ((( SELECT DISTINCT unnest((card_cohorts_with_current_production.p_vehicle_ids)[1:200]) AS id) i
              JOIN vehicles v ON (((v.id = i.id) AND (v.is_public IS TRUE) AND (v.deleted_at IS NULL) AND (v.merged_into_vehicle_id IS NULL) AND (v.listing_kind IS DISTINCT FROM 'non_vehicle_item'::text))))
              CROSS JOIN LATERAL ( SELECT h.*::vehicle_card_cohort AS snapshot
                    FROM vehicle_card_cohort h
                   WHERE (h.vehicle_id = i.id)
                   ORDER BY h.as_of DESC
                  LIMIT 1) c_1)
         ), current_claim AS MATERIALIZED (
          SELECT s_1.vehicle_id,
             s_1.produced,
             s_1.tier,
             s_1.source_url
            FROM vehicle_card_scarcity(( SELECT array_agg(latest.id) AS array_agg
                    FROM latest)) s_1(vehicle_id, produced, tier, basis, production_row_id, source_url)
         )
  SELECT c.snapshot
    FROM (latest c
      LEFT JOIN current_claim s ON ((s.vehicle_id = c.id)))
   WHERE ((NOT ((c.snapshot).produced IS DISTINCT FROM s.produced)) AND (NOT ((c.snapshot).rarity_tier IS DISTINCT FROM COALESCE(s.tier, 'unrated'::text))) AND (NOT ((c.snapshot).production_url IS DISTINCT FROM s.source_url)));
END
