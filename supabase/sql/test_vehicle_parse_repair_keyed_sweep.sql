-- Contract for 20261213085700_parse_repair_keyed_sweep_facebook_titles in a fresh dm_refinement_* database: stub vehicles,
-- marketplace_listings, canonical_makes and cron, apply the three earlier parse-repair migrations and this one, then check
-- the title reader on fixed strings, the listing hook, the rules for stored rows and the keyed sweep.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair_keyed_sweep: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, vin text, sale_price numeric,
  asking_price numeric, title text, listing_title text, body_style text, auction_source text, discovery_url text, listing_url text,
  listing_kind text DEFAULT 'vehicle', origin_metadata jsonb, deleted_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
  merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  source_url text, metadata jsonb);
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  url text, title text, parsed_year integer, extracted_year integer, parsed_make text, parsed_model text, raw_scrape_data jsonb,
  created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  short_name text, aliases text[], is_active boolean DEFAULT true);
INSERT INTO public.canonical_makes (canonical_name, display_name, short_name, aliases) VALUES
  ('CHEVROLET', 'Chevrolet', 'Chevy', '{chev}'), ('FORD', 'Ford', NULL, '{}'), ('SEA RAY', 'Sea Ray', NULL, '{}'),
  ('HONDA', 'Honda', NULL, '{}'), ('LINCOLN', 'Lincoln', NULL, '{}'), ('WINNEBAGO', 'Winnebago', NULL, '{}'),
  ('CHRIS-CRAFT', 'Chris-Craft', NULL, '{}'), ('MG', 'MG', NULL, '{}'), ('PORSCHE', 'Porsche', NULL, '{}'),
  ('FOREST RIVER', 'Forest River', NULL, '{}'), ('VOLKSWAGEN', 'Volkswagen', 'VW', '{}');
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": []}');
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_asserted_by text, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"vehicles_corrected": 1, "stale": [], "missing": []}'::jsonb $$;
CREATE FUNCTION public.correct_vehicle_vin(p_vehicle_id uuid, p_expected text, p_value text, p_source jsonb, p_reason text) RETURNS jsonb
LANGUAGE sql AS $$ SELECT '{"status": "stale"}'::jsonb $$;

\i supabase/migrations/20261213053900_vehicle_parse_repair_queue.sql
\i supabase/migrations/20261213061100_vehicle_parse_repair_identity_rules.sql
\i supabase/migrations/20261213063700_vehicle_model_strip_repeated_make_fast.sql

-- stored rows, made before the listing hook exists
INSERT INTO public.vehicles (id, year, make, model, auction_source, created_at) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 2006, 'Sea Ray', NULL, 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a2', 2014, NULL, NULL, 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a3', 2001, NULL, 'Winnebago', 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a4', 2026, NULL, NULL, 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a5', 1965, NULL, NULL, 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a6', 1986, 'Porsche', NULL, 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a7', 1995, NULL, 'kart', 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a8', 1970, 'Ford', 'Mustang', 'facebook_marketplace', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000a9', 1967, 'Volkswagen', 'Kombi Bus in', 'unknown', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000aa', 1959, 'MG', 'Mga', 'unknown', now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000000000ab', 2004, 'Chevrolet', NULL, 'facebook_marketplace', now() - interval '10 minutes');
-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
INSERT INTO public.marketplace_listings (vehicle_id, url, title, parsed_year, parsed_make, parsed_model) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'https://www.facebook.com/marketplace/item/1/', '2006 Sea ray 180', 2006, 'Sea', 'ray'),
  ('00000000-0000-0000-0000-0000000000a2', 'https://www.facebook.com/marketplace/item/2/', '2014 Lincoln MKS · EcoBoost Sedan 4D', 2014, NULL, NULL),
  ('00000000-0000-0000-0000-0000000000a3', 'https://www.facebook.com/marketplace/item/3/', '2001 2001 Winnebago Adventurer 30'' RV W/2 SlideOuts & Low Miles!', 2001, NULL, 'Winnebago'),
  ('00000000-0000-0000-0000-0000000000a4', 'https://www.facebook.com/marketplace/item/4/', '26" Snowflake 6lugChevyPattern', 2026, NULL, NULL),
  ('00000000-0000-0000-0000-0000000000a5', 'https://www.facebook.com/marketplace/item/5/', '65/66 Mustang Fastback window glass', 1965, NULL, NULL),
  ('00000000-0000-0000-0000-0000000000a6', 'https://www.facebook.com/marketplace/item/6/', '1986 Porsche', 1986, 'Porsche', NULL),
  ('00000000-0000-0000-0000-0000000000a7', 'https://www.facebook.com/marketplace/item/7/', '1995 Go kart Yerf Dog', 1995, NULL, 'kart'),
  ('00000000-0000-0000-0000-0000000000a8', 'https://www.facebook.com/marketplace/item/8/', '1970 Ford Mustang Mach 1', 1970, 'Ford', 'Mustang'),
  ('00000000-0000-0000-0000-0000000000ab', 'https://www.facebook.com/marketplace/item/9/', '2004 Chevy Silverado 2500HD', 2004, 'Chevrolet', NULL);
