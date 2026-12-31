-- Keep the mileage position on a single dated sample in the existing public reader.
-- The fold, price comparisons, ordering, eligibility, stored rows and grants are unchanged.
-- On a newer calculation preserve the stored count and median for existing consumers.
-- Return the newer comparison separately only for the same family and year window.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '5s';

DO $guard$
DECLARE
  target constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  src text;
  replacement text;
  settings jsonb;
BEGIN
  SELECT p.prosrc, to_jsonb(p)-'prosrc' INTO STRICT src, settings
    FROM pg_proc p WHERE oid=target AND NOT prosecdef AND provolatile='s' AND pg_get_userbyid(proowner)='postgres';
  IF md5(src)='d348bbebf8159fc64d5107820f459757' THEN RETURN; END IF;
  replacement := replace(src,$was$      CASE WHEN mi.miles IS NOT NULL AND fs.n_miles >= 10 THEN width_bucket(mi.miles, fs.miles) END AS sold_miles_below,
      CASE WHEN mi.miles IS NOT NULL AND fa.n_miles >= 10 THEN width_bucket(mi.miles, fa.miles) END AS asked_miles_below$was$,$now$      mileage.comparisons AS mileage_comparisons$now$);
  replacement := replace(replacement,$was$    LEFT JOIN public.mv_family_year_prices fa ON fa.family_id = told.family_id AND fa.year = told.year AND fa.basis = 'asked'$was$,$now$    LEFT JOIN public.mv_family_year_prices fa ON fa.family_id = told.family_id AND fa.year = told.year AND fa.basis = 'asked'
    -- The page joins today's arrays. A folded card may still carry an earlier
    -- count. Only pair a rank with the readings used to calculate it.
    CROSS JOIN LATERAL (
      SELECT jsonb_object_agg(p.basis,
        CASE WHEN prior.at = p.as_of
          THEN jsonb_build_object('at_or_below', width_bucket(mi.miles, p.readings))
          ELSE jsonb_build_object('at_or_below', NULL, 'updated', jsonb_build_object(
            'as_of', p.as_of, 'n', p.n, 'p50', p.median,
            'at_or_below', width_bucket(mi.miles, p.readings))) END) AS comparisons
      FROM (VALUES
        ('sold', fs.as_of, fs.year_from, fs.year_to, fs.n_miles, fs.miles_p50, fs.miles),
        ('asked', fa.as_of, fa.year_from, fa.year_to, fa.n_miles, fa.miles_p50, fa.miles)
      ) AS p(basis, as_of, lo, hi, n, median, readings)
      CROSS JOIN LATERAL (SELECT told.card->'position'->p.basis AS pool) saved
      CROSS JOIN LATERAL (
        SELECT CASE WHEN saved.pool->>'as_of' ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+(Z|[+-][0-9]{2}:[0-9]{2})$'
                         AND pg_input_is_valid(saved.pool->>'as_of', 'timestamptz')
                    THEN (saved.pool->>'as_of')::timestamptz END AS at
        OFFSET 0
      ) prior
      WHERE mi.miles IS NOT NULL
        AND told.card->>'vehicle_id' = told.vehicle_id::text AND told.card->>'event_id' = told.event_id::text
        AND told.card #>> '{position,family_id}' = told.family_id::text AND told.card->'year' = to_jsonb(told.year)
        AND told.year BETWEEN p.lo AND p.hi
        AND saved.pool->'year_from' = to_jsonb(p.lo) AND saved.pool->'year_to' = to_jsonb(p.hi)
        AND jsonb_typeof(saved.pool->'miles') = 'object'
        AND p.n >= 10 AND p.n = cardinality(p.readings) AND p.median BETWEEN 1 AND 1999999
        AND p.median = p.readings[(p.n + 1) / 2]
        AND isfinite(p.as_of) AND p.as_of <= statement_timestamp()
        AND (prior.at < p.as_of OR (prior.at = p.as_of
            AND saved.pool #> '{miles,n}' = to_jsonb(p.n)
            AND saved.pool #> '{miles,p50}' = to_jsonb(p.median)))
    ) mileage$now$);
  replacement := replace(replacement,$was$THEN jsonb_set(c1, '{position,asked,miles,at_or_below}', coalesce(to_jsonb(m.asked_miles_below), 'null'::jsonb))$was$,$now$THEN jsonb_set(c1, '{position,asked,miles}',
              ((c1 #> '{position,asked,miles}') - 'updated') ||
              coalesce(m.mileage_comparisons->'asked', '{"at_or_below":null}'::jsonb))$now$);
  replacement := replace(replacement,$was$THEN jsonb_set(m.positioned_card, '{position,sold,miles,at_or_below}', coalesce(to_jsonb(m.sold_miles_below), 'null'::jsonb))$was$,$now$THEN jsonb_set(m.positioned_card, '{position,sold,miles}',
                    ((m.positioned_card #> '{position,sold,miles}') - 'updated') ||
                    coalesce(m.mileage_comparisons->'sold', '{"at_or_below":null}'::jsonb))$now$);
  IF md5(src)<>'fe77f12aa09c61ec21bca75c3aa1f4bc' OR md5(replacement)<>'d348bbebf8159fc64d5107820f459757' THEN
    RAISE EXCEPTION 'Classified page reader changed';
  END IF;
  EXECUTE replace(pg_get_functiondef(target),src,replacement);
  IF NOT EXISTS (SELECT FROM pg_proc p WHERE p.oid=target AND p.prosrc=replacement AND to_jsonb(p)-'prosrc'=settings) THEN
    RAISE EXCEPTION 'Unexpected classified page body, execution settings or permissions';
  END IF;
END
$guard$;
COMMIT;
