-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_map_stored_photo -f supabase/sql/test_map_listing_stored_photo.sql
-- Proves 20261230235900_map_listing_stored_photo.sql on production's map_listing_cohort body, as anon: a stored photo proven on
-- the car's own listing reaches its card; an upload, a sensitive or gate-refused photo, an unproven one, and a pin on
-- another listing stay without; an external photo keeps working. The proof and the gate are stand-ins here (each has its
-- own contract in test_gallery_stored_listing_photo.sql); the geography readers are stand-ins too.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: stand-in matches production, which has no foreign key on this column (pg_constraint, 2026-12-30)
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, listing_url text, asking_price numeric,
  primary_image_url text, is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid, status text, listing_kind text);
CREATE TABLE public.vehicle_images_public (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), thumbnail_url text,
  medium_url text, image_url text, source_url text, is_external boolean, user_id uuid, is_sensitive boolean, eligible boolean, proven boolean);
CREATE TABLE public.us_states (usps text PRIMARY KEY, name text);
CREATE TABLE public.us_county_boundaries (fips text PRIMARY KEY, name text);
CREATE TABLE public.map_listing_walk (singleton boolean PRIMARY KEY, updated_at timestamptz);
CREATE TABLE public.pins (id uuid PRIMARY KEY REFERENCES public.vehicles(id), listing_url text, state text, county_fips text, zip text, posted_at timestamptz);
INSERT INTO public.us_states VALUES ('OK','Oklahoma');
INSERT INTO public.map_listing_walk VALUES (true, '2026-12-30 12:00Z');
CREATE FUNCTION public.map_listing_members(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz)
  RETURNS SETOF public.pins LANGUAGE sql STABLE AS $$ SELECT * FROM public.pins $$;
