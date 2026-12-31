-- Empty disposable PG17 only. Use the actual retained source rows for the
-- Mustang, Datsun and Toyota regressions, and for the positive Camaro folds.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int/10000<>17
     OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Empty disposable PG17 required'; END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text,v boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %',label; END IF; RAISE NOTICE 'PASS %',label; END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE TABLE public.canonical_makes(id uuid PRIMARY KEY,canonical_name text UNIQUE,is_active boolean,country_of_origin text,display_name text);
CREATE TABLE public.vehicle_production_data(id uuid PRIMARY KEY,make text,model text,year integer,total_produced integer,
  rarity_reason text,source_url text,trim_level text,body_style text,engine_option text,quarantined boolean DEFAULT false);
CREATE TABLE public.vin_decoded_data(vin text PRIMARY KEY,provider text,raw_response jsonb,decoded_at timestamptz,year int,make text,plant_country text);
CREATE TABLE public.vehicles(id uuid PRIMARY KEY,year int,make text,model text,normalized_model text,trim text,series text,canonical_body_style text,
  is_public boolean DEFAULT true,deleted_at timestamptz,merged_into_vehicle_id uuid REFERENCES public.vehicles(id),listing_kind text,canonical_make_id uuid,vin text);
INSERT INTO public.canonical_makes(id,canonical_name,is_active,display_name)
SELECT gen_random_uuid(),upper(m),true,m FROM unnest(ARRAY['Ford','Datsun','Toyota','Chevrolet','Pontiac','Volkswagen','Plymouth']) m;
GRANT SELECT ON public.canonical_makes,public.vehicle_production_data,public.vin_decoded_data,public.vehicles TO anon,authenticated,service_role;
INSERT INTO public.vehicle_production_data(id,make,model,year,total_produced,rarity_reason,source_url,trim_level,body_style,engine_option) VALUES
  ('dc8479f2-794f-4958-90da-3a28be9474b8','Plymouth','Barracuda','1965','64596','scope: Model-year total, all body styles (first generation). Breaks down as 24,758 six-cylinder + 39,839 V8 per source.','https://musclecarclub.com/plymouth-barracuda/',NULL,NULL,NULL),
  ('fba7c70b-f788-4211-af50-966e0129e8b3','Pontiac','Firebird','1969','697','scope: 1969 Trans Am only (689 hardtop + 8 convertible) - the rare first-year Trans Am','https://en.wikipedia.org/wiki/Pontiac_Firebird',NULL,NULL,NULL),
  ('fe9b9fdc-aad2-48aa-8772-048d3609dc9c','Pontiac','Firebird','1969','87708','scope: 1969 model year total, all body styles (75,362 hardtop + 11,649 convertible, incl. 689 Trans Am hardtop + 8 Trans Am convertible)','https://en.wikipedia.org/wiki/Pontiac_Firebird',NULL,NULL,NULL),
  ('2c803833-c8ae-4f05-aeb7-4baa78bc1fc2','Chevrolet','Camaro',1967,220906,'220,906 total first-year (1967) production; base 121,051 / RS 64,842 / SS 34,411 / Z28 602.','https://en.wikipedia.org/wiki/Chevrolet_Camaro_(first_generation)',NULL,NULL,NULL),
  ('2236decf-b9fb-4492-bf34-c8fb7f63c109','Chevrolet','Camaro',1970,124901,'scope: US production, all body styles and trims, model year 1970','https://news.classicindustries.com/1967-2002-camaro-generations-production-numbers',NULL,NULL,NULL),
  ('749110ef-3e5c-4fa2-b110-f970094d0365','Chevrolet','Camaro',1972,68651,'scope: US production, all body styles and trims, model year 1972 (Wikipedia lists 68,656)','https://news.classicindustries.com/1967-2002-camaro-generations-production-numbers',NULL,NULL,NULL),
  ('36d33106-664d-4149-b4cd-22403b917ed4','Chevrolet','Camaro',1974,13802,'scope: Z28 package only, model year 1974 (highest 2nd-gen Z28 production to that point per Wikipedia)','https://en.wikipedia.org/wiki/Chevrolet_Camaro_(second_generation)',NULL,NULL,NULL),
  ('0a111fed-08d0-4ab6-92e9-2145c20b6bfb','Chevrolet','Camaro',1974,151008,'scope: US production, all body styles and trims, model year 1974','https://news.classicindustries.com/1967-2002-camaro-generations-production-numbers',NULL,NULL,NULL),
  ('a6851040-7734-4a6d-b83e-0d51c4ecd09b','Datsun','240Z',1969,3,'scope: Worldwide units exported from Japan in calendar year 1969 (per Nissan released production numbers). 240Z (S30), all markets.','https://www.zhome.com/History/240ZProduction/240ZProduction.htm',NULL,NULL,NULL),
  ('91bae527-9623-4ee1-8983-5899a3fd3b93','Datsun','240Z',1972,60025,'60,025 units for 1972 per Nissan-released production/export figures; peak 240Z year.','https://www.zhome.com/History/240ZProduction/240ZProduction.htm',NULL,NULL,NULL),
  ('b754b63f-cb7a-4f8b-88e6-a25c3a1f3e62','Dodge','Challenger',1970,76935,'76,935 total 1970 (first-year) production across all body styles and trims.','https://en.wikipedia.org/wiki/Dodge_Challenger_(1970)',NULL,NULL,NULL),
  ('9a01bd81-de78-4caa-88be-36da2519b7b7','Ford','Mustang',1993,107,'scope: SVT Cobra R only, 1993 model year (Fox body, all Vibrant Red)','https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra',NULL,NULL,NULL),
  ('3cf3a927-b19e-44d8-9239-bca99527a414','Ford','Mustang',1993,4993,'scope: SVT Cobra street hatchback only, 1993 model year (Fox body)','https://en.wikipedia.org/wiki/Ford_Mustang_SVT_Cobra',NULL,NULL,NULL),
  ('acf66c30-8bb6-4255-ae6a-45039e65618c','Pontiac','GTO',1964,32450,'scope: Total 1964 GTO option-package sales, all body styles (coupe 7,384 + hardtop 18,422 + convertible 6,644)','https://en.wikipedia.org/wiki/Pontiac_GTO',NULL,NULL,NULL),
  ('b64666c3-6be8-4aac-81a3-c2d394a07a7e','Toyota','Land Cruiser',1965,50000,'scope: CUMULATIVE worldwide milestone across ALL Land Cruiser models: 50,000th sold/produced worldwide by 1965. Roll-up milestone, not a per-generation count.','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser',NULL,NULL,NULL),
  ('42d37d65-0c86-4ff1-9e5f-e5e0397eb91e','Toyota','Land Cruiser',1973,11218,'scope: United States units sold, 1973 model year (FJ40 + FJ55 combined). Toyota Motor Sales, U.S.A. Inc., Customer Relations data.','https://www.coolcruisers.com/lacrsoperyev.html',NULL,NULL,NULL),
  ('4ab315ef-e6be-4562-9165-03a1dcdf167d','Toyota','Land Cruiser',1973,300000,'scope: CUMULATIVE worldwide milestone across ALL Land Cruiser models: 300,000th sold worldwide by 1973. Roll-up milestone.','https://en.wikipedia.org/wiki/Toyota_Land_Cruiser',NULL,NULL,NULL),
  ('cdb7bdbf-2a69-48c8-bf0b-3d15a3b874c5','Volkswagen','Beetle',1965,1090863,'scope: Worldwide annual production, all body styles (first year over 1 million)','https://www.uniquecarsandparts.com/volkswagen_beetle_production_numbers.htm',NULL,NULL,NULL);
