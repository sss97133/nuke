-- Contract for 20261231002000_map_year_cell_reads_its_tile. scripts/ci/run-db-contracts.sh test_map_year_cell_reads_its_tile.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. with p_exact a sub-model's years and list read the names folded under its tile, no other tile of the family, and no
--      other family's cars when several families share the name;
--   2. every list row carries the whole cell's count and median, equal to treemap_years for the same label and year, on both
--      calls; the list ends at 200; a cell under 5 sales has a count and no median; no year means every year;
--   3. a label with no fold, and a family name without p_exact, answer row for row as before; a sub-model label without
--      p_exact lists its own names and not longer ones;
--   4. a car made private leaves the list at once; visitors can call both; twice changes nothing; the rollback restores both.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_ database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT lpad(i::text,32,'0')::uuid $$;
CREATE FUNCTION pg_temp.ok(what text, good boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF good IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;

CREATE TABLE public.model_name_decodes (brand text, model_key text, sub_model_key text, family_key text DEFAULT 'f');
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, make text, family text);
CREATE TABLE public.mv_treemap_outcomes (id uuid, brand_name text, model text, year int, source_name text, outcome text, sale_basis text,
  sold_amount numeric, bat_bids int, bat_watchers int);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, listing_title text, bat_listing_title text, sale_date date,
  mileage int, listing_url text, discovery_url text, primary_image_url text, vin text, is_public boolean DEFAULT true, deleted_at timestamptz);
INSERT INTO public.vehicles (id,year,make,model,listing_title) SELECT pg_temp.uid(i), 1967, 'Chevrolet', CASE WHEN i<=300 THEN 'Corvette' ELSE 'Corvette Convertible' END, 't'||i FROM generate_series(1,340) i;
INSERT INTO public.vehicles (id,year,make,model) VALUES (pg_temp.uid(401),1968,'Chevrolet','Corvette'), (pg_temp.uid(402),1968,'Chevrolet','Corvette'),
  (pg_temp.uid(501),1994,'Land Rover','Defender 90'), (pg_temp.uid(502),1994,'Land Rover','Defender 90 V8'), (pg_temp.uid(503),1994,'Land Rover','Defender 90 NAS'),
  (pg_temp.uid(601),1994,'Land Rover','Range Rover'), (pg_temp.uid(602),1994,'Land Rover','Range Rover LWB');
INSERT INTO public.mv_treemap_outcomes SELECT v.id, v.make, v.model, v.year, 'x', 'sold', 'reported', 1000*ltrim(replace(v.id::text,'-',''),'0')::int, NULL, NULL FROM public.vehicles v;
-- the same sale read twice (one row in the list, two in the cell), an offer without a price, a sale without a price
INSERT INTO public.vehicles (id,year,make,model,mileage) VALUES (pg_temp.uid(701),1967,'Chevrolet','Corvette',50), (pg_temp.uid(702),1967,'Chevrolet','Corvette',50),
  (pg_temp.uid(703),1967,'Chevrolet','Corvette',NULL), (pg_temp.uid(704),1967,'Chevrolet','Corvette',NULL);
INSERT INTO public.mv_treemap_outcomes VALUES (pg_temp.uid(701),'Chevrolet','Corvette',1967,'x','sold','reported',900000,NULL,NULL),
  (pg_temp.uid(702),'Chevrolet',' Corvette',1967,'x','sold','reported',900000,NULL,NULL),
  (pg_temp.uid(703),'Chevrolet','Corvette',1967,'x','not_sold',NULL,NULL,NULL,NULL), (pg_temp.uid(704),'Chevrolet','Corvette',1967,'x','sold','reported',NULL,NULL,NULL);
-- the Corvette tile: "Corvette 427 Coupe" folds under it; "Corvette Convertible" is its own tile here
INSERT INTO public.vehicles (id,year,make,model) SELECT pg_temp.uid(i),1967,'Chevrolet','Corvette 427 Coupe' FROM generate_series(801,806) i;
INSERT INTO public.mv_treemap_outcomes SELECT v.id, v.make, v.model, v.year, 'x', 'sold', 'reported', 5000, NULL, NULL FROM public.vehicles v WHERE v.model='Corvette 427 Coupe';
INSERT INTO public.model_name_decodes VALUES ('Chevrolet','corvette','corvette'), ('Chevrolet','corvette 427 coupe','corvette'), ('Chevrolet','corvette convertible','corvette convertible');
INSERT INTO public.mv_model_family_names VALUES ('chevrolet','corvette 427 coupe','Chevrolet','Corvette'), ('chevrolet','corvette','Chevrolet','Corvette'), ('chevrolet','corvette convertible','Chevrolet','Corvette'),
  ('land rover','defender 90','Land Rover','Defender'), ('land rover','defender 90 v8','Land Rover','Defender'), ('land rover','defender 90 nas','Land Rover','Defender'),
  ('land rover','range rover','Land Rover','Range Rover'), ('land rover','range rover lwb','Land Rover','Range Rover');
