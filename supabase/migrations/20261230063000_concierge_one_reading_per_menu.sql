-- One reading per menu, in a menu's order, in words a guest can read.
--
-- Found on 2026-12-30, opening shops and menus in the St Barth app:
--   * Five menus mixed two readings: 200 rows of the printed 2024 guide beside 228 read since from the restaurants' own menus.
--     Bagatelle showed "91 on the menu" where its menu has 60, some dishes twice at two prices.
--   * A menu opened on whisky, because sections came by size. Most readings wrote them in the menu's order, but Pearl Beach
--     starts at desserts and L'Isola at meat.
--   * 353 Vilebrequin descriptions run their lines together ("for babiesAdjustable inner elastic"), and 2,100 others show
--     entities, page-builder marks or script.
--
-- concierge_shelf_piece: what is on a public shelf, defined once. A row of the printed guide leaves when the business's own newer
--                        reading repeats it, or holds at least half as many pieces and so stands for the whole menu (La Langouste's
--                        has 17 starters against 48 printed dishes, and does not). Nothing is deleted; the rows keep their source.
-- mag_shelf_text:        a description without marks, code, entities and lost line breaks. It changes no word.
-- mag_shop_products, mag_shop_directory, mag_shop_types, v_island_shelf: same arguments and columns, now read from that one
--                        definition. v_island_shelf gains sections, in the order of a meal. Its as_of is the oldest year while printed rows remain.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

-- Refuse unless the three readers are the versions this was written from: their bodies below differ from those by the shared
-- definition alone.
DO $$
DECLARE live text := (SELECT string_agg(p.proname || ' ' || md5(p.prosrc), ' + ' ORDER BY p.proname, p.pronargs)
  FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('mag_shop_products', 'mag_shop_types', 'mag_shop_directory'));
BEGIN
  IF live IS DISTINCT FROM 'mag_shop_directory 21d6ee4c9c9092df8bf5426d7595b6e7 + mag_shop_products 40db8062773749ff8fc6996dc3469a02'
     || ' + mag_shop_types 281436a72360a5e68977af06f7477630' THEN
    RAISE EXCEPTION 'a shop reader changed since 2026-12-30 (%): rebuild this migration on the live bodies', live;
  END IF;
END $$;

CREATE VIEW public.concierge_shelf_piece WITH (security_invoker = true) AS
SELECT cp.id, cp.org_id, cp.name, cp.description, cp.kind, cp.price, cp.currency, cp.method, cp.observed_at, cp.provenance,
       cp.media, cp.structured_data, cp.created_at, cp.ctid AS written,
       coalesce(nullif(cp.structured_data->>'product_type', ''), nullif(cp.structured_data->>'section', '')) AS section
  FROM public.concierge_products cp
 WHERE cp.status = 'live' AND NOT coalesce(cp.is_superseded, false) AND cp.access_tier = 'public'
   AND NOT (cp.method IS NOT DISTINCT FROM 'publication_ocr' AND (
     SELECT count(*) FILTER (WHERE o.own) * 2 >= count(*) FILTER (WHERE o.printed)
         OR coalesce(bool_or(o.own AND o.called = left(lower(regexp_replace(cp.name, '[^[:alnum:]]', '', 'g')), 16)), false)
       FROM (SELECT x.method IS NOT DISTINCT FROM 'publication_ocr' AS printed,
                    x.method IS DISTINCT FROM 'publication_ocr' AND x.observed_at > cp.observed_at AS own,
                    left(lower(regexp_replace(x.name, '[^[:alnum:]]', '', 'g')), 16) AS called
               FROM public.concierge_products x
              WHERE x.org_id = cp.org_id AND x.status = 'live' AND NOT coalesce(x.is_superseded, false) AND x.access_tier = 'public'
                AND coalesce(x.kind IN ('dish', 'drink'), false) = coalesce(cp.kind IN ('dish', 'drink'), false)) o));
COMMENT ON VIEW public.concierge_shelf_piece IS
  'What is on a public shop shelf or menu: live, not superseded, public, and not a printed-guide row that the business''s own newer reading repeats, or replaces by holding at least half as many pieces. The readers of concierge_products for guests go through it. written: where the row sits in the table, the order its reading wrote it.';