INSERT INTO public.vehicles(id,year,make,model,normalized_model,trim,series,canonical_body_style)
VALUES (pg_temp.k(1),1993,'Ford','Mustang LX','Mustang','LX',NULL,'HATCHBACK'),
       (pg_temp.k(2),1993,'Ford','Mustang GT','Mustang','GT',NULL,'HATCHBACK'),
       (pg_temp.k(3),1993,'Ford','Mustang SVT Cobra','Mustang',NULL,NULL,'HATCHBACK'),
       (pg_temp.k(4),1993,'Ford','Mustang SVT Cobra R','Mustang',NULL,NULL,'HATCHBACK'),
       (pg_temp.k(5),1993,'Ford','Mustang SVT Cobra','Mustang','GT',NULL,'HATCHBACK'),
       (pg_temp.k(6),1993,'Ford','Mustang','Mustang','SVT Cobra',NULL,'CONVERTIBLE'),
       (pg_temp.k(7),1969,'Datsun','240Z','240Z',NULL,NULL,NULL),
       (pg_temp.k(8),1965,'Toyota','Land Cruiser','Land Cruiser',NULL,NULL,NULL),
       (pg_temp.k(9),1973,'Toyota','Land Cruiser','Land Cruiser',NULL,NULL,NULL),
       (pg_temp.k(10),1967,'Chevrolet','Camaro RS','Camaro','RS',NULL,NULL),
       (pg_temp.k(11),1970,'Chevrolet','Camaro','Camaro',NULL,NULL,NULL),
       (pg_temp.k(12),1970,'Chevrolet','Camaro','Camaro',NULL,NULL,NULL),
       (pg_temp.k(13),1970,'Chevrolet','Camaro','Camaro',NULL,NULL,NULL),
       (pg_temp.k(14),1974,'Chevrolet','Camaro','Camaro','Z28',NULL,NULL),
       (pg_temp.k(15),1965,'Volkswagen','Beetle','Beetle',NULL,NULL,NULL),
       (pg_temp.k(16),1972,'Chevrolet','Camaro','Camaro',NULL,NULL,NULL),
       (pg_temp.k(17),1967,'Chevrolet','Camaro',NULL,NULL,NULL,NULL),
       (pg_temp.k(18),1967,'Chevrolet','Camaro','Corvette',NULL,NULL,NULL),
       (pg_temp.k(20),1969,'Pontiac','Firebird','Firebird',NULL,NULL,'HARDTOP'),
       (pg_temp.k(21),1969,'Pontiac','Firebird','Firebird','Trans Am',NULL,'HARDTOP'),
       (pg_temp.k(22),1965,'Plymouth','Barracuda','Barracuda',NULL,NULL,NULL),
       (pg_temp.k(19),1993,'Ford','Mustang','Mustang','SVT Cobra R',NULL,NULL),
       (pg_temp.k(23),1993,'Ford','Mustang SVT Cobra',NULL,NULL,NULL,'HATCHBACK'),
       (pg_temp.k(24),1993,'Ford','Mustangish',NULL,NULL,NULL,'HATCHBACK');
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.k(17);
-- Ancient vehicles usually have no usable 17-character decode. The fixture
-- isolates the positive geographic gate from a wrong VIN or future decode.
UPDATE public.vehicles SET vin='1FA00000000000012' WHERE id=pg_temp.k(12);
UPDATE public.vehicles SET vin='1FA00000000000013' WHERE id=pg_temp.k(13);
INSERT INTO public.vin_decoded_data VALUES
 ('1FA00000000000012','nhtsa','{"ErrorCode":"0","VIN":"1FA00000000000012","PlantCountry":"UNITED STATES (USA)"}',now(),'1970','Chevrolet','UNITED STATES (USA)'),
 ('1FA00000000000013','nhtsa','{"ErrorCode":"0","VIN":"1FA00000000000099","PlantCountry":"UNITED STATES (USA)"}',now(),'1970','Chevrolet','UNITED STATES (USA)');

