-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_live_price_look -f this-file.sql
-- Contract for 20261230230300_live_price_look.sql: six states in rank order with only settings Apple's Glass has; every
-- stage has three rising jump sizes; a visitor can read and cannot write; a second run keeps a changed number. A value
-- stored during the auction waits for the next bid, and one the bid had already passed is never used (case: a Porsche
-- 924S, bid 40,000 when an 18,000 top was stored; the next raise was 1,000).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF to_regrole(r) IS NULL THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
\ir ../migrations/20261230230300_live_price_look.sql
UPDATE public.live_price_look_measure SET value = 9 WHERE name = 'cool_minutes_week';
\ir ../migrations/20261230230300_live_price_look.sql

SET ROLE anon;
DO $$
DECLARE j jsonb := public.live_price_look();
BEGIN
  ASSERT (SELECT string_agg(r->>'state', ' ' ORDER BY n) FROM jsonb_array_elements(j->'rules') WITH ORDINALITY x(r, n))
    = 'closed no_bid last_two_minutes surge past_market calm', 'six states, in rank order';
  ASSERT (j->'measures'->>'cool_minutes_week')::numeric = 9, 'a second run keeps a changed number';
  ASSERT (SELECT bool_and((j#>>ARRAY['measures', 'jump_' || s || '_typical'])::numeric < (j#>>ARRAY['measures', 'jump_' || s || '_p90'])::numeric
    AND (j#>>ARRAY['measures', 'jump_' || s || '_p90'])::numeric < (j#>>ARRAY['measures', 'jump_' || s || '_p99'])::numeric)
    FROM unnest(ARRAY['open', 'hour', 'week', 'day', 'end']) s), 'typical < p90 < p99 in every stage';
  ASSERT (SELECT bool_and((j#>>ARRAY['measures', 'no_value_jump_' || s || '_typical'])::numeric < (j#>>ARRAY['measures', 'no_value_jump_' || s || '_p90'])::numeric
    AND (j#>>ARRAY['measures', 'no_value_jump_' || s || '_p90'])::numeric < (j#>>ARRAY['measures', 'no_value_jump_' || s || '_p99'])::numeric)
    FROM unnest(ARRAY['hour', 'week', 'day', 'end']) s), 'the same for a car with no value';
  ASSERT (SELECT count(*) FROM jsonb_object_keys(j->'measures')) = 51, 'every number the look uses';
  ASSERT (SELECT string_agg(r->>'state', ' ' ORDER BY n) FROM jsonb_array_elements(j->'values') WITH ORDINALITY x(r, n))
    = 'no_value arrived_past_top waits_for_bid no_top in_use', 'five value cases, in rank order';
  BEGIN
    UPDATE public.live_price_value_rule SET reason = 'x';
    RAISE EXCEPTION 'a visitor changed a value rule';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.live_price_look_measure SET value = 1;
    RAISE EXCEPTION 'a visitor changed a number';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- The value's case, and the heat the price settles at in it.
CREATE FUNCTION pg_temp.rest(p_bid numeric, p_top numeric, p_uses text) RETURNS numeric LANGUAGE sql AS $f$
  SELECT CASE WHEN p_uses <> 'middle and top' THEN (m->>'rest_no_top')::numeric
    WHEN p_bid > p_top THEN least((m->>'rest_past')::numeric + (m->>'rest_past_share')::numeric * (p_bid / p_top - 1), (m->>'rest_past_most')::numeric)
    ELSE (m->>'rest_low')::numeric + (m->>'rest_low_share')::numeric * p_bid / p_top END
  FROM (SELECT public.live_price_look()->'measures' m) x $f$;
DO $$
DECLARE
  valued timestamptz := '2026-12-30 17:32:09+00';
  v jsonb;
BEGIN
  -- 924S: valued at 40,000 with a top of 18,000; then the 1,000 raise.
  v := public.live_price_value(valued, 18000, 40000, valued + interval '2 hours', 41000);
  ASSERT v->>'state' = 'arrived_past_top' AND v->>'uses' = 'nothing', '924S: ' || v;
  ASSERT pg_temp.rest(41000, 18000, v->>'uses') = 0.11, '924S stays at rest on the 1,000 raise';
  ASSERT pg_temp.rest(41000, 18000, 'middle and top') = 0.80, 'without the rule the same raise turns it red';
  ASSERT public.live_price_value(valued, 18000, 40000, valued + interval '2 hours', 41000, 'race car')->>'state' = 'arrived_past_top',
    'a top set aside for its title is still checked against the bid';
  ASSERT public.live_price_value(valued, 18000, 18000, valued + interval '2 hours', 41000)->>'state' = 'in_use', 'a bid at the top has not passed it';

  v := public.live_price_value(valued, 18000, 9000, valued - interval '1 minute', 9000);
  ASSERT v->>'state' = 'waits_for_bid' AND v->>'uses' = 'nothing', 'no bid since the value: ' || v;
  ASSERT public.live_price_value(valued, 18000, 9000, valued, 9500)->>'uses' = 'middle and top', 'a bid at that moment or later uses it';
  ASSERT public.live_price_value(valued, 18000, NULL, valued + interval '1 day', 500)->>'state' = 'in_use', 'valued before the first bid';
  -- A new lot's bids are not read yet, so their times are missing.
  ASSERT public.live_price_value(valued, 18000, 9000, NULL, 9500)->>'state' = 'in_use', 'no time, a higher bid: one came after';
  ASSERT public.live_price_value(valued, 18000, 0, NULL, 500)->>'state' = 'in_use', 'no time, the first bid came after';
  ASSERT public.live_price_value(valued, 18000, 9000, NULL, 9000)->>'state' = 'waits_for_bid', 'no time, the same bid: wait';
  ASSERT public.live_price_value(valued, 18000, 0, NULL, NULL)->>'state' = 'waits_for_bid', 'no time, no bid at all: wait';
  ASSERT public.live_price_value(valued, 18000, 9000, valued - interval '1 minute', 9500)->>'state' = 'waits_for_bid', 'a known time decides';
  ASSERT public.live_price_value(NULL, NULL, NULL, valued, 500)->>'state' = 'no_value', 'never valued';
  v := public.live_price_value(valued, 18000, 9000, valued, 9500, 'engine swap');
  ASSERT v->>'uses' = 'middle' AND v->>'reason' = 'no top: engine swap', 'the reason is said: ' || v;
  ASSERT public.live_price_value(valued, 18000, 9000, valued, 9500, 'no top: engine swap') = v, 'the board''s own wording is not doubled';
  ASSERT pg_temp.rest(30000, 18000, v->>'uses') = 0.11, 'no top, never past its market';
  ASSERT public.live_price_value(valued, NULL, 9000, valued, 9500)->>'reason' = 'no top', 'an empty top needs no reason';
END $$;
RESET ROLE;
DO $$ BEGIN
  INSERT INTO public.live_price_look_rule VALUES ('calm', 9, 't', 'a', 'frosted', 'none', 'off', 'd', 'c');
  RAISE EXCEPTION 'a setting Apple does not have was accepted';
EXCEPTION WHEN check_violation THEN NULL;
END $$;
\ir ../rollbacks/20261230230300_live_price_look_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.live_price_look_rule') IS NULL AND to_regclass('public.live_price_value_rule') IS NULL, 'the undo removes the tables';
  ASSERT to_regproc('public.live_price_value') IS NULL AND to_regproc('public.live_price_look') IS NULL, 'and both functions';
END $$;
