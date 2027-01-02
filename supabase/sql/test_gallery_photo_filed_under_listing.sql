-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_filed_photo -f supabase/sql/test_gallery_photo_filed_under_listing.sql
-- Proves 20261231004700_gallery_photo_filed_under_listing.sql through both vehicle_image_gallery_eligible overloads, as
-- anon: a photo the importer filed under the id of its vehicle's own listing becomes visible. A person's upload, a file a
-- signed-in account put at the same path, another listing's or another vehicle's file, a listing with no event, a private,
-- deleted or merged vehicle, and a rejected, sensitive, redacted, duplicate or plate-withheld photo stay hidden. The
-- address proof of 20261230234700 is unchanged, a visitor still cannot read storage.objects, a second run is a no-op, a
-- drifted body stops the migration, and the revert restores all three bodies. Bodies are production's (2026-12-30).
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.role', true), '') $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
CREATE TYPE public.vision_gate_status AS ENUM ('pending','approved','rejected_personal','rejected_misattributed','review_needed');
CREATE TYPE public.content_approval_status AS ENUM ('pending','approved','auto_approved','rejected');
CREATE TYPE public.content_redaction_level AS ENUM ('none','partial','full');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id int PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_listing_id text);
CREATE SCHEMA storage;
CREATE TABLE storage.objects (bucket_id text, name text, owner uuid, owner_id text, UNIQUE (bucket_id, name));
-- the three keys below are production's
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT, user_id uuid, image_url text, source text,
  source_url text, is_external boolean, is_document boolean, is_duplicate boolean, is_superseded boolean,
  is_sensitive boolean, image_vehicle_match_status text, vision_gate_status public.vision_gate_status, is_approved boolean,
  approval_status public.content_approval_status, verification_status text, redaction_level public.content_redaction_level,
  exif_data jsonb, storage_path text);
CREATE VIEW public.vehicle_images_public WITH (security_invoker=true) AS SELECT * FROM public.vehicle_images;
CREATE TABLE public.marketplace_listings (id int PRIMARY KEY,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE SET NULL, url text, image_url text, all_images text[]);
ALTER TABLE public.marketplace_listings ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.photo_extracted_fields (image_id uuid REFERENCES public.vehicle_images(id) ON DELETE CASCADE,
  field_name text, value text);
