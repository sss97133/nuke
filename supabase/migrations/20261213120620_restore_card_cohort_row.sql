-- The SQL-standard body from 20261205024718 expanded h.* and c.* when
-- created. 20261209024000 appended own_price and own_price_basis, leaving
-- three public RPCs failing 42P13. Carry the named composite through both
-- CTEs instead of capturing the list of columns at definition time.
-- Revert by restoring the exact public reader from 20261205024718 as
-- CREATE OR REPLACE against the current row type. Do not remove columns.
-- Contract: scripts/ci/run-db-contracts.sh test_card_production_scope.sql
BEGIN;
SET LOCAL search_path = public, pg_temp;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $guard$
DECLARE
  f regprocedure := 'public.card_cohorts_with_current_production(uuid[])'::regprocedure;
  fingerprint text := md5(pg_get_functiondef(f));
BEGIN
  IF fingerprint NOT IN ('0e11d3da20a39797c0da65540c9db47e','83cbc0798a1133448548812669874f6f') THEN
    RAISE EXCEPTION 'Reconcile current cohort reader before replacing it (%)',fingerprint;
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.card_cohorts_with_current_production(p_vehicle_ids uuid[])
RETURNS SETOF public.vehicle_card_cohort
LANGUAGE sql STABLE SECURITY INVOKER
BEGIN ATOMIC
  WITH latest AS MATERIALIZED (
    SELECT i.id, c.snapshot
    FROM (SELECT DISTINCT unnest(p_vehicle_ids[1:200]) AS id) i
    JOIN public.vehicles v ON v.id=i.id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    CROSS JOIN LATERAL (
      SELECT h AS snapshot FROM public.vehicle_card_cohort h
      WHERE h.vehicle_id=i.id ORDER BY h.as_of DESC LIMIT 1
    ) c
  ), current_claim AS MATERIALIZED (
    SELECT s.vehicle_id,s.produced,s.tier,s.source_url
    FROM public.vehicle_card_scarcity((SELECT array_agg(id) FROM latest)) s
  )
  SELECT c.snapshot FROM latest c LEFT JOIN current_claim s ON s.vehicle_id=c.id
  WHERE (c.snapshot).produced IS NOT DISTINCT FROM s.produced
    AND (c.snapshot).rarity_tier IS NOT DISTINCT FROM coalesce(s.tier,'unrated')
    AND (c.snapshot).production_url IS NOT DISTINCT FROM s.source_url;
END;
COMMIT;
