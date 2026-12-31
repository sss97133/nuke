-- 20261231193700_photo_file_place_every_photo.sql
-- photo_file_place (20261231142300) takes every photo whose file our store holds, and knows a file again when the store wrote it in parts.
--
-- 1. photo_file_place_line_up_photos(ids) puts photos in line by their id, also one whose row names no account or is marked external. It claims nobody:
--    without an account only the service role reads the way back. The place a file named goes on the photo's own row as before, and that row's rules
--    say who reads it.
-- 2. The store's fingerprint of a file it wrote in parts is not the md5 of its bytes. photo_file_place_cuts.clean_etag holds the fingerprint the store
--    gave the new file. photo_file_place_settle writes it, once; it takes a file as done only on the store's word or on the hash of the file read back.
--    photo_first_etag asks it.
--
-- Contract: supabase/sql/test_photo_file_place.sql. Undo: supabase/rollbacks/20261231193700_photo_file_place_every_photo_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.photo_file_place_work ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.photo_file_place_cuts ALTER COLUMN user_id DROP NOT NULL;
ALTER TABLE public.photo_file_place_cuts ADD COLUMN IF NOT EXISTS clean_etag text;
COMMENT ON COLUMN public.photo_file_place_work.user_id IS 'The account on the photo''s row; empty when the row names none.';
COMMENT ON COLUMN public.photo_file_place_cuts.user_id IS 'Who reads the way back; empty when the photo''s row named no account: then the service role alone.';
COMMENT ON COLUMN public.photo_file_place_cuts.clean_etag IS
  'storage.objects metadata eTag of the new file, as the store gave it; written once by photo_file_place_settle. Differs from clean_md5 when the store wrote the file in parts.';
COMMENT ON TABLE public.photo_file_place_cuts IS
  'The way back: for each stored file whose place was blanked, the old bytes and where they stood, so the original can be made again bit for bit. Read by its owner only. Written by photo_file_place_keep before the file is replaced; afterwards only clean_etag is added, once.';

-- The files already done: the store holds the new one, and it is the only record of that file.
UPDATE public.photo_file_place_cuts c SET clean_etag = o.metadata->>'eTag'
  FROM storage.objects o
 WHERE c.clean_etag IS NULL AND o.bucket_id = c.bucket_id AND o.name = c.object_name AND o.archived_at IS NULL
   AND (o.metadata->>'size')::bigint = c.byte_size
   AND EXISTS (SELECT FROM public.photo_file_place_work w WHERE w.bucket_id = c.bucket_id AND w.object_name = c.object_name AND w.state = 'clean')
   AND NOT EXISTS (SELECT FROM public.photo_file_place_cuts x
                    WHERE x.bucket_id = c.bucket_id AND x.object_name = c.object_name AND x.clean_sha256 <> c.clean_sha256);

-- Photos by their id. Returns how many went in line; one that is there already, or whose file the store does not hold, is passed over.
CREATE OR REPLACE FUNCTION public.photo_file_place_line_up_photos(p_images uuid[])
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $fn$
  WITH lined AS (
    INSERT INTO public.photo_file_place_work (image_id, user_id, bucket_id, object_name, on_public_car, spot)
    SELECT i.id, i.user_id, a.bucket_id, a.object_name, coalesce(v.is_public AND v.deleted_at IS NULL, false),
           round(i.latitude::numeric, 2) || ' ' || round(i.longitude::numeric, 2)
      FROM public.vehicle_images i
     CROSS JOIN LATERAL public.photo_file_address(i.image_url) a
      LEFT JOIN public.vehicles v ON v.id = i.vehicle_id
     WHERE i.id = ANY (p_images)
       AND EXISTS (SELECT FROM storage.objects o WHERE o.bucket_id = a.bucket_id AND o.name = a.object_name AND o.archived_at IS NULL)
    ON CONFLICT (image_id) DO NOTHING
    RETURNING 1
  )
  SELECT count(*)::integer FROM lined
$fn$;
COMMENT ON FUNCTION public.photo_file_place_line_up_photos(uuid[]) IS
  'Puts these photos in line for photo_file_place, whoever their rows name. Only photos whose file our store holds; twice is once.';
REVOKE ALL ON FUNCTION public.photo_file_place_line_up_photos(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_file_place_line_up_photos(uuid[]) TO service_role;

-- As in 20261231142300, by either fingerprint of the new file.
CREATE OR REPLACE FUNCTION public.photo_first_etag(p_bucket text, p_name text, p_etag text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $fn$
  WITH RECURSIVE back(etag, step) AS (
    SELECT p_etag, 0
    UNION ALL
    SELECT c.original_etag, b.step + 1
      FROM back b JOIN public.photo_file_place_cuts c
        ON c.bucket_id = p_bucket AND c.object_name = p_name AND (c.clean_md5 = lower(btrim(b.etag, '"')) OR c.clean_etag = b.etag)
     WHERE b.step < 8
  )
  SELECT etag FROM back ORDER BY step DESC LIMIT 1
$fn$;

-- Puts the place a file named on that file's rows that have none: its owner's, and one that names nobody. Never on a row whose own hash says it is
-- another photo.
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
     WHERE w.bucket_id = p_bucket AND w.object_name = p_name AND i.id = w.image_id AND (i.user_id IS NULL OR i.user_id = s.user_id)
       AND i.latitude IS NULL AND i.longitude IS NULL
       AND (i.file_hash IS NULL OR i.file_hash !~ '^[0-9a-f]{64}$' OR i.file_hash = s.original_sha256)
       AND NOT public.vehicle_image_holds_wrong_bytes(i.id)
    RETURNING 1
  )
  SELECT count(*)::integer FROM put
$fn$;

-- As in 20261231142300; the record takes the account of a row that names one, when any row of the file does.
CREATE OR REPLACE FUNCTION public.photo_file_place_keep(p_bucket text, p_name text, p_read jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $fn$
DECLARE
  v_owner uuid;
  held record;
BEGIN
  SELECT w.user_id INTO v_owner FROM public.photo_file_place_work w
   WHERE w.bucket_id = p_bucket AND w.object_name = p_name ORDER BY w.user_id IS NULL, w.added_at, w.image_id LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'this file is not in line'; END IF;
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

-- As in 20261231142300; when it takes a file as done it notes the fingerprint the store gave it.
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
    UPDATE public.photo_file_place_cuts c SET clean_etag = o.metadata->>'eTag'
      FROM storage.objects o
     WHERE c.bucket_id = p_bucket AND c.object_name = p_name AND c.clean_etag IS NULL
       AND o.bucket_id = c.bucket_id AND o.name = c.object_name AND o.archived_at IS NULL
       AND (lower(btrim(o.metadata->>'eTag', '"')) = c.clean_md5 OR c.clean_sha256 = p_sha256);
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
COMMIT;
