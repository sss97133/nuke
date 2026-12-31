-- 20261231201500_photo_file_address_decodes.sql
-- photo_file_address(url) gives the bucket and the name our store knows a photo's file by. An address writes some characters of a name in code (a space as %20); the store
-- keeps the name itself. The function now reads the code, so photo_file_place (20261231142300) finds such a file. A percent sign that starts no code stays as it is.
-- Contract: supabase/sql/test_photo_file_place.sql. Undo: supabase/rollbacks/20261231201500_photo_file_address_decodes_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.photo_file_address(p_url text)
RETURNS TABLE (bucket_id text, object_name text)
LANGUAGE sql IMMUTABLE SET search_path = '' AS $fn$
  SELECT m[1], CASE WHEN strpos(m[2], '%') = 0 THEN m[2] ELSE (
           SELECT convert_from(string_agg(CASE WHEN p.part[1] ~ '^%[0-9A-Fa-f]{2}$' THEN decode(substr(p.part[1], 2), 'hex') ELSE convert_to(p.part[1], 'UTF8') END, ''::bytea ORDER BY p.n), 'UTF8')
             FROM regexp_matches(m[2], '%[0-9A-Fa-f]{2}|[^%]+|%', 'g') WITH ORDINALITY AS p(part, n)) END
    FROM regexp_match(p_url, '/storage/v1/object/public/([^/?]+)/([^?]+)') AS m WHERE m IS NOT NULL
$fn$;

-- What waits under a coded name goes on under the store's name.
UPDATE public.photo_file_place_work w SET object_name = a.object_name, attempts = 0, due_at = now()
  FROM public.vehicle_images i CROSS JOIN LATERAL public.photo_file_address(i.image_url) a
 WHERE i.id = w.image_id AND w.state = 'waiting' AND strpos(w.object_name, '%') > 0 AND w.object_name <> a.object_name;
COMMIT;