INSERT INTO public.model_name_decodes VALUES ('Land Rover','defender 90','defender 90'), ('Land Rover','defender 90 v8','defender 90'), ('Land Rover','defender 90 nas','defender 90 nas');

\ir ../migrations/20261213125100_treemap_years_fold_key_only.sql
\ir ../rollbacks/20261231002000_map_year_cell_reads_its_tile_down.sql
-- "SS" is a tile in three families. The bare name belongs to the SS sedan's.
INSERT INTO public.vehicles (id,year,make,model) VALUES (pg_temp.uid(901),2014,'Chevrolet','SS'), (pg_temp.uid(902),2014,'Chevrolet','SS Sedan'),
  (pg_temp.uid(903),2014,'Chevrolet','Nova SS'), (pg_temp.uid(904),2014,'Chevrolet','Malibu SS'), (pg_temp.uid(905),2014,'Chevrolet','Nova LTZ'), (pg_temp.uid(906),2014,'Chevrolet','Malibu LTZ');
INSERT INTO public.mv_treemap_outcomes SELECT v.id, v.make, v.model, v.year, 'x', 'sold', 'reported', 5000, NULL, NULL FROM public.vehicles v WHERE v.year=2014;
INSERT INTO public.model_name_decodes VALUES ('Chevrolet','ss','ss','ss sedan'), ('Chevrolet','ss sedan','ss','ss sedan'), ('Chevrolet','nova ss','ss','nova'), ('Chevrolet','malibu ss','ss','malibu'),
  ('Chevrolet','nova ltz','ltz','nova'), ('Chevrolet','malibu ltz','ltz','malibu');
CREATE TEMP TABLE before AS SELECT k.*, (SELECT jsonb_agg(to_jsonb(s)) FROM public.treemap_sales(k.mk,k.md,k.y,k.ex) s) l FROM (VALUES
  ('Chevrolet','Corvette',1967,true), ('Chevrolet','Corvette',1967,false), ('Chevrolet','Corvette',1968,true), ('Chevrolet','Corvette',NULL,true),
  ('chevrolet','corvette convertible',1967,true), ('Land Rover','Range Rover',1994,false), ('Land Rover','Defender 90',1994,true),
  ('Land Rover','Defender 90',1994,false), ('Nobody','Nothing',1990,true)) k(mk,md,y,ex);
CREATE TEMP TABLE before_years AS SELECT b.mk, b.md, b.ex, (SELECT jsonb_agg(to_jsonb(t)) FROM public.treemap_years(NULL,b.mk,b.md,b.ex) t) l FROM (SELECT DISTINCT mk, md, ex FROM before) b;
CREATE FUNCTION pg_temp.moved(md text, ex boolean) RETURNS boolean LANGUAGE sql AS $$ SELECT (md, ex) IN (('Corvette',true), ('Defender 90',true)) $$;
SELECT pg_temp.ok('before: the exact year holds only the bare name', (SELECT count = 302 FROM public.treemap_years(NULL,'Chevrolet','Corvette',true) WHERE name='1967'));
SELECT pg_temp.ok('before: the sub-model list also held another tile', (SELECT jsonb_array_length(l) FROM before WHERE md='Defender 90' AND NOT ex) = 3);

\ir ../migrations/20261231002000_map_year_cell_reads_its_tile.sql

SELECT pg_temp.ok('the years add up to the tile''s names, and only those', (SELECT sum(count) = 310 FROM public.treemap_years(NULL,'Chevrolet','Corvette',true))
  AND (SELECT sum(count) = 40 FROM public.treemap_years(NULL,'Chevrolet','Corvette Convertible',true))
  AND (SELECT sum(count) = 2 FROM public.treemap_years(NULL,'Land Rover','Defender 90',true)));
SELECT pg_temp.ok('a key shared by families reads the family of the bare name, in the years and the list',
  (SELECT sum(count) = 2 FROM public.treemap_years(NULL,'Chevrolet','SS',true)) AND (SELECT array_agg(model ORDER BY model) = ARRAY['SS','SS Sedan'] AND min(cell_count) = 2 FROM public.treemap_sales('Chevrolet','SS',2014,true)));
