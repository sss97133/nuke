-- vehicle_descriptions_read(uuid[]): the public way to read vehicles.description for one or many cars.
-- Grain: one row per readable vehicle in p_vehicle_ids (at most 200). A caller tied to the car (vehicle_viewer_tied:
-- owner, uploader, access grant, service role) reads the text as captured; anyone else reads a publicly readable car's
-- text through jsonb_redact_contact and its contact_redaction_rules, the same redactor as vehicle_row_public_projection.
-- With no enabled rule that redactor answers null, so an outsider then gets no text rather than raw text.
-- Why: eight web reads select vehicles.description directly, so sellers' phone numbers and e-mail addresses in listing
-- text reach signed-out browsers. This gives them a reader to move to; the column grant is narrowed in a later migration.
-- Creates one function. Touches no table, row, policy or existing grant.
SET lock_timeout = '3s';
SET statement_timeout = '10s';

CREATE OR REPLACE FUNCTION public.vehicle_descriptions_read(p_vehicle_ids uuid[])
 RETURNS TABLE (vehicle_id uuid, description text, description_source text, description_generated_at timestamptz)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF cardinality(p_vehicle_ids) > 200 THEN
    RAISE EXCEPTION 'vehicle_descriptions_read takes at most 200 vehicles' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  SELECT v.id,
         CASE WHEN t.tied THEN v.description
              ELSE public.jsonb_redact_contact(jsonb_build_object('description', v.description)) ->> 'description' END,
         v.description_source::text,
         v.description_generated_at::timestamptz
  FROM (SELECT DISTINCT u.id FROM unnest(p_vehicle_ids) AS u(id)) ids
  JOIN public.vehicles v ON v.id = ids.id
  CROSS JOIN LATERAL (SELECT coalesce(public.vehicle_viewer_tied(v.id), false) AS tied) t
  WHERE t.tied OR (v.is_public = true AND v.deleted_at IS NULL);
END
$function$;

COMMENT ON FUNCTION public.vehicle_descriptions_read(uuid[]) IS
  'Vehicle descriptions for up to 200 cars: as captured for a tied viewer, without phone numbers and e-mail addresses for anyone else. Read this instead of selecting vehicles.description.';
REVOKE ALL ON FUNCTION public.vehicle_descriptions_read(uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_descriptions_read(uuid[]) TO anon, authenticated, service_role;
