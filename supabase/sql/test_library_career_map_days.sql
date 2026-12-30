-- Isolated PostgreSQL 17 contract for 20261230040000_library_career_map_days.sql: a year of the career map as one character per day.
-- Fixture rows only, in a disposable database. The real map migration builds the places here.
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_library_career_map_days -f supabase/sql/test_library_career_map_days.sql
-- Sections: nothing else moved; whose day it is; which day it is; days with no location; random libraries against the map's own
-- totals; access; the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.library_places') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'America/Los_Angeles';   -- not UTC on purpose: a day must not depend on the session's clock
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
\ir fixtures/library_career_map_base.sql
\ir ../migrations/20261230033000_library_place_names.sql

-- n photos at a moment (UTC), at a place or nowhere.
CREATE FUNCTION pg_temp.shoot(p integer, at_utc text, n integer, la numeric DEFAULT NULL, lo numeric DEFAULT NULL, screenshot boolean DEFAULT false) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.library_inventory (user_id, creation_date, loc_lat_coarse, loc_lon_coarse, has_location, is_screenshot)
  SELECT pg_temp.k(p), (at_utc || '+00')::timestamptz + g * interval '1 second', la, lo, la IS NOT NULL, screenshot FROM generate_series(1, n) g $$;
CREATE FUNCTION pg_temp.year(p integer, y integer, top integer DEFAULT 5) RETURNS jsonb LANGUAGE sql AS $$
  SELECT set_config('request.uid', pg_temp.k(p)::text, false);
  SELECT x FROM jsonb_array_elements(public.library_career_map(NULL, top) -> 'years') x WHERE (x ->> 'year')::integer = y $$;
-- The character of one day.
CREATE FUNCTION pg_temp.day(p integer, d date, top integer DEFAULT 5) RETURNS text LANGUAGE sql AS $$
  SELECT substr(pg_temp.year(p, extract(year FROM d)::integer, top) ->> 'days', extract(doy FROM d)::integer, 1) $$;
CREATE FUNCTION pg_temp.build(p integer) RETURNS void LANGUAGE sql AS $$ SELECT public.library_career_map_build(pg_temp.k(p)) $$;

-- Person 1, west of UTC. The shop (longitude -115, 7 h 40 min behind) is seen on ten days, the yard on six, a stop once.
INSERT INTO auth.users SELECT pg_temp.k(n) FROM generate_series(1, 60) n;
SELECT pg_temp.shoot(1, '2026-03-0' || g || ' 20:00', 2, 36.00, -115.00) FROM generate_series(1, 9) g;
SELECT pg_temp.shoot(1, '2026-03-20 20:00', 1, 36.00, -115.00);
SELECT pg_temp.shoot(1, '2026-04-0' || g || ' 20:00', 1, 37.00, -115.00) FROM generate_series(1, 5) g;
SELECT pg_temp.shoot(1, '2026-03-20 22:00', 3, 37.00, -115.00);   -- shop 1, yard 3
SELECT pg_temp.shoot(1, '2026-05-01 20:00', 5, 38.00, -115.00);   -- the stop, alone
SELECT pg_temp.shoot(1, '2026-03-05 23:00', 9, 38.00, -115.00);   -- and busier than the shop on one of its days
SELECT pg_temp.shoot(1, '2026-03-06 23:00', 2, 37.00, -115.00);   -- as many photos at the yard as at the shop
SELECT pg_temp.shoot(1, '2026-06-11 03:00', 1);                   -- no location, evening of the 10th at the shop
SELECT pg_temp.shoot(1, '2026-03-07 21:00', 1);                   -- no location, on a day that has one
SELECT pg_temp.shoot(1, '2026-06-20 20:00', 4, NULL, NULL, true); -- screenshots only
SELECT pg_temp.shoot(1, '2026-04-11 07:00', 1, 36.00, -115.00), pg_temp.shoot(1, '2026-04-11 08:30', 1);   -- 23:20 at the shop, then 00:50 with no location
SELECT pg_temp.shoot(1, '2024-12-31 20:00', 1, 36.00, -115.00), pg_temp.shoot(1, '2027-01-01 05:00', 1, 36.00, -115.00), pg_temp.shoot(1, '2027-01-02 20:00', 1, 36.00, -115.00);
SELECT pg_temp.build(1);
-- Person 2 has photos and no location on any.
SELECT pg_temp.shoot(2, '2026-02-01 03:00', 2);
SELECT pg_temp.build(2);

