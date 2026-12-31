-- get_field_provenance_many() reads against the clock: after three seconds it returns the fields it has, and leaves the others out.
--
-- Measured on production 2026-12-31 11:13Z, before the website uses it. A few cars hold some 15,000 to 29,000 observations, nearly all of them raw frames
-- of their own live auction (13,135 on a6cde706). The first read of such a car brings them in from disk: nine fields in one call took 9.4 s
-- on one and were cut at 10 s on two others, where the first field alone took that long; the same nine took 0.4, 1.5 and 8.4 s a minute later.
-- A visitor's call is cut at 15 s, and a cut call answers nothing: where one slow field used to stay empty, all nine would.
-- Now the fields are read in the order they are asked, at least one, and a field without a key in the answer was not reached: ask for it again.
-- A field the reader answers nothing for is still there, as null. Same name, arguments, rights and callers; no page calls it yet.
-- Contract: supabase/sql/test_field_provenance_many.sql. Undo: supabase/rollbacks/20261231191500_field_provenance_many_clock_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
DO $guard$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.get_field_provenance_many(uuid, text[])')), '') <> ALL (ARRAY['d185d45fada7c0f5303acb8279156055', '060e3f8f7bd0ee1ad04963400b95f8e0']) THEN
    RAISE EXCEPTION 'get_field_provenance_many() is not the version this migration changes: rebuild on the live one' USING ERRCODE = '55000';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_field_provenance_many(p_vehicle_id uuid, p_fields text[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY INVOKER
SET search_path TO ''
AS $function$
DECLARE
  v_started constant timestamptz := clock_timestamp();
  v_answers jsonb := '{}'::jsonb;
  v_field text;
BEGIN
  IF cardinality(p_fields) > 32 THEN
    RAISE EXCEPTION '% fields asked, at most 32 a call', cardinality(p_fields) USING ERRCODE = '54000';
  END IF;
  FOR v_field IN SELECT u.name FROM unnest(p_fields) WITH ORDINALITY AS u(name, n) WHERE u.name IS NOT NULL GROUP BY u.name ORDER BY min(u.n) LOOP
    v_answers := v_answers || jsonb_build_object(v_field, public.get_field_provenance(p_vehicle_id, v_field));
    EXIT WHEN clock_timestamp() - v_started > interval '3 seconds';
  END LOOP;
  RETURN v_answers;
END
$function$;

COMMENT ON FUNCTION public.get_field_provenance_many(uuid, text[]) IS
  'What get_field_provenance answers the caller for each field named, as one object keyed by field, read in the order asked for three seconds. A field without a key was not reached: ask for it again. Runs as the caller. One call plans the reader once; a page that asks nine times plans it nine times.';
COMMIT;
