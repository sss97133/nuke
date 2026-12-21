-- The daily source fold timed out while reading event clocks. The SQL
-- subqueries were flattened, evaluating parts of the date parser repeatedly.
-- Cache the expressions per backend and assign each result once. Keep the
-- same UTC bounds, strictness, source precedence, and parallel-safe parser.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.browse_source_when(text,boolean)'::regprocedure)
      NOT IN ('be85d73ece755e661b8c4785250ba3f4','c6d054b8508cb5c2974bf33f6884acd9')
    OR (SELECT md5(prosrc) FROM pg_proc
        WHERE oid='public.browse_source_clocks(timestamptz,timestamptz,jsonb)'::regprocedure)
      NOT IN ('6ec6c32214d86176a5da10adb5f7ecc8','f435a4058422362c1fc58a53a954c815') THEN
    RAISE EXCEPTION 'Source date helpers changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.browse_source_when(p text, p_end boolean DEFAULT false)
RETURNS timestamptz
LANGUAGE plpgsql
STABLE
STRICT
PARALLEL SAFE
SET search_path = public, pg_temp
SET TimeZone = 'UTC'
AS $fn$
DECLARE
  input_text text := btrim(p);
  parsed timestamptz;
BEGIN
  IF input_text !~ '^\d{4}-\d{2}-\d{2}' OR NOT pg_input_is_valid(input_text, 'timestamptz') THEN
    RETURN NULL;
  END IF;
  parsed := input_text::timestamptz;
  IF parsed < timestamptz '1990-01-01 00:00:00+00' OR parsed >= timestamptz '2100-01-01 00:00:00+00' THEN
    RETURN NULL;
  END IF;
  IF p_end AND input_text ~ '^\d{4}-\d{2}-\d{2}$' THEN
    RETURN parsed + interval '1 day' - interval '1 second';
  END IF;
  RETURN parsed;
END
$fn$;

CREATE OR REPLACE FUNCTION public.browse_source_clocks(
  p_started timestamptz, p_ended timestamptz, p_meta jsonb,
  OUT listed_at timestamptz, OUT ends_at timestamptz, OUT happened_at timestamptz)
LANGUAGE plpgsql
STABLE
PARALLEL SAFE
SET search_path = public, pg_temp
AS $fn$
BEGIN
  listed_at := coalesce(p_started,
                        public.browse_source_when(p_meta ->> 'listing_posted_at'),
                        public.browse_source_when(p_meta ->> 'sale_starts_on'));
  ends_at := coalesce(p_ended,
                      public.browse_source_when(p_meta ->> 'listing_ends_at', true),
                      public.browse_source_when(p_meta ->> 'sale_ends_on', true),
                      public.browse_source_when(p_meta ->> 'auction_date', true));
  happened_at := coalesce(ends_at, listed_at);
END
$fn$;

COMMIT;
