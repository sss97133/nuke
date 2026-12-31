-- A guest finds a piece without knowing its shop, and a collection reads its prices again.
-- concierge_pieces: every shop's public shelf at once, by words or by the ids a phone has saved. Prices, rates and the
-- 7 day window are mag_shop_products' own, so a shop and a collection can't show two prices for one piece.
-- v_concierge_request_piece: the pieces of a request for several, one row each, for the house and its agents.
SET lock_timeout = '5s';

-- What a guest can type: the piece's name and what kind of thing it is.
CREATE INDEX IF NOT EXISTS concierge_products_words_trgm ON public.concierge_products
  USING gin ((name || ' ' || coalesce(structured_data->>'product_type', '')) gin_trgm_ops)
  WHERE status = 'live' AND access_tier = 'public';

CREATE FUNCTION public.concierge_pieces(p_ids uuid[] DEFAULT NULL, p_words text DEFAULT NULL, p_limit integer DEFAULT 24)
RETURNS TABLE (asked uuid, id uuid, org_id uuid, shop text, name text, price numeric, currency text, per text,
               image text, observed_at timestamptz, found bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH word AS (
    -- Each word has to begin a word of the piece: "ring" is not an earring.
    SELECT '\m' || regexp_replace(w, '([^[:alnum:]])', '\\\1', 'g') AS starts
      FROM regexp_split_to_table(left(btrim(coalesce(p_words, '')), 60), '\s+') w WHERE w <> ''
  ), hit AS (
    SELECT p.id, p.org_id, p.name, p.observed_at,
           (p.price IS NOT NULL AND s.observed_at >= now() - interval '7 days') AS priced
      FROM concierge_products p JOIN concierge_shelf_piece s ON s.id = p.id
     WHERE p_ids IS NULL AND length(btrim(coalesce(p_words, ''))) >= 3
       AND p.status = 'live' AND p.access_tier = 'public' AND NOT coalesce(p.is_superseded, false)
       AND p.kind NOT IN ('dish', 'drink')
       AND p.media IS NOT NULL AND p.media <> '{}'::jsonb AND p.media <> '[]'::jsonb
       AND coalesce(p.structured_data->>'product_type', '') <> 'Insurance'
       AND (p.name || ' ' || coalesce(p.structured_data->>'product_type', '')) ~* (SELECT starts FROM word ORDER BY length(starts) DESC LIMIT 1)
       AND NOT EXISTS (SELECT FROM word w WHERE (p.name || ' ' || coalesce(p.structured_data->>'product_type', '')) !~* w.starts)
  ), turn AS (
    -- One piece from each shop before a second from any, those with a price first.
    SELECT h.*, count(*) OVER () AS found,
           row_number() OVER (PARTITION BY h.org_id ORDER BY h.priced DESC, h.name, h.id) AS nth FROM hit h
  ), wanted AS (
    SELECT t.id AS asked, t.org_id, t.found, row_number() OVER (ORDER BY t.priced DESC, t.nth, t.name, t.id) AS place FROM turn t
    UNION ALL
    SELECT p.id, p.org_id, NULL, a.n FROM unnest(p_ids) WITH ORDINALITY a(id, n) JOIN concierge_products p ON p.id = a.id
  ), page AS (
    SELECT * FROM wanted ORDER BY place LIMIT least(greatest(coalesce(p_limit, 24), 0), 60)
  )
  SELECT page.asked, (j->>'id')::uuid, page.org_id, shelf.answer->>'boutique', j->>'name',
         coalesce(j->>'price', j->'rate'->>'price')::numeric, j->>'currency', j->'rate'->>'per',
         CASE WHEN jsonb_typeof(j->'media') = 'array' THEN coalesce(j->'media'->0->>'url', j->'media'->>0) ELSE j->'media'->'images'->>0 END,
         (j->>'observed_at')::timestamptz, page.found
    FROM page
   CROSS JOIN LATERAL (SELECT mag_shop_products(page.org_id, p_id => page.asked, p_limit => 1)::jsonb AS answer) shelf
   CROSS JOIN LATERAL jsonb_array_elements(shelf.answer->'products') j
   ORDER BY page.place
$function$;
COMMENT ON FUNCTION public.concierge_pieces(uuid[], text, integer) IS
  'Pieces across every public shop shelf, for any caller: by words (name or type, one from each shop first), or by saved ids, where a replaced piece answers with the row that took its place. Prices follow mag_shop_products. A saved id that is off the shelf gives no row.';
REVOKE ALL ON FUNCTION public.concierge_pieces(uuid[], text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.concierge_pieces(uuid[], text, integer) TO anon, authenticated, service_role;

CREATE VIEW public.v_concierge_request_piece WITH (security_invoker = true) AS
SELECT i.id AS inquiry_id, i.created_at AS asked_at, i.status, e.n::integer AS place,
       CASE WHEN pg_input_is_valid(e.piece->>'id', 'uuid') THEN (e.piece->>'id')::uuid END AS product_id,
       e.piece->>'name' AS name, e.piece->>'shop' AS shop, e.piece->>'issue' AS issue, e.piece->>'page' AS page,
       CASE WHEN pg_input_is_valid(e.piece->>'price', 'numeric') THEN (e.piece->>'price')::numeric END AS price_shown,
       e.piece->>'currency' AS currency_shown, e.piece->>'per' AS per, e.piece->>'read' AS price_read_on
  FROM public.concierge_inquiries i
 CROSS JOIN LATERAL (SELECT CASE WHEN pg_input_is_valid(i.context->>'pieces', 'jsonb') THEN (i.context->>'pieces')::jsonb END AS list) l
 CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(l.list) = 'array' THEN l.list ELSE '[]'::jsonb END) WITH ORDINALITY e(piece, n)
 WHERE i.subject_kind = 'collection';
COMMENT ON VIEW public.v_concierge_request_piece IS
  'The pieces of a guest''s request for a whole collection, one row per piece, with the price the guest was shown and the day it was read. Private, like concierge_inquiries.';
REVOKE ALL ON public.v_concierge_request_piece FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_concierge_request_piece TO service_role;
