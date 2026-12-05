-- Current work on the exact vehicles the signed-in person's research topic displays.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '8s';

CREATE FUNCTION private.my_research_work_specifications(p_displayed_vehicles uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog SET TimeZone = 'UTC' AS $$
  WITH viewer AS MATERIALIZED (SELECT auth.uid() AS uid),
  eligible_actor AS MATERIALIZED (
    SELECT v.uid, a.id AS actor_id FROM viewer v
    CROSS JOIN LATERAL (SELECT public.viewer_identity_bridge(v.uid)->'evidenced_actor_ids' AS ids) bridge
    CROSS JOIN LATERAL (SELECT (bridge.ids->>0)::uuid AS id WHERE jsonb_array_length(bridge.ids)=1) a
    WHERE v.uid IS NOT NULL AND cardinality(p_displayed_vehicles) BETWEEN 1 AND 50
      AND public.capability_evidenced_users(a.id) = ARRAY[v.uid]
  ), work AS MATERIALIZED (
    SELECT b.*, a.uid, w.vehicle_id, li.line_number, li.task_type,
      public.work_order_vehicle_open(w.vehicle_id) AS public_job
    FROM eligible_actor a
    JOIN public.actor_capability_basis b ON b.actor_id=a.actor_id AND b.basis_kind IN ('reported_performed_spec','requested_spec_conflict')
    JOIN public.work_orders w ON w.id=b.work_order_id AND w.vehicle_id=ANY(p_displayed_vehicles)
    JOIN public.vehicles v ON v.id=w.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
      AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    JOIN public.work_order_line_items li ON li.id=b.line_item_id AND li.work_order_id=w.id AND li.actor_id=a.actor_id
      AND li.status IS DISTINCT FROM 'cancelled'
    LEFT JOIN public.component_events ce ON ce.id=li.component_event_id
    WHERE (li.source_observation_id IS NULL OR EXISTS (SELECT FROM public.vehicle_observations s
        WHERE s.id=li.source_observation_id AND s.is_superseded IS FALSE AND s.vehicle_id=w.vehicle_id))
      AND (li.component_event_id IS NULL OR (ce.work_order_id=w.id AND ce.vehicle_id=w.vehicle_id AND ce.actor_id=a.actor_id
        AND NOT EXISTS (SELECT FROM public.work_order_line_items other WHERE other.component_event_id=ce.id AND other.id<>li.id)))
      -- Defend the helper even if it is called with an unrelated public vehicle id.
      AND EXISTS (SELECT FROM public.feed_signals e WHERE e.user_id=a.uid AND e.vehicle_id=w.vehicle_id AND e.capture_account_checked
        AND e.at BETWEEN now()-interval '30 days' AND now() AND (e.kind<>'dwell' OR e.dwell_ms IS NOT NULL))
  ), refreshed AS MATERIALIZED (
    SELECT DISTINCT f.* FROM (SELECT DISTINCT actor_id FROM work) a
    CROSS JOIN LATERAL public.capability_fold_basis(a.actor_id) f
  ), candidates AS MATERIALIZED (
    SELECT w.* FROM work w JOIN refreshed f ON (w.capability_type,w.basis_kind,w.basis_id,w.direction,w.strength,w.work_order_id,w.line_item_id,w.demonstrated_on)
      IS NOT DISTINCT FROM (f.capability_type,f.basis_kind,f.basis_id,f.direction,f.strength,f.work_order_id,f.line_item_id,f.demonstrated_on)
    WHERE (w.basis_kind='reported_performed_spec' AND w.direction='for' OR w.basis_kind='requested_spec_conflict' AND w.direction='against')
      AND w.strength IN ('direct','corroborating')
  ), jobs AS MATERIALIZED (
    SELECT j.*, coalesce('performer'=ANY(s.slots),false) AS performer
    FROM (SELECT DISTINCT uid,work_order_id,public_job FROM candidates) j
    CROSS JOIN LATERAL public.work_order_viewer_slots(j.uid,j.work_order_id) s
    WHERE j.public_job OR 'performer'=ANY(s.slots)
  ), documents AS MATERIALIZED (
    SELECT j.*, public.work_order_operations_read(j.work_order_id)->'operations' AS operations,
      public.work_order_resources_read(j.work_order_id)->'specification_comparisons' AS comparisons
    FROM jobs j
  ), addressed AS MATERIALIZED (
    SELECT c.*, d.performer, s->>'process_key' AS process_key, s->>'material_key' AS material_key
    FROM candidates c JOIN documents d USING(work_order_id)
    CROSS JOIN LATERAL jsonb_array_elements(d.operations) op
    CROSS JOIN LATERAL jsonb_array_elements(op->'specifications') s
    WHERE op->>'id'=c.line_item_id::text AND s->>'id'=c.basis_id::text
      AND s->>'specification_stage'=CASE WHEN c.direction='for' THEN 'reported_performed' ELSE 'requested' END
  ), pairs AS MATERIALIZED (
    SELECT DISTINCT rq.work_order_id,rq.line_item_id,rq.basis_id, p.basis_id AS performed_id, p.process_key, p.material_key,
      cmp->>'process_relation' AS process_relation, cmp->>'material_relation' AS material_relation
    FROM addressed rq JOIN documents d USING(work_order_id)
    CROSS JOIN LATERAL jsonb_array_elements(d.comparisons) cmp
    JOIN addressed p ON p.basis_id::text=cmp->>'compared_id' AND p.direction='for'
    WHERE rq.direction='against' AND cmp->>'requested_id'=rq.basis_id::text AND cmp->>'compared_stage'='reported_performed' AND cmp->>'operation_link'='same_operation'
      AND (cmp->>'process_relation'='different' OR cmp->>'material_relation'='different')
      AND (p.work_order_id,p.line_item_id,p.actor_id)=(rq.work_order_id,rq.line_item_id,rq.actor_id)
  ), grouped AS (
    SELECT a.vehicle_id,a.work_order_id,a.line_item_id,a.line_number,a.task_type,a.basis_kind,a.basis_id,a.direction,a.strength,
      a.demonstrated_on,a.process_key,a.material_key,a.performer,a.public_job,array_agg(DISTINCT a.capability_type ORDER BY a.capability_type) AS capabilities
    FROM addressed a WHERE a.direction='for' OR EXISTS (SELECT FROM pairs p WHERE p.basis_id=a.basis_id)
    GROUP BY a.vehicle_id,a.work_order_id,a.line_item_id,a.line_number,a.task_type,a.basis_kind,a.basis_id,a.direction,a.strength,
      a.demonstrated_on,a.process_key,a.material_key,a.performer,a.public_job
  ), counted AS (
    SELECT g.*, count(*) OVER () AS total FROM grouped g ORDER BY demonstrated_on DESC NULLS LAST,basis_id LIMIT 50
  )
  SELECT jsonb_build_object('total_witnesses',coalesce(max(total),0),'witnesses',coalesce(jsonb_agg(
    jsonb_build_object('vehicle_id',vehicle_id,'work_order_id',work_order_id,'operation_id',line_item_id,'line_number',line_number,
      'task_type',task_type,'specification_id',basis_id,'kind',basis_kind,'direction',direction,'strength',strength,
      'demonstrated_on',demonstrated_on,'process_key',process_key,'material_key',material_key,'capabilities',capabilities,'viewer_is_performer',performer,'public_job',public_job,
      'compared_performed',coalesce((SELECT jsonb_agg(jsonb_build_object('specification_id',p.performed_id,'process_key',p.process_key,
          'material_key',p.material_key,'process_relation',p.process_relation,'material_relation',p.material_relation)
        ORDER BY p.performed_id) FROM pairs p WHERE p.basis_id=c.basis_id),'[]'::jsonb))
    ORDER BY demonstrated_on DESC NULLS LAST,basis_id),'[]'::jsonb)) FROM counted c;
$$;
REVOKE ALL ON FUNCTION private.my_research_work_specifications(uuid[]) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.my_research_work_specifications(uuid[]) TO authenticated;

-- Run the existing RLS-bound personal reader once. Its next iterations can add fields to the envelope independently.
CREATE OR REPLACE FUNCTION public.get_my_research_activity_detail(p_make text,p_model text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER
RETURN (
  WITH detail AS MATERIALIZED (SELECT private.my_research_activity(true,p_make,p_model) AS doc)
  SELECT doc || jsonb_build_object('work_evidence',private.my_research_work_specifications(
    ARRAY(SELECT (v->>'vehicle_id')::uuid FROM jsonb_array_elements(doc->'vehicles') v))) FROM detail
);
COMMENT ON FUNCTION public.get_my_research_activity_detail(text,text) IS
  'My 30-day research topic and current authorized, dated work specifications on its displayed vehicles. At most 50 vehicles and 50 distinct work witnesses; no score or historical work cutoff.';
COMMIT;
