-- Undo of 20261231201500_photo_file_address_decodes: the name as the address writes it. Rows in line keep the name they have.
BEGIN;
SET LOCAL lock_timeout = '3s';
CREATE OR REPLACE FUNCTION public.photo_file_address(p_url text)
RETURNS TABLE (bucket_id text, object_name text)
LANGUAGE sql IMMUTABLE SET search_path = '' AS $fn$
  SELECT m[1], m[2] FROM regexp_match(p_url, '/storage/v1/object/public/([^/?]+)/([^?]+)') AS m WHERE m IS NOT NULL
$fn$;
COMMIT;
