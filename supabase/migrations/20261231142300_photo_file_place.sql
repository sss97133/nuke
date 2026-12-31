-- A photo file is served without the place it was taken. The place stays on the person's own row.
--
-- A photo names its place twice: on its row, and in the file, as the camera wrote it. The file now follows the row's rule:
-- derive-image-exif (mode "place") blanks those bytes where they stand, and the person keeps the way back.
--
-- | Table | One row | Holds |
-- |---|---|---|
-- | photo_file_place_work | a photo with a stored file | whether that file has been examined, and when it is due |
-- | photo_file_place_cuts | a stored file as it was and as it is | the bytes that were blanked and where, and the file's hash before and after. Only its owner reads it. Rows are added, never changed |
--
-- Clocks. Trigger photo_file_place_line_up puts a photo in line when its file lands, due ten minutes later, after the
-- matching by fingerprint has run. Cron photo-file-place calls the function every five minutes. photo_file_place_next hands
-- out files: uploads first, then, within a daily number of bytes (platform_config photo_file_place), stored photos that
-- photo_file_place_look_back put in line. Cron photo-file-place-watch fails when an upload was not dealt with in a day.
--
-- One file: read it; keep what will be blanked, and put its place on a row that has none (photo_file_place_keep); replace the
-- file; give the new one the owner the old one had, and move the versions the store keeps of the old one to the private
-- bucket masters, under photo-files/ (photo_file_place_replaced names them); take the file as done only when the store holds
-- the new one and no earlier version (photo_file_place_settle).
--
-- What stays: the file's length, its picture, its owner, and the row's file_hash, which is the original's because the phone matches on
-- it. A reader that compares a stored file with its original asks photo_copy_matches (hashes) or photo_first_etag
-- (fingerprints). Taught here: hold_wrong_byte_images, ingest_image_identity_first, capture_upload_appearance and
-- receipt_file_content_key. Outside the database: check-image-vehicle-match and uploadLibraryBytes.
--
-- Sensitive and held photos are included. Their files are read by this function alone, and nothing about them is shown.
-- Contracts: supabase/sql/test_photo_file_place.sql, and a closing part in each taught function's own contract.
-- Undo: supabase/rollbacks/20261231142300_photo_file_place_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.photo_file_place_work (
  image_id uuid PRIMARY KEY REFERENCES public.vehicle_images(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  bucket_id text NOT NULL,
  object_name text NOT NULL,
  state text NOT NULL DEFAULT 'waiting' CHECK (state IN ('waiting', 'clean', 'no_place', 'left_alone', 'put_back')),
  reason text,
  is_upload boolean NOT NULL DEFAULT false,
  on_public_car boolean NOT NULL DEFAULT false,
  spot text,
  attempts integer NOT NULL DEFAULT 0,
  due_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz,
  bytes_read bigint NOT NULL DEFAULT 0,
  added_at timestamptz NOT NULL DEFAULT now(),
  settled_at timestamptz
);
CREATE INDEX IF NOT EXISTS photo_file_place_work_file_idx ON public.photo_file_place_work (bucket_id, object_name);
CREATE INDEX IF NOT EXISTS photo_file_place_work_due_idx ON public.photo_file_place_work (due_at) WHERE state = 'waiting';
COMMENT ON TABLE public.photo_file_place_work IS
  'One row per photo with a stored file: whether derive-image-exif (mode place) has examined that file for the place it was taken. Service role only. Holds no reading of the picture.';
COMMENT ON COLUMN public.photo_file_place_work.state IS
  'waiting; clean = the place was taken out and the store holds the new file; no_place = the file names none; left_alone = not followed in full, reason says why; put_back = the original file was put back by hand';
COMMENT ON COLUMN public.photo_file_place_work.is_upload IS 'Lined up by the landing trigger. Uploads go first and outside the daily number of bytes.';
COMMENT ON COLUMN public.photo_file_place_work.spot IS 'The row''s place to 0.01 degree, only to take the most photographed places first. Never shown.';
COMMENT ON COLUMN public.photo_file_place_work.bytes_read IS 'What the last reading cost, on one row per file; the sum over a day is held against daily_bytes.';

CREATE TABLE IF NOT EXISTS public.photo_file_place_cuts (
  bucket_id text NOT NULL,
  object_name text NOT NULL,
  original_sha256 text NOT NULL CHECK (original_sha256 ~ '^[0-9a-f]{64}$'),
  clean_sha256 text NOT NULL CHECK (clean_sha256 ~ '^[0-9a-f]{64}$' AND clean_sha256 <> original_sha256),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  original_etag text NOT NULL,
  clean_md5 text NOT NULL CHECK (clean_md5 ~ '^[0-9a-f]{32}$'),
  byte_size bigint NOT NULL CHECK (byte_size > 0),
  cuts jsonb NOT NULL CHECK (jsonb_typeof(cuts) = 'array' AND jsonb_array_length(cuts) > 0),
  original_owner uuid,
  original_owner_id text,
  latitude numeric(10,8),
  longitude numeric(11,8),
  recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (bucket_id, object_name, original_sha256, clean_sha256)
);
CREATE INDEX IF NOT EXISTS photo_file_place_cuts_clean_idx ON public.photo_file_place_cuts (clean_sha256);
CREATE INDEX IF NOT EXISTS photo_file_place_cuts_user_idx ON public.photo_file_place_cuts (user_id);
COMMENT ON TABLE public.photo_file_place_cuts IS
  'The way back: for each stored file whose place was blanked, the old bytes and where they stood, so the original can be made again bit for bit. Read by its owner only. Written by photo_file_place_keep before the file is replaced; rows are never changed.';
COMMENT ON COLUMN public.photo_file_place_cuts.cuts IS '[{"at": offset in the file, "was": the old bytes, base64}]';
COMMENT ON COLUMN public.photo_file_place_cuts.original_etag IS 'storage.objects metadata eTag of the file that was read, as it stood';
COMMENT ON COLUMN public.photo_file_place_cuts.original_owner_id IS 'storage.objects owner_id (and owner) of the file that was read; the file that replaces it gets the same, empty when it was empty';

ALTER TABLE public.photo_file_place_work ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.photo_file_place_cuts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.photo_file_place_work, public.photo_file_place_cuts FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.photo_file_place_work, public.photo_file_place_cuts TO service_role;
GRANT SELECT (bucket_id, object_name, original_sha256, clean_sha256, user_id, byte_size, cuts, recorded_at) ON public.photo_file_place_cuts TO authenticated;
DROP POLICY IF EXISTS photo_file_place_cuts_owner_reads ON public.photo_file_place_cuts;
CREATE POLICY photo_file_place_cuts_owner_reads ON public.photo_file_place_cuts FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));

