-- mag_shop_products, mag_shop_types, mag_shop_directory: read the shop shelves for any caller, and hold back old prices.
--
-- Read on production 2026-12-24:
--   * All three are executable by anon but run as the caller, and concierge_products has row security with no policy, so
--     every caller except the server's key gets an empty shelf. The site's server key has been dead since 2026-10-14, and
--     every boutique in the St Barth app and on the site has answered 404 since.
--   * They return the last price ever landed, whatever its age. The five partner feeds were last read between 09-26 and
--     10-02 (concierge_partner_sync_runs), the other shops in July. concierge_product_bindable already refuses to sell a
--     price older than 7 days; the shelf went on printing it.
--
-- After: the functions run as their owner and return only live, current, public-tier rows, so the shelf needs no key. A
-- price, price range, old price or stock flag is returned only inside the same 7 days; past that the item stays and the
-- figure is null. Each item says when it was read. structured_data is cut to the fields a shelf shows (it also holds
-- price notes, priced variants and the reader's working notes), provenance to the item's own page. Arguments do not change.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if a function is neither the version this one was written from nor this one.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT f.sig, f.was, p.prosecdef, md5(p.prosrc) AS now_md5
      FROM (VALUES ('public.mag_shop_products(uuid,text,text,boolean,integer,integer,text)', '94f7d3957c8cc2f5a32c605826b098af'),
                   ('public.mag_shop_types(uuid)', '025143a2bee333971fdc5b3607d99ed5'),
                   ('public.mag_shop_directory()', '8a55515d8e580e32a319f80b83e53e39')) f(sig, was)
      LEFT JOIN pg_proc p ON p.oid = to_regprocedure(f.sig)
  LOOP
    IF r.now_md5 IS NULL OR (r.now_md5 <> r.was AND NOT r.prosecdef) THEN
      RAISE EXCEPTION '% changed since 2026-12-24 (md5 %): rebuild this migration on its live body', r.sig, r.now_md5;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.mag_shop_products(
  p_org uuid, p_type text DEFAULT NULL, p_brand text DEFAULT NULL, p_with_media boolean DEFAULT false,
  p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price')
RETURNS json LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  WITH shelf AS (
    SELECT cp.id, cp.name, cp.description, cp.currency, cp.media, cp.observed_at, cp.provenance->>'url' AS url,
           CASE WHEN fresh.ok THEN cp.price END AS price, fresh.ok AS is_fresh, cp.structured_data AS facts,
           (cp.media IS NOT NULL AND cp.media <> '{}'::jsonb AND cp.media <> '[]'::jsonb) AS has_media
      FROM concierge_products cp
     CROSS JOIN LATERAL (SELECT coalesce(cp.observed_at >= now() - interval '7 days', false) AS ok) fresh
     WHERE cp.org_id = p_org AND cp.status = 'live' AND NOT coalesce(cp.is_superseded, false)
       AND cp.access_tier = 'public'
       AND (p_type IS NULL OR cp.structured_data->>'product_type' = p_type)
       AND (p_brand IS NULL OR mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', description, 'price', price,
               'currency', currency, 'media', media, 'structured_data',
               (SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
                  FROM jsonb_each(CASE WHEN jsonb_typeof(facts) = 'object' THEN facts ELSE '{}'::jsonb END) f
                 WHERE f.key IN ('product_type', 'brand', 'vendor', 'colors', 'variant_count')
                    OR (is_fresh AND f.key IN ('price_min', 'price_max', 'compare_at_price', 'available', 'availability'))),
               'provenance', json_build_object('url', url), 'observed_at', observed_at))
        FROM (SELECT * FROM filtered
               ORDER BY CASE WHEN p_order = 'name' THEN name END ASC,
                        CASE WHEN p_order <> 'name' THEN price END ASC NULLS LAST, name ASC, id ASC
               LIMIT least(greatest(coalesce(p_limit, 60), 0), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) page),
      '[]'::json));
$function$;

CREATE OR REPLACE FUNCTION public.mag_shop_types(p_org uuid)
RETURNS TABLE (type text, n bigint) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT cp.structured_data->>'product_type', count(*)
    FROM concierge_products cp
   WHERE cp.org_id = p_org AND cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
     AND cp.structured_data->>'product_type' IS NOT NULL
   GROUP BY 1 ORDER BY 2 DESC, 1;
$function$;

CREATE OR REPLACE FUNCTION public.mag_shop_directory()
RETURNS TABLE (org_id uuid, business_name text, city text, logo_url text, live_products bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
  SELECT cp.org_id, o.business_name, o.city, o.logo_url, count(*)
    FROM concierge_products cp
    JOIN organizations o ON o.id = cp.org_id
   WHERE cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
   GROUP BY cp.org_id, o.business_name, o.city, o.logo_url
   ORDER BY count(*) DESC, o.business_name;
$function$;

COMMENT ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text) IS
  'A shop''s public shelf for any caller. Price, range, old price and stock only when the item was read in the last 7 days (the window concierge_product_bindable sells inside). structured_data carries the shelf''s own fields only.';
COMMENT ON FUNCTION public.mag_shop_types(uuid) IS 'Product types on a shop''s public shelf with their counts, for any caller.';
COMMENT ON FUNCTION public.mag_shop_directory() IS 'Shops with a public shelf and how many items each holds, for any caller.';
GRANT EXECUTE ON FUNCTION public.mag_shop_products(uuid, text, text, boolean, integer, integer, text),
  public.mag_shop_types(uuid), public.mag_shop_directory() TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
COMMIT;
