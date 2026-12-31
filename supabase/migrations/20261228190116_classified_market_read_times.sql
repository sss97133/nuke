-- Return the recorded time with the make and year market summaries. The
-- two-day window for current results is unchanged. For callers without
-- compute privileges, return an older public measurement in its own field
-- or NULL if no suitable measurement exists. No tables, jobs or grants change.
-- Revert with supabase/rollbacks/20261228190116_classified_market_read_times_down.sql.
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
     '77c8576d5ce40a7148465d773362664b', '7ba9ed17b47a7e51bd85850b73345ca7', $body$
DECLARE
  v_cached jsonb;
  v_at timestamptz;
BEGIN
  SELECT c.result, c.computed_at INTO v_cached, v_at
  FROM public.market_stats_cache c
  WHERE c.reader = 'make' AND c.key = lower(p_make);

  IF v_at <= now() AND isfinite(v_at) AND jsonb_typeof(v_cached->'make') = 'string'
     AND lower(v_cached->>'make') = lower(p_make)
     AND jsonb_typeof(v_cached->'total_listings') = 'number'
     AND v_cached->>'total_listings' ~ '^[0-9]{1,15}$' THEN
    IF v_at > now() - interval '2 days' THEN
      RETURN v_cached || jsonb_build_object('computed_at', v_at);
    END IF;
  ELSE
    v_cached := NULL;
  END IF;

  -- Keep the live calculation with its existing callers. A prior public
  -- measurement must never fill a field read as the current count.
  IF has_function_privilege(current_user, 'public.get_make_market_stats_compute(text)', 'EXECUTE') THEN
    RETURN public.get_make_market_stats_compute(p_make);
  END IF;
  IF v_cached IS NOT NULL THEN
    RETURN jsonb_build_object('last_measured', v_cached, 'computed_at', v_at);
  END IF;
  RETURN NULL;
END;
$body$),
    ('public.get_year_market_stats(integer)'::regprocedure,
     'ea53ec3bd3955a6f638c122901587ba9', 'f505b2336051cf470e180beb3849872b', $body$
DECLARE
  v_cached jsonb;
  v_at timestamptz;
BEGIN
  SELECT c.result, c.computed_at INTO v_cached, v_at
  FROM public.market_stats_cache c
  WHERE c.reader = 'year' AND c.key = p_year::text;

  IF v_at <= now() AND isfinite(v_at) AND jsonb_typeof(v_cached->'year') = 'number'
     AND v_cached->>'year' = p_year::text
     AND jsonb_typeof(v_cached->'total_listings') = 'number'
     AND v_cached->>'total_listings' ~ '^[0-9]{1,15}$' THEN
    IF v_at > now() - interval '2 days' THEN
      RETURN v_cached || jsonb_build_object('computed_at', v_at);
    END IF;
  ELSE
    v_cached := NULL;
  END IF;

  -- Keep the live calculation with its existing callers. A prior public
  -- measurement must never fill a field read as the current count.
  IF has_function_privilege(current_user, 'public.get_year_market_stats_compute(integer)', 'EXECUTE') THEN
    RETURN public.get_year_market_stats_compute(p_year);
  END IF;
  IF v_cached IS NOT NULL THEN
    RETURN jsonb_build_object('last_measured', v_cached, 'computed_at', v_at);
  END IF;
  RETURN NULL;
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
