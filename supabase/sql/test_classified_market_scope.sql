-- PG17, run from root. Use the actual prior board, RLS policy, list
-- positions, prices, fallback and fresh snapshot checks from earlier work.
\set ON_ERROR_STOP on
\ir test_classified_board_stale_population_once.sql
DO $$ BEGIN
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE TABLE public.platform_config(config_key text PRIMARY KEY, updated_at timestamptz);
GRANT SELECT ON public.platform_config TO anon;
-- Only the 20261213065524 reader change. The rest of that migration owns
-- an unrelated cron schedule and live classified writer.
DO $$
DECLARE
 board regprocedure := 'public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
 gate constant text := 'p.as_of > now() - interval ''15 minutes''';
BEGIN
 EXECUTE replace(pg_get_functiondef(board), gate, gate || $fresh$
    AND EXISTS (SELECT FROM public.platform_config state
                WHERE state.config_key = 'classified_asks_live_fold_state'
                  AND state.updated_at <= p.as_of)$fresh$);
END $$;

-- Put every member beyond page one. Include another family with the same
-- display label, a make mismatch, a different year and an expired record.
UPDATE public.classified_asks_live a SET
  family_id=CASE WHEN i>=61 THEN md5('truck')::uuid ELSE md5('other')::uuid END,
  year=CASE WHEN i=63 THEN 1971 ELSE 1980 END,
  live_until=CASE WHEN i=65 THEN now()-interval '1 minute' ELSE a.live_until END,
  card=card||jsonb_build_object('make',CASE WHEN i=64 THEN 'Other' ELSE 'Brand' END,
    'model',CASE WHEN i=62 THEN 'Pickup 4x4' ELSE 'Pickup' END,
    'position',jsonb_build_object('family',CASE WHEN i>=60 THEN 'Truck' ELSE 'Other Truck' END))
FROM generate_series(1,65) i WHERE vehicle_id=md5(i::text)::uuid;
SET ROLE anon;
SELECT public.classified_ask_board(p_hours=>72) - ARRAY['as_of','since','population_as_of'] AS plain,
       public.classified_ask_board(p_hours=>72,p_cabinet=>1::smallint,p_sort=>'price') - ARRAY['as_of','since','population_as_of'] AS filtered \gset
RESET ROLE;
\ir ../migrations/20261213100116_classified_market_scope.sql
\ir ../migrations/20261213100116_classified_market_scope.sql
SET ROLE anon;
SELECT pg_temp.ok('existing readers, lens filters and RLS still identical',
  public.classified_ask_board(p_hours=>72) - ARRAY['as_of','since','population_as_of']=:'plain'::jsonb AND
  public.classified_ask_board(p_hours=>72,p_cabinet=>1::smallint,p_sort=>'price') - ARRAY['as_of','since','population_as_of']=:'filtered'::jsonb);
SELECT pg_temp.ok('screen before pagination, show global population and local clocks',
  (b->>'matching')::int=3 AND (b#>>'{population,asks}')::int=64 AND jsonb_array_length(b->'rows')=1
  AND b#>>'{rows,0,vehicle_id}'=md5('61')::uuid::text
  AND (b->>'newest_at')::timestamptz=(SELECT listed_at FROM classified_asks_live WHERE vehicle_id=md5('61')::uuid)
  AND (b->>'new_since')::int=2 AND (b->>'newest_seen_at')::timestamptz=(b->>'newest_at')::timestamptz)
  FROM (SELECT classified_ask_board_scoped('bRAND',md5('truck')::uuid,p_hours=>72,p_limit=>1,
      p_new_since=>now()-interval '62 minutes 30 seconds') b) t;
SELECT pg_temp.ok('year bounds, non-textual family and second page',
  (b->>'matching')::int=2 AND b#>>'{rows,0,vehicle_id}'=md5('62')::uuid::text)
  FROM (SELECT classified_ask_board_scoped('Brand',md5('truck')::uuid,p_year_min=>1973,p_year_max=>1987,
          p_limit=>1,p_offset=>1,p_sort=>'price') b) t;
SELECT pg_temp.ok('family key is authoritative, empty stays empty',
  b->>'matching'='0' AND b->'rows'='[]' AND b->>'newest_seen_at' IS NULL AND b->>'newest_at' IS NULL)
  FROM (SELECT classified_ask_board_scoped('Brand',md5('unknown')::uuid,'Truck') b) t;
SELECT pg_temp.ok('name-only links use exact family, model separator is literal',
  classified_ask_board_scoped('Brand',p_family_name=>'truck')->>'matching'='4'
  AND classified_ask_board_scoped('Brand',p_family_name=>'truck',p_model=>'Pick')->>'matching'='0'
  AND classified_ask_board_scoped('Brand',p_family_name=>'truck',p_model=>'Pickup')->>'matching'='4'
  AND classified_ask_board_scoped('Brand',p_model=>'%')->>'matching'='0');
SELECT pg_temp.ok('scoped reader only gets authorized seller disclosures',
  b#>>'{rows,0,title_status}'='clean' AND b#>'{rows,1,listing_mileage}'='null'::jsonb)
  FROM (SELECT classified_ask_board_scoped('Brand') b) t;
RESET ROLE;
