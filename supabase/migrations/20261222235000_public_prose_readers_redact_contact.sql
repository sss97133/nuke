-- get_vehicle_specs(uuid) and get_field_provenance(uuid, text) are SECURITY DEFINER and executable by anon, and both
-- returned a listing's description as captured, so a seller's phone number or e-mail address reached signed-out
-- callers. vehicle_row_read and get_vehicle_profile_data already redact the same text (20261020185000).
-- Both now pass prose through jsonb_redact_contact (rows of contact_redaction_rules) unless the caller is tied to the
-- vehicle or is the service role (vehicle_viewer_tied). Stored testimony is unchanged: no table row is written.
-- Each body is patched from the live definition, so a body that no longer has the expected text refuses the deploy.
SET lock_timeout = '3s';
SET statement_timeout = '10s';

DO $patch$
DECLARE d text; n text;
BEGIN
  -- get_vehicle_specs: only the description element (its value and the captures under it) holds prose. The other
  -- elements hold identifiers, where a ten-digit pre-1981 VIN would read as a phone number.
  d := pg_get_functiondef('public.get_vehicle_specs(uuid)'::regprocedure);
  IF position('public_prose_redaction_v1' in d) = 0 THEN
    IF (length(d) - length(replace(d, E'\n  RETURN _res;\n', ''))) <> length(E'\n  RETURN _res;\n') THEN
      RAISE EXCEPTION 'get_vehicle_specs(uuid): expected one RETURN _res';
    END IF;
    n := replace(d, E'\n  RETURN _res;\n', $new$
  -- public_prose_redaction_v1: a caller not tied to the vehicle gets the description without contact details.
  IF jsonb_typeof(_res) = 'array' AND NOT coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) THEN
    SELECT coalesce(jsonb_agg(CASE WHEN e.x ->> 'field' = 'description' THEN public.jsonb_redact_contact(e.x) ELSE e.x END
                              ORDER BY e.ord), '[]'::jsonb)
      INTO _res FROM jsonb_array_elements(_res) WITH ORDINALITY e(x, ord);
  END IF;
  RETURN _res;
$new$);
    EXECUTE n;
  END IF;

  -- get_field_provenance: the vehicles columns that hold prose or a copy of it.
  d := pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure);
  IF position('public_prose_redaction_v1' in d) = 0 THEN
    IF d !~ E'AS \\$function\\$\nBEGIN\n  RETURN \\(\n' OR d !~ E'\n  \\);\nEND;\n\\$function\\$\\s*$' THEN
      RAISE EXCEPTION 'get_field_provenance(uuid,text): expected a body of one RETURN ( ... )';
    END IF;
    n := regexp_replace(d, E'AS \\$function\\$\nBEGIN\n  RETURN \\(\n', E'AS $function$\nDECLARE\n  _res jsonb;\nBEGIN\n  _res := (\n');
    n := regexp_replace(n, E'\n  \\);\nEND;\n\\$function\\$\\s*$', $new$
  );
  -- public_prose_redaction_v1: a caller not tied to the vehicle gets prose without contact details.
  IF p_field IN ('description', 'origin_metadata', 'search_vector', 'title', 'trim') AND _res IS NOT NULL
     AND NOT coalesce(public.vehicle_viewer_tied(p_vehicle_id), false) THEN
    _res := public.jsonb_redact_contact(_res);
  END IF;
  RETURN _res;
END;
$function$
$new$);
    EXECUTE n;
  END IF;
END
$patch$;
