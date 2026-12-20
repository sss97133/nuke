-- truck_members_canonical_pick_once (20261220151500): the Truck member reader picks each truck's canonical drivetrain
-- reading once, before it joins that truck's other observations.
--
-- treemap_family_models(brand, family, p_members := true, after, partition) joined vehicle_canonical (LATERAL, one
-- vehicle at a time) and vehicle_observations in one CTE, typed_reports. The planner put vehicle_observations first
-- and ran the view again for every specification row of the truck: 490 projection checks for 50 trucks, 1,776 for 400
-- (EXPLAIN ANALYZE, 2026-12-20). On a 1,000-truck page that passed anon's 15 s statement_timeout, so Chevrolet > Truck
-- answered 500 on all four partitions.
--
-- WHAT. One new MATERIALIZED CTE, typed_selected, holds the canonical pick per truck; typed_reports joins it. Every
-- filter stays where it was, so the rows are the same: on 400 trucks both bodies return 58 rows with one digest
-- (6.3 s before, 1.7 s after). A full page takes 1.0 to 1.2 s with its blocks in cache.
--
-- Changed: public.treemap_family_models(text, text, boolean, uuid, integer), body only. No table is written; grants,
-- owner, SECURITY DEFINER and search_path are kept by CREATE OR REPLACE.
-- GUARD. Each anchor must occur exactly once; a body that already has typed_selected is left alone.
-- TEST. supabase/sql/test_truck_members_canonical_pick_once.sql
-- Revert: re-run 20261030153943_connect_typed_truck_drivetrain.sql, then 20261213210700_truck_members_decoded_facts.sql.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.treemap_family_models(text,text,boolean,uuid,integer)'::regprocedure);
  edits text[][] := ARRAY[
    ARRAY[$a$), typed_reports AS MATERIALIZED ($a$,
$b$), typed_selected AS MATERIALIZED (
 -- truck_members_canonical_pick_once: one canonical pick per truck, before any join that could repeat it.
 SELECT c.vehicle_id,c.property_id,c.observation_id,c.structured_data
 FROM page m CROSS JOIN LATERAL(
  SELECT vc.* FROM public.vehicle_canonical vc WHERE vc.vehicle_id=m.id
   AND vc.property_id='32b51f19-e5cf-4f67-81d9-96c2d30885a1'::uuid OFFSET 0)c
), typed_reports AS MATERIALIZED ($b$],
    ARRAY[$a$ SELECT m.id AS vehicle_id,
  CASE public.classify_drivetrain(c.structured_data$a$,
$b$ SELECT c.vehicle_id,
  CASE public.classify_drivetrain(c.structured_data$b$],
    ARRAY[$a$ FROM page m CROSS JOIN LATERAL(
  SELECT vc.* FROM public.vehicle_canonical vc WHERE vc.vehicle_id=m.id
   AND vc.property_id='32b51f19-e5cf-4f67-81d9-96c2d30885a1'::uuid OFFSET 0)c
 JOIN public.observation_properties r$a$,
$b$ FROM typed_selected c
 JOIN public.observation_properties r$b$],
    ARRAY[$a$o.id=c.observation_id AND o.vehicle_id=m.id AND$a$,
$b$o.id=c.observation_id AND o.vehicle_id=c.vehicle_id AND$b$]];
  i integer;
BEGIN
  IF position('typed_selected' IN def) > 0 THEN RETURN; END IF;   -- already applied
  FOR i IN 1 .. array_length(edits, 1) LOOP
    IF (length(def) - length(replace(def, edits[i][1], ''))) / length(edits[i][1]) <> 1 THEN
      RAISE EXCEPTION 'truck_members_canonical_pick_once: anchor % is not in the member reader exactly once', i;
    END IF;
    def := replace(def, edits[i][1], edits[i][2]);
  END LOOP;
  EXECUTE def;
END
$patch$;

COMMIT;
