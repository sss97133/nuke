-- Disposable PG17 contract. Run scripts/ci/run-db-contracts.sh test_family_sale_venue_episode.sql
BEGIN;
DO $$
BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET LOCAL TIME ZONE 'America/Los_Angeles';
CREATE TYPE public.sale_outcome_t AS ENUM ('sold','bid_to','no_sale','withdrawn','unknown');
CREATE FUNCTION public.market_venue_label(text) RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT CASE $1 WHEN 'bat' THEN 'Bring a Trailer' WHEN 'mecum' THEN 'Mecum' END
$$;

-- No writes to testimony. Each named case produces a base sale and synthetic evidence.
CREATE VIEW public.examples AS
SELECT name, md5(name)::uuid AS id,
       CASE WHEN name IN ('resale','duplicate ignored') THEN 'Mecum'
            WHEN name='no override' THEN 'Mecum' WHEN name <> 'no source' THEN 'Bring a Trailer' END AS expected
FROM unnest(ARRAY[
  'resale','duplicate ignored','same episode','same day','adjacent day','missing earlier',
  'missing later','other vehicle','foreign currency','later currency missing','same amount',
  'wrong amount','wrong day','other first source','stale override','duplicate only','duplicate role',
  'suspect','identity mismatch','bid only','unsold','same URL','no URL','ambiguous earlier',
  'ambiguous later','unknown platform','no override','no source','undated override','undated fold'
]) AS t(name);

CREATE MATERIALIZED VIEW public.mv_family_sales AS
SELECT id AS vehicle_id, 'Test'::text AS brand, 'f'::text AS family_key,
       name AS model, 1980 AS year, CASE WHEN name <> 'no source' THEN 'Mecum' END AS source,
       28000::bigint AS usd, CASE WHEN name <> 'undated fold' THEN date '2024-01-15' END AS sale_date
FROM public.examples;

CREATE VIEW public.vehicle_sale_venue AS
SELECT vehicle_id, 'Bring a Trailer'::text AS venue,
       CASE WHEN model='other first source' THEN 'Other' ELSE source END AS vehicle_venue,
       md5(model||'-later')::uuid AS event_id, CASE WHEN model <> 'unknown platform' THEN 'bat' END AS platform,
       CASE model WHEN 'undated override' THEN NULL
                  WHEN 'same episode' THEN '2024-01-15 01:00Z'::timestamptz
                  WHEN 'same day' THEN '2024-01-15 19:00Z'::timestamptz
                  WHEN 'adjacent day' THEN '2024-01-16 01:00Z'::timestamptz
                  ELSE '2025-03-20 01:00Z'::timestamptz END AS sold_at
FROM public.mv_family_sales WHERE model NOT IN ('no override','no source');

CREATE VIEW public.vehicle_events (id,vehicle_id,source_platform,event_status,sale_outcome,final_price,
    currency_code,sold_at,source_url,identity_check,source_suspect,duplicate_of_event_id,sale_truth_role) AS
SELECT md5(model||'-early')::uuid,
       CASE WHEN model='other vehicle' THEN md5('other')::uuid ELSE vehicle_id END,
       'mecum', CASE WHEN model='unsold' THEN 'ended' ELSE 'sold' END,
       CASE WHEN model='bid only' THEN 'bid_to'::public.sale_outcome_t END,
       CASE WHEN model='wrong amount' THEN 27000 ELSE 28000 END::numeric,
       CASE WHEN model='foreign currency' THEN 'GBP' ELSE 'USD' END,
       CASE WHEN model='wrong day' THEN '2024-01-11 01:00Z' ELSE '2024-01-15 01:00Z' END::timestamptz,
       CASE WHEN model='no URL' THEN NULL WHEN model='same URL' THEN 'https://example.test/b/?ref=x'
            ELSE 'https://example.test/a' END,
       CASE WHEN model='identity mismatch' THEN 'mismatch' END,
       CASE WHEN model='suspect' THEN ARRAY['final_price'] END,
       CASE WHEN model='duplicate only' THEN md5('other')::uuid END,
       CASE WHEN model='duplicate role' THEN 'duplicate' END
FROM public.mv_family_sales WHERE model NOT IN ('missing earlier','same episode')
UNION ALL
SELECT sv.event_id, s.vehicle_id, 'bat', 'sold', 'sold',
       CASE WHEN model IN ('same episode','same amount') THEN 28000 ELSE 19000 END,
       CASE WHEN model <> 'later currency missing' THEN 'USD' END,
       sv.sold_at + CASE WHEN model='stale override' THEN interval '1 minute' ELSE interval '0' END,
       'https://example.test/b', NULL, NULL, NULL, NULL
FROM public.mv_family_sales s JOIN public.vehicle_sale_venue sv USING (vehicle_id)
WHERE model <> 'missing later'
UNION ALL
SELECT md5(model||'-extra')::uuid, vehicle_id, 'bat', 'sold', 'sold', 12345, 'USD',
       CASE WHEN model='ambiguous later' THEN '2025-03-20 02:00Z' ELSE '2024-01-15 02:00Z' END::timestamptz,
       'https://example.test/c', NULL, NULL,
       CASE WHEN model='duplicate ignored' THEN md5(model||'-early')::uuid END, NULL
FROM public.mv_family_sales WHERE model IN ('ambiguous earlier','ambiguous later','duplicate ignored');

CREATE VIEW public.v_family_sales_by_venue AS
SELECT s.vehicle_id, s.brand, s.family_key, s.model, s.year,
       coalesce(sv.venue,s.source) AS source, s.usd, s.sale_date
FROM public.mv_family_sales s LEFT JOIN public.vehicle_sale_venue sv ON sv.vehicle_id=s.vehicle_id;
GRANT SELECT ON public.v_family_sales_by_venue, public.vehicle_events TO service_role;
CREATE TEMP TABLE prior AS SELECT * FROM public.v_family_sales_by_venue;
\ir ../migrations/20261213061200_match_family_sale_venue_to_episode.sql
\ir ../migrations/20261213061200_match_family_sale_venue_to_episode.sql

DO $$
BEGIN
  ASSERT (SELECT count(*) FROM public.v_family_sales_by_venue) = (SELECT count(*) FROM public.examples);
  ASSERT NOT EXISTS (
    SELECT FROM prior p FULL JOIN public.v_family_sales_by_venue v USING (vehicle_id)
    WHERE (to_jsonb(p)-'source') IS DISTINCT FROM (to_jsonb(v)-'source'));
  ASSERT NOT EXISTS (
    SELECT FROM public.examples x JOIN public.v_family_sales_by_venue v ON v.vehicle_id=x.id
    WHERE v.source IS DISTINCT FROM x.expected);
  ASSERT (SELECT count(*) FROM prior p JOIN public.v_family_sales_by_venue v USING (vehicle_id)
          WHERE p.source IS DISTINCT FROM v.source) = 2;
  ASSERT NOT has_function_privilege('anon','public.family_sale_has_distinct_resale(uuid,date,bigint,text,uuid,text,text,timestamptz)','execute');
  ASSERT NOT has_function_privilege('authenticated','public.family_sale_has_distinct_resale(uuid,date,bigint,text,uuid,text,text,timestamptz)','execute');
END $$;
SET LOCAL ROLE service_role;
DO $$ BEGIN
  ASSERT (SELECT source FROM public.v_family_sales_by_venue WHERE model='resale') = 'Mecum';
END $$;
RESET ROLE;
ROLLBACK;
