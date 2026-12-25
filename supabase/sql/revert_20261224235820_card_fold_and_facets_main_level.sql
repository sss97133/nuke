-- Undo of 20261224235820_card_fold_and_facets_main_level: the two bodies a database built from main had before it. Production already had the newer
-- bodies and that file changed nothing there, so do NOT run this on production: it would take its live bodies back.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '60s';
SET LOCAL search_path = "$user", public, extensions;  -- pg_get_functiondef's text, and so its md5, depends on this

-- Every md5 below is of pg_get_functiondef, so settings are part of it. A body in p_skip or already at p_to is left alone; any other but
-- p_from is refused. Owner, grants, volatility and security mode must come out as they went in.
CREATE OR REPLACE FUNCTION pg_temp.level(p_fn text, p_from text, p_to text, p_skip text[], p_definition text) RETURNS void
LANGUAGE plpgsql AS $level$
DECLARE
  v_oid oid := to_regprocedure(p_fn);
  v_now text := md5(pg_get_functiondef(v_oid));
  v_was pg_proc;
BEGIN
  IF v_now = p_to OR v_now = ANY (p_skip) THEN RETURN; END IF;
  IF v_now IS DISTINCT FROM p_from THEN
    RAISE EXCEPTION '% is not a body this file knows (md5 %)', p_fn, coalesce(v_now, 'missing');
  END IF;
  SELECT * INTO v_was FROM pg_proc WHERE oid = v_oid;
  EXECUTE p_definition;
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid = v_oid AND md5(pg_get_functiondef(p.oid)) = p_to
      AND p.proacl IS NOT DISTINCT FROM v_was.proacl AND p.proowner = v_was.proowner
      AND p.provolatile = v_was.provolatile AND p.prosecdef = v_was.prosecdef) THEN
    RAISE EXCEPTION '% did not become the expected body', p_fn;
  END IF;
END $level$;

SELECT pg_temp.level('public.vehicle_card_face_fold_compute(uuid[])', '73c6ef918d791fcb4081396c5e85379b', '8303b8e0150c0d0b0622e5542082eb99', ARRAY[]::text[], -- gitleaks:allow (function-definition fingerprint, not a secret)
  replace(replace(pg_get_functiondef(to_regprocedure('public.vehicle_card_face_fold_compute(uuid[])')),
    $e$             -- W87A: read v.description directly from the already-fetched vehicles row instead of 200 extra vehicles_pkey lookups/chunk.
$e$,
    $e$$e$),
    $e$THEN v.description
$e$,
    $e$THEN viewer_text.vehicle_description(v.id)
$e$));

SELECT pg_temp.level('public.vehicle_facet_items(uuid,text)', '9beed39d6bc59a84e567e51e25f7d068', 'b1ca78b5bb43e37d7fffdf1430c2915c', ARRAY[]::text[], -- gitleaks:allow (function-definition fingerprint, not a secret)
  replace(replace(replace(replace(pg_get_functiondef(to_regprocedure('public.vehicle_facet_items(uuid,text)')),
    $e$ LANGUAGE plpgsql
$e$,
    $e$ LANGUAGE sql
$e$),
    $e$
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
$e$,
    $e$
 SET search_path TO 'public', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
$e$),
    $e$  WHERE (p_dimension IS NULL OR p_dimension IN ('trim', 'masthead'))
    AND o.kind = 'condition'::public.observation_kind
    AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
$e$,
    $e$  WHERE (p_dimension IS NULL OR p_dimension IN ('trim', 'masthead'))
    AND o.is_superseded IS NOT TRUE AND o.superseded_by IS NULL
$e$),
    $e$  ELSE (SELECT items FROM per_dim WHERE dim = p_dimension) END
  );
END;
$function$
$e$,
    $e$  ELSE (SELECT items FROM per_dim WHERE dim = p_dimension) END
$function$
$e$));
COMMIT;