\ir ../migrations/20261202140000_vehicle_card_scarcity.sql
\ir ../migrations/20261202150000_card_foil_rules.sql
SELECT pg_temp.ok('original misattribution reproduced on LX, export and milestone', (SELECT count(*)=3 FROM
 public.vehicle_card_scarcity(ARRAY[pg_temp.k(1),pg_temp.k(7),pg_temp.k(8)]) WHERE produced IN (4993,3,50000)));
\ir ../migrations/20261205024121_card_production_scope.sql
SET ROLE anon;
SELECT pg_temp.ok('preparation publishes safe receipts while current live dress still uses the old reader',
  (SELECT produced=4993 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(1)]))
  AND NOT EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(1)]) WHERE scope_status='selected'));
RESET ROLE;

CREATE SCHEMA cron;
CREATE TABLE cron.job(jobname text,schedule text,command text);
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job VALUES($1,$2,$3); SELECT 1::bigint $$;
CREATE TABLE public.card_frames(key text PRIMARY KEY,name text,rule text,weight int,retired_at timestamptz);
INSERT INTO public.card_frames SELECT key,key,'Fixture',1,NULL FROM
  unnest(ARRAY['arcane','battle','creature','house','stages','tech']) key;
CREATE TABLE public.card_number_state(id boolean,caught_up_at timestamptz);
CREATE TABLE public.card_number_families(make_key text,model_key text,total int);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY);
CREATE TABLE public.fixture_face(
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id),frame_key text,frame_name text,frame_rule text,headline_value text,headline_label text,headline_basis text,
  horsepower integer,torque integer,stats jsonb,trim text,body text,photos integer,seen integer,vin_present boolean,vin_confidence integer,
  card_no integer,card_total integer,cylinders integer,condition text,engine_text text,title_status text,fuel text,interior text,
  claim_observation_id uuid REFERENCES public.vehicle_observations(id),claim_url text,claim_at timestamptz,claim_trust numeric,seller_type text);
