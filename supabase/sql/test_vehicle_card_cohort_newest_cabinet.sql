-- scripts/ci/run-db-contracts.sh test_vehicle_card_cohort_newest_cabinet.sql
-- Fresh PG17 only. Reuse the board, its scoped implementation, RLS and 65 asks
-- (one expired). Load only the reader part of the subsequent recency migration.
\set ON_ERROR_STOP on
\ir test_classified_market_scope.sql
ALTER TABLE public.mv_family_year_prices
  ADD as_of timestamptz, ADD n int, ADD offered int, ADD dated int, ADD n_24m int;
\set recency `sed -n '/^DO \$recency\$$/,/^BEGIN$/p; /^  target := .*public.classified_ask_board_scoped(/,/^\$recency\$;/p' supabase/migrations/20261213104655_classified_sale_recency.sql`
:recency

CREATE TABLE public.card_dress_tiers(cabinet smallint, cabinet_label text, tier_key text, min_points smallint);
INSERT INTO public.card_dress_tiers SELECT i, 'case '||i, 'tier '||i, 6-i FROM generate_series(1,5) i;
CREATE TABLE public.auction_events(
  vehicle_id uuid REFERENCES public.vehicles(id), duplicate_of uuid, auction_end_date timestamptz);
INSERT INTO public.auction_events VALUES
  (md5('2')::uuid, NULL, now()+interval '1 day'),
  (md5('3')::uuid, NULL, now()+interval '1 day'),
  (md5('1')::uuid, NULL, now()-interval '1 day');
\set cabinets `sed -n '/^CREATE OR REPLACE FUNCTION public.card_cabinets(/,/^\$function\$;/p' supabase/migrations/20261204203500_card_cabinets_and_county.sql`
:cabinets

-- Reproduce the three existing access paths and nontrivial heap width.
ALTER TABLE public.vehicle_card_cohort ADD PRIMARY KEY (vehicle_id, as_of),
  ALTER cabinet SET NOT NULL, ADD listing_kind text NOT NULL DEFAULT 'ask',
  ADD payload text NOT NULL DEFAULT repeat('x', 320);
ALTER TABLE public.vehicle_card_cohort ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicle_card_cohort_read ON public.vehicle_card_cohort FOR SELECT TO anon USING (true);
-- The first car moved out of the top case. The second moved in, the third
-- has no history. Insert the second car's older observation last.
INSERT INTO public.vehicle_card_cohort(vehicle_id, cabinet, as_of) VALUES
  (md5('1')::uuid, 5, now()), (md5('2')::uuid, 1, now()),
  (md5('2')::uuid, 5, now()-interval '1 day'), (md5('65')::uuid, 1, now());
INSERT INTO public.vehicles SELECT md5(i::text)::uuid FROM generate_series(101,12100) i;
INSERT INTO public.vehicle_card_cohort(vehicle_id, cabinet, as_of)
SELECT md5(i::text)::uuid, 4, now() FROM generate_series(101,12100) i;
CREATE INDEX vehicle_card_cohort_newest ON public.vehicle_card_cohort (vehicle_id, as_of DESC);
CREATE INDEX vehicle_card_cohort_newest_kind ON public.vehicle_card_cohort (vehicle_id, as_of DESC) INCLUDE (listing_kind);
VACUUM (ANALYZE) public.vehicle_card_cohort;

SET ROLE anon;
SELECT jsonb_agg(c ORDER BY cabinet) AS before_cases FROM public.card_cabinets(720) c \gset
SELECT public.classified_ask_board(p_hours=>720, p_cabinet=>1::smallint)
         - ARRAY['as_of','since','population_as_of'] AS before_top \gset
RESET ROLE;
\ir ../migrations/20261213132642_vehicle_card_cohort_newest_cabinet.sql
SELECT 'public.vehicle_card_cohort_newest_cabinet'::regclass::oid AS first_oid \gset
\ir ../migrations/20261213132642_vehicle_card_cohort_newest_cabinet.sql
SELECT pg_temp.ok('replay keeps the new index and all prior indexes',
  :first_oid = 'public.vehicle_card_cohort_newest_cabinet'::regclass::oid AND
  (SELECT count(*)=4 FROM pg_index WHERE indrelid='public.vehicle_card_cohort'::regclass AND indisvalid));

-- Measure the nested queries of the actual anonymous calls without forcing
-- planner paths. On a freshly vacuumed table neither should fetch heap tuples.
-- A merge join may stop after the last requested vehicle, before end of index.
SET ROLE anon;
SELECT jsonb_agg(c ORDER BY cabinet) AS cases FROM public.card_cabinets(p_hours=>720) c \gset
RESET ROLE;
SELECT pg_stat_force_next_flush();
SELECT idx_tup_read AS cabinet_reads, idx_tup_fetch AS cabinet_fetches
FROM pg_stat_all_indexes WHERE indexrelid=:first_oid \gset
SELECT pg_temp.ok('card_cabinets scans the covering index without heap fetches',
  :cabinet_reads > 0 AND :cabinet_fetches = 0);
SELECT pg_temp.ok('unchanged cases, live ids, unshelved and expired asks',
  c=:'before_cases'::jsonb AND jsonb_array_length(c)=6
  AND c#>>'{1,asks}'='1' AND c#>>'{1,live_ids,0}'=md5('2')::uuid::text
  AND c#>>'{5,asks}'='1' AND c#>>'{5,live}'='0'
  AND c#>>'{0,asks}'='62' AND c#>>'{0,live_ids,0}'=md5('3')::uuid::text)
FROM (SELECT :'cases'::jsonb c) x;

SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>720, p_cabinet=>1::smallint)
         - ARRAY['as_of','since','population_as_of'] AS top \gset
RESET ROLE;
SELECT pg_stat_force_next_flush();
SELECT pg_temp.ok('classified_ask_board also scans the covering index without heap fetches',
  (SELECT idx_tup_read > :cabinet_reads AND idx_tup_fetch = 0
   FROM pg_stat_all_indexes WHERE indexrelid=:first_oid));
SELECT pg_temp.ok('identical top page, latest membership, unchanged global population and masked disclosure',
  b=:'before_top'::jsonb AND b->>'matching'='1' AND b#>>'{population,asks}'='64'
  AND b#>>'{rows,0,vehicle_id}'=md5('2')::uuid::text AND b#>'{rows,0,listing_mileage}'='null'::jsonb)
FROM (SELECT :'top'::jsonb b) x;
SET ROLE anon;
SELECT pg_temp.ok('moved car only in commons, unshelved cars still pageable',
  public.classified_ask_board(p_hours=>720,p_cabinet=>5::smallint)#>>'{rows,0,vehicle_id}'=md5('1')::uuid::text
  AND public.classified_ask_board(p_hours=>720,p_cabinet=>0::smallint)->>'matching'='62');
RESET ROLE;
