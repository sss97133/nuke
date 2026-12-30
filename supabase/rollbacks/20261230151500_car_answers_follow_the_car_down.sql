-- Undo of 20261230151500_car_answers_follow_the_car.sql: rights, grants, the two bodies and the rule of vehicle_custom_circuits as they were on 2026-12-30.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
ALTER POLICY "Public read" ON public.vehicle_custom_circuits USING (true);

GRANT EXECUTE ON FUNCTION public.compute_auction_readiness(uuid), public.detect_vehicle_duplicates(uuid), public.get_vehicle_analysis_coverage(uuid),
  public.get_vehicle_parts_ledger(uuid), public.get_vehicle_documented_investment(uuid), public.find_gps_organization_matches(uuid, uuid, integer) TO PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid), public.promote_image_depth_to_columns(uuid, uuid),
  public.recompute_worth_minutes(uuid) TO authenticated;

DO $ask$
DECLARE d text; x record;
BEGIN
  FOR x IN SELECT * FROM (VALUES
      ('public.wiring_tech_manifest_summary(uuid)', ' AND public.data_set_can_read_vehicle(p_vehicle_id)'),
      ('public.vehicle_sale_citation(uuid,numeric)', ' AND public.data_set_can_read_vehicle(v.id)')) AS w (f, added)
  LOOP
    d := pg_get_functiondef(x.f::regprocedure);
    CONTINUE WHEN strpos(d, x.added) = 0;
    IF length(d) - length(replace(d, x.added, '')) <> length(x.added) THEN RAISE EXCEPTION '%: the condition is in it more than once', x.f; END IF;
    EXECUTE replace(d, x.added, '');
  END LOOP;
END $ask$;

ALTER FUNCTION public.wiring_tech_wire_list(uuid) SECURITY DEFINER;
ALTER FUNCTION public.wiring_tech_pdm_channel_map(uuid) SECURITY DEFINER;
ALTER FUNCTION public.wiring_tech_bom_wire(uuid) SECURITY DEFINER;
ALTER FUNCTION public.wiring_tech_bom_connectors(uuid) SECURITY DEFINER;
ALTER FUNCTION public.get_event_documents(uuid) SECURITY DEFINER;
ALTER FUNCTION public.get_vehicle_export_history(uuid) SECURITY DEFINER;
ALTER FUNCTION public.get_field_audit_trail(uuid, text) SECURITY DEFINER;
COMMIT;