CREATE TABLE public.vehicle_card_face_fold(LIKE public.fixture_face,card_n int,card_make_key text,card_model_key text);
CREATE FUNCTION public.vehicle_card_face_live(uuid[]) RETURNS SETOF public.fixture_face LANGUAGE sql STABLE AS $$
  SELECT f.* FROM public.fixture_face f JOIN public.vehicles v ON v.id=f.vehicle_id WHERE f.vehicle_id=ANY($1) AND v.is_public AND v.deleted_at IS NULL $$;
INSERT INTO public.fixture_face(vehicle_id,frame_key,frame_name,frame_rule) VALUES(pg_temp.k(1),'house','Fixture house','base card');
CREATE FUNCTION public.market_pulse_live() RETURNS jsonb LANGUAGE sql STABLE RETURN '{"auctions":[]}'::jsonb;
CREATE TABLE public.clean_vehicle_prices(is_sold boolean,best_price numeric);
INSERT INTO public.clean_vehicle_prices VALUES(true,10000);
CREATE TABLE public.classified_asks_live(vehicle_id uuid REFERENCES public.vehicles(id),current_price numeric,source_platform text,family_id uuid,
  seen_at timestamptz,live_until timestamptz,listed_at timestamptz);
INSERT INTO public.classified_asks_live VALUES(pg_temp.k(1),2000,'fixture',pg_temp.k(2),now(),now()+interval '1 day',now());
CREATE TABLE public.auction_events_canonical(vehicle_id uuid REFERENCES public.vehicles(id),source text,outcome text,watchers int,auction_end_date timestamptz);
CREATE TABLE public.vehicle_condition_scores(vehicle_id uuid REFERENCES public.vehicles(id),percentile_within_ymm numeric,computed_at timestamptz);
GRANT SELECT ON public.card_frames,public.card_number_state,public.card_number_families,public.fixture_face,
 public.vehicle_card_face_fold TO anon,authenticated,service_role;

\ir ../migrations/20261204143000_card_cohort_dress_cabinet_fold.sql
\ir ../migrations/20261204161000_card_cohort_watchers_change.sql
-- Production's fold is the 20261204203500 body (720-hour ask window). Load only
-- that function; the rest of the file needs cron and the classified board.
\set live_fold `sed -n '/^CREATE OR REPLACE FUNCTION public.card_cohort_fold_run(/,/^\$function\$$/p' supabase/migrations/20261204203500_card_cabinets_and_county.sql`
:live_fold
;
-- Existing feed owner starts with its normal production-free LX row. Simulate
-- the retained, incorrectly counted row as the newest result, preserving all
-- nonproduction score inputs so the changed-basis predicate is decisive.
-- Model the original fold before the two production sources were available.
UPDATE public.vehicle_production_data SET quarantined=true WHERE make='Ford';
SELECT public.card_cohort_fold_run(1);
UPDATE public.vehicle_production_data SET quarantined=false WHERE make='Ford';
CREATE TEMP TABLE before_count AS SELECT count(*)::int n FROM public.vehicle_card_cohort;
INSERT INTO public.vehicle_card_cohort
SELECT (jsonb_populate_record(NULL::public.vehicle_card_cohort,to_jsonb(c)||jsonb_build_object(
 'as_of',now(),'produced',4993,'rarity_tier','rare','production_url','https://example.test/stale-cobra',
 'frame_key','tech','parallel_tier','ultra'))).* FROM public.vehicle_card_cohort c WHERE c.vehicle_id=pg_temp.k(1) ORDER BY c.as_of DESC LIMIT 1;
