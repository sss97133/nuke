-- card_production_demand: the work queue for cited production counts, ranked by how many live cards each make, model and
-- year covers.
--
-- A card prints its set zone only when a cited, scope-reviewed production count selects for it (vehicle_card_scarcity).
-- This view is the other side of that gate: for every make/model/year among the live set's latest cohort rows, how many
-- cards it covers, whether a cited row exists at all, and whether a reviewed eligible one does. A source is worth seeding
-- when `cards` is high and `status` is 'no_cited_row' or 'reference_only'. It decides nothing about a card; the gate
-- (vehicle_card_production_evidence) still admits or refuses each car on its own qualifiers.
-- REVERT: DROP VIEW public.card_production_demand (supabase/rollbacks/20261209032000_card_production_demand_down.sql)

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE VIEW public.card_production_demand WITH (security_invoker = true) AS
WITH l AS (
  SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id
  FROM public.vehicle_card_cohort c
  WHERE c.as_of > now() - interval '48 hours'
  ORDER BY c.vehicle_id, c.as_of DESC
), v AS (
  SELECT lower(btrim(v.make)) AS make, lower(btrim(v.model)) AS model, v.year
  FROM l JOIN public.vehicles v ON v.id = l.vehicle_id
  WHERE v.deleted_at IS NULL AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
), f AS (
  SELECT make, model, year, count(*)::int AS cards FROM v GROUP BY make, model, year
)
SELECT f.make, f.model, f.year, f.cards,
       (SELECT count(*)::int FROM public.vehicle_production_data p
         WHERE lower(p.make) = f.make AND p.year = f.year AND (f.model = lower(p.model) OR f.model LIKE lower(p.model) || ' %')
           AND p.source_url IS NOT NULL AND NOT coalesce(p.quarantined, false) AND p.total_produced > 0) AS cited_rows,
       CASE WHEN EXISTS (SELECT 1 FROM private.card_production_scope_reviews r
                           JOIN public.canonical_makes m ON m.id = r.make_id
                          WHERE lower(m.canonical_name) = f.make AND r.model_year = f.year AND r.disposition = 'eligible'
                            AND (f.model = r.model_key OR f.model LIKE r.model_key || ' %')) THEN 'eligible_row'
            WHEN EXISTS (SELECT 1 FROM public.vehicle_production_data p
                          WHERE lower(p.make) = f.make AND p.year = f.year AND (f.model = lower(p.model) OR f.model LIKE lower(p.model) || ' %')
                            AND p.source_url IS NOT NULL AND NOT coalesce(p.quarantined, false)) THEN 'reference_only'
            ELSE 'no_cited_row' END AS status
FROM f;

COMMENT ON VIEW public.card_production_demand IS
  'Seeding queue for cited production counts: the live set''s cards per make/model/year (latest cohort rows from the last 48 h), the cited rows that match, and status eligible_row | reference_only | no_cited_row. Sort by cards desc. Not a gate: vehicle_card_production_evidence admits each car.';
REVOKE ALL ON public.card_production_demand FROM PUBLIC, anon;
GRANT SELECT ON public.card_production_demand TO authenticated, service_role;

COMMIT;