CREATE FUNCTION public.map_listing_coverage_ready(text,integer,integer) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT ($1).eligible $$;
CREATE OR REPLACE FUNCTION public.map_listing_url_key(p_url text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE STRICT
AS $function$
  SELECT regexp_replace(regexp_replace(btrim(p_url),'^https?://(www\.)?','','i'), '/+$','')
$function$;
CREATE OR REPLACE FUNCTION public.map_listing_cohort(p_state text DEFAULT NULL::text, p_county text DEFAULT NULL::text, p_zip text DEFAULT NULL::text, p_city text DEFAULT NULL::text, p_make text DEFAULT NULL::text, p_body text DEFAULT NULL::text, p_year_min integer DEFAULT NULL::integer, p_year_max integer DEFAULT NULL::integer, p_posted_from timestamp with time zone DEFAULT NULL::timestamp with time zone, p_posted_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_limit integer DEFAULT 24, p_offset integer DEFAULT 0, p_coarse_only boolean DEFAULT false, p_vehicle_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET plan_cache_mode TO 'force_custom_plan'
AS $function$
DECLARE answer jsonb; lim integer:=least(greatest(coalesce(p_limit,24),0),60); off_n integer:=greatest(coalesce(p_offset,0),0);
  lvl text:=CASE WHEN p_city IS NOT NULL OR p_zip IS NOT NULL THEN NULL WHEN p_county IS NOT NULL THEN 'zip'
                WHEN p_state IS NOT NULL THEN 'county' ELSE 'state' END;
BEGIN
  IF cardinality(p_vehicle_ids)>500 OR p_state IS NOT NULL AND NOT EXISTS(SELECT FROM public.us_states s WHERE s.usps=upper(btrim(p_state)) OR lower(s.name)=lower(btrim(p_state)))
    OR p_county IS NOT NULL AND p_county !~ '^[0-9]{5}$' OR p_zip IS NOT NULL AND p_zip !~ '^[0-9]{5}$'
    OR p_city IS NOT NULL AND p_state IS NULL OR p_body IS NOT NULL AND lower(btrim(p_body))<>'truck'
    OR p_year_min>p_year_max OR p_posted_before<=p_posted_from THEN
    RAISE EXCEPTION 'invalid map geography, body, year range or posting window' USING ERRCODE='22023';
  END IF;
  WITH members AS NOT MATERIALIZED (
    SELECT m.*,CASE lvl WHEN 'state' THEN m.state WHEN 'county' THEN m.county_fips WHEN 'zip' THEN m.zip END AS area
    FROM public.map_listing_members(p_state,p_county,p_zip,p_city,p_make,p_body,p_year_min,p_year_max,p_posted_from,p_posted_before) m
  ), requested AS NOT MATERIALIZED (
    SELECT * FROM members WHERE (p_coarse_only IS NOT TRUE OR (lvl IS NOT NULL AND area IS NULL)) AND (p_vehicle_ids IS NULL OR id=ANY(p_vehicle_ids))
  ), bins AS MATERIALIZED (
    SELECT area,count(*) AS n FROM requested GROUP BY area
  ), totals AS (
    SELECT coalesce(sum(n),0)::bigint AS n,coalesce(sum(n) FILTER(WHERE area IS NULL),0)::bigint AS coarse FROM bins
  ), page AS MATERIALIZED (
    SELECT * FROM requested ORDER BY posted_at DESC NULLS LAST,id LIMIT lim OFFSET off_n
  ), cards AS (
    SELECT p.*,v.year,v.make,v.model,CASE WHEN public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)
      THEN v.asking_price END AS asking_price,photo.url AS primary_image_url
    FROM page p JOIN public.vehicles v ON v.id=p.id AND v.is_public AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND coalesce(v.status,'') NOT IN ('deleted','merged','rejected','duplicate') AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    LEFT JOIN LATERAL (
      SELECT coalesce(nullif(i.thumbnail_url,''),nullif(i.medium_url,''),i.image_url) AS url
      FROM public.vehicle_images_public i WHERE i.vehicle_id=p.id AND i.is_external IS TRUE
        AND i.user_id IS NULL AND i.is_sensitive IS NOT TRUE AND i.image_url ~* '^https://'
        AND (public.map_listing_url_key(i.source_url)=public.map_listing_url_key(p.listing_url)
          OR (i.source_url IS NULL AND i.image_url=v.primary_image_url AND public.map_listing_url_key(v.listing_url)=public.map_listing_url_key(p.listing_url)))
        AND public.vehicle_image_gallery_eligible(i) IS TRUE
      ORDER BY (i.image_url=v.primary_image_url) DESC NULLS LAST,i.id LIMIT 1
    ) photo ON true
  )
  SELECT jsonb_build_object('total',t.n,'coarse_count',CASE WHEN lvl IS NULL AND p_coarse_only IS NOT TRUE THEN 0 ELSE t.coarse END,
    'area_level',CASE WHEN p_coarse_only IS NOT TRUE THEN lvl END,
    'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('key',b.area,'label',coalesce(st.name,ct.name,b.area),'count',b.n) ORDER BY b.area)
      FROM bins b LEFT JOIN public.us_states st ON lvl='state' AND st.usps=b.area
      LEFT JOIN public.us_county_boundaries ct ON lvl='county' AND ct.fips=b.area WHERE b.area IS NOT NULL),'[]'::jsonb),
    'vehicles',coalesce((SELECT jsonb_agg(to_jsonb(c)-'area' ORDER BY c.posted_at DESC NULLS LAST,c.id) FROM cards c),'[]'::jsonb),
    'next_offset',CASE WHEN lim>0 AND off_n::bigint+lim<t.n THEN off_n::bigint+lim END,
    'coverage_ready',public.map_listing_coverage_ready(p_make,p_year_min,p_year_max),'as_of',w.updated_at)
  INTO answer FROM totals t CROSS JOIN public.map_listing_walk w WHERE w.singleton;
  RETURN answer;
END $function$;
REVOKE ALL ON FUNCTION public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.map_listing_cohort(text,text,text,text,text,text,integer,integer,timestamptz,timestamptz,integer,integer,boolean,uuid[]) TO anon;