SET ROLE anon;
SELECT pg_temp.ok('old renderers show obsolete stored count, frame and finish',
  (SELECT produced=4993 FROM public.card_cohort(ARRAY[pg_temp.k(1)]))
  AND (SELECT frame_key='tech' FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]))
  AND (SELECT parallel_key='gold' FROM public.vehicle_card_foil(ARRAY[pg_temp.k(1)])));
RESET ROLE;

\ir ../migrations/20261205024718_card_cohort_scoped_production.sql
SET ROLE anon;
SELECT pg_temp.ok('six disjoint production marks have exact boundaries, no mark for zero or unrated',
  NOT EXISTS(SELECT FROM (VALUES (0,NULL::text),(1,'one_off'),(2,'grail'),(99,'grail'),(100,'ultra'),(999,'ultra'),
    (1000,'rare'),(9999,'rare'),(10000,'uncommon'),(99999,'uncommon'),(100000,'common'),(2147483647,'common')) x(n,expected)
    LEFT JOIN public.card_production_rarity_scale s ON s.production_range @> x.n::bigint WHERE s.tier IS DISTINCT FROM x.expected)
  AND (SELECT count(*)=6 AND count(*) FILTER(WHERE tier='one_off' AND mark_key='gold_rosette_one')=1
       FROM public.card_production_rarity_scale));
SELECT pg_temp.ok('LX and GT receive no Cobra production tier',NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(1),pg_temp.k(2)])));
SELECT pg_temp.ok('street hatchback and Cobra R are separate reviewed configurations',
  (SELECT produced=4993 AND basis='trim' FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(3)]))
  AND (SELECT produced=107 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(4)]))
  AND (SELECT produced=107 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(19)])));
SELECT pg_temp.ok('model vs trim conflict, wrong body and conflicting normalized model withhold the tier',
  NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(5),pg_temp.k(6),pg_temp.k(18)])));
SELECT pg_temp.ok('factory geography is not inferred from sale location, current country or a different VIN',
  NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(11),pg_temp.k(13)])) AND
  (SELECT produced=124901 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(12)])));
SELECT pg_temp.ok('export/year, cumulative milestone, US sales, calendar production and disputed number retained as references',
  NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(7),pg_temp.k(8),pg_temp.k(9),pg_temp.k(15),pg_temp.k(16)]))
  AND (SELECT count(*)=2 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(9)]) WHERE scope_status='reference_only' AND tier IS NULL));
SELECT pg_temp.ok('positive broad model-year and positively matched Z28 survive',
  (SELECT produced=220906 AND basis='model_year' FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(10)]))
  AND (SELECT produced=13802 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(14)])));
SELECT pg_temp.ok('evidence exposes original scope, cited source, reviewed revision and only a selected tier',
  (SELECT scope_label ILIKE '%street hatchback%' AND length(source_revision)=64 AND source_url LIKE 'https://%' AND reported_count=4993 AND tier='rare'
   FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(3)]) WHERE scope_status='selected'));
SELECT pg_temp.ok('Firebird and Barracuda component sums disagree with the retained headlines and remain references',
  (SELECT count(*)=2 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(20),pg_temp.k(22)])
   WHERE uncertainty='component_totals_conflict' AND scope_status='reference_only' AND tier IS NULL)
  AND NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(20),pg_temp.k(22)])));
SELECT pg_temp.ok('the separately recorded 689-plus-eight Trans Am scope survives the Firebird headline conflict',
  (SELECT produced=697 AND tier='ultra' FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(21)])));
SELECT pg_temp.ok('hidden vehicle absent from both readers',NOT EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(17)])));
RESET ROLE;
SELECT pg_temp.ok('variant-named model can originally qualify without a normalized model',
  (SELECT produced=4993 FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(23)])));
UPDATE public.vehicle_production_data SET rarity_reason='Revised source scope' WHERE total_produced=4993;
INSERT INTO public.vehicle_production_data(id,make,model,year,total_produced,rarity_reason,source_url)
VALUES (pg_temp.k(602),'Ford','Mustang',1993,5,'New source awaiting review','https://example.test/family');

