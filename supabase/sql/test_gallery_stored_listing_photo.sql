-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_listing_photo -f supabase/sql/test_gallery_stored_listing_photo.sql
-- Proves 20261230234700_gallery_stored_listing_photo.sql through both vehicle_image_gallery_eligible overloads, as anon:
-- our stored copy of a photo whose own address is on its vehicle's marketplace listing becomes visible; a person's
-- upload, a shop or work photo, a photo with a private (plate) reading, a rejected, sensitive, redacted or duplicate
-- photo, one with no listing address, and one whose address is on another vehicle's listing all stay hidden. A visitor
-- still cannot read marketplace_listings, a second run is a no-op, a drifted body stops the migration, and the revert
-- restores both bodies byte for byte. Function bodies are production's (pg_get_functiondef, 2026-12-30).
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
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean);
-- the three keys below are production's
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY,
  vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE RESTRICT, user_id uuid, image_url text, source text,
  source_url text, is_external boolean, is_document boolean, is_duplicate boolean, is_superseded boolean,
  is_sensitive boolean, image_vehicle_match_status text, vision_gate_status public.vision_gate_status, is_approved boolean,
  approval_status public.content_approval_status, verification_status text, redaction_level public.content_redaction_level,
  exif_data jsonb);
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

INSERT INTO public.vehicles VALUES ('a0000000-0000-0000-0000-000000000001', true),
  ('a0000000-0000-0000-0000-000000000002', true), ('a0000000-0000-0000-0000-000000000003', false);
INSERT INTO public.marketplace_listings VALUES
  (1,'a0000000-0000-0000-0000-000000000001','https://www.facebook.com/marketplace/item/11/','https://cdn.example/lead.jpg',
     ARRAY['https://cdn.example/lead.jpg','https://cdn.example/second.jpg']),
  (2,'a0000000-0000-0000-0000-000000000002','https://www.facebook.com/marketplace/item/22/','https://cdn.example/other.jpg',NULL),
  (3,'a0000000-0000-0000-0000-000000000003','https://www.facebook.com/marketplace/item/33/','https://cdn.example/private.jpg',NULL),
  (4,'a0000000-0000-0000-0000-000000000001','https://example.com/not-a-listing','https://cdn.example/elsewhere.jpg',NULL);

CREATE TABLE cases (n int PRIMARY KEY, what text, shown_before boolean, shown_after boolean);
CREATE FUNCTION add_case(k int, what text, before boolean, after boolean, patch jsonb DEFAULT '{}') RETURNS void LANGUAGE sql AS $$
  INSERT INTO cases VALUES (k, what, before, after);
  INSERT INTO public.vehicle_images
  SELECT * FROM jsonb_populate_record(NULL::public.vehicle_images, jsonb_build_object(
    'id', ('c0000000-0000-0000-0000-' || lpad(k::text, 12, '0')), 'vehicle_id', 'a0000000-0000-0000-0000-000000000001',
    'image_url', 'https://storage.example/' || k || '.jpg', 'source', 'external_import',
    'source_url', 'https://cdn.example/lead.jpg', 'is_external', false, 'is_sensitive', false, 'is_duplicate', false,
    'vision_gate_status', 'pending', 'is_approved', true, 'approval_status', 'auto_approved',
    'verification_status', 'approved', 'redaction_level', 'none') || patch) $$;
