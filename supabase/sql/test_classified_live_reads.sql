-- Fresh PG17, run from root with scripts/ci/run-db-contracts.sh test_classified_live_reads.sql
-- Reuse the anonymous board, its previous indexes, shelf transitions and masked observations.
\set ON_ERROR_STOP on
\ir test_vehicle_card_cohort_newest_cabinet.sql
ALTER TABLE public.classified_asks_live ADD PRIMARY KEY (vehicle_id), ADD witnessed_at timestamptz;
ALTER TABLE public.classified_asks_live ENABLE ROW LEVEL SECURITY;
CREATE POLICY ask_read ON public.classified_asks_live FOR SELECT TO anon USING (true);
ALTER TABLE public.classified_ask_board_population ADD since timestamptz;
ALTER TABLE public.platform_config ADD config_value jsonb;
INSERT INTO public.platform_config VALUES ('classified_asks_live_fold_state', now(), '{}');
-- Use the fixture's distinct folded observation keys, including a real key
-- from another ask for the mismatch. Leave the masked observation fixture intact.
ALTER TABLE public.classified_asks_live ADD UNIQUE (observation_id);
CREATE TABLE public.vehicle_card_claims (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id),
  observation_id uuid REFERENCES public.classified_asks_live(observation_id),
  source_url text, seller_type text, title_status text);
ALTER TABLE public.vehicle_card_claims ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_claims ON public.vehicle_card_claims FOR SELECT TO anon
  USING (vehicle_id <> md5('6')::uuid);
GRANT SELECT ON public.vehicle_card_claims TO anon;
\ir ../migrations/20261213132631_classified_ask_finds.sql
\set refresh `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_board_population_refresh(/,/^\$fn\$;/p' supabase/migrations/20261213043800_classified_ask_population_one_pass.sql`
:refresh

-- A wide, mostly ordinary board. The prior fixture includes these vehicles
-- in cabinet four. Keep one beyond every population window.
INSERT INTO public.classified_asks_live
  (vehicle_id,event_id,source_platform,seen_at,listed_at,live_until,witnessed_at,card)
SELECT md5(i::text)::uuid,md5((-i)::text)::uuid,'fixture',
       now()-i*interval '3 minutes', now()-i*interval '3 minutes', now()+interval '1 day', now(),
       jsonb_build_object('vehicle_id',md5(i::text)::uuid,'padding',repeat('x',1300))
FROM generate_series(101,12100) i;
UPDATE public.classified_asks_live SET seen_at=now()-interval '2161 hours' WHERE vehicle_id=md5('101')::uuid;

-- Four valid price leads at both inclusive share boundaries. Also exercise
-- an older listing, a stale witness, a thin sample and an expired listing.
WITH sample AS (
  SELECT i, jsonb_build_object('thin',i=10,'n',10,'at_or_below',1,'year_from',1980,
    'year_to',1980,'p25',150,'p50',170,'p75',220,'as_of',now()) j,
    now()-CASE WHEN i=9 THEN interval '73 hours' ELSE interval '1 minute' END witnessed,
    now()+CASE WHEN i=11 THEN interval '-1 minute' ELSE interval '1 day' END expiry
  FROM generate_series(4,11) i
)
UPDATE public.classified_asks_live a SET
  source_platform='ebay_motors', sold_positioned=true, asked_positioned=true,
  position_share=CASE WHEN i=4 THEN 0 ELSE 0.1 END, witnessed_at=witnessed, live_until=expiry,
  seen_at=CASE WHEN i IN (8,9) THEN now()-interval '96 hours' ELSE seen_at END,
  listed_at=CASE WHEN i IN (8,9) THEN now()-interval '96 hours' ELSE listed_at END,
  card=card||jsonb_build_object('source','ebay_motors','observation_id',observation_id,
    'asking_price',current_price,'price_kind','asking','year',year,'witnessed_at',witnessed,
    'live_until',expiry,'url','https://www.ebay.com/itm/'||i,'image','https://fixture.invalid/photo',
    'position',jsonb_build_object('basis','asked','family','Truck','family_id',family_id,'sold',j,'asked',j))
FROM sample WHERE a.vehicle_id=md5(i::text)::uuid;
INSERT INTO public.vehicle_card_claims
SELECT vehicle_id,CASE WHEN i=7 THEN md5('6')::uuid ELSE observation_id END,card->>'url',
       CASE WHEN i=5 THEN 'dealer' ELSE 'private seller' END,NULL
FROM public.classified_asks_live JOIN generate_series(4,11) i ON vehicle_id=md5(i::text)::uuid
WHERE i NOT IN (8,10);