SET ROLE authenticated;
SELECT pg_temp.ok('edited and new family citations remain inspectable for the longer raw variant without awarding a tier',
  (SELECT count(*)=2 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(23)])
   WHERE scope_status='unreviewed' AND tier IS NULL AND reported_count IN (4993,5))
  AND NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(23)]))
  AND NOT EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(24)])));
SELECT pg_temp.ok('changed source text invalidates its assignment and remains inspectable as unreviewed',
  NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(3)]))
  AND EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(3)]) WHERE reported_count=4993 AND scope_status='unreviewed' AND tier IS NULL));
RESET ROLE;
INSERT INTO public.vehicle_production_data(id,make,model,year,total_produced,rarity_reason,source_url)
VALUES (pg_temp.k(600),'Chevrolet','Camaro',1967,220907,'Fixture: independently disputed equal-scope total','https://example.test/production');
INSERT INTO private.card_production_scope_reviews
SELECT pg_temp.k(600), private.card_production_revision(p),r.make_id,r.model_key,r.model_year,r.measure,r.period_kind,r.geography,
       r.geographic_gate,r.scope_kind,r.disposition,r.variant_labels,r.required_body,r.uncertainty,now()
FROM private.card_production_scope_reviews r,public.vehicle_production_data p
WHERE p.id=pg_temp.k(600) AND r.production_row_id=(SELECT id FROM public.vehicle_production_data WHERE total_produced=220906);
SET ROLE anon;
SELECT pg_temp.ok('equally specific disagreement yields both witnesses and zero tier',
  (SELECT count(*)=2 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(10)]) WHERE scope_status='conflicting_sources' AND tier IS NULL)
  AND NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(10)])));
RESET ROLE;
UPDATE public.vehicle_production_data SET quarantined=true WHERE id=pg_temp.k(600);
SELECT pg_temp.ok('a quarantined source contributes no witness or tier',
  (SELECT count(*)=1 AND max(reported_count)=220906 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(10)])));

-- Simulate a DIFFERENT, subsequently admitted source in this disposable fixture.
-- The previously retained revision and its disagreement remain visible.
INSERT INTO public.vehicle_production_data(id,make,model,year,total_produced,rarity_reason,source_url)
VALUES (pg_temp.k(601),'Pontiac','Firebird',1969,87708,
 '1969 model year, all Firebird body styles. Body-style table reports 76,059 hardtops and 11,649 convertibles.',
 'https://assets.ctfassets.net/x8mrk904j4k6/2ETwleZlu3q9UfcrP4FfIt/680ee19934daae13444af44f36f260a4/Pontiac_LeMans_History_File.pdf#page=12');
SET ROLE anon;
SELECT pg_temp.ok('a later archival citation is inspectable before review, and earns no grade yet',
  EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(20)]) WHERE production_row_id=pg_temp.k(601) AND scope_status='unreviewed' AND tier IS NULL)
  AND NOT EXISTS(SELECT FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(20)])));
RESET ROLE;
INSERT INTO private.card_production_scope_reviews(production_row_id,source_revision,make_id,model_key,model_year,measure,period_kind,
 geography,geographic_gate,scope_kind,disposition,uncertainty)
SELECT p.id,private.card_production_revision(p),m.id,'firebird',1969,'production','model_year','not_stated','as_reported','model','eligible','reported'
FROM public.vehicle_production_data p JOIN public.canonical_makes m ON m.canonical_name='PONTIAC' WHERE p.id=pg_temp.k(601);
SET ROLE anon;
SELECT pg_temp.ok('separately reviewed archive restores 87,708 with its own receipt and preserves the conflicting prior revision',
  (SELECT production_row_id=pg_temp.k(601) AND produced=87708 AND source_url LIKE '%#page=12' FROM public.vehicle_card_scarcity(ARRAY[pg_temp.k(20)]))
  AND EXISTS(SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(20)]) WHERE scope_status='reference_only' AND uncertainty='component_totals_conflict')
  AND (SELECT count(*)=1 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(21)]) WHERE scope_status='selected' AND reported_count=697));
RESET ROLE;

SET ROLE anon;
SELECT pg_temp.ok('unsupported cached count is never shown or replaced by older matching history',
  NOT EXISTS(SELECT FROM public.card_cohort(ARRAY[pg_temp.k(1)])) AND
  NOT EXISTS(SELECT FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1)])));
