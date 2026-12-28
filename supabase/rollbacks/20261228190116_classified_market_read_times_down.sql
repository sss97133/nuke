-- Restore the two market readers including their prior live fallback.
BEGIN;
SET LOCAL lock_timeout = '2s';
DO $update$
DECLARE
  r record;
  existing text;
  definition text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_make_market_stats(text)'::regprocedure,
     '7ba9ed17b47a7e51bd85850b73345ca7', '77c8576d5ce40a7148465d773362664b', $body$
DECLARE
  v_cached jsonb;
BEGIN
  SELECT c.result INTO v_cached
  FROM public.market_stats_cache c
  WHERE c.reader = 'make'
    AND c.key = lower(p_make)
    AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  RETURN public.get_make_market_stats_compute(p_make);
END;
$body$),
    ('public.get_year_market_stats(integer)'::regprocedure,
     'f505b2336051cf470e180beb3849872b', 'ea53ec3bd3955a6f638c122901587ba9', $body$
DECLARE
  v_cached jsonb;
BEGIN
  SELECT c.result INTO v_cached
  FROM public.market_stats_cache c
  WHERE c.reader = 'year'
    AND c.key = p_year::text
    AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  RETURN public.get_year_market_stats_compute(p_year);
END;
$body$)
  ) AS versions(fn, before_hash, after_hash, next_body)
  LOOP
    SELECT prosrc, pg_get_functiondef(oid) INTO STRICT existing, definition
    FROM pg_proc WHERE oid = r.fn AND NOT prosecdef AND provolatile = 's';
    IF md5(existing) = r.after_hash THEN CONTINUE; END IF;
    IF md5(existing) <> r.before_hash OR md5(r.next_body) <> r.after_hash
       OR position(existing in definition) = 0 THEN
      RAISE EXCEPTION 'Unexpected definition for %', r.fn;
    END IF;
    EXECUTE replace(definition, existing, r.next_body);
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = r.fn) IS DISTINCT FROM r.after_hash THEN
      RAISE EXCEPTION 'Failed to verify %', r.fn;
    END IF;
  END LOOP;
END;
$update$;
COMMIT;
