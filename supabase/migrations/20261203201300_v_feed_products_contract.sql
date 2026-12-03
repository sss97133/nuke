-- v_feed_products: the Meta catalog feed contract (lofficiel-concierge docs/FB_MARKETPLACE_PLACEMENT.md, component 1).
--
-- Drift repair + tightening. The view was applied live on 2026-07-19 by the concierge repo's migration
-- `island_agency_phase1` and is in no file in this repo. Measured 2026-12-03 19:50Z: it LEFT JOINed
-- organization_brands (no authorization gate, one output row per brand authorization: 37,586 rows over
-- 31,066 product ids) and carried superseded rows (6,866 superseded rows are still status='live').
--
-- Shape now:
--   v_feed_product_candidates  every concierge_products row with feed fields resolved and `reject_reason`
--                              (NULL = feed-grade). The one place the eligibility predicates live, so the
--                              feed and its rejected-rows report cannot drift.
--   v_feed_products            the candidates with reject_reason IS NULL. Keeps the 17 live columns in order
--                              (CREATE OR REPLACE), appends the resolved feed fields. One row per product id.
--
-- reject_reason, first failing predicate in this order:
--   superseded              is_superseded (a newer row replaced it; not in the plan's four, but a superseded
--                           row is not the current product)
--   status_not_live         status <> 'live'                                    (plan)
--   not_public              access_tier <> 'public' (the feed is a public door; all live rows are public today)
--   kind_not_physical_goods kind not in (retail_item, artwork): the plan's vertical is commerce/physical goods;
--                           dish, drink, experience and treatment rows are menus and services
--   org_not_authorized      the org holds no organization_brands row          (plan: authorization gate)
--   no_price                price IS NULL                                       (plan)
--   no_image                no image URL in media                               (plan: media non-empty)
--   no_link                 provenance->>'url' IS NULL                          (plan)
--
-- Authorization gate is org-level: vendor strings do not match brand_name reliably ("Bompard" vs
-- "Eric Bompard", "Eric Bompard - PROD"), and both Phase 1 flagships have NULL vendor on every live row.
-- brand_name / authorization_level are the authorization the row rides under: the one whose brand_name
-- matches the row's vendor, else the org's only authorization, else NULL (never picked arbitrarily from
-- several). brand = vendor -> structured brand -> that brand_name -> 'N/A' (plan feed spec).
-- availability is NULL when the row does not say; the catalog-feed function rejects those (never assumed).
-- condition = structured_data.condition, else 'new' (plan feed spec: default 'new' for retail catalog rows).

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE VIEW public.v_feed_product_candidates WITH (security_invoker = true) AS
WITH base AS (
  SELECT cp.*,
         CASE
           WHEN jsonb_typeof(cp.media) = 'array' THEN
             COALESCE((SELECT jsonb_agg(e ->> 'url' ORDER BY ord)
                         FROM jsonb_array_elements(cp.media) WITH ORDINALITY AS m(e, ord)
                        WHERE jsonb_typeof(e) = 'object' AND COALESCE(e ->> 'url', '') ~ '^https?://'
                          AND COALESCE(e ->> 'type', 'image') = 'image'), '[]'::jsonb)
           WHEN jsonb_typeof(cp.media) = 'object' AND jsonb_typeof(cp.media -> 'images') = 'array' THEN
             COALESCE((SELECT jsonb_agg(e #>> '{}' ORDER BY ord)
                         FROM jsonb_array_elements(cp.media -> 'images') WITH ORDINALITY AS m(e, ord)
                        WHERE jsonb_typeof(e) = 'string' AND (e #>> '{}') ~ '^https?://'), '[]'::jsonb)
           ELSE '[]'::jsonb
         END AS images,
         NULLIF(btrim(cp.structured_data ->> 'vendor'), '') AS vendor_clean,
         NULLIF(btrim(cp.structured_data ->> 'brand'), '') AS brand_declared
    FROM public.concierge_products cp
)
SELECT b.id,
       b.org_id,
       o.name AS org_name,
       auth.brand_name,
       auth.authorization_level,
       auth.territory,
       b.name AS title,
       COALESCE(b.description, b.name) AS description,
       b.price,
       b.currency,
       b.provenance ->> 'url' AS link,
       b.images ->> 0 AS image_link,
       b.images,
       b.structured_data ->> 'vendor' AS vendor,
       COALESCE(b.vendor_clean, b.brand_declared, auth.brand_name, 'N/A') AS brand,
       CASE b.structured_data ->> 'available'
         WHEN 'true' THEN 'in stock'
         WHEN 'false' THEN 'out of stock'
       END AS availability,
       COALESCE(NULLIF(b.structured_data ->> 'condition', ''), 'new') AS condition,
       b.structured_data ->> 'product_type' AS product_type,
       b.provenance ->> 'shopify_product_id' AS item_group_id,
       b.kind,
       b.access_tier,
       b.status,
       b.is_superseded,
       b.trust,
       b.method,
       b.observed_at,
       CASE
         WHEN COALESCE(b.is_superseded, false) THEN 'superseded'
         WHEN b.status IS DISTINCT FROM 'live' THEN 'status_not_live'
         WHEN b.access_tier IS DISTINCT FROM 'public' THEN 'not_public'
         WHEN b.kind IS NULL OR b.kind NOT IN ('retail_item', 'artwork') THEN 'kind_not_physical_goods'
         WHEN auth.n_auth = 0 THEN 'org_not_authorized'
         WHEN b.price IS NULL THEN 'no_price'
         WHEN jsonb_array_length(b.images) = 0 THEN 'no_image'
         WHEN (b.provenance ->> 'url') IS NULL THEN 'no_link'
       END AS reject_reason
  FROM base b
  LEFT JOIN public.organizations o ON o.id = b.org_id
  CROSS JOIN LATERAL (
    SELECT (SELECT count(*) FROM public.organization_brands x WHERE x.organization_id = b.org_id) AS n_auth,
           pick.brand_name, pick.authorization_level, pick.territory
      FROM (SELECT 1) one
      LEFT JOIN LATERAL (
        SELECT ob.brand_name, ob.authorization_level, ob.territory
          FROM public.organization_brands ob
         WHERE ob.organization_id = b.org_id
           AND (lower(ob.brand_name) IN (lower(b.vendor_clean), lower(b.brand_declared))
                OR (SELECT count(*) FROM public.organization_brands y WHERE y.organization_id = b.org_id) = 1)
         ORDER BY (lower(ob.brand_name) IN (lower(b.vendor_clean), lower(b.brand_declared))) DESC NULLS LAST,
                  ob.created_at, ob.id
         LIMIT 1
      ) pick ON true
  ) auth;

COMMENT ON VIEW public.v_feed_product_candidates IS
  'Every concierge_products row with its Meta-catalog feed fields resolved and reject_reason (NULL = feed-grade). '
  'The single home of the feed eligibility predicates; read by catalog-feed (?format=rejects). '
  'Spec: lofficiel-concierge docs/FB_MARKETPLACE_PLACEMENT.md component 1.';

CREATE OR REPLACE VIEW public.v_feed_products WITH (security_invoker = true) AS
SELECT c.id,
       c.org_id,
       c.org_name,
       c.brand_name,
       c.authorization_level,
       c.title,
       c.description,
       c.price,
       c.currency,
       c.link,
       c.image_link,
       c.vendor,
       c.product_type,
       c.item_group_id,
       c.trust,
       c.method,
       c.observed_at,
       c.brand,
       c.availability,
       c.condition,
       c.images,
       c.territory,
       c.kind
  FROM public.v_feed_product_candidates c
 WHERE c.reject_reason IS NULL;

COMMENT ON VIEW public.v_feed_products IS
  'Meta catalog feed contract: live, current (not superseded), public, physical-goods concierge_products rows with '
  'price, at least one image URL and a provenance link, from orgs holding an organization_brands authorization. '
  'One row per product id. Served as CSV by the catalog-feed edge function.';

-- Join views are not auto-updatable; drop the write grants the 2026-07-19 view carried anyway.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.v_feed_products FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.v_feed_product_candidates FROM anon, authenticated;
GRANT SELECT ON public.v_feed_product_candidates TO service_role;
