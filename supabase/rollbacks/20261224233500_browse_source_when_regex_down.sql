-- Put back the production body that 20261224233500 replaced, pattern as it was.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.browse_source_when(text,boolean)'::regprocedure)
      NOT IN ('2656615e79efe4e64bd67775798d6671', '7660fe74fdb38d6df0dd1614f048805a') THEN
    RAISE EXCEPTION 'browse_source_when changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.browse_source_when(p text, p_end boolean DEFAULT false)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE PARALLEL SAFE STRICT
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  input_text text := btrim(p);
  n integer := length(input_text);
  parsed timestamptz;
BEGIN
  IF n < 10 OR substr(input_text, 5, 1) <> '-' OR substr(input_text, 8, 1) <> '-' THEN
    RETURN NULL;
  END IF;
  IF translate(left(input_text, 10), '0123456789', '0000000000') <> '0000-00-00' THEN
    RETURN NULL;
  END IF;
  IF n = 10 THEN
    IF NOT pg_input_is_valid(input_text, 'date') THEN
      RETURN NULL;
    END IF;
    parsed := (input_text::date)::timestamp AT TIME ZONE 'UTC';
    IF parsed < timestamptz '1990-01-01 00:00:00+00' OR parsed >= timestamptz '2100-01-01 00:00:00+00' THEN
      RETURN NULL;
    END IF;
    IF p_end THEN
      RETURN parsed + interval '23:59:59';
    END IF;
    RETURN parsed;
  END IF;
  IF substr(input_text, 11, 1) IN ('T', ' ')
     AND right(input_text, 1) NOT IN ('Z', 'z')
     AND strpos(substr(input_text, 12), '+') = 0
     AND strpos(substr(input_text, 12), '-') = 0
     AND input_text ~ '^d{4}-d{2}-d{2}[T ]d{2}:d{2}(:d{2}(.d+)?)?$' THEN
    IF NOT pg_input_is_valid(input_text, 'timestamp') THEN
      RETURN NULL;
    END IF;
    parsed := (input_text::timestamp) AT TIME ZONE 'UTC';
  ELSE
    IF NOT pg_input_is_valid(input_text, 'timestamptz') THEN
      RETURN NULL;
    END IF;
    parsed := input_text::timestamptz;
  END IF;
  IF parsed < timestamptz '1990-01-01 00:00:00+00' OR parsed >= timestamptz '2100-01-01 00:00:00+00' THEN
    RETURN NULL;
  END IF;
  RETURN parsed;
END
$function$;

COMMIT;