CREATE TABLE cases (n int PRIMARY KEY, what text, before boolean, after boolean);
CREATE FUNCTION add_case(n int, what text, before boolean, after boolean, img jsonb DEFAULT '{}', pin text DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v uuid := ('a0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid; u text := 'https://www.facebook.com/marketplace/item/' || n || '/'; BEGIN
  INSERT INTO public.vehicles (id, year, make, model, listing_url) VALUES (v, 1990, 'Ford', 'F-150', u);
  INSERT INTO public.pins VALUES (v, coalesce(pin, u), 'OK', NULL, NULL, now());
  INSERT INTO public.vehicle_images_public SELECT * FROM jsonb_populate_record(NULL::public.vehicle_images_public,
    jsonb_build_object('id', v, 'vehicle_id', v, 'image_url', 'https://storage.test/' || n || '.jpg', 'source_url', 'https://cdn.test/' || n || '.jpg',
      'is_external', false, 'eligible', true, 'proven', true) || img);
  INSERT INTO cases VALUES (n, what, before, after); END $$;
SELECT add_case(1, 'stored photo proven on the car''s listing', false, true);
SELECT add_case(2, 'stored photo with no proof', false, false, '{"proven":false}');
SELECT add_case(3, 'a person''s upload', false, false, '{"user_id":"b0000000-0000-0000-0000-000000000001"}');
SELECT add_case(4, 'sensitive', false, false, '{"is_sensitive":true}');
SELECT add_case(5, 'refused by the gallery gate', false, false, '{"eligible":false}');
SELECT add_case(6, 'pin is another listing', false, false, '{}', 'https://market.test/other');
SELECT add_case(7, 'external flag unknown', false, false, '{"is_external":null}');
SELECT add_case(8, 'not https', false, false, '{"image_url":"file:///tmp/8.jpg"}');
SELECT add_case(9, 'external photo from the listing page', true, true,
  '{"is_external":true,"proven":false,"source_url":"https://facebook.com/marketplace/item/9"}');
SELECT add_case(10, 'external photo from another page', false, false, '{"is_external":true,"proven":true,"source_url":"https://market.test/other"}');

CREATE FUNCTION check_cases(is_after boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; got jsonb; BEGIN
  SET LOCAL ROLE anon;
  got := public.map_listing_cohort(p_state => 'OK', p_limit => 60);
  RESET ROLE;
  IF jsonb_array_length(got->'vehicles') <> 10 OR (got->>'total')::int <> 10 THEN RAISE EXCEPTION 'the card count moved: %', got->'total'; END IF;
  FOR r IN SELECT c.*, x->>'primary_image_url' AS url FROM cases c
    JOIN jsonb_array_elements(got->'vehicles') x ON right(x->>'id', 12)::int = c.n LOOP
    IF (r.url IS NOT NULL) <> (CASE WHEN is_after THEN r.after ELSE r.before END) THEN
      RAISE EXCEPTION 'case % (%), after=%: photo %', r.n, r.what, is_after, r.url; END IF;
  END LOOP; END $$;
SELECT check_cases(false);
-- without the proof function the migration stops (the error printed here is expected)
\set ON_ERROR_STOP off
\ir ../migrations/20261230235900_map_listing_stored_photo.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT check_cases(false);
CREATE FUNCTION public.stored_photo_on_vehicle_listing(uuid) RETURNS boolean LANGUAGE sql STABLE
  AS $$ SELECT proven FROM public.vehicle_images_public WHERE id = $1 $$;
\ir ../migrations/20261230235900_map_listing_stored_photo.sql
SELECT check_cases(true);
\ir ../migrations/20261230235900_map_listing_stored_photo.sql
SELECT check_cases(true);
\ir revert_20261230235900_map_listing_stored_photo.sql
SELECT check_cases(false);
\echo PASS map_listing_stored_photo