-- Forty libraries at random: places, days, unlocated photos and screenshots over three years.
SELECT setseed(0.42);
INSERT INTO public.library_inventory (user_id, creation_date, loc_lat_coarse, loc_lon_coarse, has_location, is_screenshot)
SELECT pg_temp.k(p), '2023-12-20 00:00+00'::timestamptz + random() * interval '800 days', CASE WHEN x.loc THEN 10 + x.c * 0.5 END,
       CASE WHEN x.loc THEN round((x.c * 37) % 360 - 180, 2) END, x.loc, NOT x.loc AND random() < 0.4
  FROM generate_series(11, 50) p CROSS JOIN LATERAL (SELECT (power(random(), 2) * 14)::integer AS c, random() < 0.7 AS loc FROM generate_series(1, 150 + p)) x;
SELECT pg_temp.build(11);
DO $$ BEGIN FOR p IN 12..50 LOOP DROP TABLE IF EXISTS pg_temp._cells, pg_temp._anchors; PERFORM public.library_career_map_build(md5(p::text)::uuid); END LOOP; END $$;

-- 1. Nothing else moved.
CREATE FUNCTION pg_temp.everything(drop_new boolean) RETURNS jsonb LANGUAGE plpgsql AS $$ DECLARE v jsonb := '[]'; m jsonb; BEGIN
  FOR p IN 1..50 LOOP CONTINUE WHEN p BETWEEN 3 AND 10; PERFORM set_config('request.uid', pg_temp.k(p)::text, false);
    FOREACH m IN ARRAY ARRAY[public.library_career_map(), public.library_career_map(NULL, 1), public.library_career_map(NULL, 50)] LOOP
      IF drop_new THEN m := jsonb_set(m #- '{definitions,days}', '{years}', (SELECT jsonb_agg(y - 'days' ORDER BY (y ->> 'year')::integer) FROM jsonb_array_elements(m -> 'years') y)); END IF;
      v := v || jsonb_build_array(m); END LOOP; END LOOP; RETURN v; END $$;
CREATE TEMP TABLE before AS SELECT pg_temp.everything(false) AS maps;
\ir ../migrations/20261230040000_library_career_map_days.sql
SELECT pg_temp.ok('everything the map returned before is still there, unchanged, for 42 people at three list lengths', pg_temp.everything(true) = (SELECT maps FROM before));

-- 2. Whose day it is.
SELECT pg_temp.ok('the shop is 1 and the yard is 2 in this year''s list', (SELECT array_agg(p.seed_lat ORDER BY (t ->> 'rank')::integer) = '{36.00,37.00,38.00}'
  FROM jsonb_array_elements(pg_temp.year(1, 2026) -> 'top_places') t JOIN public.library_places p ON p.place_id = (t ->> 'place_id')::uuid));
SELECT pg_temp.ok('a day at one place is that place', pg_temp.day(1, '2026-03-01') = '1' AND pg_temp.day(1, '2026-04-02') = '2' AND pg_temp.day(1, '2026-05-01') = '3');
SELECT pg_temp.ok('a day at two is the one with more photos', pg_temp.day(1, '2026-03-20') = '2' AND pg_temp.day(1, '2026-03-05') = '3');
SELECT pg_temp.ok('a tie goes to the place seen more that year', pg_temp.day(1, '2026-03-06') = '1');
SELECT pg_temp.ok('with a list of two, a day only at the third is o, and a busier third place does not hide the shop', pg_temp.day(1, '2026-05-01', 2) = 'o' AND pg_temp.day(1, '2026-03-05', 2) = '1');

-- 3. Which day it is.
SELECT pg_temp.ok('365 days, and 366 in a leap year', length(pg_temp.year(1, 2026) ->> 'days') = 365 AND length(pg_temp.year(1, 2024) ->> 'days') = 366);
SELECT pg_temp.ok('a day is the local one: 05:00 UTC on January 1 is New Year''s Eve at the shop', pg_temp.day(1, '2026-12-31') = '1' AND pg_temp.day(1, '2027-01-01') = '.' AND pg_temp.day(1, '2027-01-02') = '1'
  AND pg_temp.day(1, '2024-12-31') = '1');

-- 4. Days with no location.
SELECT pg_temp.ok('a photo with no location marks its own local day, read at the nearest located photo', pg_temp.day(1, '2026-06-10') = 'u' AND pg_temp.day(1, '2026-06-11') = '.');
SELECT pg_temp.ok('it does not hide a located photo of the same day', pg_temp.day(1, '2026-03-07') = '1');
SELECT pg_temp.ok('screenshots alone are not a day of photos', pg_temp.day(1, '2026-06-20') = '.');
SELECT pg_temp.ok('ten to one at night belongs to the new day, though the span counts it with the evening before', pg_temp.day(1, '2026-04-10') = '1' AND pg_temp.day(1, '2026-04-11') = 'u');
SELECT pg_temp.ok('with no location in the whole library the day is UTC''s', pg_temp.day(2, '2026-02-01') = 'u' AND pg_temp.year(2, 2026) ->> 'days' = repeat('.', 31) || 'u' || repeat('.', 333));

-- 5. Random libraries: the string and the map's own totals are two ways of counting the same days.
CREATE FUNCTION pg_temp.years_of(p integer, top integer) RETURNS SETOF jsonb LANGUAGE plpgsql AS $$ BEGIN
  PERFORM set_config('request.uid', pg_temp.k(p)::text, false);
  RETURN QUERY SELECT y FROM jsonb_array_elements(public.library_career_map(NULL, top) -> 'years') y; END $$;
CREATE TEMP TABLE years AS SELECT p, top, y FROM generate_series(11, 50) p CROSS JOIN unnest('{1,5,50}'::integer[]) top CROSS JOIN LATERAL pg_temp.years_of(p, top) y;
SELECT pg_temp.ok('some 360 years were drawn', (SELECT count(*) BETWEEN 300 AND 500 FROM years));
SELECT pg_temp.ok('located characters number exactly located_days, every year', (SELECT bool_and(length(translate(y ->> 'days', 'u.', '')) = (y ->> 'located_days')::integer) FROM years));
SELECT pg_temp.ok('no place is drawn on more days than it was present', (SELECT bool_and(length(y ->> 'days') - length(replace(y ->> 'days', t ->> 'rank', '')) <= (t ->> 'days_present')::integer)
  FROM years, jsonb_array_elements(y -> 'top_places') t WHERE (t ->> 'rank')::integer <= 9));
SELECT pg_temp.ok('with every place listed and nine or fewer, no day is o; a list of one draws only 1 and o', (SELECT bool_and(y ->> 'days' !~ 'o') FROM years WHERE top = 50 AND (y ->> 'places_seen')::integer <= 9)
  AND (SELECT bool_and(y ->> 'days' ~ '^[1ou.]+$') AND bool_or(y ->> 'days' ~ 'o') FROM years WHERE top = 1));
SELECT pg_temp.ok('a tenth place is never two characters', (SELECT bool_and(length(y ->> 'days') = CASE WHEN (y ->> 'year')::integer = 2024 THEN 366 ELSE 365 END) AND bool_or(jsonb_array_length(y -> 'top_places') >= 10) FROM years));

-- 6. Access is as it was, the letters are explained, and the rollback puts the map back.
SELECT pg_temp.ok('visitors still cannot call it and people can', NOT has_function_privilege('anon', 'public.library_career_map(uuid,integer)', 'EXECUTE') AND has_function_privilege('authenticated', 'public.library_career_map(uuid,integer)', 'EXECUTE')
  AND NOT (SELECT prosecdef FROM pg_proc WHERE oid = 'public.library_career_map(uuid,integer)'::regprocedure));
SELECT set_config('request.uid', pg_temp.k(1)::text, false);
SELECT pg_temp.ok('the map explains its own letters', public.library_career_map() #>> '{definitions,days}' ~ '1 to 9.*o:.*u:.*dot');
\ir ../migrations/20261230040000_library_career_map_days.sql
\ir ../rollbacks/20261230040000_library_career_map_days_down.sql
SELECT pg_temp.ok('the rollback returns the earlier map', pg_temp.everything(false) = (SELECT maps FROM before));