CREATE INDEX classified_asks_live_seen ON public.classified_asks_live (seen_at DESC);
CREATE INDEX classified_asks_live_until ON public.classified_asks_live (live_until);
\set wide `sed -n '/^CREATE INDEX IF NOT EXISTS classified_asks_live_board_scan/,/);$/p' supabase/migrations/20261203123900_classified_ask_board_population_fast_path.sql`
:wide
VACUUM (ANALYZE, INDEX_CLEANUP ON) public.classified_asks_live;

-- Compare all six population payloads, clocks, memberships, ordered pages
-- and anonymous disclosures. Exclude only the per-call snapshot times.
CREATE TEMP VIEW snapshots AS
SELECT jsonb_agg(jsonb_build_array(window_hours,newest_at,newest_seen_at,population)
                 ORDER BY window_hours) AS windows FROM public.classified_ask_board_population;
CREATE TEMP VIEW readers WITH (security_invoker=true) AS
SELECT (SELECT jsonb_agg(c ORDER BY cabinet) FROM public.card_cabinets(720) c) AS cabinets,
  public.classified_ask_board(p_hours=>720,p_cabinet=>1::smallint,p_limit=>40)-omit AS top_case,
  public.classified_ask_finds(true,false,p_hours=>72,p_limit=>160)-omit AS leads,
  public.classified_ask_finds(false,true,p_hours=>72,p_limit=>60)-omit AS sellers,
  public.classified_ask_finds(false,true,p_hours=>720,p_limit=>40)-omit AS phone,
  public.classified_ask_finds(true,true,p_hours=>72,p_limit=>160)-omit AS combined
FROM (SELECT ARRAY['as_of','since','population_as_of'] omit) x;
GRANT SELECT ON readers TO anon;
SELECT public.classified_ask_board_population_refresh();
SELECT windows AS old_windows FROM snapshots \gset
SET ROLE anon;
SELECT to_jsonb(r) AS original FROM readers r \gset
RESET ROLE;

\ir ../migrations/20261213142153_classified_live_reads.sql
SELECT 'public.classified_asks_live_window'::regclass::oid AS win,
       'public.classified_asks_live_price_candidates'::regclass::oid AS price \gset
\ir ../migrations/20261213142153_classified_live_reads.sql
SELECT pg_temp.ok('replay retains both indexes and the original board path',
  :win='public.classified_asks_live_window'::regclass::oid AND
  :price='public.classified_asks_live_price_candidates'::regclass::oid AND
  to_regclass('public.classified_asks_live_board_scan') IS NOT NULL);
SELECT pg_temp.ok('all configured windows refreshed', public.classified_ask_board_population_refresh()=6);
SELECT pg_temp.ok('population, latest listing and discovery clocks', windows=:'old_windows'::jsonb) FROM snapshots;
SELECT pg_stat_force_next_flush();
SELECT idx_tup_read AS refreshed, idx_tup_fetch AS fetched
FROM pg_stat_all_indexes WHERE indexrelid=:win \gset
SELECT pg_temp.ok('population refresh uses covering scan on all-visible fixture', :refreshed>0 AND :fetched=0);
SET ROLE anon;
SELECT pg_temp.ok('same cabinet membership counts and live IDs',
  jsonb_agg(c ORDER BY cabinet)=:'original'::jsonb->'cabinets') FROM public.card_cabinets(720) c;
RESET ROLE;
SELECT pg_stat_force_next_flush();
SELECT pg_temp.ok('cabinet also uses covering scan', idx_tup_read>:refreshed AND idx_tup_fetch=0)
FROM pg_stat_all_indexes WHERE indexrelid=:win;
SET ROLE anon;
SELECT pg_temp.ok('fresh anonymous results match',to_jsonb(r)=:'original'::jsonb) FROM readers r;
SELECT pg_temp.ok('time, proof, visibility and observation checks still apply',
  leads->>'matching'='4' AND leads#>>'{rows,1,seller_type}'='dealer'
  AND leads#>'{rows,2,seller_type}'='null'::jsonb AND leads#>'{rows,3,seller_type}'='null'::jsonb
  AND sellers->>'matching'='1' AND phone->>'matching'='2'
  AND phone#>>'{rows,1,vehicle_id}'=md5('9')::uuid::text AND phone#>'{rows,1,low_ask_until}'='null'::jsonb
  AND combined->>'matching'='1' AND combined#>>'{rows,0,vehicle_id}'=md5('4')::uuid::text)
FROM readers;
RESET ROLE;
SELECT pg_stat_force_next_flush();
SELECT pg_temp.ok('low ask selection uses the partial index', idx_tup_read>0)
FROM pg_stat_all_indexes WHERE indexrelid=:price;
UPDATE public.platform_config SET updated_at=now() WHERE config_key='classified_asks_live_fold_state';
SET ROLE anon;
SELECT pg_temp.ok('stale snapshot falls back to the same live answers',to_jsonb(r)=:'original'::jsonb) FROM readers r;
RESET ROLE;
