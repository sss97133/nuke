-- The live relist fallback held monitor locks while filtering the platform's
-- events. Its two regular expressions lost the literal dot used by #1153
-- and idx_vehicle_events_bat_lot_slug. Keep newer intake and replay logic.
-- No data change, index build, new permissions or change to the lock order.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';
SET LOCAL standard_conforming_strings = on;
DO $repair$
DECLARE
  target constant regprocedure := 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
  before_body text;
  previous_acl aclitem[];
  previous_config text[];
  original constant text := $old$SELECT (array_agg(DISTINCT e.vehicle_id))[1],count(DISTINCT e.vehicle_id) INTO fold_vehicle,lot_vehicles
          FROM public.vehicle_events e JOIN public.vehicles cv ON cv.id=e.vehicle_id AND cv.deleted_at IS NULL
          WHERE e.source_platform='bat'
            AND lower(substring(e.source_url FROM 'bringatrailer.com/listing/([^/?#]+)'))
              =lower(substring(f->>'source_url' FROM 'bringatrailer.com/listing/([^/?#]+)'));
        IF lot_vehicles IS DISTINCT FROM 1 THEN fold_vehicle:=m.vehicle_id; END IF;$old$;
  indexed constant text := replace(original,'bringatrailer.com/','bringatrailer\.com/');
  previous_definition text := pg_get_functiondef(target);
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_index i
    WHERE i.indexrelid='public.idx_vehicle_events_bat_lot_slug'::regclass
      AND i.indrelid='public.vehicle_events'::regclass AND i.indisvalid AND i.indisready AND i.indislive
      AND pg_get_expr(i.indpred,i.indrelid)=$where$(source_platform = 'bat'::text)$where$
      AND pg_get_expr(i.indexprs,i.indrelid)=$expr$lower("substring"(source_url, 'bringatrailer\.com/listing/([^/?#]+)'::text))$expr$
  ) THEN RAISE EXCEPTION 'Recheck the installed BaT lot key'; END IF;

  SELECT prosrc,proacl,proconfig INTO STRICT before_body,previous_acl,previous_config
    FROM pg_proc WHERE oid=target AND NOT prosecdef AND provolatile='v' AND prorettype='jsonb'::regtype
    AND NOT has_function_privilege('anon',oid,'execute')
    AND NOT has_function_privilege('authenticated',oid,'execute')
    AND has_function_privilege('service_role',oid,'execute');

  -- The original migration already used the indexed expression, with
  -- different indentation. Leave that function alone on a fresh install.
  IF strpos(before_body,$wild$'bringatrailer.com/listing/([^/?#]+)'$wild$)=0
     AND strpos(before_body,$stored$lower(substring(e.source_url FROM 'bringatrailer\.com/listing/([^/?#]+)'))$stored$)>0
     AND strpos(before_body,$request$lower(substring(f->>'source_url' FROM 'bringatrailer\.com/listing/([^/?#]+)'))$request$)>0
  THEN RETURN; END IF;
  IF length(before_body)-length(replace(before_body,original,''))<>length(original)
     OR strpos(before_body,indexed)>0 OR strpos(previous_definition,original)=0 THEN
    RAISE EXCEPTION 'Recheck live lot assignment before changing it';
  END IF;
  EXECUTE replace(previous_definition,original,indexed);
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid=target AND prosrc=replace(before_body,original,indexed)
      AND proacl IS NOT DISTINCT FROM previous_acl AND proconfig IS NOT DISTINCT FROM previous_config
      AND NOT prosecdef AND provolatile='v'
  ) THEN RAISE EXCEPTION 'The live writer changed outside lot resolution'; END IF;
END
$repair$;
COMMIT;
