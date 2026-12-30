-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_live_price_look -f this-file.sql
-- Contract for 20261230230300_live_price_look.sql: six states in rank order with only settings Apple's Glass has; every
-- stage has three rising jump sizes; a visitor can read and cannot write; a second run keeps a changed number.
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
  ASSERT (SELECT count(*) FROM jsonb_object_keys(j->'measures')) = 45, 'every number the look uses';
  BEGIN
    UPDATE public.live_price_look_measure SET value = 1;
    RAISE EXCEPTION 'a visitor changed a number';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;
DO $$ BEGIN
  INSERT INTO public.live_price_look_rule VALUES ('calm', 9, 't', 'a', 'frosted', 'none', 'off', 'd', 'c');
  RAISE EXCEPTION 'a setting Apple does not have was accepted';
EXCEPTION WHEN check_violation THEN NULL;
END $$;
\ir ../rollbacks/20261230230300_live_price_look_down.sql
DO $$ BEGIN ASSERT to_regclass('public.live_price_look_rule') IS NULL, 'the undo removes the tables'; END $$;