SELECT pg_temp.ok('face and foil stop reading the unsupported cached dress before refresh',
  (SELECT frame_key='house' FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]))
  AND (SELECT parallel_key<>'gold' AND produced IS NULL AND tier='unrated' FROM public.vehicle_card_foil(ARRAY[pg_temp.k(1)])));
RESET ROLE;
SELECT pg_temp.ok('one ordinary fold appends the correction even when points and true dress did not change',
  (public.card_cohort_fold_run(1)->>'written')::int=1);
SELECT pg_temp.ok('stored history retained and the next ordinary pass is idempotent',
  EXISTS(SELECT FROM public.vehicle_card_cohort WHERE produced=4993) AND (public.card_cohort_fold_run(1)->>'written')::int=0);
SET ROLE anon;
SELECT pg_temp.ok('newest cohort visible, now supported, through unchanged public RPC',
  (SELECT produced IS NULL AND rarity_tier='unrated' FROM public.card_cohort(ARRAY[pg_temp.k(1)])));
RESET ROLE;

-- Reproduce the live order. The production guard existed before the
-- own-price fields. A fresh CREATE on the wider table would mask 42P13.
ALTER TABLE public.vehicle_card_cohort
  ADD COLUMN own_price numeric, ADD COLUMN own_price_basis text;
SET ROLE anon;
DO $$
BEGIN
  PERFORM 1 FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]);
  RAISE EXCEPTION 'Expected stale SQL body to reject the appended fields';
EXCEPTION WHEN invalid_function_definition THEN NULL;
END $$;
RESET ROLE;
\ir ../migrations/20261213120620_restore_card_cohort_row.sql
\ir ../migrations/20261213120620_restore_card_cohort_row.sql
UPDATE public.vehicle_card_cohort SET own_price=9876,own_price_basis='current_bid'
WHERE vehicle_id=pg_temp.k(1);
SET ROLE anon;
SELECT pg_temp.ok('restored cohort, face and foil agree on the latest supported row',
  (SELECT produced IS NULL AND rarity_tier='unrated' FROM public.card_cohort(ARRAY[pg_temp.k(1)]))
  AND (SELECT frame_key='house' FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]))
  AND (SELECT parallel_key<>'gold' AND tier='unrated' FROM public.vehicle_card_foil(ARRAY[pg_temp.k(1)])));
SELECT pg_temp.ok('one complete row per id with the new own-price fields',
 (SELECT count(*)=1 AND bool_and(own_price=9876 AND own_price_basis='current_bid')
    FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1),pg_temp.k(1)])));
SELECT pg_temp.ok('id cap unchanged',
 NOT EXISTS(SELECT FROM public.card_cohorts_with_current_production(
   array_fill(pg_temp.k(987),ARRAY[200]) || ARRAY[pg_temp.k(1)])));
RESET ROLE;
-- Exercise a later append without replacing the reader.
ALTER TABLE public.vehicle_card_cohort ADD COLUMN future_column text DEFAULT 'retained';
SET ROLE authenticated;
SELECT pg_temp.ok('an appended field survives without recompiling the function',
  (SELECT future_column='retained' AND own_price=9876 FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1)])));
RESET ROLE;
UPDATE public.vehicles SET is_public=false WHERE id=pg_temp.k(1);
SET ROLE anon;
SELECT pg_temp.ok('retained cohorts cannot make a private vehicle public',
  NOT EXISTS(SELECT FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1)])));
RESET ROLE;
UPDATE public.vehicles SET is_public=true WHERE id=pg_temp.k(1);
UPDATE public.vehicle_card_cohort SET produced=4993,rarity_tier='rare',production_url='https://example.test/stale-cobra'
WHERE vehicle_id=pg_temp.k(1) AND as_of=(SELECT max(as_of) FROM public.vehicle_card_cohort WHERE vehicle_id=pg_temp.k(1));
SET ROLE anon;
SELECT pg_temp.ok('after the repair the latest unsupported claim still suppresses older history',
  NOT EXISTS(SELECT FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1)])));
RESET ROLE;

