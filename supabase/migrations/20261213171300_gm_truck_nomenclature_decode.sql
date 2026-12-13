-- gm_truck_nomenclature_decode_v1 (20261213171300): per-vehicle facts for Chevrolet / GMC full-size trucks 1947-2006.
--
-- WHY. The family market files these trucks as flat siblings named by whatever word led the listing: 294 pre-1999
-- trucks sit in family "Silverado" and 185 pre-1988 in "Sierra" (a trim then), 232 full-size Blazers share "Blazer" with
-- S-10s, 27 "C10" rows carry a 4WD VIN and 1,594 trucks sit in "Pickup" / no family (mv_family_sales x vehicles,
-- 15,045 sold Chevrolet / GMC truck-shaped rows, read 2026-12-13). A collector reads a truck by series (C/K, weight),
-- trim, bed, cab, engine and whether it is stock; none of that was stored per vehicle (vehicle_nomenclature: 2 rows).
--
-- WHAT.
--  1. vehicle_nomenclature (the existing per-vehicle naming table; columns added, none changed): one row per decoded
--     truck with source 'gm_truck_decode_v1'. Every filled value has its entry in facts (value, source vin / title /
--     description, rule id, the matched text, confidence); a fact whose sources disagree is left NULL and listed in
--     conflicts. A row whose source is anything else (an owner's 'user_input') is never written.
--  2. Rules are rows in vehicle_decode_rules, each with a citation, under rule keys no other consumer reads:
--       truck_vin_format   one VIN layout: regex, [from, length] per character group, year characters
--       truck_vin_char     one character of one group in one layout and year range -> the facts it states
--       truck_text_token   one pattern over the listing title (or title + description) -> the facts it states
--       truck_series_suffix / truck_body_model / truck_year_fact   how a series, a body and a year are named
--       truck_candidate    which vehicles the tick reads at all
--     vin_format / vin_series_char / model_text_token are not reused as keys because seven readers (vin_format_check,
--     data_set_candidates_v1, model_fold_scope_of, model_text_decode_v1 ...) act on any row of those keys for a make;
--     the table, the row shape and the citation columns are the same.
--  3. gm_truck_decode_v1(year, make, vin, title, text): the decode of one truck from the rules (STABLE, no writes).
--  4. gm_truck_nomenclature_tick_v1(limit): sold trucks first (mv_family_sales, newest sale first), then every vehicle
--     in created_at order; job gm-truck-nomenclature-decode, every 5 minutes at :02; 300 sold vehicles a run, then 100 walked candidates a run.
--
-- NOT DECODED (left unknown, no rule): pre-1960 serial numbers, GMC 1960-71 VINs, GMC pre-1967 series numbers
-- (a 1965 GMC "1500" is a 3/4-ton), Heavy Half / Indy Hauler / Olympic / Spirit of '76 (no page found that prints
-- their years), RPO codes on label photos. Bare "Custom" is never a trim or a modification: the auction houses append
-- "Custom Pickup" as a body word (5 of 20 title reads and 7 of 20 description reads were that, 2026-12-13).
--
-- DRY RUN (this file applied to a scratch PG17 holding the 15,045 sold rows exported read-only on 2026-12-13; nothing
-- written to production): 12,122 candidates -> 11,484 in scope, 431 excluded by rule, 207 unclassified (95 of them a
-- record whose titles name a truck and a passenger car). Of the 11,484: VIN layout read 7,101; series 9,611; driven
-- wheels 8,570; weight class 9,987; body 10,757; trim 3,411; bed length 1,498; bed style 1,492; cab 2,782; factory
-- engine 6,677; stated engine 8,878; transmission type 9,832 (agrees with the stored transmission on 9,635 of the
-- 9,690 that have both); A/C 4,750 (factory 424); special edition 386; modified 3,674; stock claimed 169. 255 rows
-- hold a conflict (driven wheels 107, weight class 71, year 28, make 16, trim 14, body 12). Hand reads: title trim
-- 20/20; description trim 24/30, so it now counts only beside a series, body or trim word (matches re-read 30/30);
-- special edition 27/30 before the passenger-car rule removed its three misses; factory A/C 22/22 in context;
-- replaced engine 16/16 in context. Lift, lowered and the stock claims were read as matched words only.
-- 87 of the 401 rules cite the listing wording itself (title conventions and our own measured wording), not a
-- factory or reference page. 300 vehicles decode in about 2 s on a laptop.
--
-- LIMITS. Only public, live vehicles get a row (the table is readable by everyone). A vehicle is decoded once per
-- rule set: a title or VIN filled in later is read again only when a rule row changes. The year and make columns
-- hold the stored values even when conflicts lists a VIN that disagrees; a reader must skip rows with those keys.
--
-- Tables written: vehicle_decode_rules (insert), vehicle_nomenclature (add columns; derived rows by the tick),
-- gm_truck_decode_state (new, one row). vehicles is read only. Revert: supabase/sql/revert_20261213171300_gm_truck_nomenclature_decode.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- ── 1. columns ───────────────────────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.vehicle_nomenclature
  ADD COLUMN IF NOT EXISTS driven_wheels text,
  ADD COLUMN IF NOT EXISTS bed_style text,
  ADD COLUMN IF NOT EXISTS engine_factory text,
  ADD COLUMN IF NOT EXISTS engine_current text,
  ADD COLUMN IF NOT EXISTS engine_family text,
  ADD COLUMN IF NOT EXISTS transmission_stated text,
  ADD COLUMN IF NOT EXISTS transmission_type text,
  ADD COLUMN IF NOT EXISTS has_ac boolean,
  ADD COLUMN IF NOT EXISTS factory_ac boolean,
  ADD COLUMN IF NOT EXISTS top_style text,
  ADD COLUMN IF NOT EXISTS build_class text,
  ADD COLUMN IF NOT EXISTS mods text[],
  ADD COLUMN IF NOT EXISTS vin_format text,
  ADD COLUMN IF NOT EXISTS facts jsonb,
  ADD COLUMN IF NOT EXISTS conflicts jsonb,
  ADD COLUMN IF NOT EXISTS decode_scope text,
  ADD COLUMN IF NOT EXISTS scope_reason text,
  ADD COLUMN IF NOT EXISTS rules_version text,
  ADD COLUMN IF NOT EXISTS decoded_at timestamptz;
ALTER TABLE public.vehicle_nomenclature DROP CONSTRAINT IF EXISTS vehicle_nomenclature_decode_scope_check;
ALTER TABLE public.vehicle_nomenclature ADD CONSTRAINT vehicle_nomenclature_decode_scope_check
  CHECK (decode_scope IS NULL OR decode_scope IN ('in', 'excluded', 'unclassified'));
CREATE INDEX IF NOT EXISTS vehicle_nomenclature_truck_cohort
  ON public.vehicle_nomenclature (make, series, year) WHERE decode_scope = 'in';

COMMENT ON COLUMN public.vehicle_nomenclature.series IS 'The series as the maker named it that year: C10, K20, R10, V1500, C1500, 3100. NULL when the chassis letter or the weight class is unknown or disputed.';
COMMENT ON COLUMN public.vehicle_nomenclature.drive_type IS 'Chassis letter: C (2WD) or K (4WD); R / V are the same on the 1987-91 carry-over body.';
COMMENT ON COLUMN public.vehicle_nomenclature.weight_class IS '1500 = half-ton (10 series, 3100), 2500 = three-quarter-ton, 3500 = one-ton.';
COMMENT ON COLUMN public.vehicle_nomenclature.body_designation IS 'pickup, chassis_cab, chassis_cowl, stake, panel, suburban, utility (two-door Blazer / Jimmy / Tahoe / Yukon), utility_4dr.';
COMMENT ON COLUMN public.vehicle_nomenclature.driven_wheels IS '2WD or 4WD, from the VIN chassis letter, the series letter in the title or a 4x4 word. NULL when they disagree.';
COMMENT ON COLUMN public.vehicle_nomenclature.engine_factory IS 'The engine the VIN engine character states (as built). engine_current is what the listing says is in it now.';
COMMENT ON COLUMN public.vehicle_nomenclature.build_class IS 'modified (an engine swap, lift, drop, air suspension, forced induction or restomod is stated), stock_claimed (numbers-matching / survivor / unrestored is stated and no modification is), else NULL = not stated.';
COMMENT ON COLUMN public.vehicle_nomenclature.facts IS 'gm_truck_decode_v1: one entry per filled fact: {"value", "source": vin | title | description, "confidence", "rule_id", "match", "sources": n}.';
COMMENT ON COLUMN public.vehicle_nomenclature.conflicts IS 'gm_truck_decode_v1: facts left NULL because their sources disagree: {"fact": {"vin": .., "title": .., "description": ..}}.';
COMMENT ON COLUMN public.vehicle_nomenclature.decode_scope IS 'in = a full-size Chevrolet / GMC truck 1947-2006; excluded = an S-10, El Camino, van, medium-duty or out-of-era row (scope_reason says which); unclassified = no truck evidence.';

CREATE TABLE IF NOT EXISTS public.gm_truck_decode_state (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  rules_version text,
  sales_done boolean NOT NULL DEFAULT false,
  sold_date date,
  sold_id uuid,
  errors bigint NOT NULL DEFAULT 0,
  walk_created_at timestamptz,
  walk_id uuid,
  walked bigint NOT NULL DEFAULT 0,
  walk_completed_at timestamptz,
  last_tick_at timestamptz,
  last_result jsonb
);
COMMENT ON TABLE public.gm_truck_decode_state IS 'One row: where gm_truck_nomenclature_tick_v1 stands for the current rules version (sold trucks done, then the created_at cursor over vehicles). Written only by that function.';
ALTER TABLE public.gm_truck_decode_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.gm_truck_decode_state FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.gm_truck_decode_state TO service_role;
INSERT INTO public.gm_truck_decode_state (id) VALUES (true) ON CONFLICT (id) DO NOTHING;