SELECT add_case(1, 'stored lead photo of the listing', false, true);
SELECT add_case(2, 'stored second photo of the listing', false, true, '{"source_url":"https://cdn.example/second.jpg"}');
SELECT add_case(3, 'listing photo that is not stored (unchanged)', true, true, '{"is_external":true}');
SELECT add_case(4, 'photo already cleared (unchanged)', true, true, '{"vision_gate_status":"approved","source":"user_upload"}');
SELECT add_case(10, 'a person''s own upload', false, false, '{"user_id":"d0000000-0000-0000-0000-000000000001"}');
SELECT add_case(11, 'a shop or work photo with no uploader', false, false, '{"source":"user_upload"}');
SELECT add_case(12, 'a photo with a private reading', false, false);
INSERT INTO public.photo_extracted_fields VALUES ('c0000000-0000-0000-0000-000000000012','license_plate','ABC 1234');
SELECT add_case(13, 'rejected by approval', false, false, '{"approval_status":"rejected"}');
SELECT add_case(14, 'rejected as personal', false, false, '{"vision_gate_status":"rejected_personal"}');
SELECT add_case(15, 'not approved', false, false, '{"is_approved":false}');
SELECT add_case(16, 'no listing address', false, false, '{"source_url":null}');
SELECT add_case(17, 'address not on the listing', false, false, '{"source_url":"https://cdn.example/unknown.jpg"}');
SELECT add_case(18, 'address on another vehicle''s listing', false, false, '{"source_url":"https://cdn.example/other.jpg"}');
SELECT add_case(19, 'address on a row that is not a marketplace item', false, false, '{"source_url":"https://cdn.example/elsewhere.jpg"}');
SELECT add_case(20, 'sensitive', false, false, '{"is_sensitive":true}');
SELECT add_case(21, 'redacted', false, false, '{"redaction_level":"partial"}');
SELECT add_case(22, 'duplicate', false, false, '{"is_duplicate":true}');
SELECT add_case(23, 'private vehicle', false, false,
  '{"vehicle_id":"a0000000-0000-0000-0000-000000000003","source_url":"https://cdn.example/private.jpg"}');
SELECT add_case(24, 'facebook_marketplace source, left for its own repair', false, false, '{"source":"facebook_marketplace"}');
SELECT add_case(25, 'external flag unknown', false, false, '{"is_external":null}');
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
  IF seen <> 20 THEN RAISE EXCEPTION 'checked % cases, expected 20', seen; END IF;
END $$;
CREATE FUNCTION bodies() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(md5(pg_get_functiondef(f)), ',' ORDER BY f::text) FROM unnest(ARRAY[
    'public.vehicle_image_gallery_eligible(public.vehicle_images)'::regprocedure,
    'public.vehicle_image_gallery_eligible(public.vehicle_images_public)'::regprocedure]) f $$;
CREATE TABLE prior_bodies AS SELECT bodies() b;
SET test.role = 'anon';
SET ROLE anon; SELECT check_cases(false); RESET ROLE;

\ir ../migrations/20261230234700_gallery_stored_listing_photo.sql
SET ROLE anon; SELECT check_cases(true); RESET ROLE;
\ir ../migrations/20261230234700_gallery_stored_listing_photo.sql
SET ROLE anon; SELECT check_cases(true);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.marketplace_listings) THEN RAISE EXCEPTION 'anon can read marketplace_listings'; END IF;
END $$;
RESET ROLE;

-- the planner still inlines the gate, so a reader pays only for the columns it tests
DO $$ DECLARE line text; plan text := ''; BEGIN
  FOR line IN EXECUTE 'EXPLAIN (VERBOSE) SELECT id FROM public.vehicle_images_public p WHERE public.vehicle_image_gallery_eligible(p)' LOOP
    plan := plan || line; END LOOP;
  IF plan LIKE '%vehicle_image_gallery_eligible%' OR plan NOT LIKE '%stored_photo_on_vehicle_listing%' THEN
    RAISE EXCEPTION 'gate no longer inlines: %', plan; END IF;
END $$;

\ir revert_20261230234700_gallery_stored_listing_photo.sql
DO $$ BEGIN
  IF bodies() IS DISTINCT FROM (SELECT b FROM prior_bodies) THEN RAISE EXCEPTION 'revert did not restore the bodies'; END IF;
  IF to_regprocedure('public.stored_photo_on_vehicle_listing(uuid)') IS NOT NULL THEN RAISE EXCEPTION 'helper left behind'; END IF;
END $$;
SET ROLE anon; SELECT check_cases(false); RESET ROLE;

-- a drifted body stops the migration (the errors printed here are expected)
CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230234700_gallery_stored_listing_photo.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF public.vehicle_image_gallery_eligible(NULL::public.vehicle_images) IS DISTINCT FROM false
    OR to_regprocedure('public.stored_photo_on_vehicle_listing(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'a drifted body was overwritten'; END IF;
END $$;
\echo PASS gallery_stored_listing_photo