-- The stored file an address names: bucket and object name.
CREATE OR REPLACE FUNCTION public.photo_file_address(p_url text)
RETURNS TABLE (bucket_id text, object_name text)
LANGUAGE sql IMMUTABLE SET search_path = '' AS $fn$
  SELECT m[1], m[2] FROM regexp_match(p_url, '/storage/v1/object/public/([^/?]+)/([^?]+)') AS m WHERE m IS NOT NULL
$fn$;

-- Is a stored file with this hash the photo with that hash, itself or without its place?
CREATE OR REPLACE FUNCTION public.photo_copy_matches(p_stored_sha256 text, p_original_sha256 text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
  WITH RECURSIVE back(sha) AS (
    SELECT lower(p_stored_sha256)
    UNION
    SELECT c.original_sha256 FROM back b JOIN public.photo_file_place_cuts c ON c.clean_sha256 = b.sha
  )
  SELECT EXISTS (SELECT FROM back WHERE sha = lower(p_original_sha256))
$fn$;
COMMENT ON FUNCTION public.photo_copy_matches(text, text) IS
  'True when the stored bytes are the photo with this hash, or that photo after its place was blanked (photo_file_place_cuts). Ask this wherever a stored file is compared with vehicle_images.file_hash.';

-- The fingerprint a stored file had when it landed, before any place was blanked; its own when none was.
CREATE OR REPLACE FUNCTION public.photo_first_etag(p_bucket text, p_name text, p_etag text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
  WITH RECURSIVE back(etag, step) AS (
    SELECT p_etag, 0
    UNION ALL
    SELECT c.original_etag, b.step + 1
      FROM back b JOIN public.photo_file_place_cuts c
        ON c.bucket_id = p_bucket AND c.object_name = p_name AND c.clean_md5 = lower(btrim(b.etag, '"'))
     WHERE b.step < 8
  )
  SELECT etag FROM back ORDER BY step DESC LIMIT 1
$fn$;
COMMENT ON FUNCTION public.photo_first_etag(text, text, text) IS
  'The eTag this stored file had when it landed. Ask this wherever storage.objects metadata eTag stands for the photo a device sent.';

-- A photo whose file just landed goes in line. An upload is never refused for this.
CREATE OR REPLACE FUNCTION public.photo_file_place_line_up()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.image_url IS NOT DISTINCT FROM OLD.image_url THEN RETURN NULL; END IF;
  INSERT INTO public.photo_file_place_work (image_id, user_id, bucket_id, object_name, is_upload, due_at)
  SELECT NEW.id, NEW.user_id, a.bucket_id, a.object_name, true, now() + interval '10 minutes'
    FROM public.photo_file_address(NEW.image_url) a
  ON CONFLICT (image_id) DO UPDATE
     SET user_id = excluded.user_id, bucket_id = excluded.bucket_id, object_name = excluded.object_name, is_upload = true,
         state = 'waiting', reason = NULL, attempts = 0, due_at = excluded.due_at, added_at = now(), settled_at = NULL;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'photo_file_place_line_up skipped % (SQLSTATE %)', NEW.id, SQLSTATE;
  RETURN NULL;
END $fn$;
DROP TRIGGER IF EXISTS photo_file_place_line_up ON public.vehicle_images;
CREATE TRIGGER photo_file_place_line_up AFTER INSERT OR UPDATE OF image_url ON public.vehicle_images
  FOR EACH ROW WHEN (NEW.user_id IS NOT NULL AND NEW.is_external IS NOT TRUE AND NEW.image_url LIKE '%/storage/v1/object/public/%')
  EXECUTE FUNCTION public.photo_file_place_line_up();

-- Puts photos a person already has in line, one page at a time, newest first; call again with "next" until it is null.
CREATE OR REPLACE FUNCTION public.photo_file_place_look_back(
  p_user uuid, p_before timestamptz DEFAULT now(), p_before_id uuid DEFAULT NULL, p_limit integer DEFAULT 1000)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $fn$
  WITH page AS MATERIALIZED (
    SELECT i.id, i.vehicle_id, i.image_url, i.is_external, i.latitude, i.longitude, i.created_at
      FROM public.vehicle_images i
     WHERE i.user_id = p_user AND i.created_at <= p_before
       AND (p_before_id IS NULL OR (i.created_at, i.id) < (p_before, p_before_id))
     ORDER BY i.created_at DESC, i.id DESC
     LIMIT least(greatest(p_limit, 1), 5000)
  ), lined AS (
    INSERT INTO public.photo_file_place_work (image_id, user_id, bucket_id, object_name, on_public_car, spot)
    SELECT p.id, p_user, a.bucket_id, a.object_name, coalesce(v.is_public AND v.deleted_at IS NULL, false),
           round(p.latitude::numeric, 2) || ' ' || round(p.longitude::numeric, 2)
      FROM page p
     CROSS JOIN LATERAL public.photo_file_address(p.image_url) a
      LEFT JOIN public.vehicles v ON v.id = p.vehicle_id
     WHERE p.is_external IS NOT TRUE
    ON CONFLICT (image_id) DO NOTHING
    RETURNING 1
  )
  SELECT jsonb_build_object('seen', (SELECT count(*) FROM page), 'lined_up', (SELECT count(*) FROM lined),
    'next', (SELECT jsonb_build_object('before', p.created_at, 'before_id', p.id) FROM page p
              WHERE (SELECT count(*) FROM page) = least(greatest(p_limit, 1), 5000)
              ORDER BY p.created_at, p.id LIMIT 1))
$fn$;

-- Puts the place a file named on its owner's rows that have none. Never on a row whose own hash says it is another photo.
-- guardrail-allow(testimony-write): photo_file_place_to_rows: fills latitude and longitude only where both are empty, from the photo's own file, as iphoto-intake does; keep and settle call it, no role may call it alone
CREATE OR REPLACE FUNCTION public.photo_file_place_to_rows(p_bucket text, p_name text)
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $fn$
  WITH said AS (
    SELECT c.user_id, c.original_sha256, c.latitude, c.longitude FROM public.photo_file_place_cuts c
     WHERE c.bucket_id = p_bucket AND c.object_name = p_name AND c.latitude IS NOT NULL AND c.longitude IS NOT NULL
     ORDER BY c.recorded_at DESC LIMIT 1
  ), put AS (
    UPDATE public.vehicle_images i SET latitude = s.latitude, longitude = s.longitude
      FROM said s, public.photo_file_place_work w
     WHERE w.bucket_id = p_bucket AND w.object_name = p_name AND i.id = w.image_id AND i.user_id = s.user_id
       AND i.latitude IS NULL AND i.longitude IS NULL
       AND (i.file_hash IS NULL OR i.file_hash !~ '^[0-9a-f]{64}$' OR i.file_hash = s.original_sha256)
       AND NOT public.vehicle_image_holds_wrong_bytes(i.id)
    RETURNING 1
  )
  SELECT count(*)::integer FROM put
$fn$;

-- Before a file is replaced: the way back, and the place on a row that has none. Refuses when the stored file is no longer
-- the one that was read. The same record twice is one row; the same file with other cuts is refused.
CREATE OR REPLACE FUNCTION public.photo_file_place_keep(p_bucket text, p_name text, p_read jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_owner uuid;
  held record;
BEGIN
  SELECT w.user_id INTO v_owner FROM public.photo_file_place_work w
   WHERE w.bucket_id = p_bucket AND w.object_name = p_name ORDER BY w.added_at, w.image_id LIMIT 1;
  IF v_owner IS NULL THEN RAISE EXCEPTION 'this file is not in line'; END IF;
  SELECT o.owner, o.owner_id INTO held FROM storage.objects o
    WHERE o.bucket_id = p_bucket AND o.name = p_name AND o.archived_at IS NULL AND o.metadata->>'eTag' = p_read->>'original_etag';
  IF NOT FOUND THEN RAISE EXCEPTION 'the stored file is no longer the one that was read'; END IF;
  INSERT INTO public.photo_file_place_cuts (bucket_id, object_name, original_sha256, clean_sha256, user_id, original_etag,
         clean_md5, byte_size, cuts, original_owner, original_owner_id, latitude, longitude)
  VALUES (p_bucket, p_name, p_read->>'original_sha256', p_read->>'clean_sha256', v_owner, p_read->>'original_etag',
          p_read->>'clean_md5', (p_read->>'byte_size')::bigint, p_read->'cuts', held.owner, held.owner_id,
          (p_read->>'latitude')::numeric, (p_read->>'longitude')::numeric)
  ON CONFLICT (bucket_id, object_name, original_sha256, clean_sha256) DO NOTHING;
  PERFORM FROM public.photo_file_place_cuts c
    WHERE c.bucket_id = p_bucket AND c.object_name = p_name AND c.original_sha256 = p_read->>'original_sha256'
      AND c.clean_sha256 = p_read->>'clean_sha256' AND c.clean_md5 = p_read->>'clean_md5' AND c.cuts = p_read->'cuts';
  IF NOT FOUND THEN RAISE EXCEPTION 'this file is on record with other bytes'; END IF;
  PERFORM public.photo_file_place_to_rows(p_bucket, p_name);
END $fn$;

-- After a file was replaced: the new one gets the owner the old one had. Returns the earlier versions the store still keeps
-- of it, for the caller to move to the private bucket; null when there is none.
CREATE OR REPLACE FUNCTION public.photo_file_place_replaced(p_bucket text, p_name text)
RETURNS text[] LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $fn$
  WITH had AS (
    SELECT c.original_owner, c.original_owner_id FROM public.photo_file_place_cuts c
     WHERE c.bucket_id = p_bucket AND c.object_name = p_name ORDER BY c.recorded_at DESC LIMIT 1
  ), owned AS (
    UPDATE storage.objects o SET owner = h.original_owner, owner_id = h.original_owner_id FROM had h
     WHERE o.bucket_id = p_bucket AND o.name = p_name AND o.archived_at IS NULL AND o.is_delete_marker IS NOT TRUE
       AND o.owner IS NULL AND o.owner_id IS NULL AND h.original_owner_id IS NOT NULL
  )
  SELECT array_agg(o.version ORDER BY o.archived_at) FROM storage.objects o
   WHERE o.bucket_id = p_bucket AND o.name = p_name AND o.archived_at IS NOT NULL AND o.is_delete_marker IS NOT TRUE
$fn$;

-- What became of a file. "clean" is taken only when the store holds the new file: by its fingerprint, or by the hash of the
-- file read back. Neither "clean" nor "no_place" is taken while the store keeps an earlier version. Returns false when it is
-- not taken, and changes nothing but the owner.
CREATE OR REPLACE FUNCTION public.photo_file_place_settle(
  p_bucket text, p_name text, p_state text, p_reason text DEFAULT NULL, p_bytes bigint DEFAULT NULL, p_sha256 text DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_state text := p_state;
BEGIN
  IF p_state IN ('clean', 'no_place') AND public.photo_file_place_replaced(p_bucket, p_name) IS NOT NULL THEN RETURN false; END IF;
  -- from here on the store holds one version of the file
  IF p_state IN ('clean', 'no_place') AND EXISTS (
    SELECT FROM public.photo_file_place_cuts c
      JOIN storage.objects o ON o.bucket_id = c.bucket_id AND o.name = c.object_name
     WHERE c.bucket_id = p_bucket AND c.object_name = p_name
       AND (lower(btrim(o.metadata->>'eTag', '"')) = c.clean_md5 OR c.clean_sha256 = p_sha256)
  ) THEN
    v_state := 'clean';
    PERFORM public.photo_file_place_to_rows(p_bucket, p_name);
  ELSIF p_state = 'clean' THEN
    RETURN false;
  END IF;
  UPDATE public.photo_file_place_work w
     SET state = v_state, reason = p_reason, settled_at = CASE WHEN v_state <> 'waiting' THEN now() END,
         bytes_read = CASE WHEN w.bytes_read > 0 THEN coalesce(p_bytes, w.bytes_read) ELSE 0 END
   WHERE w.bucket_id = p_bucket AND w.object_name = p_name;
  RETURN true;
END $fn$;

-- The next files to examine. A claim is spent when it is handed out: the file comes back after 1, 4, 9 and 16 hours if
-- nobody settles it, and is left alone after the fifth try.
CREATE OR REPLACE FUNCTION public.photo_file_place_next(p_limit integer DEFAULT 10)
RETURNS TABLE (bucket_id text, object_name text, byte_size bigint, content_type text, cache_control text, etag text, row_has_place boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_config jsonb;
  v_left bigint;
  r record;
BEGIN
  SELECT c.config_value INTO v_config FROM public.platform_config c WHERE c.config_key = 'photo_file_place';
  IF (v_config->>'enabled')::boolean IS NOT TRUE THEN RETURN; END IF;

  -- a file that already is the one on record needs no reading, unless an earlier version is left
  FOR r IN
    SELECT DISTINCT w.bucket_id AS bucket, w.object_name AS name
      FROM public.photo_file_place_work w
      JOIN public.photo_file_place_cuts c ON c.bucket_id = w.bucket_id AND c.object_name = w.object_name
      JOIN storage.objects o ON o.bucket_id = w.bucket_id AND o.name = w.object_name
     WHERE w.state = 'waiting' AND w.due_at <= now() AND lower(btrim(o.metadata->>'eTag', '"')) = c.clean_md5
     LIMIT 100
  LOOP
    PERFORM public.photo_file_place_settle(r.bucket, r.name, 'clean');
  END LOOP;
  UPDATE public.photo_file_place_work w
     SET state = 'left_alone', reason = coalesce(w.reason, 'no answer') || ', five tries', settled_at = now()
   WHERE w.state = 'waiting' AND w.due_at <= now() AND w.attempts >= 5;

  SELECT coalesce((v_config->>'daily_bytes')::bigint, 0) - coalesce(sum(w.bytes_read), 0) INTO v_left
    FROM public.photo_file_place_work w WHERE w.read_at >= date_trunc('day', now());

  RETURN QUERY
  WITH line AS (
    SELECT w.*, count(w.spot) OVER (PARTITION BY w.user_id, w.spot) AS at_spot FROM public.photo_file_place_work w
  ), files AS (
    SELECT l.bucket_id AS bucket, l.object_name AS name, bool_or(l.is_upload) AS upload, bool_or(l.on_public_car) AS shown,
           max(l.at_spot) AS at_spot, min(l.due_at) AS due, min(l.image_id::text) AS first_image
      FROM line l
     WHERE l.state = 'waiting' AND l.due_at <= now() AND (l.is_upload OR v_left > 0)
     GROUP BY 1, 2
     ORDER BY 3 DESC, 4 DESC, 5 DESC, 6, 1, 2
     LIMIT least(greatest(p_limit, 1), 20)
  ), sized AS (
    SELECT f.*, o.metadata AS held, coalesce((o.metadata->>'size')::bigint, 0) AS size,
           sum(coalesce((o.metadata->>'size')::bigint, 0)) OVER (ORDER BY f.upload DESC, f.shown DESC, f.at_spot DESC, f.due, f.bucket, f.name) AS upto
      FROM files f LEFT JOIN storage.objects o ON o.bucket_id = f.bucket AND o.name = f.name AND o.archived_at IS NULL
  ), took AS (
    -- one run reads about 40 MB; the first file always goes, however large
    UPDATE public.photo_file_place_work w
       SET attempts = w.attempts + 1, due_at = now() + make_interval(hours => (w.attempts + 1) * (w.attempts + 1)), read_at = now(),
           bytes_read = CASE WHEN w.image_id::text = s.first_image THEN s.size ELSE 0 END
      FROM sized s
     WHERE w.bucket_id = s.bucket AND w.object_name = s.name AND w.state = 'waiting' AND w.due_at <= now() AND s.upto - s.size < 40000000
    RETURNING w.bucket_id AS bucket, w.object_name AS name, w.image_id AS image
  )
  SELECT s.bucket, s.name, (s.held->>'size')::bigint, s.held->>'mimetype', s.held->>'cacheControl', s.held->>'eTag', bool_or(i.latitude IS NOT NULL)
    FROM sized s
    JOIN took t ON t.bucket = s.bucket AND t.name = s.name
    JOIN public.vehicle_images i ON i.id = t.image
   GROUP BY s.bucket, s.name, s.held, s.upto
   ORDER BY s.upto;
END $fn$;

-- Fails when an uploaded photo's file waited more than a day, or was left alone in the last one. A file that never arrived is
-- not its news. The number is only in the job's own log.
CREATE OR REPLACE FUNCTION public.photo_file_place_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_late bigint;
  v_left bigint;
BEGIN
  SELECT count(*) FILTER (WHERE w.state = 'waiting' AND w.added_at < now() - interval '1 day'),
         count(*) FILTER (WHERE w.state = 'left_alone' AND w.settled_at > now() - interval '1 day')
    INTO v_late, v_left FROM public.photo_file_place_work w WHERE w.is_upload AND coalesce(w.reason, '') NOT LIKE 'no stored file%';
  IF v_late + v_left > 0 THEN
    RAISE EXCEPTION 'photo_file_place: % uploads waited more than a day, % were left alone today. See photo_file_place_work.reason; the reader is derive-image-exif, mode place', v_late, v_left;
  END IF;
  RETURN jsonb_build_object('late', 0, 'left_alone_today', 0);
END $fn$;

REVOKE ALL ON FUNCTION public.photo_file_address(text), public.photo_copy_matches(text, text), public.photo_first_etag(text, text, text),
  public.photo_file_place_line_up(), public.photo_file_place_look_back(uuid, timestamptz, uuid, integer), public.photo_file_place_to_rows(text, text),
  public.photo_file_place_keep(text, text, jsonb), public.photo_file_place_replaced(text, text),
  public.photo_file_place_settle(text, text, text, text, bigint, text), public.photo_file_place_next(integer), public.photo_file_place_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_copy_matches(text, text), public.photo_first_etag(text, text, text),
  public.photo_file_place_look_back(uuid, timestamptz, uuid, integer), public.photo_file_place_keep(text, text, jsonb),
  public.photo_file_place_replaced(text, text), public.photo_file_place_settle(text, text, text, text, bigint, text),
  public.photo_file_place_next(integer), public.photo_file_place_watch() TO service_role;

-- The readers that compare a stored file with its original ask the two functions above. Only the comparison changes.
DO $teach$
DECLARE
  t record;
  body text;
BEGIN
  FOR t IN SELECT * FROM (VALUES
    ('public.hold_wrong_byte_images(jsonb,boolean,text)', 'w.file_hash = it.object_sha256', 'public.photo_copy_matches(it.object_sha256, w.file_hash)', 1),
    ('public.hold_wrong_byte_images(jsonb,boolean,text)', 'it.canonical_sha256 = x.file_hash', 'public.photo_copy_matches(it.canonical_sha256, x.file_hash)', 1),
    ('public.ingest_image_identity_first(jsonb)', 'o.metadata->>''eTag''', 'public.photo_first_etag(o.bucket_id, o.name, o.metadata->>''eTag'')', 2),
    ('public.capture_upload_appearance()', 'o.metadata->>''eTag''', 'public.photo_first_etag(o.bucket_id, o.name, o.metadata->>''eTag'')', 1),
    ('public.receipt_file_content_key(text)', 'o.metadata->>''eTag''', 'public.photo_first_etag(o.bucket_id, o.name, o.metadata->>''eTag'')', 2)
  ) AS x(fn, was, now, times) LOOP
    body := pg_get_functiondef(t.fn::regprocedure);
    CONTINUE WHEN strpos(body, t.now) > 0;
    IF (length(body) - length(replace(body, t.was, ''))) / length(t.was) <> t.times THEN
      RAISE EXCEPTION '% is not the version this file was written for', t.fn;
    END IF;
    EXECUTE replace(body, t.was, t.now);
  END LOOP;
END $teach$;

INSERT INTO public.platform_config (config_key, config_value, description)
VALUES ('photo_file_place', '{"enabled": false, "daily_bytes": 5000000000}',
  'derive-image-exif, mode place: enabled false hands out nothing (it starts that way, for a first hand-checked run); daily_bytes holds the stored photos read in a day (UTC), uploads go first and outside it')
ON CONFLICT (config_key) DO NOTHING;

DO $job$
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  PERFORM cron.schedule('photo-file-place', '4-59/5 * * * *', $cmd$
    SET statement_timeout = '10s'; SET lock_timeout = '3s';
    SELECT net.http_post(
      url := get_service_url() || '/functions/v1/derive-image-exif',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{"mode": "place"}'::jsonb, timeout_milliseconds := 120000)
     WHERE EXISTS (SELECT 1 FROM public.photo_file_place_work w WHERE w.state = 'waiting' AND w.due_at <= now());$cmd$);
  PERFORM cron.schedule('photo-file-place-watch', '26 * * * *',
    $cmd$SET statement_timeout = '10s'; SET lock_timeout = '3s'; SELECT public.photo_file_place_watch();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'photo-file-place') THEN
    PERFORM public.job_registry_register('photo-file-place', 'skylar',
      'Calls derive-image-exif (mode place), which takes the place a photo was taken out of the stored file and keeps it on the person''s own row.',
      5000, 13, 0.5, interval '1 day', 0.001,
      'One existence check on a partial index and one queued request, every five minutes; the same shape as photo-pipeline-drain. The runtime budget is its 10 s limit halved.',
      'migration 20261231142300_photo_file_place', false, 3, 'supabase/migrations/20261231142300_photo_file_place.sql');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'photo-file-place-watch') THEN
    PERFORM public.job_registry_register('photo-file-place-watch', 'skylar',
      'Fails when an uploaded photo''s file was not examined within a day, or was left alone in the last one.',
      5000, 2, 0.5, interval '1 day', 0.001,
      'One count over photo_file_place_work, a row per stored photo of a person, once an hour; the runtime budget is its 10 s limit halved. A failure is the signal.',
      'migration 20261231142300_photo_file_place', true, 3, 'supabase/migrations/20261231142300_photo_file_place.sql');
  END IF;
END
$job$;
COMMIT;
