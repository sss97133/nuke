-- The daily source fold timed out while reading event clocks. The SQL
-- subqueries were flattened, evaluating parts of the date parser repeatedly.
-- Cache the expressions per backend and assign each result once. Keep the
-- same UTC bounds, strictness, source precedence, and parallel-safe parser.
-- Also accept the measured single-record variant installed before the first
-- deployment. It avoided repeated TOAST reads but jsonb_to_record failed on
-- array and scalar metadata. Extract the whole value once and use ->>.
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '9s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.browse_source_when(text,boolean)'::regprocedure)
      NOT IN ('be85d73ece755e661b8c4785250ba3f4','c6d054b8508cb5c2974bf33f6884acd9')
    OR (SELECT md5(prosrc) FROM pg_proc
        WHERE oid='public.browse_source_clocks(timestamptz,timestamptz,jsonb)'::regprocedure)
      NOT IN ('6ec6c32214d86176a5da10adb5f7ecc8','64e8ee5931196c465bd3d6fc3cec01cc',
              '7801b4a7407717537c6e22b6307f6e1d') THEN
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
DECLARE
  metadata jsonb;
BEGIN
  IF p_started IS NULL OR p_ended IS NULL THEN
    -- An empty JSON path retains the whole value. Fetch it once so reading
    -- up to five date fields does not repeatedly fetch a TOASTed document.
    metadata := p_meta #> '{}'::text[];
  END IF;
  listed_at := coalesce(p_started,
                        public.browse_source_when(metadata ->> 'listing_posted_at'),
                        public.browse_source_when(metadata ->> 'sale_starts_on'));
  ends_at := coalesce(p_ended,
                      public.browse_source_when(metadata ->> 'listing_ends_at', true),
                      public.browse_source_when(metadata ->> 'sale_ends_on', true),
                      public.browse_source_when(metadata ->> 'auction_date', true));
  happened_at := coalesce(ends_at, listed_at);
END
$fn$;

COMMIT;
