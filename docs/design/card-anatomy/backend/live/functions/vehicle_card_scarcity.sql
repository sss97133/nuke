-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_scarcity(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, produced integer, tier text, basis text, production_row_id uuid, source_url text)
 LANGUAGE sql
 STABLE
BEGIN ATOMIC
 SELECT e.vehicle_id,
     e.reported_count,
     e.tier,
         CASE
             WHEN (e.scope_kind = 'variant'::text) THEN 'trim'::text
             WHEN (e.scope_kind = 'body'::text) THEN 'body'::text
             ELSE 'model_year'::text
         END AS "case",
     e.production_row_id,
     e.source_url
    FROM vehicle_card_production_evidence(vehicle_card_scarcity.p_vehicle_ids) e(vehicle_id, production_row_id, source_revision, reported_count, scope_status, scope_kind, period_kind, geography, uncertainty, scope_label, source_url, tier)
   WHERE (e.scope_status = 'selected'::text);
END