-- ── 2. rules ─────────────────────────────────────────────────────────────────────────────────────────────────────────
CREATE TEMP TABLE _gm_cit (k text PRIMARY KEY, url text, title text) ON COMMIT DROP;
INSERT INTO _gm_cit VALUES
 ('kit1964', 'https://www.gm.com/content/dam/company/no_search/heritage-archive-docs/vehicle-information-kits/chevrolet-trucks/1964-Chevrolet-Truck.pdf', 'GM Heritage Center: 1964 Chevrolet Truck vehicle information kit (serial layout p.20, series and wheelbase p.5)'),
 ('kit1976', 'https://www.gm.com/content/dam/company/no_search/heritage-archive-docs/vehicle-information-kits/chevrolet-trucks/1976-Chevrolet-Truck.pdf', 'GM Heritage Center: 1976 Chevrolet Truck vehicle information kit (C10/F44 Big 10)'),
 ('jym', 'https://junkyardmob.com/trucks/chevy-truck-vin-decoder', 'Junkyard Mob: Chevy truck VIN decoder (1960-66 series and body codes)'),
 ('oits', 'https://outintheshop.com/vin_decode.html', 'Out in the Shop: 1967-72 Chevrolet / GMC truck VIN decode'),
 ('card1973', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1973truck.pdf', 'GM truck VIN card 1973 (factory card scan)'),
 ('card1974', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1974truck.pdf', 'GM truck VIN card 1974 (factory card scan)'),
 ('card1975', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1975truck.pdf', 'GM truck VIN card 1975 (factory card scan)'),
 ('card1976', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1976truck.pdf', 'GM truck VIN card 1976 (factory card scan)'),
 ('card1977', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1977truck.pdf', 'GM truck VIN card 1977 (factory card scan)'),
 ('card1978', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1978truck.pdf', 'GM truck VIN card 1978 (factory card scan)'),
 ('card1979', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1979truck.pdf', 'GM truck VIN card 1979 (factory card scan)'),
 ('card1980', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1980truck.pdf', 'GM truck VIN card 1980 (factory card scan)'),
 ('card1981', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1981truck.pdf', 'GM truck VIN card 1981 (factory card scan)'),
 ('card1982', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1982truck.pdf', 'GM truck VIN card 1982 (factory card scan)'),
 ('card1984', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1984truck.pdf', 'GM truck VIN card 1984 (factory card scan)'),
 ('card1985', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1985truck.pdf', 'GM truck VIN card 1985 (factory card scan)'),
 ('card1986', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1986truck.pdf', 'GM truck VIN card 1986 (factory card scan)'),
 ('card1987', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1987truck.pdf', 'GM truck VIN card 1987 (factory card scan)'),
 ('card1988', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1988truck.pdf', 'GM truck VIN card 1988 (factory card scan)'),
 ('card1991', 'http://www.73-87chevytrucks.com/techinfo/73-91VIN/1991truck.pdf', 'GM truck VIN card 1991 (factory card scan)'),
 ('vinidx', 'http://www.73-87chevytrucks.com/VIN.htm', '73-87chevytrucks.com: VIN card index and model year characters'),
 ('lmc', 'https://media.lmctruck.com/Catalog_Chassis-Eng_IDs/Chassis_ID/CC_VIN-Chassis_ID.pdf', 'LMC Truck: chassis identification (VIN) chart'),
 ('trim7387', 'https://73-87.com/7387info/7387trimlev.htm', '73-87.com: 1973-87 trim levels and their RPOs'),
 ('wb', 'https://en.wikibooks.org/w/index.php?oldid=4674929', 'Wikibooks: GM VIN codes (body type and engine characters)'),
 ('wp_first', 'https://en.wikipedia.org/w/index.php?oldid=1383668616', 'Wikipedia: Chevrolet C/K (first generation)'),
 ('wp_action', 'https://en.wikipedia.org/w/index.php?oldid=1375464458', 'Wikipedia: Chevrolet C/K (second generation)'),
 ('wp_round', 'https://en.wikipedia.org/w/index.php?oldid=1383668523', 'Wikipedia: Chevrolet C/K (third generation)'),
 ('wp_400', 'https://en.wikipedia.org/w/index.php?oldid=1379925367', 'Wikipedia: Chevrolet C/K (fourth generation)'),
 ('wp_800', 'https://en.wikipedia.org/w/index.php?oldid=1390234730', 'Wikipedia: Chevrolet Silverado (first generation)'),
 ('wp_silv', 'https://en.wikipedia.org/w/index.php?oldid=1390814695', 'Wikipedia: Chevrolet Silverado'),
 ('wp_task', 'https://en.wikipedia.org/w/index.php?oldid=1391016931', 'Wikipedia: Chevrolet Task Force'),
 ('wp_napco', 'https://en.wikipedia.org/w/index.php?oldid=1336215377', 'Wikipedia: NAPCO'),
 ('wp_k5', 'https://en.wikipedia.org/w/index.php?oldid=1390364726', 'Wikipedia: Chevrolet K5 Blazer'),
 ('wp_s10', 'https://en.wikipedia.org/w/index.php?oldid=1364914103', 'Wikipedia: Chevrolet S-10 Blazer'),
 ('cameo', 'https://www.conceptcarz.com/w22430/chevrolet-cameo-carrier.aspx', 'Conceptcarz: Chevrolet Cameo Carrier'),
 ('longhorn', 'https://oldchevytrucks.com/blog/2010/02/1968-1972-longhorn/', 'Old Chevy Trucks: 1968-1972 Longhorn'),
 ('highlander', 'https://oldchevytrucks.com/blog/2010/02/forgotten-1972-highlander/', 'Old Chevy Trucks: the 1972 Highlander'),
 ('ci_sq', 'https://news.classicindustries.com/square-body-special-editions', 'Classic Industries: square body special editions'),
 ('beau', 'https://www.theautopian.com/why-the-hell-did-gmc-name-their-70s-luxury-trucks-after-a-corrupt-ex-nyc-mayor/', 'The Autopian: GMC Beau James and Gentleman Jim'),
 ('sno', 'https://www.drivingline.com/articles/8-special-edition-classic-pickups-and-trucks-that-were-too-cool-to-last/', 'Driving Line: special edition classic pickups'),
 ('bat', 'https://bringatrailer.com/chevrolet/ck-truck/', 'Bring a Trailer: C/K truck listings (title wording)'),
 ('measured', 'https://nuke.ag/market', 'Nuke: wording measured on stored sold listings, 2026-12-13 (counts in the migration header)');

CREATE TEMP TABLE _gm_rule (rule_key text, make text, code text, y0 int, y1 int, qualifiers jsonb, value jsonb, cit text) ON COMMIT DROP;

-- 2a. VIN layouts. positions: [from, length]. year 0-4 leads the 1960-64 serial; 1965-66 carries it fifth (not printed
-- on a page we could open: the order is the one 246 of 249 stored 1965-66 VINs agree with their model year under).
INSERT INTO _gm_rule VALUES
 ('truck_vin_format', 'Chevrolet', 'chev_truck_1960_64', 1960, 1964, '{}',
  '{"regex": "^[0-4][CK][123][45689][2-9][A-Z][0-9]{6}$", "positions": {"year": [1, 1], "chassis": [2, 1], "weight": [3, 1], "series2": [3, 2], "body": [5, 1], "plant": [6, 1]}, "year_chars": {"0": 1960, "1": 1961, "2": 1962, "3": 1963, "4": 1964}}', 'kit1964'),
 ('truck_vin_format', 'Chevrolet', 'chev_truck_1965_66', 1965, 1966, '{"position_order": "measured: 246 of 249 stored 1965-66 VINs agree with the stored model year (2026-12-13); the cited page prints the codes, not the order"}',
  '{"regex": "^[CK][123][45689][2-9][56][A-Z][0-9]{6}$", "positions": {"chassis": [1, 1], "weight": [2, 1], "series2": [2, 2], "body": [4, 1], "year": [5, 1], "plant": [6, 1]}, "year_chars": {"5": 1965, "6": 1966}}', 'jym'),
 ('truck_vin_format', 'Chevrolet', 'chev_truck_1967_71', 1967, 1971, '{}',
  '{"regex": "^[CK][ES][123][2-9][78901][A-Z0-9][0-9]{6}$", "positions": {"chassis": [1, 1], "engine": [2, 1], "weight": [3, 1], "body": [4, 1], "year": [5, 1], "plant": [6, 1]}, "year_chars": {"7": 1967, "8": 1968, "9": 1969, "0": 1970, "1": 1971}}', 'oits'),
 ('truck_vin_format', NULL, 'gm_truck_1972_80', 1972, 1980, '{}',
  '{"regex": "^[CT][CK][A-Z][1-4][2-9][2-9A][A-Z0-9][0-9]{6}$", "positions": {"division": [1, 1], "chassis": [2, 1], "engine": [3, 1], "weight": [4, 1], "body": [5, 1], "year": [6, 1], "plant": [7, 1]}, "year_chars": {"2": 1972, "3": 1973, "4": 1974, "5": 1975, "6": 1976, "7": 1977, "8": 1978, "9": 1979, "A": 1980}}', 'card1973'),
 ('truck_vin_format', NULL, 'gm_truck_1981_06', 1981, 2006, '{}',
  '{"regex": "^[123]G[CTBD8N5K][A-HJK][CKRV][123][0-9][A-Z0-9][0-9X][B-HJ-NPR-TV-Y1-6][A-Z0-9][0-9]{6}$", "positions": {"division": [3, 1], "chassis": [5, 1], "weight": [6, 1], "cab": [7, 1], "engine": [8, 1], "year": [10, 1], "plant": [11, 1]}, "year_chars": {"B": 1981, "C": 1982, "D": 1983, "E": 1984, "F": 1985, "G": 1986, "H": 1987, "J": 1988, "K": 1989, "L": 1990, "M": 1991, "N": 1992, "P": 1993, "R": 1994, "S": 1995, "T": 1996, "V": 1997, "W": 1998, "X": 1999, "Y": 2000, "1": 2001, "2": 2002, "3": 2003, "4": 2004, "5": 2005, "6": 2006}}', 'card1981');

-- 2b. VIN characters. formats names the layouts the row holds for.
WITH f(pre, a17, allf) AS (SELECT '["chev_truck_1960_64","chev_truck_1965_66","chev_truck_1967_71","gm_truck_1972_80"]'::jsonb,
                                  '["gm_truck_1981_06"]'::jsonb,
                                  '["chev_truck_1960_64","chev_truck_1965_66","chev_truck_1967_71","gm_truck_1972_80","gm_truck_1981_06"]'::jsonb)
INSERT INTO _gm_rule
SELECT 'truck_vin_char', NULL, x.pos || ':' || x.ch || coalesce(':' || x.tag, ''), x.y0, x.y1,
       jsonb_build_object('position', x.pos, 'char', x.ch, 'formats', CASE x.fm WHEN 'pre' THEN f.pre WHEN '17' THEN f.a17 ELSE f.allf END)
         || coalesce(x.q, '{}'::jsonb), x.val, x.cit
  FROM f, (VALUES
  -- chassis line
  ('chassis','C',NULL,'all',1960,2006,NULL::jsonb,'{"drive_type":"C","driven_wheels":"2WD"}'::jsonb,'card1981'),
  ('chassis','K',NULL,'all',1960,2006,NULL,'{"drive_type":"K","driven_wheels":"4WD"}','card1981'),
  ('chassis','R',NULL,'17',1987,1991,NULL,'{"drive_type":"R","driven_wheels":"2WD"}','card1987'),
  ('chassis','V',NULL,'17',1987,1991,NULL,'{"drive_type":"V","driven_wheels":"4WD"}','card1987'),
  -- weight
  ('weight','1',NULL,'all',1960,2006,NULL,'{"weight_class":"1500"}','card1981'),
  ('weight','2',NULL,'all',1960,2006,NULL,'{"weight_class":"2500"}','card1981'),
  ('weight','3',NULL,'all',1960,2006,NULL,'{"weight_class":"3500"}','card1981'),
  ('weight','4',NULL,'pre',1977,1980,NULL,'{"weight_class":"1500","special_edition":"Big 10 / Heavy Half (F44)","rpo":"F44"}','card1977'),
  -- 1960-66 series: weight digit + wheelbase digit
  ('series2','14',NULL,'pre',1960,1966,NULL,'{"wheelbase":"115"}','kit1964'),
  ('series2','15',NULL,'pre',1960,1966,NULL,'{"wheelbase":"127"}','kit1964'),
  ('series2','25',NULL,'pre',1960,1966,NULL,'{"wheelbase":"127"}','kit1964'),
  ('series2','36',NULL,'pre',1960,1966,NULL,'{"wheelbase":"133"}','kit1964'),
  ('series2','14','bed','pre',1960,1966,NULL,'{"bed_length":"short"}','wp_first'),
  ('series2','15','bed','pre',1960,1966,NULL,'{"bed_length":"long"}','wp_first'),
  ('series2','25','bed','pre',1960,1966,NULL,'{"bed_length":"long"}','wp_first'),
  -- body type, 1960-80
  ('body','2',NULL,'pre',1960,1980,NULL,'{"body_designation":"chassis_cowl"}','card1973'),
  ('body','3',NULL,'pre',1960,1980,NULL,'{"body_designation":"chassis_cab"}','card1973'),
  ('body','4',NULL,'pre',1960,1980,NULL,'{"body_designation":"pickup"}','card1973'),
  ('body','5',NULL,'pre',1960,1980,NULL,'{"body_designation":"panel"}','card1973'),
  ('body','6',NULL,'pre',1960,1980,NULL,'{"body_designation":"suburban"}','card1973'),
  ('body','8',NULL,'pre',1969,1980,NULL,'{"body_designation":"utility"}','card1973'),
  ('body','9',NULL,'pre',1960,1966,NULL,'{"body_designation":"stake"}','kit1964'),
  -- body type, 1981-2006 (position 7)
  ('cab','3','truck','17',1981,2006,'{"division":["C","T","B","D"]}','{"body_designation":"pickup","cab_style":"four_door"}','card1981'),
  ('cab','3','mpv','17',1995,2006,'{"division":["N","K"]}','{"body_designation":"utility_4dr"}','wb'),
  ('cab','4',NULL,'17',1981,2006,NULL,'{"body_designation":"pickup","cab_style":"regular"}','card1981'),
  ('cab','6',NULL,'17',1981,2006,NULL,'{"body_designation":"suburban"}','card1981'),
  ('cab','8',NULL,'17',1981,2006,NULL,'{"body_designation":"utility"}','card1981'),
  ('cab','9','stake','17',1981,1987,NULL,'{"body_designation":"stake"}','card1981'),
  ('cab','9','ext','17',1988,2006,NULL,'{"body_designation":"pickup","cab_style":"extended"}','card1988'),
  ('cab','0',NULL,'17',1988,2006,NULL,'{"body_designation":"chassis_cab"}','card1988'),
  -- division
  ('division','C','pre','pre',1972,1980,NULL,'{"vin_make":"Chevrolet"}','card1973'),
  ('division','T','pre','pre',1972,1980,NULL,'{"vin_make":"GMC"}','card1973'),
  ('division','C',NULL,'17',1981,2006,NULL,'{"vin_make":"Chevrolet"}','card1981'),
  ('division','B',NULL,'17',1982,2006,NULL,'{"vin_make":"Chevrolet"}','card1982'),
  ('division','8',NULL,'17',1981,1986,NULL,'{"vin_make":"Chevrolet"}','card1981'),
  ('division','N',NULL,'17',1987,2006,NULL,'{"vin_make":"Chevrolet"}','card1987'),
  ('division','T',NULL,'17',1981,2006,NULL,'{"vin_make":"GMC"}','card1981'),
  ('division','D',NULL,'17',1982,2006,NULL,'{"vin_make":"GMC"}','card1982'),
  ('division','5',NULL,'17',1981,1986,NULL,'{"vin_make":"GMC"}','card1981'),
  ('division','K',NULL,'17',1987,2006,NULL,'{"vin_make":"GMC"}','card1987'),
  -- plants
  ('plant','A','6066','pre',1960,1972,NULL,'{"plant":"Atlanta"}','kit1964'),
  ('plant','B',NULL,'pre',1960,1980,NULL,'{"plant":"Baltimore"}','kit1964'),
  ('plant','F',NULL,'all',1960,1991,NULL,'{"plant":"Flint"}','kit1964'),
  ('plant','J',NULL,'all',1960,1991,NULL,'{"plant":"Janesville"}','kit1964'),
  ('plant','S',NULL,'all',1960,1991,NULL,'{"plant":"St. Louis"}','kit1964'),
  ('plant','N',NULL,'pre',1960,1972,NULL,'{"plant":"Norwood"}','kit1964'),
  ('plant','P',NULL,'pre',1960,1972,NULL,'{"plant":"Pontiac (GM Truck)"}','kit1964'),
  ('plant','T',NULL,'pre',1960,1972,NULL,'{"plant":"Tarrytown"}','kit1964'),
  ('plant','H',NULL,'pre',1960,1966,NULL,'{"plant":"Fremont"}','kit1964'),
  ('plant','Z',NULL,'all',1967,1991,NULL,'{"plant":"Fremont"}','oits'),
  ('plant','1',NULL,'all',1967,1991,NULL,'{"plant":"Oshawa"}','oits'),
  ('plant','A','7380','pre',1973,1980,NULL,'{"plant":"Lakewood"}','card1973'),
  ('plant','U',NULL,'pre',1973,1980,NULL,'{"plant":"Lordstown"}','card1973'),
  ('plant','V',NULL,'pre',1973,1980,NULL,'{"plant":"Pontiac (GMC)"}','card1973'),
  ('plant','K',NULL,'pre',1974,1980,NULL,'{"plant":"Leeds"}','card1974'),
  ('plant','3',NULL,'pre',1974,1980,NULL,'{"plant":"Detroit"}','card1974'),
  ('plant','4',NULL,'pre',1976,1980,NULL,'{"plant":"Scarborough"}','card1976')
  ) AS x(pos, ch, tag, fm, y0, y1, q, val, cit);

-- engine characters: (format group, char, from, to, label, cubic inches, family, diesel, citation)
INSERT INTO _gm_rule
SELECT 'truck_vin_char', NULL, 'engine:' || e.ch || ':' || e.y0, e.y0, e.y1,
       jsonb_build_object('position', 'engine', 'char', e.ch, 'formats',
         CASE e.fm WHEN '67' THEN '["chev_truck_1967_71","gm_truck_1972_80"]'::jsonb WHEN '73' THEN '["gm_truck_1972_80"]'::jsonb
                   ELSE '["gm_truck_1981_06"]'::jsonb END),
       jsonb_strip_nulls(jsonb_build_object('engine_factory', e.label, 'engine_factory_ci', e.ci, 'engine_factory_family', e.fam,
                                            'factory_diesel', CASE WHEN e.diesel THEN true END)), e.cit
  FROM (VALUES
  ('67','E',1967,1972,'V8',NULL::int,'v8',false,'oits'), ('67','S',1967,1972,'inline six',NULL,'inline_six',false,'oits'),
  ('73','Q',1973,1975,'250 six',250,'inline_six',false,'card1973'), ('73','T',1973,1980,'292 six',292,'inline_six',false,'card1973'),
  ('73','X',1973,1973,'307 V8',307,'small_block',false,'card1973'), ('73','Y',1973,1975,'350 V8 4-barrel',350,'small_block',false,'card1973'),
  ('73','Z',1973,1975,'454 V8',454,'big_block',false,'card1973'), ('73','V',1974,1976,'350 V8 2-barrel',350,'small_block',false,'card1974'),
  ('73','L',1974,1975,'454 V8',454,'big_block',false,'card1974'), ('73','M',1975,1975,'400 V8',400,'small_block',false,'card1975'),
  ('73','D',1976,1980,'250 six',250,'inline_six',false,'card1976'), ('73','Q',1976,1976,'305 V8 2-barrel',305,'small_block',false,'card1976'),
  ('73','L',1976,1980,'350 V8 4-barrel',350,'small_block',false,'card1976'), ('73','U',1976,1976,'400 V8',400,'small_block',false,'card1976'),
  ('73','S',1976,1980,'454 V8',454,'big_block',false,'card1976'), ('73','Y',1976,1977,'454 V8',454,'big_block',false,'card1976'),
  ('73','U',1977,1979,'305 V8',305,'small_block',false,'card1977'), ('73','R',1977,1980,'400 V8',400,'small_block',false,'card1977'),
  ('73','Z',1978,1980,'350 diesel V8',350,'diesel',true,'card1978'), ('73','M',1979,1980,'350 V8',350,'small_block',false,'card1979'),
  ('73','G',1980,1980,'305 V8',305,'small_block',false,'card1980'), ('73','P',1980,1980,'350 V8 2-barrel',350,'small_block',false,'card1980'),
  ('73','X',1980,1980,'400 V8',400,'small_block',false,'card1980'), ('73','W',1980,1980,'454 V8',454,'big_block',false,'card1980'),
  ('81','D',1981,1985,'250 six (4.1L)',250,'inline_six',false,'card1981'), ('81','T',1981,1986,'292 six (4.8L)',292,'inline_six',false,'card1981'),
  ('81','T',1988,1990,'292 six (4.8L)',292,'inline_six',false,'card1988'),
  ('81','G',1981,1981,'305 V8 2-barrel (5.0L)',305,'small_block',false,'card1981'), ('81','F',1981,1986,'305 V8 (5.0L)',305,'small_block',false,'card1981'),
  ('81','H',1981,1995,'305 V8 (5.0L)',305,'small_block',false,'card1981'), ('81','L',1981,1986,'350 V8 (5.7L)',350,'small_block',false,'card1981'),
  ('81','M',1981,1988,'350 V8 4-barrel (5.7L)',350,'small_block',false,'card1981'), ('81','P',1981,1983,'350 V8 2-barrel (5.7L)',350,'small_block',false,'card1981'),
  ('81','W',1981,1989,'454 V8 (7.4L)',454,'big_block',false,'card1981'), ('81','Z',1981,1981,'350 diesel V8 (5.7L)',350,'diesel',true,'card1981'),
  ('81','C',1982,1993,'6.2L diesel V8',379,'diesel',true,'card1982'), ('81','J',1982,1993,'6.2L diesel V8',379,'diesel',true,'card1982'),
  ('81','E',1984,1984,'350 V8 (5.7L)',350,'small_block',false,'card1984'), ('81','K',1983,1995,'350 V8 (5.7L)',350,'small_block',false,'card1987'),
  ('81','N',1985,1986,'4.3L V6',262,'v6',false,'card1985'), ('81','Z',1986,1995,'4.3L V6',262,'v6',false,'card1986'),
  ('81','N',1987,1995,'454 V8 (7.4L)',454,'big_block',false,'card1987'),
  ('81','W',1996,2002,'4.3L Vortec V6',262,'v6',false,'wb'), ('81','X',2003,2006,'4.3L Vortec V6',262,'v6',false,'wb'),
  ('81','M',1996,1999,'5.0L Vortec V8',305,'small_block',false,'wb'), ('81','R',1996,2000,'5.7L Vortec V8',350,'small_block',false,'wb'),
  ('81','J',1996,2000,'7.4L Vortec V8',454,'big_block',false,'wb'), ('81','F',1992,2002,'6.5L turbodiesel V8',395,'diesel',true,'wb'),
  ('81','P',1994,1995,'6.5L diesel V8',395,'diesel',true,'wb'), ('81','S',1994,1999,'6.5L turbodiesel V8',395,'diesel',true,'wb'),
  ('81','V',1999,2006,'4.8L V8',293,'ls',false,'wb'), ('81','T',1999,2006,'5.3L V8',325,'ls',false,'wb'),
  ('81','Z',2002,2006,'5.3L V8 flex-fuel',325,'ls',false,'wb'), ('81','B',2005,2006,'5.3L V8',325,'ls',false,'wb'),
  ('81','U',1999,2006,'6.0L V8',364,'ls',false,'wb'), ('81','N',1999,2006,'6.0L V8 high-output',364,'ls',false,'wb'),
  ('81','G',2001,2006,'8.1L V8',496,'big_block',false,'wb'), ('81','1',2001,2004,'6.6L Duramax diesel V8',403,'diesel',true,'wb'),
  ('81','2',2004,2006,'6.6L Duramax diesel V8',403,'diesel',true,'wb'), ('81','D',2006,2006,'6.6L Duramax diesel V8',403,'diesel',true,'wb')
  ) AS e(fm, ch, y0, y1, label, ci, fam, diesel, cit);

-- 2c. how a series is named: chassis letter + suffix
INSERT INTO _gm_rule
SELECT 'truck_series_suffix', s.make, s.wc, s.y0, s.y1, '{}', jsonb_build_object('suffix', s.suffix), s.cit
  FROM (VALUES ('Chevrolet','1500',1960,1987,'10','wp_round'), ('Chevrolet','2500',1960,1987,'20','wp_round'), ('Chevrolet','3500',1960,1987,'30','wp_round'),
               ('Chevrolet','1500',1988,2006,'1500','wp_400'), ('Chevrolet','2500',1988,2006,'2500','wp_400'), ('Chevrolet','3500',1988,2006,'3500','wp_400'),
               ('GMC','1500',1967,2006,'1500','oits'), ('GMC','2500',1967,2006,'2500','oits'), ('GMC','3500',1967,2006,'3500','oits')
       ) AS s(make, wc, y0, y1, suffix, cit);
-- how a body is named as a model, and what top a utility carries
INSERT INTO _gm_rule VALUES
 ('truck_body_model', 'Chevrolet', 'utility', 1969, 1994, '{}', '{"model":"Blazer"}', 'wp_k5'),
 ('truck_body_model', 'Chevrolet', 'utility', 1995, 2006, '{}', '{"model":"Tahoe"}', 'wp_k5'),
 ('truck_body_model', 'Chevrolet', 'utility_4dr', 1995, 2006, '{}', '{"model":"Tahoe"}', 'wp_k5'),
 ('truck_body_model', 'GMC', 'utility', 1970, 1991, '{}', '{"model":"Jimmy"}', 'wp_s10'),
 ('truck_body_model', 'GMC', 'utility', 1992, 2006, '{}', '{"model":"Yukon"}', 'wp_s10'),
 ('truck_body_model', 'GMC', 'utility_4dr', 1995, 2006, '{}', '{"model":"Yukon"}', 'wp_s10'),
 ('truck_body_model', NULL, 'suburban', 1947, 2006, '{}', '{"model":"Suburban"}', 'card1973'),
 ('truck_body_model', NULL, 'panel', 1947, 1970, '{}', '{"model":"Panel"}', 'card1973'),
 ('truck_body_model', NULL, 'pickup', 1947, 2006, '{}', '{"model":"Pickup"}', 'card1973'),
 ('truck_year_fact', NULL, 'top:full_convertible', 1969, 1972, '{"body":"utility"}', '{"top_style":"full_convertible"}', 'wp_k5'),
 ('truck_year_fact', NULL, 'top:full_removable', 1973, 1975, '{"body":"utility"}', '{"top_style":"full_removable_top"}', 'wp_k5'),
 ('truck_year_fact', NULL, 'top:half_cab', 1976, 1991, '{"body":"utility"}', '{"top_style":"half_cab"}', 'wp_k5'),
 ('truck_candidate', NULL, 'model_text', 1947, 2006, '{}',
  '{"pattern": "(^|[^a-z0-9])[ckrv][- /]?(5|10|14|15|20|25|30|35|36|1500|2500|3500)($|[^0-9])|3100|3200|3600|3800|apache|pick-?up|truck|blazer|jimmy|suburban|carryall|panel|silverado|sierra|cheyenne|scottsdale|tahoe|yukon|step ?side|fleet ?side|cameo|454 ?ss|napco|dually|crew cab|(short|long) ?bed|(1/2|3/4|half|one)[- ]ton|gmt-?[48]00|(^| )(100|150|250|1000|1500|2500|3500)(hd)?( |$)"}', 'measured'),
 ('truck_candidate', NULL, 'vin', 1960, 2006, '{}',
  '{"pattern": "^([0-4]?[CK][123ES][1-9]|[CT][CK][A-Z][1-4]|[123]G[CTBD8N5K][A-HJK][CKRV][123])"}', 'measured');

-- 2d. text tokens. scope title = listing titles + the model text; text = titles and the description. Patterns run on
-- lower-cased text with × read as x. A fact a rule states is one key of value; mods / special_edition / rpo / exclude
-- collect, every other fact is single-valued.
-- series letter + number in the title
INSERT INTO _gm_rule
SELECT 'truck_text_token', m.make, 'series_' || lower(l.letter) || n.num, greatest(m.y0, l.y0), least(m.y1, l.y1),
       jsonb_build_object('scope', 'title', 'priority', 50,
                          'pattern', '(^|[^a-z0-9])' || lower(l.letter) || '[- /]?' || n.num || '($|[^0-9])'),
       jsonb_build_object('drive_type', l.letter, 'driven_wheels', l.dw, 'weight_class', n.wc), m.cit
  FROM (VALUES ('Chevrolet', 1960, 2006, 'wp_round'), ('GMC', 1967, 2006, 'oits')) AS m(make, y0, y1, cit),
       (VALUES ('C', '2WD', 1960, 2006), ('K', '4WD', 1960, 2006), ('R', '2WD', 1987, 1991), ('V', '4WD', 1987, 1991)) AS l(letter, dw, y0, y1),
       (VALUES ('10', '1500'), ('14', '1500'), ('15', '1500'), ('1500', '1500'), ('20', '2500'), ('25', '2500'), ('2500', '2500'),
               ('30', '3500'), ('35', '3500'), ('36', '3500'), ('3500', '3500')) AS n(num, wc);

INSERT INTO _gm_rule
SELECT 'truck_text_token', t.make, t.code, t.y0, t.y1,
       jsonb_build_object('scope', t.scope, 'priority', t.pri, 'pattern', t.pat), t.val, t.cit
  FROM (VALUES
  -- pre-1960 series numbers (Chevrolet)
  ('Chevrolet','series_3100',1947,1959,'title',50,'\m3100\M','{"weight_class":"1500","series_token":"3100"}'::jsonb,'wp_task'),
  ('Chevrolet','series_3200',1955,1959,'title',50,'\m3200\M','{"weight_class":"1500","series_token":"3200"}','wp_task'),
  ('Chevrolet','series_3600',1947,1959,'title',50,'\m3600\M','{"weight_class":"2500","series_token":"3600"}','wp_task'),
  ('Chevrolet','series_3800',1947,1959,'title',50,'\m3800\M','{"weight_class":"3500","series_token":"3800"}','wp_task'),
  ('Chevrolet','line_apache',1958,1961,'title',40,'\mapache\M','{"line_name":"Apache","body_hint":"truck"}','wp_task'),
  ('Chevrolet','k5',1969,1991,'title',60,'\mk-?5\M','{"drive_type":"K","driven_wheels":"4WD","weight_class":"1500","body_designation":"utility","designation":"K5"}','wp_k5'),
  ('GMC','k5',1970,1991,'title',60,'\mk-?5\M','{"drive_type":"K","driven_wheels":"4WD","weight_class":"1500","body_designation":"utility","designation":"K5"}','wp_k5'),
  ('GMC','weight_1500',1967,2006,'title',30,'\m1500(hd)?\M','{"weight_class":"1500"}','oits'),
  ('GMC','weight_2500',1967,2006,'title',30,'\m2500(hd)?\M','{"weight_class":"2500"}','oits'),
  ('GMC','weight_3500',1967,2006,'title',30,'\m3500(hd)?\M','{"weight_class":"3500"}','oits'),
  ('Chevrolet','weight_1500',1988,2006,'title',30,'\m1500(hd)?\M','{"weight_class":"1500"}','wp_400'),
  ('Chevrolet','weight_2500',1988,2006,'title',30,'\m2500(hd)?\M','{"weight_class":"2500"}','wp_400'),
  ('Chevrolet','weight_3500',1988,2006,'title',30,'\m3500(hd)?\M','{"weight_class":"3500"}','wp_400'),
  (NULL,'ton_half',1947,2006,'title',20,'(1/2|half)[- ]ton','{"weight_class":"1500"}','wp_first'),
  (NULL,'ton_three_quarter',1947,2006,'title',20,'3/4[- ]ton','{"weight_class":"2500"}','wp_first'),
  (NULL,'ton_one',1947,2006,'title',20,'(^|[^0-9/])(1|one)[- ]ton','{"weight_class":"3500"}','wp_first'),
  -- driven wheels
  (NULL,'drive_4x4',1947,2006,'title',40,'4 ?x ?4|\m4wd\M|(four|4)[- ]wheel[- ]drive','{"driven_wheels":"4WD"}','bat'),
  (NULL,'drive_2wd',1947,2006,'title',40,'\m2wd\M|4 ?x ?2\M|(two|2)[- ]wheel[- ]drive|rear[- ]wheel[- ]drive','{"driven_wheels":"2WD"}','bat'),
  (NULL,'napco',1955,1959,'text',45,'\mnapco\M','{"driven_wheels":"4WD","special_edition":"NAPCO 4x4"}','wp_napco'),
  -- body
  (NULL,'body_suburban',1947,2006,'title',60,'\msuburban\M|\mcarryall\M','{"body_designation":"suburban"}','card1973'),
  (NULL,'body_yukon_xl',2000,2006,'title',65,'\myukon xl\M|\mdenali xl\M','{"body_designation":"suburban","model":"Yukon XL"}','wb'),
  ('Chevrolet','body_blazer',1969,1982,'title',55,'\mblazer\M','{"body_designation":"utility"}','wp_k5'),
  ('Chevrolet','body_blazer_fullsize',1983,1994,'title',55,'\m(k-?5|v-?10|v-?1500|k-?1500|full[- ]size)\M.*\mblazer\M|\mblazer\M.*\m(k-?5|v-?10|v-?1500|k-?1500|full[- ]size)\M','{"body_designation":"utility"}','wp_s10'),
  ('GMC','body_jimmy',1970,1982,'title',55,'\mjimmy\M','{"body_designation":"utility"}','wp_s10'),
  ('GMC','body_jimmy_fullsize',1983,1991,'title',55,'\m(k-?5|v-?15|v-?1500|k-?15|k-?1500|full[- ]size)\M.*\mjimmy\M|\mjimmy\M.*\m(k-?5|v-?15|v-?1500|k-?15|k-?1500|full[- ]size)\M','{"body_designation":"utility"}','wp_s10'),
  ('Chevrolet','body_tahoe',1995,2006,'title',55,'\mtahoe\M','{"body_hint":"truck","model":"Tahoe"}','wp_k5'),
  ('GMC','body_yukon',1992,2006,'title',55,'\myukon\M','{"body_hint":"truck","model":"Yukon"}','wp_s10'),
  (NULL,'body_panel',1947,1970,'title',50,'\mpanel( truck| delivery)?\M','{"body_designation":"panel"}','card1973'),
  (NULL,'body_pickup',1947,2006,'title',30,'\mpick-?up\M','{"body_designation":"pickup"}','card1973'),
  ('Chevrolet','body_silverado_model',1999,2006,'title',20,'\msilverado\M','{"body_designation":"pickup"}','wp_silv'),
  ('GMC','body_sierra_model',1988,2006,'title',20,'\msierra\M','{"body_designation":"pickup"}','wp_400'),
  (NULL,'body_chassis_cab',1947,2006,'title',45,'chassis[- ]cab|cab (and|&) chassis|\mflat ?bed\M|stake ?bed|\mwrecker\M|tow truck|dump (truck|bed)','{"body_designation":"chassis_cab"}','card1973'),
  -- trim ladders
  ('Chevrolet','trim_cst',1967,1972,'text',50,'\mcst\M|custom sport truck','{"trim":"CST","body_hint":"truck"}','wp_action'),
  ('Chevrolet','trim_custom_deluxe',1971,1987,'text',50,'custom deluxe','{"trim":"Custom Deluxe","body_hint":"truck"}','trim7387'),
  ('Chevrolet','trim_cheyenne_super',1971,1974,'text',60,'cheyenne super','{"trim":"Cheyenne Super","body_hint":"truck"}','trim7387'),
  ('Chevrolet','trim_cheyenne',1971,1981,'text',40,'\mcheyenne\M','{"trim":"Cheyenne","body_hint":"truck"}','trim7387'),
  ('Chevrolet','trim_scottsdale',1975,1987,'text',50,'\mscottsdale\M','{"trim":"Scottsdale","body_hint":"truck"}','trim7387'),
  ('Chevrolet','trim_silverado',1975,1987,'text',50,'\msilverado\M','{"trim":"Silverado","body_hint":"truck"}','trim7387'),
  ('Chevrolet','trim_cheyenne_400',1988,1998,'text',40,'\mcheyenne\M','{"trim":"Cheyenne","body_hint":"truck"}','wp_400'),
  ('Chevrolet','trim_scottsdale_400',1988,1991,'text',50,'\mscottsdale\M','{"trim":"Scottsdale","body_hint":"truck"}','wp_400'),
  ('Chevrolet','trim_silverado_400',1988,1998,'text',50,'\msilverado\M','{"trim":"Silverado","body_hint":"truck"}','wp_400'),
  ('Chevrolet','trim_ls',1999,2006,'title',40,'\mls\M(?![- ]?(swap|v8|engine|powered|[0-9]))','{"trim":"LS"}','wp_800'),
  ('Chevrolet','trim_lt',1999,2006,'title',40,'\mlt\M(?![- ]?[0-9])','{"trim":"LT"}','wp_800'),
  ('Chevrolet','trim_wt',2003,2006,'title',40,'\mw/?t\M|work truck','{"trim":"Work Truck"}','wp_800'),
  ('GMC','trim_super_custom',1972,1974,'text',55,'super custom','{"trim":"Super Custom","body_hint":"truck"}','trim7387'),
  ('GMC','trim_sierra_grande',1972,1981,'text',60,'sierra grande','{"trim":"Sierra Grande","body_hint":"truck"}','trim7387'),
  ('GMC','trim_high_sierra',1975,1987,'text',60,'high sierra','{"trim":"High Sierra","body_hint":"truck"}','trim7387'),
  ('GMC','trim_sierra_classic',1975,1991,'text',60,'sierra classic','{"trim":"Sierra Classic","body_hint":"truck"}','trim7387'),
  ('GMC','trim_sierra',1972,1987,'title',20,'\msierra\M','{"trim":"Sierra"}','trim7387'),
  ('GMC','trim_sle',1988,2006,'title',40,'\msle\M','{"trim":"SLE"}','wp_400'),
  ('GMC','trim_slx',1988,1998,'title',40,'\mslx\M','{"trim":"SLX"}','wp_400'),
  ('GMC','trim_slt',1999,2006,'title',40,'\mslt\M','{"trim":"SLT"}','wp_800'),
  -- bed and cab
  (NULL,'bed_short',1947,2006,'text',50,'short[- ]?(bed|box)|\mswb\M|short[- ]wheelbase','{"bed_length":"short"}','wp_first'),
  (NULL,'bed_long',1947,2006,'text',50,'long[- ]?(bed|box)|\mlwb\M|long[- ]wheelbase','{"bed_length":"long"}','wp_first'),
  (NULL,'bed_fleetside',1958,2006,'text',50,'fleet[- ]?side','{"bed_style":"Fleetside"}','wp_task'),
  (NULL,'bed_stepside',1947,2006,'text',50,'step[- ]?side','{"bed_style":"Stepside"}','wp_action'),
  ('GMC','bed_wideside',1958,2006,'text',55,'wide[- ]?side','{"bed_style":"Wideside"}','wp_action'),
  ('GMC','bed_fenderside',1947,2006,'text',55,'fender[- ]?side(?!s)','{"bed_style":"Fenderside"}','oits'),
  (NULL,'bed_sportside',1988,2006,'text',55,'sport[- ]?side','{"bed_style":"Sportside"}','wp_400'),
  (NULL,'cab_crew',1960,2006,'text',50,'crew[- ]?cab|\m3\+3\M','{"cab_style":"crew"}','card1981'),
  (NULL,'cab_bonus',1973,1991,'text',55,'bonus[- ]?cab','{"cab_style":"bonus"}','wp_round'),
  (NULL,'cab_extended',1988,2006,'text',50,'extended[- ]?cab|ext\.? cab|club[- ]?cab','{"cab_style":"extended"}','card1988'),
  (NULL,'cab_regular',1947,2006,'text',50,'regular[- ]?cab|single[- ]?cab|standard[- ]?cab','{"cab_style":"regular"}','card1981'),
  (NULL,'dually',1947,2006,'text',50,'\mdually\M|dual[- ]rear[- ]wheels?|\mdrw\M','{"is_dually":true}','bat'),
  -- engine and transmission as the listing states them
  (NULL,'engine_diesel',1947,2006,'text',30,'\mduramax\M|turbo-?diesel|detroit diesel|\mcummins\M|\mdiesel (v8|engine)\M|6\.[25][- ]?(l|liter|litre) diesel','{"diesel_stated":true}','bat'),
  (NULL,'engine_big_block',1947,2006,'text',30,'big[- ]block','{"engine_family":"big_block"}','bat'),
  (NULL,'engine_small_block',1947,2006,'text',30,'small[- ]block','{"engine_family":"small_block"}','bat'),
  (NULL,'trans_sm465',1947,2006,'text',60,'\msm-?465\M','{"transmission_stated":"SM465 4-speed manual"}','bat'),
  (NULL,'trans_sm420',1947,2006,'text',60,'\msm-?420\M','{"transmission_stated":"SM420 4-speed manual"}','bat'),
  (NULL,'trans_nv4500',1947,2006,'text',60,'\mnv-?4500\M','{"transmission_stated":"NV4500 5-speed manual"}','bat'),
  (NULL,'trans_nv3500',1947,2006,'text',60,'\mnv-?3500\M','{"transmission_stated":"NV3500 5-speed manual"}','bat'),
  (NULL,'trans_muncie',1947,2006,'text',60,'\mmuncie\M','{"transmission_stated":"Muncie 4-speed manual"}','bat'),
  (NULL,'trans_th350',1947,2006,'text',60,'\mth-?350\M|turbo[- ]?(hydra-?matic )?350\M','{"transmission_stated":"TH350 3-speed automatic"}','bat'),
  (NULL,'trans_th400',1947,2006,'text',60,'\mth-?400\M|turbo[- ]?(hydra-?matic )?400\M','{"transmission_stated":"TH400 3-speed automatic"}','bat'),
  (NULL,'trans_700r4',1947,2006,'text',60,'\m700-?r4\M','{"transmission_stated":"700R4 4-speed automatic"}','bat'),
  (NULL,'trans_4l60',1947,2006,'text',60,'\m4l6[05]-?e?\M','{"transmission_stated":"4L60E 4-speed automatic"}','bat'),
  (NULL,'trans_4l80',1947,2006,'text',60,'\m4l80-?e?\M','{"transmission_stated":"4L80E 4-speed automatic"}','bat'),
  (NULL,'trans_powerglide',1947,2006,'text',60,'\mpowerglide\M','{"transmission_stated":"Powerglide 2-speed automatic"}','bat'),
  (NULL,'trans_allison',1999,2006,'text',60,'\mallison\M(?! (gmc|chevrolet|buick|pontiac|cadillac|motors))','{"transmission_stated":"Allison automatic"}','bat'),
  (NULL,'trans_tremec',1947,2006,'text',60,'\mtremec\M|\mt-?56\M|\mtko\M','{"transmission_stated":"Tremec manual"}','bat'),
  -- air conditioning
  (NULL,'ac_factory',1947,2006,'text',60,'factory[- ](air|a/c)\M|factory-installed air|original air conditioning','{"factory_ac":true,"has_ac":true}','bat'),
  (NULL,'ac_aftermarket',1947,2006,'text',55,'vintage air|aftermarket (air|a/c)|classic auto air','{"has_ac":true,"mods":"aftermarket_ac"}','bat'),
  (NULL,'ac_any',1947,2006,'text',40,'air[- ]conditioning|\ma/c\M','{"has_ac":true}','bat'),
  -- special editions and packages
  ('Chevrolet','se_454ss',1990,1993,'title',50,'\m454 ?ss\M|\mss ?454\M','{"special_edition":"454 SS","body_designation":"pickup"}','wp_400'),
  ('Chevrolet','se_big10',1975,1980,'text',50,'\mbig[- ]?10\M','{"special_edition":"Big 10 / Heavy Half (F44)"}','kit1976'),
  ('Chevrolet','se_longhorn',1968,1972,'text',50,'\mlonghorn\M','{"special_edition":"Longhorn"}','longhorn'),
  ('Chevrolet','se_highlander',1972,1972,'text',50,'\mhighlander\M','{"special_edition":"Highlander"}','highlander'),
  ('Chevrolet','se_cameo',1955,1958,'text',50,'\mcameo\M','{"special_edition":"Cameo Carrier","bed_style":"Fleetside","body_designation":"pickup"}','cameo'),
  ('Chevrolet','se_chalet',1976,1977,'text',50,'\mchalet\M','{"special_edition":"Blazer Chalet"}','wp_k5'),
  ('GMC','se_casa_grande',1976,1977,'text',50,'casa grande','{"special_edition":"Jimmy Casa Grande"}','wp_k5'),
  ('GMC','se_beau_james',1975,1975,'text',50,'beau james','{"special_edition":"Beau James"}','beau'),
  ('GMC','se_gentleman_jim',1975,1975,'text',50,'gentleman jim','{"special_edition":"Gentleman Jim"}','beau'),
  ('GMC','se_sarge',1977,1977,'text',50,'\msarge\M','{"special_edition":"Sarge"}','ci_sq'),
  ('GMC','se_desert_fox',1978,1978,'text',50,'desert fox','{"special_edition":"Desert Fox"}','ci_sq'),
  ('GMC','se_amarillo',1979,1979,'text',50,'\mamarillo( gt)?\M','{"special_edition":"Amarillo GT"}','ci_sq'),
  ('Chevrolet','se_sno_chaser',1984,1984,'text',50,'sno[- ]?chaser','{"special_edition":"Sno Chaser"}','sno'),
  -- option codes printed in the listing text (the trim ladder's RPOs and the off-road package)
  (NULL,'rpo_z62',1973,1987,'text',50,'\mz62\M','{"rpo":"Z62"}','trim7387'),
  (NULL,'rpo_z84',1973,1981,'text',50,'\mz84\M','{"rpo":"Z84"}','trim7387'),
  (NULL,'rpo_ye9',1973,1987,'text',50,'\mye9\M','{"rpo":"YE9"}','trim7387'),
  (NULL,'rpo_f44',1975,1980,'text',50,'\mf44\M','{"rpo":"F44"}','kit1976'),
  (NULL,'rpo_z71',1988,2006,'text',50,'\mz71\M','{"rpo":"Z71"}','wp_400'),
  (NULL,'spid_label',1947,2006,'text',50,'service parts identification|\mspid\M|\mrpo (label|sticker|codes?)\M','{"spid_mentioned":true}','bat'),
  -- stock or modified
  (NULL,'mod_ls_swap',1947,2006,'text',50,'\mls[- ]?swap(ped)?\M|\mls[1-9x]?[- ]?(swapped|powered)\M','{"mods":"ls_swap"}','bat'),
  (NULL,'mod_ls_engine',1947,1998,'text',50,'\m(ls[1-37]|lq[49]|lm7|l33|l92)\M|\m(4\.8|5\.3|6\.0)l?[- ](liter )?(ls|vortec)','{"mods":"ls_swap"}','bat'),
  (NULL,'mod_powered_title',1947,2006,'title',50,'\m[0-9a-z.]+[- ]powered\M','{"mods":"engine_not_original"}','bat'),
  (NULL,'mod_engine_not_original',1947,2006,'text',40,'engine swap|\mswapped\M|replacement ([0-9]{3}ci|[0-9.]+-liter|engine|v8)|crate (engine|motor)','{"mods":"engine_not_original"}','bat'),
  (NULL,'mod_lifted',1947,2006,'text',50,'\mlifted\M|lift kit|suspension[- ]lift|[0-9]["”″]? (suspension )?lift\M','{"mods":"lifted"}','bat'),
  (NULL,'mod_lowered',1947,2006,'text',50,'\mlowered\M|lowering (kit|springs|blocks)|drop(ped)? spindles|\mc-?notch','{"mods":"lowered"}','bat'),
  (NULL,'mod_bagged',1947,2006,'text',50,'\mbagged\M|air[- ]?ride|air suspension|\maccuair\M','{"mods":"air_suspension"}','bat'),
  (NULL,'mod_restomod',1947,2006,'text',50,'resto-?mod|pro[- ]touring','{"mods":"restomod"}','bat'),
  (NULL,'mod_forced',1947,2006,'text',50,'\msupercharged\M|twin[- ]turbo','{"mods":"forced_induction"}','bat'),
  (NULL,'mod_modified_title',1947,2006,'title',50,'^ *modified\M','{"mods":"modified_stated"}','bat'),
  (NULL,'state_patina',1947,2006,'text',50,'\mpatina\M','{"mods":"patina"}','bat'),
  (NULL,'state_frame_off',1947,2006,'text',50,'frame[- ]off|body[- ]off|\mrotisserie\M','{"mods":"frame_off_restoration"}','bat'),
  (NULL,'state_numbers',1947,2006,'text',50,'(?<!non[- ])(?<!not )(numbers[- ]matching|matching[- ]numbers)','{"mods":"numbers_matching_claim"}','bat'),
  (NULL,'state_survivor',1947,2006,'text',50,'\msurvivor\M|\munrestored\M|(?<!not )all[- ]original','{"mods":"survivor_claim"}','bat'),
  -- not a full-size truck
  (NULL,'x_el_camino',1947,2006,'title',50,'el camino|\mcaballero\M|\msprint\M','{"exclude":"el_camino"}','measured'),
  (NULL,'x_s10',1982,2006,'title',50,'\ms-?1[05]\M|\msonoma\M|\msyclone\M|\mtyphoon\M|s-blazer|s-jimmy','{"exclude":"s_series"}','wp_s10'),
  ('Chevrolet','x_blazer_compact',1995,2006,'title',50,'\mblazer\M|trail ?blazer','{"exclude":"s_series"}','wp_s10'),
  ('GMC','x_jimmy_compact',1992,2006,'title',50,'\mjimmy\M|\menvoy\M','{"exclude":"s_series"}','wp_s10'),
  (NULL,'x_trailblazer',1999,2006,'title',50,'trail ?blazer','{"exclude":"s_series"}','wp_s10'),
  (NULL,'x_other_truck',1947,2006,'title',50,'\mavalanche\M|\mluv\M|\mcolorado\M|\mcanyon\M|\mssr\M|\mhummer\M','{"exclude":"other_truck_line","exclude_hard":true}','measured'),
  (NULL,'x_passenger_car',1947,2006,'title',50,'\m(impala|bel[- ]?air|corvette|camaro|chevelle|nova|malibu|monte carlo|corvair|biscayne|caprice|nomad|del ?ray|fleetline|styleline|fleetmaster|stylemaster|firebird|trans am|gto|cadillac|chevy ii|sedan delivery)\M','{"exclude":"title_names_passenger_car","identity_conflict":true}','measured'),
  (NULL,'x_van',1947,2006,'title',50,'\mvan\M|\mvandura\M|\mastro\M|\msafari\M|\mexpress\M|\msavana\M|\msportvan\M|\mbeauville\M|\mrally\M|\mg[123]0\M|motor ?home|\mbus\M','{"exclude":"van_or_motorhome"}','measured'),
  (NULL,'x_medium_duty',1947,2006,'title',50,'\mkodiak\M|top ?kick|\mc[4-9]500\M|\m[cklmt][4-9]0\M|\m[4-9][0-9]00 (series|fire|dump|stake|tow|truck|coe)|\mviking\M|\mspartan\M|cab[- ]over|\mcoe\M|\mlcf\M|\mcucv\M','{"exclude":"medium_duty"}','measured')
  ) AS t(make, code, y0, y1, scope, pri, pat, val, cit);

-- stated displacement -> engine_current (first statement in the text wins)
-- a trim name in running text counts only beside a series, a body or a trim word
-- ("Silverado wheels" on a Tahoe and "Cheyenne Super styling" are not the truck's trim; measured 24 of 30 before, see PR)
UPDATE _gm_rule r
   SET qualifiers = r.qualifiers || jsonb_build_object('description_pattern',
         '(k5 blazer|blazer|suburban|jimmy|[ckrv]-?[1-3][05]0{0,2}) (' || (r.qualifiers ->> 'pattern') || ')\M'
         || '|(' || (r.qualifiers ->> 'pattern') || ') ([ckrv]-?[1-3][05]0{0,2}\M|k5|pickup|blazer|suburban|jimmy|[1-3]0\M|trim|package|edition|equipment|badging|badges|emblems|model\M|option)')
 WHERE r.rule_key = 'truck_text_token' AND r.value ? 'trim' AND r.qualifiers ->> 'scope' = 'text';

INSERT INTO _gm_rule
SELECT 'truck_text_token', NULL, 'engine_ci_' || d.ci, 1947, 2006,
       jsonb_build_object('scope', 'text', 'priority', 50, 'pattern', '\m' || d.ci || '[- ]?(ci|cid|cubic|powered)'),
       jsonb_strip_nulls(jsonb_build_object('engine_current', d.ci || 'ci', 'engine_current_ci', d.ci, 'engine_family', d.fam)), 'bat'
  FROM (VALUES (216,'inline_six'),(235,'inline_six'),(250,'inline_six'),(261,'inline_six'),(292,'inline_six'),(283,'small_block'),(305,'small_block'),
               (307,'small_block'),(327,'small_block'),(350,'small_block'),(383,'small_block'),(400,'small_block'),(348,'big_block'),(396,'big_block'),
               (402,'big_block'),(409,'big_block'),(427,'big_block'),(454,'big_block'),(496,'big_block'),(502,'big_block'),(540,'big_block'),(572,'big_block')) AS d(ci, fam);
INSERT INTO _gm_rule
SELECT 'truck_text_token', NULL, 'engine_l_' || replace(d.l, '.', '_'), 1947, 2006,
       jsonb_build_object('scope', 'text', 'priority', 50, 'pattern', '\m' || replace(d.l, '.', '\.') || '[- ]?(l|liter|litre)\M'),
       jsonb_strip_nulls(jsonb_build_object('engine_current', d.l || 'L', 'engine_current_ci', d.ci)), 'bat'
  FROM (VALUES ('4.3',262),('4.8',293),('5.0',305),('5.3',325),('5.7',350),('6.0',364),('6.2',NULL::int),('6.5',395),('6.6',NULL),('7.4',454),('8.1',496)) AS d(l, ci);
INSERT INTO _gm_rule
SELECT 'truck_text_token', NULL, 'trans_' || s.n || '_' || left(k.kind, 4), 1947, 2006,
       jsonb_build_object('scope', 'text', 'priority', 10, 'pattern', '\m(' || s.word || '|' || s.n || ')[- ]speed ' || k.kind),
       jsonb_build_object('transmission_stated', s.n || '-speed ' || k.kind), 'bat'
  FROM (VALUES ('three','3'),('four','4'),('five','5'),('six','6')) AS s(word, n), (VALUES ('manual'),('automatic')) AS k(kind);
-- the kind of gearbox is its own fact, so "4-Speed" in a title and "SM465" in the text agree instead of colliding
INSERT INTO _gm_rule VALUES
  ('truck_text_token', NULL, 'trans_type_automatic', 1947, 2006,
   jsonb_build_object('scope', 'text', 'priority', 5, 'pattern',
     'automatic (transmission|gearbox|overdrive)|[0-9a-z]-speed automatic|\mautomatic,|, automatic\M|\mauto(matic)? trans'),
   '{"transmission_type":"automatic"}', 'bat'),
  ('truck_text_token', NULL, 'trans_type_manual', 1947, 2006,
   jsonb_build_object('scope', 'text', 'priority', 5, 'pattern',
     'manual (transmission|gearbox)|speed manual|\m(three|four|five|six|[3-6])[- ]speed\M(?! (auto|wiper|fan|heater|blower|transfer))|three on the tree'),
   '{"transmission_type":"manual"}', 'bat');
UPDATE _gm_rule r
   SET value = r.value || jsonb_build_object('transmission_type',
         CASE WHEN r.value ->> 'transmission_stated' ~* 'automatic' THEN 'automatic' ELSE 'manual' END)
 WHERE r.rule_key = 'truck_text_token' AND r.value ? 'transmission_stated';


DO $chk$ BEGIN
  IF EXISTS (SELECT 1 FROM _gm_rule r LEFT JOIN _gm_cit c ON c.k = r.cit WHERE c.k IS NULL) THEN
    RAISE EXCEPTION 'gm_truck_nomenclature_decode_v1: a rule names a citation that is not listed';
  END IF;
  IF EXISTS (SELECT 1 FROM _gm_rule GROUP BY rule_key, make, code, y0, y1 HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'gm_truck_nomenclature_decode_v1: duplicate rule (key, make, code, years)';
  END IF;
END $chk$;

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, cited_on, citation_class)
SELECT r.rule_key, r.make, r.code, r.y0, r.y1, r.qualifiers, r.value, c.url, c.title, DATE '2026-12-13', 'web_reference'
  FROM _gm_rule r JOIN _gm_cit c ON c.k = r.cit
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x
                    WHERE x.rule_key = r.rule_key AND x.superseded_at IS NULL AND coalesce(x.make, '') = coalesce(r.make, '')
                      AND x.code = r.code AND coalesce(x.year_min, 0) = coalesce(r.y0, 0) AND coalesce(x.year_max, 0) = coalesce(r.y1, 0));

-- ── 3. rules version ─────────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.gm_truck_rules_version_v1()
 RETURNS text LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  -- 'g1': decoder 20261213171300. Change it when gm_truck_decode_v1 changes; a rule row change moves the hash by itself.
  SELECT md5('g1:' || coalesce(string_agg(d.id::text || ':' || d.qualifiers::text || ':' || d.value::text || ':' || coalesce(d.make, '')
                                 || ':' || coalesce(d.year_min, 0) || ':' || coalesce(d.year_max, 0), ',' ORDER BY d.id), ''))
    FROM public.vehicle_decode_rules d
   WHERE d.rule_key IN ('truck_vin_format', 'truck_vin_char', 'truck_text_token', 'truck_series_suffix', 'truck_body_model',
                        'truck_year_fact', 'truck_candidate') AND d.superseded_at IS NULL
$function$;

-- ── 4. the decode of one truck ───────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.gm_truck_decode_v1(p_year integer, p_make text, p_vin text, p_title text, p_text text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  v_mk text := CASE WHEN lower(btrim(p_make)) IN ('chevrolet', 'chevy') THEN 'Chevrolet' WHEN lower(btrim(p_make)) = 'gmc' THEN 'GMC' END;
  v_vin text := upper(regexp_replace(coalesce(p_vin, ''), '[^A-Za-z0-9]', '', 'g'));
  lt text := lower(translate(coalesce(p_title, ''), '×–—’', 'x--'''));
  ld text := lower(translate(coalesce(p_text, ''), '×–—’', 'x--'''));
  fmt record; v_vy int; v_div text; v_y int;
  cand jsonb; facts jsonb := '{}'; conflicts jsonb := '{}'; multi jsonb := '{}';
  v_excl text; v_scope text; v_reason text;
  v_letter text; v_wc text; v_body text; v_suffix text; v_series text; v_model text; v_top text;
  v_mods text[]; v_build text; r record;
BEGIN
  IF v_mk IS NULL THEN RETURN jsonb_build_object('scope', 'unclassified', 'scope_reason', 'make_not_chevrolet_or_gmc'); END IF;

  SELECT d.id, d.code, d.value INTO fmt
    FROM public.vehicle_decode_rules d
   WHERE d.rule_key = 'truck_vin_format' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk)
     AND v_vin ~ (d.value ->> 'regex')
   ORDER BY d.code LIMIT 1;
  IF fmt.code IS NOT NULL THEN
    v_vy := (fmt.value -> 'year_chars' ->> substr(v_vin, (fmt.value #>> '{positions,year,0}')::int, (fmt.value #>> '{positions,year,1}')::int))::int;
    v_div := CASE WHEN fmt.value -> 'positions' ? 'division'
                  THEN substr(v_vin, (fmt.value #>> '{positions,division,0}')::int, (fmt.value #>> '{positions,division,1}')::int) END;
  END IF;
  v_y := coalesce(p_year, v_vy);
  IF v_y IS NULL OR v_y NOT BETWEEN 1947 AND 2006 THEN
    RETURN jsonb_build_object('scope', 'excluded', 'scope_reason', CASE WHEN v_y IS NULL THEN 'no_year' ELSE 'year_outside_1947_2006' END);
  END IF;

  -- every candidate statement: one row per (fact, value, source)
  WITH vch AS (
    SELECT k.key AS position, substr(v_vin, (k.value ->> 0)::int, (k.value ->> 1)::int) AS ch
      FROM jsonb_each(CASE WHEN fmt.code IS NOT NULL THEN fmt.value -> 'positions' ELSE '{}'::jsonb END) k),
  vhit AS (
    SELECT c.id, c.value, vch.ch
      FROM vch JOIN public.vehicle_decode_rules c
        ON c.rule_key = 'truck_vin_char' AND c.superseded_at IS NULL
       AND c.qualifiers ->> 'position' = vch.position AND c.qualifiers ->> 'char' = vch.ch
       AND c.qualifiers -> 'formats' ? fmt.code
       AND (c.year_min IS NULL OR v_vy >= c.year_min) AND (c.year_max IS NULL OR v_vy <= c.year_max)
       AND (NOT c.qualifiers ? 'division' OR c.qualifiers -> 'division' ? v_div)),
  tr AS (
    SELECT d.id, d.value, d.qualifiers ->> 'pattern' AS pat, coalesce(d.qualifiers ->> 'scope', 'text') AS scope,
           coalesce(d.qualifiers ->> 'description_pattern', d.qualifiers ->> 'pattern') AS dpat,
           coalesce((d.qualifiers ->> 'priority')::int, 0) AS pri
      FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_text_token' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk)
       AND (d.year_min IS NULL OR v_y >= d.year_min) AND (d.year_max IS NULL OR v_y <= d.year_max)),
  thit AS (
    SELECT tr.id, tr.value, 'title'::text AS src, tr.pri, regexp_substr(lt, tr.pat) AS m, regexp_instr(lt, tr.pat) AS pos
      FROM tr WHERE lt <> '' AND lt ~ tr.pat
    UNION ALL
    SELECT tr.id, tr.value, 'description', tr.pri, regexp_substr(ld, tr.dpat), regexp_instr(ld, tr.dpat)
      FROM tr WHERE tr.scope = 'text' AND ld <> '' AND ld ~ tr.dpat),
  allf AS (
    SELECT e.key AS fact, e.value AS val, 'vin'::text AS src, 100 AS pri, 1 AS len, 0 AS pos, h.id AS rule, h.ch AS m
      FROM vhit h, jsonb_each(h.value) e
    UNION ALL
    SELECT e.key, e.value, h.src, h.pri, length(h.m), h.pos, h.id, btrim(h.m)
      FROM thit h, jsonb_each(h.value) e)
  SELECT coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) INTO cand FROM allf a;

  -- scope
  SELECT string_agg(DISTINCT c ->> 'val', ',' ORDER BY c ->> 'val') INTO v_excl FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'exclude';
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'identity_conflict') THEN
    -- the record's own titles name two different vehicles: no fact is written from either
    v_scope := 'unclassified'; v_reason := v_excl;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'exclude_hard') THEN
    v_scope := 'excluded'; v_reason := v_excl;
  ELSIF fmt.code IS NOT NULL THEN
    v_scope := 'in';
    IF v_excl IS NOT NULL THEN conflicts := conflicts || jsonb_build_object('scope', jsonb_build_object('vin', fmt.code, 'title', v_excl)); END IF;
  ELSIF v_excl IS NOT NULL THEN
    v_scope := 'excluded'; v_reason := v_excl;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c
                 WHERE c ->> 'src' = 'title' AND c ->> 'fact' IN ('body_designation', 'weight_class', 'series_token', 'body_hint')) THEN
    v_scope := 'in';
  ELSE
    v_scope := 'unclassified'; v_reason := 'no_truck_token_or_vin';
  END IF;
  IF v_scope <> 'in' THEN RETURN jsonb_build_object('scope', v_scope, 'scope_reason', v_reason); END IF;

  -- statements that are not contradictions
  --  a cab-and-chassis VIN under a title that says pickup: the VIN is the factory body, the bed came later
  --  a four-door-cab VIN under a text that says crew or bonus cab: the text names which four-door cab
  --  the R / V letter of 1987-91 under a title that still says C / K: same driven wheels, the VIN letter stands
  SELECT coalesce(jsonb_agg(c), '[]'::jsonb) INTO cand
    FROM jsonb_array_elements(cand) c
   WHERE NOT (c ->> 'fact' = 'body_designation' AND c ->> 'src' <> 'vin' AND c ->> 'val' = 'pickup'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'body_designation' AND v ->> 'src' = 'vin'
                             AND v ->> 'val' IN ('chassis_cab', 'chassis_cowl', 'stake')))
     AND NOT (c ->> 'fact' = 'body_designation' AND c ->> 'src' <> 'vin' AND c ->> 'val' = 'chassis_cab'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'body_designation' AND v ->> 'src' = 'vin'
                             AND v ->> 'val' = 'pickup'))
     AND NOT (c ->> 'fact' = 'cab_style' AND c ->> 'src' = 'vin' AND c ->> 'val' = 'four_door'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'cab_style' AND v ->> 'src' <> 'vin'
                             AND v ->> 'val' IN ('crew', 'bonus')))
     AND NOT (c ->> 'fact' = 'drive_type' AND c ->> 'src' <> 'vin'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'drive_type' AND v ->> 'src' = 'vin'));

  -- collected facts
  SELECT coalesce(jsonb_object_agg(x.fact, x.vals), '{}'::jsonb) INTO multi
    FROM (SELECT c ->> 'fact' AS fact, jsonb_agg(DISTINCT c -> 'val') AS vals
            FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' IN ('mods', 'special_edition', 'rpo') GROUP BY 1) x;

  -- single-valued facts: the best statement of each source, then the sources must agree
  FOR r IN
    WITH c AS (
      SELECT x ->> 'fact' AS fact, x -> 'val' AS val, x ->> 'src' AS src, (x ->> 'pri')::int AS pri, (x ->> 'len')::int AS len,
             (x ->> 'pos')::int AS pos, x ->> 'rule' AS rule, x ->> 'm' AS m
        FROM jsonb_array_elements(cand) x
       WHERE x ->> 'fact' NOT IN ('mods', 'special_edition', 'rpo', 'exclude', 'exclude_hard', 'identity_conflict', 'body_hint')),
    best AS (
      SELECT DISTINCT ON (c.fact, c.src) c.*
        FROM c
       ORDER BY c.fact, c.src,
                CASE WHEN c.fact IN ('engine_current', 'engine_current_ci', 'transmission_stated') THEN 0 ELSE c.pri END DESC,
                CASE WHEN c.fact IN ('engine_current', 'engine_current_ci') THEN -c.pos ELSE 0 END DESC,
                c.pri DESC, c.len DESC, c.pos, c.rule),
    agg AS (
      SELECT b.fact, count(DISTINCT b.val::text) AS n_vals, count(*) AS n_src,
             jsonb_object_agg(b.src, b.val) AS by_src,
             (array_agg(b.src ORDER BY CASE b.src WHEN 'vin' THEN 1 WHEN 'title' THEN 2 ELSE 3 END))[1] AS top_src
        FROM best b GROUP BY b.fact)
    SELECT a.fact, a.n_vals, a.n_src, a.by_src, a.top_src, b.val, b.rule, b.m
      FROM agg a JOIN best b ON b.fact = a.fact AND b.src = a.top_src
  LOOP
    IF r.n_vals > 1 THEN
      conflicts := conflicts || jsonb_build_object(r.fact, r.by_src);
    ELSE
      facts := facts || jsonb_build_object(r.fact, jsonb_build_object(
        'value', r.val, 'source', r.top_src, 'rule_id', r.rule, 'match', r.m, 'sources', r.n_src,
        'confidence', least(99, CASE r.top_src WHEN 'vin' THEN 95 WHEN 'title' THEN 85 ELSE 70 END + CASE WHEN r.n_src > 1 THEN 5 ELSE 0 END)));
    END IF;
  END LOOP;

  -- a dispute over the driven wheels or the weight takes the letter and the series with it
  IF conflicts ? 'driven_wheels' THEN facts := facts - 'drive_type'; END IF;
  IF v_vy IS NOT NULL AND p_year IS NOT NULL AND v_vy <> p_year THEN
    conflicts := conflicts || jsonb_build_object('year', jsonb_build_object('vin', v_vy, 'stored', p_year));
  END IF;
  IF facts ? 'vin_make' AND facts #>> '{vin_make,value}' <> v_mk THEN
    conflicts := conflicts || jsonb_build_object('make', jsonb_build_object('vin', facts #>> '{vin_make,value}', 'stored', v_mk));
  END IF;

  v_letter := facts #>> '{drive_type,value}';
  v_wc := facts #>> '{weight_class,value}';
  v_body := facts #>> '{body_designation,value}';

  -- the series as the maker named it that year
  IF facts ? 'series_token' THEN
    v_series := facts #>> '{series_token,value}';
  ELSIF v_letter IS NOT NULL AND v_wc IS NOT NULL THEN
    SELECT d.value ->> 'suffix' INTO v_suffix FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_series_suffix' AND d.superseded_at IS NULL AND d.make = v_mk AND d.code = v_wc
       AND v_y BETWEEN d.year_min AND d.year_max LIMIT 1;
    v_series := v_letter || v_suffix;
  END IF;
  IF v_series IS NOT NULL THEN
    facts := facts || jsonb_build_object('series', jsonb_build_object('value', v_series, 'source', 'derived',
      'confidence', least(coalesce((facts #>> '{drive_type,confidence}')::int, (facts #>> '{series_token,confidence}')::int, 0),
                          coalesce((facts #>> '{weight_class,confidence}')::int, 0))));
  END IF;

  -- the model the body is sold as, and a utility's top by year
  IF NOT facts ? 'model' AND v_body IS NOT NULL THEN
    SELECT d.value ->> 'model' INTO v_model FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_body_model' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk) AND d.code = v_body
       AND v_y BETWEEN d.year_min AND d.year_max ORDER BY d.make NULLS LAST LIMIT 1;
    IF v_model IS NOT NULL THEN
      facts := facts || jsonb_build_object('model', jsonb_build_object('value', v_model, 'source', 'derived',
        'confidence', (facts #>> '{body_designation,confidence}')::int));
    END IF;
  END IF;
  IF v_body = 'utility' THEN
    SELECT d.value ->> 'top_style' INTO v_top FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_year_fact' AND d.superseded_at IS NULL AND d.qualifiers ->> 'body' = 'utility'
       AND v_y BETWEEN d.year_min AND d.year_max LIMIT 1;
    IF v_top IS NOT NULL THEN
      facts := facts || jsonb_build_object('top_style', jsonb_build_object('value', v_top, 'source', 'derived',
        'confidence', (facts #>> '{body_designation,confidence}')::int));
    END IF;
  END IF;

  -- stock or modified
  SELECT array_agg(DISTINCT m #>> '{}' ORDER BY m #>> '{}') INTO v_mods FROM jsonb_array_elements(coalesce(multi -> 'mods', '[]'::jsonb)) m;
  IF (facts #>> '{engine_factory_ci,value}') IS NOT NULL AND (facts #>> '{engine_current_ci,value}') IS NOT NULL
     AND (facts #>> '{engine_factory_ci,value}') <> (facts #>> '{engine_current_ci,value}') THEN
    v_mods := array_append(coalesce(v_mods, '{}'), 'engine_differs_from_vin');
  END IF;
  v_build := CASE WHEN v_mods && ARRAY['ls_swap', 'engine_not_original', 'lifted', 'lowered', 'air_suspension', 'restomod', 'forced_induction',
                                      'modified_stated', 'engine_differs_from_vin'] THEN 'modified'
                  WHEN v_mods && ARRAY['numbers_matching_claim', 'survivor_claim'] THEN 'stock_claimed' END;

  RETURN jsonb_build_object('scope', 'in', 'vin_format', fmt.code, 'vin_year', v_vy, 'facts', facts, 'conflicts', conflicts,
                            'special_editions', coalesce(multi -> 'special_edition', '[]'::jsonb), 'rpo', coalesce(multi -> 'rpo', '[]'::jsonb),
                            'mods', to_jsonb(coalesce(v_mods, '{}')), 'build_class', v_build);
END $function$;
COMMENT ON FUNCTION public.gm_truck_decode_v1(integer, text, text, text, text) IS
  'gm_truck_nomenclature_decode_v1: the facts one Chevrolet / GMC full-size truck''s VIN, title and description state under the truck_* rows of vehicle_decode_rules. A fact whose sources disagree is in conflicts and has no value. No writes.';

-- ── 5. the tick ──────────────────────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.gm_truck_nomenclature_tick_v1(p_limit integer DEFAULT 300, p_walk integer DEFAULT 4000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  v_ver text; s public.gm_truck_decode_state%ROWTYPE; v_t0 timestamptz := clock_timestamp();
  ids uuid[]; v_pat text; v_vpat text; v record; d jsonb; f jsonb;
  n_err int := 0; v_done int := 0; v_done_id uuid; v_walk_end boolean := false;
  n_in int := 0; n_other int := 0; n_seen int := 0; v_phase text; v_last_c timestamptz; v_last_id uuid; res jsonb;
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'gm_truck_nomenclature_tick_v1: limit 1..2000'; END IF;
  IF p_walk IS NULL OR p_walk NOT BETWEEN 1 AND 20000 THEN RAISE EXCEPTION 'gm_truck_nomenclature_tick_v1: walk 1..20000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('gm_truck_nomenclature_tick_v1')) THEN
    RETURN jsonb_build_object('skipped', 'another tick holds the lock');
  END IF;
  -- yield to a loaded disk: this fold is never urgent
  IF (SELECT count(*) FROM pg_stat_activity WHERE wait_event = 'DataFileRead') >= 6 THEN
    RETURN jsonb_build_object('skipped', 'disk busy');
  END IF;
  v_ver := public.gm_truck_rules_version_v1();
  SELECT * INTO s FROM public.gm_truck_decode_state WHERE id FOR UPDATE;
  IF s.rules_version IS DISTINCT FROM v_ver THEN
    UPDATE public.gm_truck_decode_state SET rules_version = v_ver, sales_done = false, sold_date = NULL, sold_id = NULL, errors = 0,
           walk_created_at = NULL, walk_id = NULL,
           walked = 0, walk_completed_at = NULL WHERE id RETURNING * INTO s;
  END IF;
  SELECT d2.value ->> 'pattern' INTO v_pat FROM public.vehicle_decode_rules d2
   WHERE d2.rule_key = 'truck_candidate' AND d2.code = 'model_text' AND d2.superseded_at IS NULL LIMIT 1;
  SELECT d2.value ->> 'pattern' INTO v_vpat FROM public.vehicle_decode_rules d2
   WHERE d2.rule_key = 'truck_candidate' AND d2.code = 'vin' AND d2.superseded_at IS NULL LIMIT 1;
  IF v_pat IS NULL OR v_vpat IS NULL THEN RAISE EXCEPTION 'gm_truck_nomenclature_tick_v1: truck_candidate rules missing'; END IF;

  IF NOT s.sales_done THEN
    -- sold trucks, newest sale first, by a cursor over the sale date (one row per vehicle in mv_family_sales)
    v_phase := 'sold';
    SELECT array_agg(x.vehicle_id ORDER BY x.sd DESC, x.vehicle_id DESC) INTO ids FROM (
      SELECT fs.vehicle_id, coalesce(fs.sale_date, DATE '0001-01-01') AS sd
        FROM public.mv_family_sales fs
       WHERE fs.brand IN ('Chevrolet', 'GMC') AND fs.year BETWEEN 1947 AND 2006 AND lower(coalesce(fs.model, '')) ~ v_pat
         AND (s.sold_date IS NULL OR (coalesce(fs.sale_date, DATE '0001-01-01'), fs.vehicle_id) < (s.sold_date, s.sold_id))
       ORDER BY 2 DESC, 1 DESC LIMIT p_limit) x;
    IF ids IS NULL THEN
      UPDATE public.gm_truck_decode_state SET sales_done = true WHERE id;
    END IF;
  END IF;
  IF ids IS NULL THEN
    v_phase := 'walk';
    FOR v IN
      SELECT w.id, w.created_at, w.year, w.make, w.model, w.vin, w.deleted_at, w.status, w.is_public
        FROM public.vehicles w
       WHERE s.walk_created_at IS NULL OR (w.created_at, w.id) > (s.walk_created_at, s.walk_id)
       ORDER BY w.created_at, w.id LIMIT p_walk
    LOOP
      n_seen := n_seen + 1; v_last_c := v.created_at; v_last_id := v.id;
      IF lower(coalesce(v.make, '')) IN ('chevrolet', 'gmc', 'chevy') AND v.year BETWEEN 1947 AND 2006
         AND (lower(coalesce(v.model, '')) ~ v_pat OR upper(coalesce(v.vin, '')) ~ v_vpat)
         AND NOT EXISTS (SELECT 1 FROM public.vehicle_nomenclature n WHERE n.vehicle_id = v.id
                            AND (n.rules_version = v_ver OR n.source IS DISTINCT FROM 'gm_truck_decode_v1')) THEN
        ids := array_append(ids, v.id);
      END IF;
      -- the cursor moves past every row seen, so the walk takes only what one tick can decode
      EXIT WHEN coalesce(cardinality(ids), 0) >= least(p_limit, 100) OR clock_timestamp() - v_t0 > interval '8 seconds';
    END LOOP;
    v_walk_end := n_seen < p_walk AND coalesce(cardinality(ids), 0) < least(p_limit, 100) AND clock_timestamp() - v_t0 <= interval '8 seconds';
  END IF;

  IF ids IS NOT NULL THEN
    FOR v IN
      SELECT u.ord, u.vid AS id, w.id AS wid, w.year, w.make, w.vin, w.is_public, w.deleted_at, w.status,
             concat_ws(' ', w.listing_title, w.bat_listing_title, w.title, w.model) AS ttl,
             concat_ws(' ', w.description, w.highlights, w.equipment, w.modifications) AS txt
        FROM unnest(ids) WITH ORDINALITY u(vid, ord) LEFT JOIN public.vehicles w ON w.id = u.vid
       ORDER BY u.ord
    LOOP
      -- a row left undone is where the next tick starts: the cursor stops at the last vehicle handled
      EXIT WHEN clock_timestamp() - v_t0 > interval '15 seconds';
      v_done := v.ord; v_done_id := v.id;
      -- vehicle_nomenclature is readable by everyone, so only a public, live vehicle gets a row;
      -- an owner's own row (any other source) is never written
      CONTINUE WHEN v.wid IS NULL OR v.is_public IS NOT TRUE OR v.deleted_at IS NOT NULL OR v.status IS NOT DISTINCT FROM 'merged';
      CONTINUE WHEN EXISTS (SELECT 1 FROM public.vehicle_nomenclature n WHERE n.vehicle_id = v.id
                               AND (n.rules_version = v_ver OR n.source IS DISTINCT FROM 'gm_truck_decode_v1'));
      -- the decode reads only, so this block takes no transaction id; one bad row cannot stop the fold
      BEGIN
        d := public.gm_truck_decode_v1(v.year, v.make, v.vin, v.ttl, v.txt);
      EXCEPTION WHEN OTHERS THEN
        d := jsonb_build_object('scope', 'unclassified', 'scope_reason', 'decode_error ' || SQLSTATE);
        n_err := n_err + 1;
      END;
      f := coalesce(d -> 'facts', '{}'::jsonb);
      IF d ->> 'scope' = 'in' THEN n_in := n_in + 1; ELSE n_other := n_other + 1; END IF;
      INSERT INTO public.vehicle_nomenclature AS n (vehicle_id, year, make, model, trim, series, body_designation, drive_type, weight_class,
        wheelbase, bed_length, cab_style, is_dually, is_diesel, is_special_edition, special_edition_name, package_code,
        driven_wheels, bed_style, engine_factory, engine_current, engine_family, transmission_stated, transmission_type, has_ac, factory_ac, top_style,
        build_class, mods, vin_format, facts, conflicts, decode_scope, scope_reason, rules_version, decoded_at, confidence_score,
        source, updated_at)
      VALUES (v.id, v.year,
        CASE WHEN lower(v.make) = 'gmc' THEN 'GMC' ELSE 'Chevrolet' END,
        f #>> '{model,value}', f #>> '{trim,value}', f #>> '{series,value}', f #>> '{body_designation,value}', f #>> '{drive_type,value}',
        f #>> '{weight_class,value}', f #>> '{wheelbase,value}', f #>> '{bed_length,value}', f #>> '{cab_style,value}',
        (f #>> '{is_dually,value}')::boolean,
        CASE WHEN (f #>> '{factory_diesel,value}')::boolean OR (f #>> '{diesel_stated,value}')::boolean THEN true END,
        jsonb_array_length(coalesce(d -> 'special_editions', '[]'::jsonb)) > 0,
        (SELECT string_agg(e #>> '{}', '; ' ORDER BY e #>> '{}') FROM jsonb_array_elements(coalesce(d -> 'special_editions', '[]'::jsonb)) e),
        (SELECT string_agg(e #>> '{}', ',' ORDER BY e #>> '{}') FROM jsonb_array_elements(coalesce(d -> 'rpo', '[]'::jsonb)) e),
        f #>> '{driven_wheels,value}', f #>> '{bed_style,value}', f #>> '{engine_factory,value}', f #>> '{engine_current,value}',
        coalesce(f #>> '{engine_family,value}', f #>> '{engine_factory_family,value}'), f #>> '{transmission_stated,value}', f #>> '{transmission_type,value}',
        (f #>> '{has_ac,value}')::boolean, (f #>> '{factory_ac,value}')::boolean, f #>> '{top_style,value}',
        d ->> 'build_class', ARRAY(SELECT jsonb_array_elements_text(coalesce(d -> 'mods', '[]'::jsonb))), d ->> 'vin_format',
        CASE WHEN d ->> 'scope' = 'in' THEN f END, CASE WHEN d ->> 'scope' = 'in' THEN d -> 'conflicts' END,
        d ->> 'scope', d ->> 'scope_reason', v_ver, now(),
        (SELECT round(avg((e.value ->> 'confidence')::int))::int FROM jsonb_each(f) e WHERE e.value ? 'confidence'),
        'gm_truck_decode_v1', now())
      ON CONFLICT (vehicle_id) DO UPDATE SET
        year = EXCLUDED.year, make = EXCLUDED.make, model = EXCLUDED.model, trim = EXCLUDED.trim, series = EXCLUDED.series,
        body_designation = EXCLUDED.body_designation, drive_type = EXCLUDED.drive_type, weight_class = EXCLUDED.weight_class,
        wheelbase = EXCLUDED.wheelbase, bed_length = EXCLUDED.bed_length, cab_style = EXCLUDED.cab_style, is_dually = EXCLUDED.is_dually,
        is_diesel = EXCLUDED.is_diesel, is_special_edition = EXCLUDED.is_special_edition, special_edition_name = EXCLUDED.special_edition_name,
        package_code = EXCLUDED.package_code, driven_wheels = EXCLUDED.driven_wheels, bed_style = EXCLUDED.bed_style,
        engine_factory = EXCLUDED.engine_factory, engine_current = EXCLUDED.engine_current, engine_family = EXCLUDED.engine_family,
        transmission_stated = EXCLUDED.transmission_stated, transmission_type = EXCLUDED.transmission_type, has_ac = EXCLUDED.has_ac, factory_ac = EXCLUDED.factory_ac,
        top_style = EXCLUDED.top_style, build_class = EXCLUDED.build_class, mods = EXCLUDED.mods, vin_format = EXCLUDED.vin_format,
        facts = EXCLUDED.facts, conflicts = EXCLUDED.conflicts, decode_scope = EXCLUDED.decode_scope, scope_reason = EXCLUDED.scope_reason,
        rules_version = EXCLUDED.rules_version, decoded_at = EXCLUDED.decoded_at, confidence_score = EXCLUDED.confidence_score,
        updated_at = EXCLUDED.updated_at
      WHERE n.source = 'gm_truck_decode_v1';
    END LOOP;
  END IF;
  IF v_phase = 'sold' AND v_done > 0 THEN
    UPDATE public.gm_truck_decode_state st SET errors = st.errors + n_err,
           sold_date = (SELECT coalesce(fs.sale_date, DATE '0001-01-01') FROM public.mv_family_sales fs WHERE fs.vehicle_id = v_done_id LIMIT 1),
           sold_id = v_done_id
     WHERE st.id;
  ELSIF v_phase = 'walk' AND n_seen > 0 THEN
    IF v_done < coalesce(cardinality(ids), 0) THEN
      -- out of time before the last candidate: resume right after the last one handled (or where this tick began)
      v_walk_end := false;
      IF v_done > 0 THEN
        SELECT w.created_at, w.id INTO v_last_c, v_last_id FROM public.vehicles w WHERE w.id = v_done_id;
      ELSE
        v_last_c := s.walk_created_at; v_last_id := s.walk_id;
      END IF;
    END IF;
    UPDATE public.gm_truck_decode_state st SET walk_created_at = v_last_c, walk_id = v_last_id, walked = st.walked + n_seen,
           errors = st.errors + n_err, walk_completed_at = CASE WHEN v_walk_end THEN now() ELSE st.walk_completed_at END
     WHERE st.id;
  END IF;
  res := jsonb_build_object('phase', v_phase, 'picked', coalesce(cardinality(ids), 0), 'in_scope', n_in, 'not_in_scope', n_other,
                            'walked', n_seen, 'errors', n_err, 'decoded_to', v_done, 'rules_version', v_ver, 'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
  UPDATE public.gm_truck_decode_state SET last_tick_at = now(), last_result = res WHERE id;
  RETURN res;
END $function$;
COMMENT ON FUNCTION public.gm_truck_nomenclature_tick_v1(integer, integer) IS
  'gm_truck_nomenclature_decode_v1: decodes up to p_limit Chevrolet / GMC truck candidates into vehicle_nomenclature (source gm_truck_decode_v1): sold trucks first, then vehicles in created_at order (p_walk rows read per run). Never writes a row another source owns. Job gm-truck-nomenclature-decode.';
REVOKE ALL ON FUNCTION public.gm_truck_nomenclature_tick_v1(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_nomenclature_tick_v1(integer, integer) TO service_role;
REVOKE ALL ON FUNCTION public.gm_truck_decode_v1(integer, text, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_decode_v1(integer, text, text, text, text) TO service_role;

COMMIT;

SELECT cron.schedule('gm-truck-nomenclature-decode', '2-59/5 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '25s'; SET lock_timeout = '2s'; SELECT public.gm_truck_nomenclature_tick_v1(300, 4000);$c$);