INSERT INTO public.vehicle_parse_repair_queue (vehicle_id, repair, writer, corrections, source, reason, status) VALUES
  ('00000000-0000-0000-0000-0000000000a9', 'model_listing_noise', 'correct_vehicle_sale_provenance_batch',
     '{"model": {"value": "Kombi Bus in", "expected": "Kombi Bus in $1,000,000 Stash"}}', '{"type": "rule", "ref": "x"}', 'fixture row for the contract', 'applied'),
  ('00000000-0000-0000-0000-0000000000aa', 'erclassics_identity_from_url', 'correct_vehicle_sale_provenance_batch',
     '{"model": {"value": "Mga", "expected": null}}', '{"type": "rule", "ref": "x"}', 'fixture row for the contract', 'applied');
UPDATE public.vehicle_parse_repair_cursor SET passes_done = 1;
INSERT INTO public.vehicle_parse_repair_cursor (rules_version, passes_done) SELECT '20261213061100', 1
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_parse_repair_cursor);

\i supabase/migrations/20261213085700_parse_repair_keyed_sweep_facebook_titles.sql

DO $t$
DECLARE r record; i record; n integer; j jsonb;
BEGIN
  -- the title reader
  FOR r IN SELECT * FROM (VALUES
      ('2006 Sea ray 180',                                  2006, 'Sea Ray',      '180',                    false, false),
      ('$15,9882020 Forest River cherokee grey wolf 23mk',  2020, 'Forest River', 'cherokee grey wolf 23mk', false, false),
      ('$2,2501970 Honda ctSalisbury, NC6.6K miles',        1970, 'Honda',        'ct',                     false, false),
      ('26" Snowflake 6lugChevyPattern',                    NULL, NULL,           NULL,                     true,  true),
      ('65/66 Mustang Fastback window glass',               NULL, NULL,           NULL,                     false, true),
      ('𝟐𝟎𝟏𝟗 𝐂𝐡𝐞𝐯𝐫𝐨𝐥𝐞𝐭 𝐄𝐪𝐮𝐢𝐧𝐨𝐱 𝐋𝐒',                           2019, 'Chevrolet',    'Equinox LS',             false, false),
      ('1969 Chris Craft cavalier',                         1969, 'Chris-Craft',  'cavalier',               false, false),
      ('2004 Chevy Silverado 2500HD - 120k miles',          2004, 'Chevrolet',    'Silverado 2500HD',       false, false),
      ('1994 Ford parts truck',                             1994, 'Ford',         'parts truck',            false, false),
      ('1998 14 foot fiber glass skiff',                    1998, NULL,           NULL,                     false, false),
      ('1967/1968 Mustang Fastback rear glass',             1967, NULL,           NULL,                     false, true),
      ('K5 Blazer',                                         NULL, NULL,           NULL,                     false, false)
    ) AS t(title, y, mk, md, sz, part)
  LOOP
    SELECT * INTO i FROM public.marketplace_title_identity(r.title);
    IF (i.year, i.make, i.model, i.size_read_as_year, i.part_ad) IS DISTINCT FROM (r.y, r.mk, r.md, r.sz, r.part) THEN
      RAISE EXCEPTION 'title_identity(%): got % % % % %', r.title, i.year, i.make, i.model, i.size_read_as_year, i.part_ad;
    END IF;
  END LOOP;

  -- text functions
  IF public.vehicle_model_strip_listing_noise('GTO — Possible No Reserve Bargain?') <> 'GTO' THEN RAISE EXCEPTION 'tail: %', public.vehicle_model_strip_listing_noise('GTO — Possible No Reserve Bargain?'); END IF;
  IF public.vehicle_model_strip_listing_noise('For Only $750') IS NOT NULL THEN RAISE EXCEPTION 'connector alone kept'; END IF;
  IF public.vehicle_model_strip_listing_noise('Kombi Bus in $1,000,000 Stash') <> 'Kombi Bus' THEN RAISE EXCEPTION 'in-tail'; END IF;
  IF public.vehicle_model_strip_listing_noise('F-250 With 22k Original Miles!') <> 'F-250' THEN RAISE EXCEPTION 'earlier strip changed'; END IF;
  IF public.vehicle_slug_text_case('mga') <> 'MGA' OR public.vehicle_slug_text_case('3000 mkiii') <> '3000 MkIII'
     OR public.vehicle_slug_text_case('karmann ghia') <> 'Karmann Ghia' OR public.vehicle_slug_text_case('p1800e') <> 'P1800E' THEN
    RAISE EXCEPTION 'slug case: % / %', public.vehicle_slug_text_case('mga'), public.vehicle_slug_text_case('3000 mkiii'); END IF;

  -- the backlog the migration named: the two text rows and the Facebook listings with a fault, not the complete one
  IF (SELECT count(*) FROM public.vehicle_parse_repair_backlog) <> 10 THEN
    RAISE EXCEPTION 'backlog: %', (SELECT jsonb_agg(right(vehicle_id::text, 2) ORDER BY vehicle_id) FROM public.vehicle_parse_repair_backlog); END IF;
  IF EXISTS (SELECT 1 FROM public.vehicle_parse_repair_backlog WHERE vehicle_id = '00000000-0000-0000-0000-0000000000a8') THEN
    RAISE EXCEPTION 'a complete listing was named'; END IF;

  -- the sweep: named rows, then rows created since the cursor; the cron's 10000 is capped
  j := public.vehicle_parse_repair_sweep(10000);
  IF (j ->> 'named')::int <> 10 THEN RAISE EXCEPTION 'sweep: %', j; END IF;
  IF (SELECT count(*) FROM public.vehicle_parse_repair_backlog) <> 0 THEN RAISE EXCEPTION 'backlog not drained'; END IF;
  FOR r IN SELECT * FROM (VALUES
      ('a1', 'facebook_identity_from_listing_title', '{"model": {"value": "180", "expected": null}}'),
      ('a2', 'facebook_identity_from_listing_title', '{"make": {"value": "Lincoln", "expected": null}, "model": {"value": "MKS · EcoBoost Sedan 4D", "expected": null}}'),
      ('a3', 'facebook_identity_from_listing_title', '{"make": {"value": "Winnebago", "expected": null}, "model": {"value": "Adventurer 30'' RV W/2 SlideOuts", "expected": "Winnebago"}}'),
      ('a4', 'facebook_part_ad_not_a_vehicle',       '{"listing_kind": {"value": "non_vehicle_item", "expected": "vehicle"}}'),
      ('a4', 'facebook_size_read_as_year',           '{"year": {"value": null, "expected": 2026}}'),
      ('a5', 'facebook_part_ad_not_a_vehicle',       '{"listing_kind": {"value": "non_vehicle_item", "expected": "vehicle"}}'),
      ('a9', 'model_dangling_tail',                  '{"model": {"value": "Kombi Bus", "expected": "Kombi Bus in"}}'),
      ('aa', 'erclassics_model_case',                '{"model": {"value": "MGA", "expected": "Mga"}}'),
      ('ab', 'facebook_identity_from_listing_title', '{"model": {"value": "Silverado 2500HD", "expected": null}}')
    ) AS t(tail, repair, want)
  LOOP
    SELECT q.corrections INTO j FROM public.vehicle_parse_repair_queue q
     WHERE q.vehicle_id = ('00000000-0000-0000-0000-0000000000' || r.tail)::uuid AND q.repair = r.repair;
    IF j IS DISTINCT FROM r.want::jsonb THEN RAISE EXCEPTION '% %: got %, want %', r.tail, r.repair, j, r.want; END IF;
  END LOOP;
  -- nothing proposed where the title adds nothing or names no make
  IF EXISTS (SELECT 1 FROM public.vehicle_parse_repair_queue q WHERE right(q.vehicle_id::text, 2) IN ('a6', 'a7', 'a8') AND q.status = 'pending') THEN
    RAISE EXCEPTION 'unexpected proposal: %', (SELECT jsonb_agg(to_jsonb(q)) FROM public.vehicle_parse_repair_queue q WHERE right(q.vehicle_id::text, 2) IN ('a6', 'a7', 'a8')); END IF;
  IF (SELECT created_after FROM public.vehicle_parse_repair_cursor) < now() - interval '5 minutes' THEN RAISE EXCEPTION 'cursor did not advance'; END IF;
  -- a second call reads nothing new
  j := public.vehicle_parse_repair_sweep(10000);
  IF (j ->> 'named')::int <> 0 OR (j ->> 'new')::int <> 0 THEN RAISE EXCEPTION 'second sweep read rows: %', j; END IF;

  -- the listing hook
  INSERT INTO public.marketplace_listings (id, title, parsed_year, extracted_year, parsed_make, parsed_model) VALUES
    ('00000000-0000-0000-0000-0000000000c1', '1989 Sea Ray bow rider', 1989, 1989, 'Sea', 'Ray'),
    ('00000000-0000-0000-0000-0000000000c2', '26" Snowflake 6lugChevyPattern', 2026, 2026, NULL, NULL),
    ('00000000-0000-0000-0000-0000000000c3', '1957 chevy', 1957, 1957, 'Chevrolet', NULL),
    ('00000000-0000-0000-0000-0000000000c4', '1970 Ford Mustang Mach 1', 1970, 1970, 'Ford', 'Mustang'),
    ('00000000-0000-0000-0000-0000000000c5', '2014 Lincoln MKS · EcoBoost Sedan 4D', NULL, NULL, NULL, NULL);
  FOR r IN SELECT * FROM (VALUES
      ('c1', 1989, 'Sea Ray', 'bow rider', true), ('c2', NULL, NULL, NULL, true), ('c3', 1957, 'Chevrolet', NULL, false),
      ('c4', 1970, 'Ford', 'Mustang', false), ('c5', 2014, 'Lincoln', 'MKS · EcoBoost Sedan 4D', true)
    ) AS t(tail, y, mk, md, noted)
  LOOP
    SELECT m.* INTO i FROM public.marketplace_listings m WHERE m.id = ('00000000-0000-0000-0000-0000000000' || r.tail)::uuid;
    IF (i.parsed_year, i.parsed_make, i.parsed_model) IS DISTINCT FROM (r.y, r.mk, r.md) OR (coalesce(i.raw_scrape_data, '{}'::jsonb) ? 'title_identity') IS DISTINCT FROM r.noted THEN
      RAISE EXCEPTION 'hook %: % % % %', r.tail, i.parsed_year, i.parsed_make, i.parsed_model, i.raw_scrape_data; END IF;
  END LOOP;
  IF (SELECT raw_scrape_data -> 'title_identity' ->> 'parsed_make' FROM public.marketplace_listings WHERE id = '00000000-0000-0000-0000-0000000000c1') <> 'Sea' THEN
    RAISE EXCEPTION 'client parse not kept'; END IF;
END $t$;