CREATE TABLE public.image_privacy_rules (field_name text, applies_to text, min_alnum int, enabled boolean);
INSERT INTO public.image_privacy_rules VALUES ('license_plate','custody',4,true);
GRANT SELECT ON public.vehicles, public.vehicle_images, public.vehicle_images_public, public.marketplace_listings TO anon;
CREATE FUNCTION public.vehicle_viewer_tied(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
-- no row below reaches the BaT branch
CREATE FUNCTION public.bat_pending_image_has_listing(uuid, jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.bat_pending_image_listing_by_id(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;

CREATE OR REPLACE FUNCTION public.image_stage_custody_external(p_is_external boolean, p_user_id uuid, p_source text, p_exif jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  select case
    when p_is_external is not true then false
    -- the owner's own cached Photos preview (20261115182056): is_external records that the original is not held, not
    -- that the photo is someone else's
    when p_user_id is not null and p_source = 'iphoto'
         and p_exif -> 'source_rendition' ->> 'contract' = 'photos_cached_preview_v1' then false
    else true
  end $function$
;

CREATE OR REPLACE FUNCTION public.vehicle_image_privacy_withheld(p_image_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER COST 50
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT CASE
    WHEN (SELECT auth.role()) = 'service_role' THEN false
    -- no viewer: a direct database session (cron, a job's trigger, a stored fold) carries no request claims and is not
    -- PostgREST's authenticator
    WHEN (SELECT auth.role()) IS NULL AND session_user <> 'authenticator' THEN false
    ELSE EXISTS (
      SELECT 1
      FROM public.photo_extracted_fields f
      JOIN public.image_privacy_rules r
        ON r.field_name = f.field_name AND r.enabled AND r.applies_to = 'custody'
      JOIN public.vehicle_images i ON i.id = f.image_id
      WHERE f.image_id = p_image_id
        AND length(regexp_replace(upper(f.value), '[^A-Z0-9]', '', 'g')) >= r.min_alnum
        AND NOT public.image_stage_custody_external(i.is_external, i.user_id, i.source, i.exif_data)
        AND (i.user_id = (SELECT auth.uid())) IS NOT TRUE
        AND NOT public.vehicle_viewer_tied(i.vehicle_id))
  END
$function$
;

CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  SELECT
    coalesce(($1).is_document,false)=false
    AND coalesce(($1).is_duplicate,false)=false
    AND coalesce(($1).is_superseded,false)=false
    AND nullif(btrim(($1).image_url),'') IS NOT NULL
    AND ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND (($1).source IS NULL OR ($1).source <> 'e2e_test')
    AND coalesce(($1).image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
    AND CASE
      WHEN ($1).vision_gate_status IS NULL OR ($1).vision_gate_status::text='approved' THEN true
      WHEN ($1).vision_gate_status::text='pending' THEN
        coalesce(($1).is_sensitive,false)=false
        AND (
          (
            coalesce(($1).source='bat_import',false)
            AND ($1).is_external IS TRUE
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text IN ('approved','auto_approved'),false)
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://(www\.)?bringatrailer\.com/wp-content/uploads/'
            AND public.bat_pending_image_has_listing(($1).vehicle_id, ($1).exif_data)
          )
          OR (
            -- listing capture: a photo taken from a public web listing by an extractor, never an upload
            coalesce(($1).source='bat_import',false)=false
            AND ($1).is_external IS TRUE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
          )
        )
      ELSE false
    END
    -- privacy rule rows (image_privacy_rules): a custody photo with a keyed private reading, for a viewer who is
    -- neither its uploader nor tied to its vehicle
    AND NOT public.vehicle_image_privacy_withheld(($1).id);
$function$
;

CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images_public)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  SELECT
    coalesce(($1).is_document,false)=false
    AND coalesce(($1).is_duplicate,false)=false
    AND coalesce(($1).is_superseded,false)=false
    AND nullif(btrim(($1).image_url),'') IS NOT NULL
    AND ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND (($1).source IS NULL OR ($1).source <> 'e2e_test')
    AND coalesce(($1).image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
    AND CASE
      WHEN ($1).vision_gate_status IS NULL OR ($1).vision_gate_status::text='approved' THEN true
      WHEN ($1).vision_gate_status::text='pending' THEN
        coalesce(($1).is_sensitive,false)=false
        AND (
          (
            coalesce(($1).source='bat_import',false)
            AND ($1).is_external IS TRUE
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text IN ('approved','auto_approved'),false)
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://(www\.)?bringatrailer\.com/wp-content/uploads/'
            AND public.bat_pending_image_listing_by_id(($1).id)
          )
          OR (
            -- listing capture: a photo taken from a public web listing by an extractor, never an upload
            coalesce(($1).source='bat_import',false)=false
            AND ($1).is_external IS TRUE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
          )
        )
      ELSE false
    END
    -- privacy rule rows (image_privacy_rules): a custody photo with a keyed private reading, for a viewer who is
    -- neither its uploader nor tied to its vehicle
    AND NOT public.vehicle_image_privacy_withheld(($1).id);
$function$
;

-- 1 is the listed car; 2 another car with its own listing; 3 private; 4 deleted; 5 merged; 6 listed, but no event
INSERT INTO public.vehicles
SELECT ('a0000000-0000-0000-0000-00000000000' || n)::uuid, n <> 3,
       'https://www.facebook.com/marketplace/item/' || n || n || CASE WHEN n = 2 THEN '/' ELSE '' END,
       CASE WHEN n = 4 THEN now() END, CASE WHEN n = 5 THEN 'a0000000-0000-0000-0000-000000000001'::uuid END
FROM generate_series(1, 6) n;
INSERT INTO public.vehicle_events
SELECT n, ('a0000000-0000-0000-0000-00000000000' || n)::uuid, 'facebook_marketplace', n || '' || n FROM generate_series(1, 5) n;
INSERT INTO public.vehicle_events VALUES (12, 'a0000000-0000-0000-0000-000000000001', 'craigslist', '12');
INSERT INTO public.marketplace_listings VALUES (1, 'a0000000-0000-0000-0000-000000000001',
  'https://www.facebook.com/marketplace/item/11/', 'https://cdn.example/lead.jpg', NULL);

CREATE TABLE cases (n int PRIMARY KEY, what text, shown_before boolean, shown_after boolean);
-- a case is the importer's row for car v and listing l, with a patch; its object is stored without an owner unless said otherwise
CREATE FUNCTION add_case(k int, what text, before boolean, after boolean, v int DEFAULT 1, l text DEFAULT '11',
  patch jsonb DEFAULT '{}', folder int DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO cases VALUES (k, what, before, after);
  INSERT INTO storage.objects VALUES ('vehicle-images',
    'a0000000-0000-0000-0000-00000000000' || coalesce(folder, v) || '/facebook_marketplace/' || l || '.jpg', NULL, NULL) ON CONFLICT DO NOTHING;
  INSERT INTO public.vehicle_images
  SELECT r.* FROM (SELECT f.path, 'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/' || f.path AS url
        FROM (SELECT 'vehicle-images/a0000000-0000-0000-0000-00000000000' || coalesce(folder, v) || '/facebook_marketplace/' || l || '.jpg' AS path) f) p,
  LATERAL jsonb_populate_record(NULL::public.vehicle_images, jsonb_build_object(
    'id', ('c0000000-0000-0000-0000-' || lpad(k::text, 12, '0')), 'vehicle_id', 'a0000000-0000-0000-0000-00000000000' || v,
    'storage_path', p.path, 'image_url', p.url, 'source_url', p.url,
    'source', 'facebook_marketplace', 'is_external', false, 'is_sensitive', false, 'is_duplicate', false,
    'vision_gate_status', 'pending', 'is_approved', true, 'approval_status', 'auto_approved',
    'verification_status', 'approved', 'redaction_level', 'none') || patch) r $$;
SELECT add_case(1, 'filed under the car''s own listing', false, true);
SELECT add_case(2, 'the same, listing address with a trailing slash', false, true, 2, '22');
SELECT add_case(3, 'external_import photo whose address is on the listing (unchanged)', true, true, 1, '11',
  '{"source":"external_import","source_url":"https://cdn.example/lead.jpg"}');
SELECT add_case(10, 'a person''s own upload', false, false, 1, '11', '{"user_id":"d0000000-0000-0000-0000-000000000001"}');
SELECT add_case(11, 'filed under another listing''s id', false, false, 1, '99');
SELECT add_case(12, 'filed under a listing of another platform', false, false, 1, '12');
SELECT add_case(13, 'filed in another car''s folder', false, false, 1, '11', '{}', 2);
SELECT add_case(14, 'another car''s listing in this car''s folder', false, false, 1, '22');
SELECT add_case(15, 'private car', false, false, 3, '33');
SELECT add_case(16, 'deleted car', false, false, 4, '44');
SELECT add_case(17, 'merged car', false, false, 5, '55');
SELECT add_case(18, 'the car has no event for the listing', false, false, 6, '66');
SELECT add_case(19, 'address is not the filed object', false, false, 1, '11', '{"image_url":"https://cdn.example/else.jpg"}');
SELECT add_case(20, 'no storage path', false, false, 1, '11', '{"storage_path":null}');
SELECT add_case(21, 'path without its bucket (an older importer)', false, false, 1, '11',
  '{"storage_path":"a0000000-0000-0000-0000-000000000001/facebook_marketplace/11.jpg"}');
SELECT add_case(22, 'another source at the same path', false, false, 1, '11', '{"source":"user_upload"}');
SELECT add_case(23, 'the same path under external_import, no listing address', false, false, 1, '11', '{"source":"external_import"}');
SELECT add_case(30, 'rejected by approval', false, false, 1, '11', '{"approval_status":"rejected"}');
SELECT add_case(31, 'rejected as personal', false, false, 1, '11', '{"vision_gate_status":"rejected_personal"}');
SELECT add_case(32, 'not approved', false, false, 1, '11', '{"is_approved":false}');
SELECT add_case(33, 'sensitive', false, false, 1, '11', '{"is_sensitive":true}');
SELECT add_case(34, 'redacted', false, false, 1, '11', '{"redaction_level":"partial"}');
SELECT add_case(35, 'duplicate', false, false, 1, '11', '{"is_duplicate":true}');
SELECT add_case(36, 'a photo with a private reading', false, false);
INSERT INTO public.photo_extracted_fields VALUES ('c0000000-0000-0000-0000-000000000036','license_plate','ABC 1234');
GRANT SELECT ON cases TO anon;

CREATE FUNCTION check_cases(after boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; seen int := 0;
BEGIN
  FOR r IN SELECT c.n, c.what, CASE WHEN after THEN c.shown_after ELSE c.shown_before END want,
                  public.vehicle_image_gallery_eligible(t) base, public.vehicle_image_gallery_eligible(p) pub
           FROM cases c JOIN public.vehicle_images t ON right(t.id::text, 12)::int = c.n
           JOIN public.vehicle_images_public p ON p.id = t.id LOOP
    seen := seen + 1;
    IF (r.base IS TRUE) <> r.want OR (r.pub IS TRUE) <> r.want THEN
      RAISE EXCEPTION 'case % (%): want %, table %, view %', r.n, r.what, r.want, r.base, r.pub;
    END IF;
  END LOOP;
  IF seen <> 24 THEN RAISE EXCEPTION 'checked % cases, expected 24', seen; END IF;
END $$;
\ir ../migrations/20261230234700_gallery_stored_listing_photo.sql
CREATE FUNCTION bodies() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(md5(pg_get_functiondef(f)), ',' ORDER BY f::text) FROM unnest(ARRAY[
    'public.stored_photo_on_vehicle_listing(uuid)'::regprocedure,
    'public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
    'public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure]) f $$;

CREATE TABLE prior_bodies AS SELECT bodies() b;
SET test.role = 'anon';
SET ROLE anon; SELECT check_cases(false); RESET ROLE;

\ir ../migrations/20261231004700_gallery_photo_filed_under_listing.sql
SET ROLE anon; SELECT check_cases(true); RESET ROLE;
\ir ../migrations/20261231004700_gallery_photo_filed_under_listing.sql
SET ROLE anon; SELECT check_cases(true); RESET ROLE;
DO $$ BEGIN
  IF has_schema_privilege('anon', 'storage', 'USAGE') OR has_table_privilege('anon', 'storage.objects', 'SELECT') THEN
    RAISE EXCEPTION 'anon can read storage.objects'; END IF;
END $$;

-- any signed-in account may upload to any path of this bucket: storage names it as owner, and the proof fails
DO $$ DECLARE one constant uuid := 'c0000000-0000-0000-0000-000000000001'; BEGIN
  UPDATE storage.objects SET owner_id = 'd0000000-0000-0000-0000-000000000001' WHERE name LIKE '%01/facebook_marketplace/11.jpg';
  IF public.stored_photo_on_vehicle_listing(one) THEN RAISE EXCEPTION 'a file with an owner_id was accepted'; END IF;
  UPDATE storage.objects SET owner_id = NULL, owner = 'd0000000-0000-0000-0000-000000000001' WHERE name LIKE '%01/facebook_marketplace/11.jpg';
  IF public.stored_photo_on_vehicle_listing(one) THEN RAISE EXCEPTION 'a file with an owner was accepted'; END IF;
  DELETE FROM storage.objects WHERE name LIKE '%01/facebook_marketplace/11.jpg';
  IF public.stored_photo_on_vehicle_listing(one) THEN RAISE EXCEPTION 'a missing file was accepted'; END IF;
  INSERT INTO storage.objects VALUES ('vehicle-images', 'a0000000-0000-0000-0000-000000000001/facebook_marketplace/11.jpg', NULL, NULL);
END $$;

-- the planner still inlines the gate, so a reader pays only for the columns it tests
DO $$ DECLARE line text; plan text := ''; BEGIN
  FOR line IN EXECUTE 'EXPLAIN (VERBOSE) SELECT id FROM public.vehicle_images_public p WHERE public.vehicle_image_gallery_eligible(p)' LOOP
    plan := plan || line; END LOOP;
  IF plan LIKE '%vehicle_image_gallery_eligible%' OR plan NOT LIKE '%stored_photo_on_vehicle_listing%' THEN
    RAISE EXCEPTION 'gate no longer inlines: %', plan; END IF;
END $$;

\ir revert_20261231004700_gallery_photo_filed_under_listing.sql
DO $$ BEGIN
  IF bodies() IS DISTINCT FROM (SELECT b FROM prior_bodies) THEN RAISE EXCEPTION 'revert did not restore the bodies'; END IF;
END $$;
SET ROLE anon; SELECT check_cases(false); RESET ROLE;

-- a drifted body stops the migration, proof function included (the errors printed here are expected)
CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE drifted AS SELECT bodies() b;
\set ON_ERROR_STOP off
\ir ../migrations/20261231004700_gallery_photo_filed_under_listing.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF bodies() IS DISTINCT FROM (SELECT b FROM drifted) THEN RAISE EXCEPTION 'a drifted body was overwritten'; END IF;
END $$;
\echo PASS gallery_photo_filed_under_listing