SELECT pg_temp.ok('and none when no family holds the bare name: never another car', NOT EXISTS (SELECT FROM public.treemap_years(NULL,'Chevrolet','LTZ',true))
  AND NOT EXISTS (SELECT FROM public.treemap_sales('Chevrolet','LTZ',2014,true)));
SELECT pg_temp.ok('years without a fold, and family years, are as before', NOT EXISTS (SELECT FROM before_years b WHERE NOT pg_temp.moved(b.md,b.ex)
  AND b.l IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(t)) FROM public.treemap_years(NULL,b.mk,b.md,b.ex) t)));
SELECT pg_temp.ok('the list is the same list', NOT EXISTS (SELECT FROM before b WHERE NOT pg_temp.moved(b.md,b.ex) AND NOT (b.md='Defender 90' AND NOT b.ex)
  AND b.l IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(s) - 'cell_count' - 'cell_median') FROM public.treemap_sales(b.mk,b.md,b.y,b.ex) s)));
SELECT pg_temp.ok('200 rows, and the cell is all 308 with its own median', (SELECT count(*) = 200 AND min(cell_count) = 308 AND max(cell_count) = 308
  AND min(cell_median) = max(cell_median) AND min(cell_median) <> percentile_cont(0.5) WITHIN GROUP (ORDER BY sold_amount)
  FROM public.treemap_sales('Chevrolet','Corvette',1967,true)));
SELECT pg_temp.ok('the cell is treemap_years'' cell, exact and family', NOT EXISTS (SELECT FROM before b
  CROSS JOIN LATERAL public.treemap_sales(b.mk,b.md,b.y,b.ex) s LEFT JOIN LATERAL (SELECT * FROM public.treemap_years(NULL,b.mk,b.md,b.ex) q WHERE q.name=b.y::text) t ON true
  WHERE b.y IS NOT NULL AND (s.cell_count, s.cell_median) IS DISTINCT FROM (t.count, t.median_price)));
SELECT pg_temp.ok('under 5 sales: a count and no median', (SELECT count(*) = 2 AND min(cell_count) = 2 AND count(cell_median) = 0 FROM public.treemap_sales('Chevrolet','Corvette',1968,true)));
SELECT pg_temp.ok('no year is every year', (SELECT min(cell_count) = 310 FROM public.treemap_sales('Chevrolet','Corvette',NULL,true)));
SELECT pg_temp.ok('a sub-model lists its own names', (SELECT array_agg(model ORDER BY model) = ARRAY['Defender 90','Defender 90 V8'] AND min(cell_count) = 2 FROM public.treemap_sales('Land Rover','Defender 90',1994)));
SELECT pg_temp.ok('a sale read twice is one row', (SELECT count(*) = 1 FROM public.treemap_sales('Chevrolet','Corvette',1967,true) WHERE sold_amount = 900000));

ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY p ON public.vehicles FOR SELECT USING (is_public);
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.uid(401);
GRANT USAGE ON SCHEMA public TO anon;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon;
SET ROLE anon;
DO $$ BEGIN IF (SELECT count(*) FROM public.treemap_sales('Chevrolet','Corvette',1968,true)) <> 1 THEN RAISE EXCEPTION 'FAILED: a private car stayed in the list'; END IF; END $$;
RESET ROLE;
UPDATE public.vehicles SET is_public = true WHERE id = pg_temp.uid(401);

\ir ../migrations/20261231002000_map_year_cell_reads_its_tile.sql
SELECT pg_temp.ok('applying it twice changes nothing', (SELECT count(*) = 200 AND min(cell_count) = 308 FROM public.treemap_sales('Chevrolet','Corvette',1967,true))
  AND has_function_privilege('anon','public.treemap_sales(text,text,integer,boolean)','EXECUTE') AND has_function_privilege('anon','public.treemap_years(text,text,text,boolean)','EXECUTE'));
\ir ../rollbacks/20261231002000_map_year_cell_reads_its_tile_down.sql
SELECT pg_temp.ok('the rollback restores the old answers', NOT EXISTS (SELECT FROM before b
  WHERE b.l IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(s)) FROM public.treemap_sales(b.mk,b.md,b.y,b.ex) s))
  AND has_function_privilege('anon','public.treemap_sales(text,text,integer,boolean)','EXECUTE'));
SELECT pg_temp.ok('and the old years', NOT EXISTS (SELECT FROM before_years b WHERE b.l IS DISTINCT FROM (SELECT jsonb_agg(to_jsonb(t)) FROM public.treemap_years(NULL,b.mk,b.md,b.ex) t)));