REVOKE ALL ON public.concierge_shelf_piece FROM PUBLIC, anon, authenticated;
-- It runs as its owner: v_island_shelf, read signed out, reaches concierge_products through it.
ALTER VIEW public.concierge_shelf_piece RESET (security_invoker);
GRANT SELECT ON public.concierge_shelf_piece TO service_role;

CREATE FUNCTION public.mag_shelf_text(raw text) RETURNS text
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO 'pg_catalog'
AS $$
DECLARE t text := raw; e text[];
BEGIN
  IF t IS NULL THEN RETURN NULL; END IF;
  -- a style rule: from ".name" or "tag.name", never from the sentence before it
  t := regexp_replace(t, '([.#][a-z]|\m[a-z]+[1-6]?[:.#\[][a-z\[(])[-_a-zA-Z0-9.#:>()\[\]="''*,+~\s]{0,160}\{[^{}]*:[^{}]*\}', ' ', 'g');
  -- script a page builder left between the paragraphs: its braces from the inside out, then one cut short at the end
  IF t ~* '\{\s*"__[a-z]' THEN
    WHILE t ~ '\{[^{}]*\}' LOOP t := regexp_replace(t, '\{[^{}]*\}', ' ', 'g'); END LOOP;
    t := regexp_replace(regexp_replace(t, '\{\s*".*$', ''), '\}?\s*\(\)\s*;?', ' ', 'g');
  END IF;
  t := regexp_replace(t, '\[/?(et_pb|vc)_[^\]]*(\]|$)', ' ', 'gi');                 -- page-builder marks, the last one often cut short
  t := replace(replace(replace(t, '\"', '"'), '\/', '/'), '\n', E'\n');             -- escapes stored as text
  FOREACH e SLICE 1 IN ARRAY ARRAY[['&amp;', '&'], ['&nbsp;', ' '], ['&#160;', ' '], ['&quot;', '"'], ['&#34;', '"'], ['&#x27;', ''''],
    ['&#39;', ''''], ['&#039;', ''''], ['&rsquo;', '’'], ['&lsquo;', '‘'], ['&rdquo;', '”'], ['&ldquo;', '“'], ['&Prime;', '″'],
    ['&prime;', '′'], ['&ndash;', '–'], ['&mdash;', '—'], ['&hellip;', '…'], ['&#8482;', '™'], ['&trade;', '™'], ['&reg;', '®'],
    ['&Eacute;', 'É'], ['&eacute;', 'é'], ['&egrave;', 'è'], ['&ecirc;', 'ê'], ['&agrave;', 'à'], ['&ccedil;', 'ç'], ['&lt;', '<'], ['&gt;', '>']]
  LOOP t := replace(t, e[1], e[2]); END LOOP;
  -- Lines a reader joined: "for babiesAdjustable inner elasticSpecial label". A name has the same shape (CrossFit, WhatsApp), so
  -- the word must begin in lower case or close a quote or a bracket, and there must be two different joins.
  IF (SELECT count(DISTINCT m[1]) FROM regexp_matches(t, '((?:\m[[:lower:]]{3,}|[[:alnum:]]["”)%])[[:upper:]][[:lower:]]{1,3})', 'g') m) >= 2 THEN
    t := regexp_replace(t, '(\m[[:lower:]]{3,}|[[:alnum:]]["”)%])([[:upper:]][[:lower:]])', E'\\1\n\\2', 'g');
  END IF;
  t := regexp_replace(t, '[ \t\r\u00a0]+', ' ', 'g');
  t := regexp_replace(t, ' ?\n ?', E'\n', 'g');
  t := btrim(regexp_replace(t, '\n{2,}', E'\n\n', 'g'), E' \n');
  -- still code: better no text than that ("in a new window. For care" and "form and function (and" are prose)
  IF t ~ '(\mwindow\.[a-zA-Z]|\mfunction *\([a-zA-Z_, ]{0,20}\) *\{|\(function\M|"[a-z][a-zA-Z_]*" *:|\{\s*")' THEN RETURN NULL; END IF;
  RETURN nullif(t, '');
END
$$;
COMMENT ON FUNCTION public.mag_shelf_text(text) IS
  'A shop''s description as text: page-builder marks, style, script, escapes and entities out, and the line breaks a reader lost put back. No word changes. Null when nothing is left.';
REVOKE ALL ON FUNCTION public.mag_shelf_text(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.mag_shelf_text(text) TO service_role;

CREATE OR REPLACE FUNCTION public.mag_shop_products(p_org uuid, p_type text DEFAULT NULL::text, p_brand text DEFAULT NULL::text, p_with_media boolean DEFAULT false, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_order text DEFAULT 'price'::text, p_id uuid DEFAULT NULL::uuid, p_name_starts text DEFAULT NULL::text)
 RETURNS json
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH shelf AS (
    SELECT cp.id, cp.name, cp.description, cp.currency, cp.media, cp.observed_at, cp.provenance->>'url' AS url,
           CASE WHEN fresh.ok THEN cp.price END AS price, fresh.ok AS is_fresh, cp.structured_data AS facts,
           (cp.media IS NOT NULL AND cp.media <> '{}'::jsonb AND cp.media <> '[]'::jsonb) AS has_media
      FROM concierge_shelf_piece cp
     CROSS JOIN LATERAL (SELECT coalesce(cp.observed_at >= now() - interval '7 days', false) AS ok) fresh
     WHERE cp.org_id = p_org
       AND (p_type IS NULL OR cp.section = p_type)
       AND (p_brand IS NULL OR mag_canon_brand_base(cp.structured_data->>'brand') = mag_canon_brand_base(p_brand))
       AND (p_id IS NULL OR cp.id = p_id)
       AND (p_name_starts IS NULL OR starts_with(lower(cp.name), lower(p_name_starts)))
  ), filtered AS (SELECT * FROM shelf WHERE NOT coalesce(p_with_media, false) OR has_media)
  SELECT json_build_object(
    'boutique', (SELECT o.business_name FROM organizations o WHERE o.id = p_org AND EXISTS (SELECT 1 FROM shelf)),
    'count_all', (SELECT count(*) FROM shelf),
    'count_photographed', (SELECT count(*) FROM shelf WHERE has_media),
    'total', (SELECT count(*) FROM filtered),
    'products', coalesce((
      SELECT json_agg(json_build_object('id', id, 'name', name, 'description', mag_shelf_text(description), 'price', price,
               'currency', currency, 'media', media, 'structured_data',
               (SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
                  FROM jsonb_each(CASE WHEN jsonb_typeof(facts) = 'object' THEN facts ELSE '{}'::jsonb END) f
                 WHERE f.key IN ('product_type', 'section', 'brand', 'vendor', 'colors', 'variant_count')
                    OR (is_fresh AND f.key IN ('price_min', 'price_max', 'compare_at_price', 'available', 'availability'))),
               'provenance', json_build_object('url', url), 'observed_at', observed_at))
        FROM (SELECT * FROM filtered
               ORDER BY CASE WHEN p_order = 'name' THEN name END ASC,
                        CASE WHEN p_order <> 'name' THEN price END ASC NULLS LAST, name ASC, id ASC
               LIMIT least(greatest(coalesce(p_limit, 60), 0), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) page),
      '[]'::json));
$function$;
CREATE OR REPLACE FUNCTION public.mag_shop_directory()
 RETURNS TABLE(org_id uuid, business_name text, city text, logo_url text, live_products bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT cp.org_id, o.business_name, o.city, o.logo_url, count(*)
    FROM concierge_shelf_piece cp
    JOIN organizations o ON o.id = cp.org_id
   GROUP BY cp.org_id, o.business_name, o.city, o.logo_url
   ORDER BY count(*) DESC, o.business_name;
$function$;
CREATE OR REPLACE FUNCTION public.mag_shop_types(p_org uuid)
 RETURNS TABLE(type text, n bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT cp.section, count(*)
    FROM concierge_shelf_piece cp
   WHERE cp.org_id = p_org AND cp.section IS NOT NULL
   GROUP BY 1 ORDER BY 2 DESC, 1;
$function$;

CREATE OR REPLACE VIEW public.v_island_shelf AS
WITH shelf AS MATERIALIZED (
  SELECT cp.org_id, count(*)::integer AS pieces,
         CASE WHEN count(*) FILTER (WHERE cp.kind IN ('dish', 'drink')) * 2 > count(*) THEN 'menu' ELSE 'shop' END AS offers,
         CASE WHEN bool_or(cp.method = 'publication_ocr') THEN to_char(min(cp.observed_at), 'YYYY')
              ELSE to_char(max(cp.observed_at), 'YYYY-MM') END AS as_of
    FROM public.concierge_shelf_piece cp
   GROUP BY cp.org_id
), section AS MATERIALIZED (
  -- A menu's sections by course, from their names in French, English or Italian, then as its reading wrote them: breakfast,
  -- starters, raw and salads and anything unknown, pasta and pizza, mains, sides, desserts, children, drinks. A page of several
  -- menus ("Creole Menu - Starters", "Creole Menu - Desserts") keeps the order it was written in, drinks last.
  SELECT x.org_id, array_agg(x.section ORDER BY CASE
           WHEN x.drinks THEN 9 WHEN x.several THEN 0
           WHEN x.section ~* '(breakfast|petit.d[ée]jeuner|brunch)' THEN 0
           WHEN x.section ~* '\m(kids?|enfants?|children)' THEN 7
           WHEN x.section ~* '(dessert|douceur|dolci|\mglaces?\M|ice cream|fromage|cheese)' THEN 6
           WHEN x.section ~* '(\msides?\M|accompagn|garniture|contorni)' THEN 5
           WHEN x.section ~* '(entr[ée]e|starter|appeti[sz]er|antipast|\msnacks?\M|to start|to share|partager|sur le pouce|amuse|hors d)' THEN 1
           WHEN x.section ~* '(\mplats?\M|\mmains?\M|viande|\mmeat|poisson|\mfish|\mcarni|\mpesci|grill|\mbbq\M|robata|rotisserie|steak|burger|\mtacos?\M|\mproteins|from the (sea|land)|au four)' THEN 4
           WHEN x.section ~* '(\mp[âa]tes?\M|pasta|\mpaste\M|risott|pizz)' THEN 3
           ELSE 2 END, x.first_at, x.first_row) AS sections
    FROM (SELECT g.*, bool_or(g.alike > 1 AND NOT g.drinks) OVER (PARTITION BY g.org_id) AS several
            FROM (SELECT cp.org_id, cp.section, avg((cp.kind = 'drink')::integer) > 0.5 AS drinks, min(cp.created_at) AS first_at, min(cp.written) AS first_row,
                         count(*) FILTER (WHERE cp.section ~ ' [-–—] ') OVER (PARTITION BY cp.org_id, substring(cp.section FROM '^(.+?) [-–—] ')) AS alike
                    FROM public.concierge_shelf_piece cp WHERE cp.kind IN ('dish', 'drink') AND cp.section IS NOT NULL GROUP BY 1, 2) g) x
   GROUP BY x.org_id
), place AS MATERIALIZED (
  SELECT p.org_id, p.kind, lower(regexp_replace(p.name, '[^[:alnum:]]', '', 'g')) AS called,
         lower(substring(p.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)')) AS site
    FROM public.v_island_place p WHERE p.org_id IS NOT NULL
)
SELECT s.org_id AS shelf_org_id, m.org_id, s.offers, s.pieces, s.as_of,
       CASE WHEN s.offers = 'menu' THEN c.sections END AS sections
  FROM shelf s
  LEFT JOIN section c ON c.org_id = s.org_id
  LEFT JOIN public.organizations o ON o.id = s.org_id
  LEFT JOIN LATERAL (
    SELECT p.org_id FROM place p
     WHERE NOT (p.kind = 'shop' AND s.offers = 'menu')
       AND (p.org_id = s.org_id OR (
         p.site = lower(substring(o.website FROM '^(?:https?://)?(?:www\.)?([^/?#:]+)'))
         AND NOT EXISTS (SELECT 1 FROM shelf own WHERE own.org_id = p.org_id)
         AND NOT EXISTS (SELECT 1 FROM place other WHERE other.site = p.site AND other.org_id <> p.org_id)
         AND length(p.called) >= 4 AND starts_with(lower(regexp_replace(o.business_name, '[^[:alnum:]]', '', 'g')), p.called)))
     ORDER BY (p.org_id = s.org_id) DESC LIMIT 1) m ON true;
COMMENT ON VIEW public.v_island_shelf IS
  'One row per public shop or menu (concierge_shelf_piece, what mag_shop_products serves) and the listed island place it belongs to. Open it with mag_shop_products(shelf_org_id).';
COMMENT ON COLUMN public.v_island_shelf.sections IS 'A menu''s sections in the order of a meal, drinks last. Null for a shop, or a menu read without sections.';
NOTIFY pgrst, 'reload schema';
COMMIT;
