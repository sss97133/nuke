-- What 20261231142300_photo_file_place reads and the including contract does not build itself: only what is missing is made.
-- Invented; the four taught functions appear here as the comparison alone, for contracts that test another of them.
CREATE SCHEMA IF NOT EXISTS auth;
CREATE TABLE IF NOT EXISTS auth.users (id uuid PRIMARY KEY);
CREATE SCHEMA IF NOT EXISTS storage;
-- one row per version of a file, as the store keeps them; the current one is not archived
CREATE TABLE IF NOT EXISTS storage.objects (bucket_id text, name text, owner_id text, metadata jsonb);
ALTER TABLE storage.objects ADD COLUMN IF NOT EXISTS owner_id text, ADD COLUMN IF NOT EXISTS owner uuid, ADD COLUMN IF NOT EXISTS version text,
  ADD COLUMN IF NOT EXISTS archived_at timestamptz, ADD COLUMN IF NOT EXISTS is_delete_marker boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX IF NOT EXISTS idx_objects_current_version ON storage.objects (bucket_id, name) WHERE archived_at IS NULL;
CREATE TABLE IF NOT EXISTS public.vehicles (id uuid PRIMARY KEY);
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS is_public boolean, ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
CREATE TABLE IF NOT EXISTS public.vehicle_images (id uuid PRIMARY KEY, user_id uuid, image_url text, file_hash text);
ALTER TABLE public.vehicle_images ADD COLUMN IF NOT EXISTS vehicle_id uuid, ADD COLUMN IF NOT EXISTS is_external boolean,
  ADD COLUMN IF NOT EXISTS latitude numeric(10,8), ADD COLUMN IF NOT EXISTS longitude numeric(11,8),
  ADD COLUMN IF NOT EXISTS created_at timestamptz NOT NULL DEFAULT now();
CREATE TABLE IF NOT EXISTS public.platform_config (config_key text PRIMARY KEY, config_value jsonb, description text);
DO $around$
DECLARE
  f record;
BEGIN
  IF NOT EXISTS (SELECT FROM pg_constraint WHERE conrelid = 'public.vehicle_images'::regclass AND contype = 'p') THEN
    ALTER TABLE public.vehicle_images ADD PRIMARY KEY (id);
  END IF;
  FOR f IN SELECT * FROM (VALUES
    ('auth.uid()', $f$CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
       'SELECT (nullif(current_setting(''request.jwt.claims'', true), '''')::jsonb->>''sub'')::uuid'$f$),
    ('public.vehicle_image_holds_wrong_bytes(uuid)', $f$CREATE FUNCTION public.vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS 'SELECT false'$f$),
    ('public.hold_wrong_byte_images(jsonb,boolean,text)', $f$CREATE FUNCTION public.hold_wrong_byte_images(jsonb, boolean, text) RETURNS jsonb LANGUAGE plpgsql AS
       $b$ BEGIN RETURN NULL; /* w.file_hash = it.object_sha256; it.canonical_sha256 = x.file_hash */ END $b$$f$),
    ('public.ingest_image_identity_first(jsonb)', $f$CREATE FUNCTION public.ingest_image_identity_first(jsonb) RETURNS jsonb LANGUAGE plpgsql AS
       $b$ BEGIN RETURN NULL; /* o.metadata->>'eTag' o.metadata->>'eTag' */ END $b$$f$),
    ('public.capture_upload_appearance()', $f$CREATE FUNCTION public.capture_upload_appearance() RETURNS trigger LANGUAGE plpgsql AS
       $b$ BEGIN RETURN NEW; /* o.metadata->>'eTag' */ END $b$$f$),
    ('public.receipt_file_content_key(text)', $f$CREATE FUNCTION public.receipt_file_content_key(text) RETURNS text LANGUAGE plpgsql AS
       $b$ BEGIN RETURN NULL; /* o.metadata->>'eTag' o.metadata->>'eTag' */ END $b$$f$)
  ) AS x(name, made) LOOP
    IF to_regprocedure(f.name) IS NULL THEN EXECUTE f.made; END IF;
  END LOOP;
END $around$;
GRANT USAGE ON SCHEMA auth TO anon, authenticated, service_role;