-- Viper and Prowler model years (20261230011000), read through the same reader. The fixture gains the landing columns, the
-- two makes and eight cars: both badges of the 2001 Prowler, Vipers the two published tables agree and differ on, a year with
-- no production, an SRT-badged car, a car whose family is unconfirmed, and a private car.
RESET ROLE;
ALTER TABLE public.vehicle_production_data ALTER COLUMN id SET DEFAULT gen_random_uuid(),
  ADD COLUMN data_source text, ADD COLUMN verified_by text, ADD COLUMN verification_date timestamptz, ADD COLUMN rarity_level text;
INSERT INTO public.canonical_makes(id,canonical_name,is_active,display_name)
SELECT gen_random_uuid(),upper(m),true,m FROM unnest(ARRAY['Dodge','Chrysler','SRT']) m ON CONFLICT DO NOTHING;
INSERT INTO public.vehicles(id,year,make,model,normalized_model,trim,is_public) VALUES
  (pg_temp.k(40),2001,'Plymouth','Prowler','Prowler',NULL,true),
  (pg_temp.k(41),2001,'Chrysler','Prowler',NULL,NULL,true),
  (pg_temp.k(42),1996,'Dodge','Viper RT/10','Viper','RT/10',true),
  (pg_temp.k(43),1997,'Dodge','Viper','Viper','GTS',true),
  (pg_temp.k(44),2007,'Dodge','Viper','Viper',NULL,true),
  (pg_temp.k(45),2013,'SRT','Viper','Viper',NULL,true),
  (pg_temp.k(46),2001,'Dodge','Viper GTS',NULL,NULL,true),
  (pg_temp.k(47),1996,'Dodge','Viper','Viper',NULL,false);
SELECT count(*) AS production_rows_before FROM public.vehicle_production_data \gset
\ir ../migrations/20261230011000_card_production_viper_prowler_years.sql
SELECT pg_temp.ok('29 model years land, one per make, model and year, and add up to the total each source prints',
  (SELECT count(*) = 29 AND count(DISTINCT (make,model,year)) = 29 AND sum(total_produced) FILTER (WHERE model='Viper') = 31956
     AND sum(total_produced) FILTER (WHERE model='Prowler') = 11702 AND count(rarity_level) = 0 AND count(source_url) = 29
     FROM public.vehicle_production_data WHERE verified_by='production-census-20261230')
  AND (SELECT count(*) = :production_rows_before + 29 FROM public.vehicle_production_data));
SELECT pg_temp.ok('the 2001 Prowler counts by badge: 1,408 for the Plymouth, 1,734 for the Chrysler',
  (SELECT array_agg(reported_count || ' ' || scope_status || ' ' || tier ORDER BY reported_count)
     FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(40),pg_temp.k(41)])) = '{1408 selected rare,1734 selected rare}'
  AND (SELECT reported_count = 1408 FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(40)])));
SELECT pg_temp.ok('a Viper reads its model year total; where a second table differs its number is shown beside it',
  (SELECT reported_count = 1887 AND scope_status = 'selected' AND uncertainty = 'reported' AND scope_label LIKE '%RT/10 721, GTS 1,166'
     FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(42)]))
  AND (SELECT reported_count = 1787 AND scope_status = 'selected' AND uncertainty = 'a second published table lists 1,788'
     FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(43)])));
SELECT pg_temp.ok('no count for a year with no production, an SRT badge or a private car',
  NOT EXISTS (SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(44),pg_temp.k(45),pg_temp.k(47)])));
SELECT pg_temp.ok('a car whose model family is unconfirmed sees the count as a reference with no tier',
  (SELECT scope_status = 'family_unconfirmed' AND tier IS NULL FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(46)])));
\ir ../migrations/20261230011000_card_production_viper_prowler_years.sql
SELECT pg_temp.ok('re-applying the file adds nothing', (SELECT count(*) = :production_rows_before + 29 FROM public.vehicle_production_data));
BEGIN;
\ir ../rollbacks/20261230011000_card_production_viper_prowler_years_down.sql
SELECT pg_temp.ok('the rollback removes the landed rows and their reviews, nothing else',
  (SELECT count(*) = :production_rows_before FROM public.vehicle_production_data)
  AND NOT EXISTS (SELECT FROM public.vehicle_card_production_evidence(ARRAY[pg_temp.k(40),pg_temp.k(42)])));
