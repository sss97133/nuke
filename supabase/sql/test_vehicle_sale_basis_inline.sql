-- Contract for 20261203121500_vehicle_sale_basis_inline (empty disposable PG17; synthetic inputs only).
-- Asserts: the new body answers exactly as the 20260927180000 body on the cross product of every input the rule reads
-- (statuses, outcomes, platforms, URLs, prices, notes, metadata, both sides of the cutover); the planner inlines it;
-- the migration is idempotent and refuses a drifted body.
-- Which assertion fails if a branch is dropped or reordered: "new body equals the old on every input".
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
    OR EXISTS (SELECT 1 FROM pg_proc WHERE proname = 'vehicle_sale_basis') THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty disposable PG17 database';
  END IF;
END $$;
-- the live body before the migration (20260927180000), verbatim, and a reference copy of it
CREATE OR REPLACE FUNCTION public.vehicle_sale_basis(p_sale_status text, p_auction_outcome text, p_canonical_platform text, p_listing_url text, p_discovery_url text, p_sale_price numeric, p_notes text, p_import_metadata jsonb, p_created_at timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 STABLE PARALLEL SAFE
AS $function$
  WITH x AS (
    SELECT
      CASE
        WHEN p_listing_url LIKE 'conceptcarz://%' OR p_listing_url LIKE 'https://conceptcarz://%' THEN 'conceptcarz'
        ELSE COALESCE(
          NULLIF(p_canonical_platform, 'unknown'),
          CASE
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'carsandbids\.com'     THEN 'cars-and-bids'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'mecum\.com'           THEN 'mecum'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'barrett-jackson\.com' THEN 'barrett-jackson'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'goodingco\.com'       THEN 'gooding'
            ELSE NULL
          END)
      END AS plat
  )
  SELECT CASE
    -- contradicting testimony: an explicit no-sale on the row means the sale is not proven (2026-09-27, part 4)
    WHEN p_auction_outcome IN ('reserve_not_met', 'no_sale')
      OR p_sale_status IN ('not_sold', 'unsold', 'bid_to')
      OR (plat = 'mecum' AND p_notes ~ 'Result: bid-goes-on')                                              THEN NULL
    -- the rule: a status says money moved
    WHEN p_sale_status = 'sold' OR p_auction_outcome = 'sold' THEN 'status'
    -- after the cutover nothing but a status counts
    WHEN p_created_at >= '2026-09-27 00:00:00+00'::timestamptz THEN NULL
    -- legacy rows: the platform's own sale marker, left on the row by the writer
    WHEN plat = 'mecum'           AND p_sale_price > 0 AND p_notes ~ 'Result: sold'                       THEN 'mecum_sale_result'
    WHEN plat = 'cars-and-bids'   AND p_sale_price > 0 AND p_import_metadata->>'auction_status' = 'sold'  THEN 'cab_auction_status'
    WHEN plat = 'gooding'         AND p_sale_price > 0                                                    THEN 'gooding_sale_price'
    WHEN plat = 'barrett-jackson' AND p_sale_price > 0
         AND p_auction_outcome IS DISTINCT FROM 'no_sale' AND p_sale_status IS DISTINCT FROM 'not_sold'   THEN 'bj_result_price'
    WHEN plat = 'conceptcarz'     AND p_sale_price > 0 AND p_notes ~ '"status": "sold"'                   THEN 'conceptcarz_sold'
    -- everything else (BaT, pcarmarket, bonhams, rm-sothebys, broad-arrow, hagerty, every classified,
    -- every aggregator, unknown): not a sale until a status proves it
    ELSE NULL
  END
  FROM x;
$function$;
CREATE OR REPLACE FUNCTION public.t_sale_basis_ref(p_sale_status text, p_auction_outcome text, p_canonical_platform text, p_listing_url text, p_discovery_url text, p_sale_price numeric, p_notes text, p_import_metadata jsonb, p_created_at timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 STABLE PARALLEL SAFE
AS $function$
  WITH x AS (
    SELECT
      CASE
        WHEN p_listing_url LIKE 'conceptcarz://%' OR p_listing_url LIKE 'https://conceptcarz://%' THEN 'conceptcarz'
        ELSE COALESCE(
          NULLIF(p_canonical_platform, 'unknown'),
          CASE
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'carsandbids\.com'     THEN 'cars-and-bids'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'mecum\.com'           THEN 'mecum'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'barrett-jackson\.com' THEN 'barrett-jackson'
            WHEN COALESCE(p_listing_url, p_discovery_url, '') ~* 'goodingco\.com'       THEN 'gooding'
            ELSE NULL
          END)
      END AS plat
  )
  SELECT CASE
    -- contradicting testimony: an explicit no-sale on the row means the sale is not proven (2026-09-27, part 4)
    WHEN p_auction_outcome IN ('reserve_not_met', 'no_sale')
      OR p_sale_status IN ('not_sold', 'unsold', 'bid_to')
      OR (plat = 'mecum' AND p_notes ~ 'Result: bid-goes-on')                                              THEN NULL
    -- the rule: a status says money moved
    WHEN p_sale_status = 'sold' OR p_auction_outcome = 'sold' THEN 'status'
    -- after the cutover nothing but a status counts
    WHEN p_created_at >= '2026-09-27 00:00:00+00'::timestamptz THEN NULL
    -- legacy rows: the platform's own sale marker, left on the row by the writer
    WHEN plat = 'mecum'           AND p_sale_price > 0 AND p_notes ~ 'Result: sold'                       THEN 'mecum_sale_result'
    WHEN plat = 'cars-and-bids'   AND p_sale_price > 0 AND p_import_metadata->>'auction_status' = 'sold'  THEN 'cab_auction_status'
    WHEN plat = 'gooding'         AND p_sale_price > 0                                                    THEN 'gooding_sale_price'
    WHEN plat = 'barrett-jackson' AND p_sale_price > 0
         AND p_auction_outcome IS DISTINCT FROM 'no_sale' AND p_sale_status IS DISTINCT FROM 'not_sold'   THEN 'bj_result_price'
    WHEN plat = 'conceptcarz'     AND p_sale_price > 0 AND p_notes ~ '"status": "sold"'                   THEN 'conceptcarz_sold'
    -- everything else (BaT, pcarmarket, bonhams, rm-sothebys, broad-arrow, hagerty, every classified,
    -- every aggregator, unknown): not a sale until a status proves it
    ELSE NULL
  END
  FROM x;
$function$;

\ir ../migrations/20261203121500_vehicle_sale_basis_inline.sql
\ir ../migrations/20261203121500_vehicle_sale_basis_inline.sql
RESET lock_timeout; RESET statement_timeout;

DO $$
DECLARE n bigint; d bigint; bases jsonb;
BEGIN
  WITH st(v) AS (VALUES (NULL::text), ('sold'), ('not_sold'), ('unsold'), ('bid_to'), ('available')),
       oc(v) AS (VALUES (NULL::text), ('sold'), ('reserve_not_met'), ('no_sale'), ('bid_to')),
       pl(v) AS (VALUES (NULL::text), ('unknown'), ('mecum'), ('cars-and-bids'), ('gooding'), ('barrett-jackson'), ('bat')),
       ur(l, d) AS (VALUES (NULL::text, NULL::text), ('https://www.mecum.com/lots/1', NULL), (NULL, 'https://carsandbids.com/auctions/x'),
                           ('https://www.barrett-jackson.com/x', NULL), ('https://www.goodingco.com/lot/x', NULL),
                           ('conceptcarz://event/1', NULL), ('https://conceptcarz://x', NULL), ('https://bringatrailer.com/listing/x', 'https://MECUM.com/y')),
       pr(v) AS (VALUES (NULL::numeric), (0), (-5), (25000)),
       nt(v) AS (VALUES (NULL::text), ('Result: sold'), ('Result: bid-goes-on'), ('{"status": "sold"}'), ('other')),
       md(v) AS (VALUES (NULL::jsonb), ('{"auction_status":"sold"}'), ('{"auction_status":"live"}')),
       ca(v) AS (VALUES ('2026-09-26 23:59:59+00'::timestamptz), ('2026-09-27 00:00:00+00'), (NULL)),
       x AS (SELECT public.t_sale_basis_ref(st.v, oc.v, pl.v, ur.l, ur.d, pr.v, nt.v, md.v, ca.v) a,
                    public.vehicle_sale_basis(st.v, oc.v, pl.v, ur.l, ur.d, pr.v, nt.v, md.v, ca.v) b
               FROM st, oc, pl, ur, pr, nt, md, ca)
  SELECT count(*), count(*) FILTER (WHERE a IS DISTINCT FROM b), (SELECT jsonb_object_agg(k, c) FROM (SELECT coalesce(b, 'null') k, count(*) c FROM x GROUP BY 1) g)
    INTO n, d, bases FROM x;
  RAISE NOTICE 'inputs % differ % by basis %', n, d, bases;
  ASSERT d = 0, 'new body equals the old on every input';
  ASSERT (SELECT count(*) FROM jsonb_object_keys(bases)) = 7, 'every basis value is reached: ' || bases::text;
  ASSERT position('vehicle_sale_basis_inline_v1' IN (SELECT prosrc FROM pg_proc WHERE proname = 'vehicle_sale_basis')) > 0, 'replaced';
  ASSERT (SELECT provolatile = 's' AND proparallel = 's' AND NOT prosecdef AND NOT proisstrict AND proconfig IS NULL
            FROM pg_proc WHERE proname = 'vehicle_sale_basis'), 'stable, parallel safe, invoker, not strict, no SET';
END $$;

-- inlined: the verbose plan of a call over a column carries no call by name
DO $$
DECLARE l text; seen boolean := false;
BEGIN
  FOR l IN EXPLAIN (VERBOSE) SELECT public.vehicle_sale_basis(s, s, s, s, s, n, s, j, t)
             FROM (VALUES ('sold'::text, 1::numeric, '{}'::jsonb, now()), ('x', 2, NULL, now())) x(s, n, j, t) LOOP
    seen := seen OR l ILIKE '%vehicle_sale_basis%';
  END LOOP;
  ASSERT NOT seen, 'the planner inlines vehicle_sale_basis';
END $$;

-- a drifted body is refused
CREATE OR REPLACE FUNCTION public.vehicle_sale_basis(p_sale_status text, p_auction_outcome text, p_canonical_platform text,
  p_listing_url text, p_discovery_url text, p_sale_price numeric, p_notes text, p_import_metadata jsonb, p_created_at timestamptz)
RETURNS text LANGUAGE sql STABLE AS $f$ SELECT 'drifted'::text $f$;
\set ON_ERROR_STOP off
\ir ../migrations/20261203121500_vehicle_sale_basis_inline.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $$ BEGIN
  ASSERT (SELECT prosrc FROM pg_proc WHERE proname = 'vehicle_sale_basis') LIKE '%drifted%', 'drifted body not replaced';
END $$;
\echo vehicle_sale_basis_inline: ok
