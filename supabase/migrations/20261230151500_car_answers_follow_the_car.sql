-- A function that answers about a car answers whoever may open the car.
--
-- WHY. A function that runs as the owner of the database is bound by no read rule. Where all it does is read rows it has no need of that: with the caller's rights
-- the rules of the tables decide, and since 20261230135500 those follow the car.
--
-- WHAT
--   With the caller's rights   wiring_tech_wire_list, wiring_tech_pdm_channel_map, wiring_tech_bom_wire, wiring_tech_bom_connectors, get_vehicle_export_history,
--                              get_event_documents, get_field_audit_trail. Measured on live 2026-12-30 for the car with wiring: the four wiring answers are the same
--                              to the byte for a visitor, for its owner and as they were (3,919, 52, 110 and 95 rows). An export history becomes the reader's own.
--                              The last two answer nobody today (one reads a table that is not there, one has an empty search path): this is for the day they do.
--   Asking first               wiring_tech_manifest_summary and vehicle_sale_citation read what the caller cannot (prices, the source of a correction) and give a
--                              masked part of it. They stay the owner's and ask data_set_can_read_vehicle() first.
--   For the server only        compute_auction_readiness, detect_vehicle_duplicates, get_vehicle_analysis_coverage, get_vehicle_parts_ledger,
--                              get_vehicle_documented_investment, find_gps_organization_matches, get_user_vehicle_relationship, get_user_vehicle_role,
--                              promote_image_depth_to_columns, recompute_worth_minutes. No page, app or edge function calls them with a person's rights (searched
--                              2026-12-30); the functions, jobs and scripts that call them run as the owner or the service role. The view
--                              user_vehicle_relationships, read by nothing and too slow to answer (it asks about every car), now says so at once.
--   vehicle_custom_circuits    a circuit belongs to a car through its overlay: as readable as the overlay. Same time for a visitor (13 to 39 ms for 1,000 of 3,648 rows).
-- NOT CHANGED: no row, and nothing the service role gets, but this: the two that ask first say nothing about a deleted car to anybody. Their one reader inside the
-- database, vehicle_profile_read, stops at deleted cars before it asks.
-- Contract: supabase/sql/test_car_answers_follow_the_car.sql. Undo: supabase/rollbacks/20261230151500_car_answers_follow_the_car_down.sql.
DO $guard$
BEGIN
  IF to_regprocedure('public.car_rows_open(oid[])') IS NULL THEN
    RAISE EXCEPTION 'car_answers_follow_the_car comes after 20261230135500 (car_rows_follow_the_car); nothing changed';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER FUNCTION public.wiring_tech_wire_list(uuid) SECURITY INVOKER;
ALTER FUNCTION public.wiring_tech_pdm_channel_map(uuid) SECURITY INVOKER;
ALTER FUNCTION public.wiring_tech_bom_wire(uuid) SECURITY INVOKER;
ALTER FUNCTION public.wiring_tech_bom_connectors(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_event_documents(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_vehicle_export_history(uuid) SECURITY INVOKER;
ALTER FUNCTION public.get_field_audit_trail(uuid, text) SECURITY INVOKER;

DO $ask$
DECLARE d text; x record;
BEGIN
  FOR x IN SELECT * FROM (VALUES
      ('public.wiring_tech_manifest_summary(uuid)', E'  FROM vehicle_build_manifest\n  WHERE vehicle_id = p_vehicle_id;\n',
       E'  FROM vehicle_build_manifest\n  WHERE vehicle_id = p_vehicle_id AND public.data_set_can_read_vehicle(p_vehicle_id);\n'),
      ('public.vehicle_sale_citation(uuid,numeric)', '  WHERE v.id = p_vehicle_id AND c->>''field'' = ''sale_price''',
       '  WHERE v.id = p_vehicle_id AND public.data_set_can_read_vehicle(v.id) AND c->>''field'' = ''sale_price''')) AS w (f, was, now_is)
  LOOP
    d := pg_get_functiondef(x.f::regprocedure);
    CONTINUE WHEN strpos(d, x.now_is) > 0;
    IF length(d) - length(replace(d, x.was, '')) <> length(x.was) THEN
      RAISE EXCEPTION '% is not the body this migration was built on', x.f;
    END IF;
    EXECUTE replace(d, x.was, x.now_is);
  END LOOP;
END $ask$;

REVOKE ALL ON FUNCTION public.compute_auction_readiness(uuid), public.detect_vehicle_duplicates(uuid), public.get_vehicle_analysis_coverage(uuid),
  public.get_vehicle_parts_ledger(uuid), public.get_vehicle_documented_investment(uuid), public.find_gps_organization_matches(uuid, uuid, integer),
  public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid), public.promote_image_depth_to_columns(uuid, uuid),
  public.recompute_worth_minutes(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.compute_auction_readiness(uuid), public.detect_vehicle_duplicates(uuid), public.get_vehicle_analysis_coverage(uuid),
  public.get_vehicle_parts_ledger(uuid), public.get_vehicle_documented_investment(uuid), public.find_gps_organization_matches(uuid, uuid, integer),
  public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid), public.promote_image_depth_to_columns(uuid, uuid),
  public.recompute_worth_minutes(uuid) TO service_role;

ALTER POLICY "Public read" ON public.vehicle_custom_circuits
  USING (EXISTS (SELECT 1 FROM public.vehicle_wiring_overlays o WHERE o.id = vehicle_custom_circuits.overlay_id));
COMMIT;
