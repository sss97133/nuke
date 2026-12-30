-- Ten functions as they were on live on 2026-12-30, to the letter (pg_get_functiondef). Read by test_car_answers_follow_the_car.sql.
CREATE OR REPLACE FUNCTION public.data_set_can_read_vehicle(p_vehicle uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE v_claims jsonb; v_role text; v_sub uuid; v_x record;
BEGIN
  SELECT x.id, x.is_public, x.user_id, x.owner_id, x.uploaded_by INTO v_x
    FROM public.vehicles x WHERE x.id = p_vehicle AND x.deleted_at IS NULL;
  IF NOT FOUND THEN RETURN false; END IF;
  IF v_x.is_public IS TRUE THEN RETURN true; END IF;
  v_claims := coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb;
  -- No claims: privileged only on a direct database login; a request through the API gateway is never trusted without them.
  v_role := coalesce(v_claims->>'role', CASE WHEN session_user IN ('authenticator','anon','authenticated') THEN 'anon' ELSE 'service_role' END);
  IF v_role NOT IN ('anon','authenticated') THEN RETURN true; END IF;
  IF coalesce(v_claims->>'sub', '') !~ '^[0-9a-fA-F-]{36}$' THEN RETURN false; END IF;
  v_sub := (v_claims->>'sub')::uuid;
  RETURN coalesce(v_sub IN (v_x.user_id, v_x.owner_id, v_x.uploaded_by), false)
      OR coalesce(public.vehicle_user_has_access(p_vehicle, v_sub), false);
END
$function$;

CREATE OR REPLACE FUNCTION public.wiring_tech_wire_list(p_vehicle_id uuid)
 RETURNS TABLE(src text, circuit_code text, from_component text, to_component text, wire_gauge_awg text, wire_color text, length_ft numeric, fuse_rating_amps numeric, system_category text, pdm_channel text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT 'upgrade'::text                     AS src,
         unc.circuit_code::text,
         unc.from_component::text,
         unc.to_component::text,
         unc.wire_gauge_awg::text,
         unc.wire_color::text,
         unc.length_typical_ft::numeric      AS length_ft,
         unc.fuse_rating_amps::numeric,
         unc.system_category::text,
         unc.pdm_channel::text
  FROM upgrade_new_circuits unc
  JOIN vehicle_wiring_overlays vwo
    ON unc.upgrade_template_id = ANY(vwo.applied_upgrade_ids)
  WHERE vwo.vehicle_id = p_vehicle_id

  UNION ALL

  SELECT 'custom'::text                      AS src,
         vcc.circuit_code::text,
         vcc.from_component::text,
         vcc.to_component::text,
         vcc.wire_gauge_awg::text,
         vcc.wire_color::text,
         vcc.measured_length_ft::numeric     AS length_ft,
         vcc.fuse_rating_amps::numeric,
         vcc.system_category::text,
         NULL::text                          AS pdm_channel
  FROM vehicle_custom_circuits vcc
  JOIN vehicle_wiring_overlays vwo ON vcc.overlay_id = vwo.id
  WHERE vwo.vehicle_id = p_vehicle_id

  ORDER BY system_category NULLS LAST, circuit_code;
$function$;

CREATE OR REPLACE FUNCTION public.wiring_tech_pdm_channel_map(p_vehicle_id uuid)
 RETURNS TABLE(pdm text, channel text, device text, wire_gauge_awg text, wire_color text, fuse_rating_amps numeric, circuit_code text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT CASE
           WHEN unc.from_component = 'MoTeC PDM15' OR unc.pdm_channel ILIKE 'PDM15%'
             THEN 'PDM15'
           WHEN unc.from_component = 'MoTeC PDM30'
             THEN 'PDM30'
           ELSE 'PDM?'
         END                              AS pdm,
         unc.pdm_channel::text            AS channel,
         unc.to_component::text           AS device,
         unc.wire_gauge_awg::text,
         unc.wire_color::text,
         unc.fuse_rating_amps::numeric,
         unc.circuit_code::text
  FROM upgrade_new_circuits unc
  JOIN vehicle_wiring_overlays vwo
    ON unc.upgrade_template_id = ANY(vwo.applied_upgrade_ids)
  WHERE vwo.vehicle_id = p_vehicle_id
    AND unc.pdm_channel IS NOT NULL
    AND unc.pdm_channel <> ''
    AND (
      unc.from_component IN ('MoTeC PDM30','MoTeC PDM15')
      OR unc.pdm_channel ILIKE 'PDM15%'
    )
  ORDER BY pdm, unc.pdm_channel;
$function$;

CREATE OR REPLACE FUNCTION public.wiring_tech_bom_wire(p_vehicle_id uuid)
 RETURNS TABLE(wire_gauge_awg text, wire_color text, base_ft integer, order_ft integer, spool_size text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH agg AS (
    SELECT unc.wire_gauge_awg::text AS wire_gauge_awg,
           unc.wire_color::text     AS wire_color,
           SUM(COALESCE(unc.length_typical_ft, 0))::numeric AS base_num
    FROM upgrade_new_circuits unc
    JOIN vehicle_wiring_overlays vwo
      ON unc.upgrade_template_id = ANY(vwo.applied_upgrade_ids)
    WHERE vwo.vehicle_id = p_vehicle_id
      AND unc.wire_gauge_awg IS NOT NULL
      AND unc.wire_color     IS NOT NULL
    GROUP BY unc.wire_gauge_awg, unc.wire_color
  )
  SELECT wire_gauge_awg,
         wire_color,
         base_num::int                         AS base_ft,
         CEIL(base_num * 1.30)::int            AS order_ft,
         CASE
           WHEN base_num * 1.30 <=  25 THEN '25ft'
           WHEN base_num * 1.30 <= 100 THEN '100ft'
           ELSE '500ft'
         END                                   AS spool_size
  FROM agg
  ORDER BY wire_gauge_awg, wire_color;
$function$;

CREATE OR REPLACE FUNCTION public.wiring_tech_bom_connectors(p_vehicle_id uuid)
 RETURNS TABLE(device_model text, connector_type text, pin_count integer, qty integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT dpm.device_model::text,
         dpm.connector_type::text,
         dpm.pin_count::int,
         COUNT(*)::int AS qty
  FROM device_pin_maps dpm
  WHERE dpm.device_model IN (
          SELECT DISTINCT vbm.model_number
          FROM vehicle_build_manifest vbm
          WHERE vbm.vehicle_id = p_vehicle_id
            AND vbm.model_number IS NOT NULL
        )
     OR dpm.device_model IN (
          'M150','PDM30','PDM15','VHX-73C-PU-K-B','C125','12605109','Bosch_iBooster'
        )
  GROUP BY dpm.device_model, dpm.connector_type, dpm.pin_count
  ORDER BY dpm.device_model;
$function$;

CREATE OR REPLACE FUNCTION public.wiring_tech_manifest_summary(p_vehicle_id uuid)
 RETURNS TABLE(devices_total integer, devices_purchased integer, devices_pending integer, spent_usd integer, pending_usd integer, total_spec_usd integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH viewer AS (
    SELECT coalesce((SELECT auth.uid() IS NOT NULL AND (auth.uid() IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                              OR public.vehicle_user_has_access(v.id, auth.uid()))
                     FROM public.vehicles v WHERE v.id = p_vehicle_id), false) AS is_owner)
  SELECT
    COUNT(*)::int                                             AS devices_total,
    COUNT(*) FILTER (WHERE purchased)::int                    AS devices_purchased,
    COUNT(*) FILTER (WHERE NOT purchased OR purchased IS NULL)::int AS devices_pending,
    CASE WHEN (SELECT is_owner FROM viewer) THEN COALESCE(SUM(price) FILTER (WHERE purchased), 0)::int END AS spent_usd,
    CASE WHEN (SELECT is_owner FROM viewer) THEN COALESCE(SUM(price) FILTER (WHERE NOT purchased OR purchased IS NULL), 0)::int END AS pending_usd,
    CASE WHEN (SELECT is_owner FROM viewer) THEN COALESCE(SUM(price), 0)::int END AS total_spec_usd
  FROM vehicle_build_manifest
  WHERE vehicle_id = p_vehicle_id;
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_sale_citation(p_vehicle_id uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
           'label', CASE c->'source'->>'type'
                      WHEN 'reconciled_evidence' THEN 'reconciled from ' || coalesce(nullif(c->'source'->'evidence'->>'n_sources', ''), 'several') || ' records'
                                                      || CASE WHEN coalesce((c->'source'->'evidence'->>'n_conflicts')::int, 0) > 0
                                                              THEN ' (' || (c->'source'->'evidence'->>'n_conflicts') || ' disagreeing)' ELSE '' END
                      WHEN 'books_decision' THEN 'owner books record'
                      WHEN 'gmail' THEN 'cited email'
                      WHEN 'books_finding' THEN 'owner books record'
                      ELSE 'cited record' END,
           'asserted_at', c->>'asserted_at')
  FROM vehicles v
  CROSS JOIN LATERAL jsonb_array_elements(coalesce(v.provenance_metadata->'sale_provenance_corrections', '[]'::jsonb)) c
  WHERE v.id = p_vehicle_id AND c->>'field' = 'sale_price' AND c->'source'->>'ref' IS NOT NULL
    AND (c->>'corrected') ~ '^[0-9]+(\.[0-9]+)?$' AND (c->>'corrected')::numeric = p_amount
  ORDER BY c->>'asserted_at' DESC
  LIMIT 1
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_vehicle_export_history(p_vehicle_id uuid)
 RETURNS TABLE(platform text, status text, asking_price_cents bigint, sold_price_cents bigint, external_listing_url text, submitted_at timestamp with time zone, ended_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  SELECT le.platform, le.status, le.asking_price_cents, le.sold_price_cents,
    le.external_listing_url, le.submitted_at, le.ended_at
  FROM listing_exports le WHERE le.vehicle_id = p_vehicle_id ORDER BY le.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_event_documents(p_event_id uuid)
 RETURNS TABLE(document_id uuid, document_type text, file_url text, vendor_name text, amount numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    vd.id,
    vd.document_type,
    vd.file_url,
    vd.vendor_name,
    vd.amount
  FROM public.vehicle_documents vd
  JOIN public.timeline_event_documents ted ON vd.id = ted.document_id
  WHERE ted.event_id = p_event_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_field_audit_trail(p_vehicle_id uuid, p_field_name text)
 RETURNS TABLE(source_type text, source_url text, source_image_url text, extraction_method text, raw_text text, ai_reasoning text, confidence numeric, created_at timestamp with time zone, verification_status boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
    RETURN QUERY
    SELECT 
        vfs.source_type,
        vfs.source_url,
        vi.image_url as source_image_url,
        vfs.extraction_method,
        vfs.raw_extracted_text,
        vfs.ai_reasoning,
        vfs.confidence_score,
        vfs.created_at,
        vfs.is_verified
    FROM vehicle_field_sources vfs
    LEFT JOIN vehicle_images vi ON vfs.source_image_id = vi.id
    WHERE vfs.vehicle_id = p_vehicle_id 
    AND vfs.field_name = p_field_name
    ORDER BY vfs.created_at DESC;
END;
$function$;
