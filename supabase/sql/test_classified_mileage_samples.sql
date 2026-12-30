-- Fresh disposable PG17 only. Exercise the complete invoker reader and masked synthetic inputs.
-- This tests comparisons at read time. No changes to the listing fold or its schedule.
\set ON_ERROR_STOP on
\ir test_classified_marketplace_first_seen.sql
\ir ../migrations/20261228155842_classified_marketplace_first_seen.sql

ALTER TABLE public.mv_family_year_prices ADD year_from int, ADD year_to int, ADD miles_p50 int;

-- A stored sale group with nine odometers. The current sale group has ten.
-- The asking comparison is current and includes a tie at the listed mileage.
SELECT md5('mileage-fixture')::uuid AS family, md5('1')::uuid AS car,
       date_trunc('hour',now())-interval '2 hours' AS recent,
       date_trunc('hour',now())-interval '26 hours' AS prior \gset
UPDATE public.fixture_observations SET structured_data=
  (structured_data-'odometer_broken'-'odometer_rolled_over')||'{"mileage":120000}'::jsonb
  WHERE id=:'car';
UPDATE public.classified_asks_live SET year=1976, family_id=:'family', observation_id=:'car',
  card=card||jsonb_build_object('year',1976,'mileage',41000,'position',jsonb_build_object(
    'family_id',:'family'::uuid,'family','Fixture','basis','asked','share',0.3,
    'sold',jsonb_build_object('year_from',1971,'year_to',1981,'n',9,'offered',11,
      'as_of',:'prior'::timestamptz,'recency','{"dated":9,"days_730":2}'::jsonb,
      'miles','{"n":9,"p50":null,"at_or_below":null}'::jsonb),
    'asked',jsonb_build_object('year_from',1975,'year_to',1977,'n',11,'at_or_below',3,
      'as_of',:'recent'::timestamptz,'miles','{"n":12,"p50":120000,"at_or_below":null}'::jsonb)))
WHERE vehicle_id=:'car';
-- mv_family_year_prices is a fixture table in this transaction's disposable cluster.
INSERT INTO public.mv_family_year_prices(family_id,year,basis,year_from,year_to,n,n_miles,miles,miles_p50,as_of)
VALUES (:'family',1976,'sold',1971,1981,10,10,
  ARRAY[20000,30000,40000,50000,60000,70000,80000,90000,100000,120000],60000,:'recent'),
  (:'family',1976,'asked',1975,1977,12,12,
  ARRAY[30000,40000,50000,60000,70000,120000,120000,120000,150000,160000,170000,180000],120000,:'recent');

SET ROLE anon;
SELECT pg_temp.first_ask() AS baseline \gset
SELECT pg_temp.ok('fixture reaches the original mixed comparison',
  :'baseline'::jsonb #> '{position,sold,miles}'='{"n":9,"p50":null,"at_or_below":10}'::jsonb AND
  :'baseline'::jsonb->>'read_miles'='120000');
RESET ROLE;
SELECT oid AS reader_id, proacl::text AS reader_permissions
  FROM pg_proc WHERE proname='classified_ask_finds' \gset
\ir ../migrations/20261230130422_classified_mileage_samples.sql
\ir ../migrations/20261230130422_classified_mileage_samples.sql

SET ROLE anon;
SELECT pg_temp.first_ask() AS revised \gset
SELECT pg_temp.ok('a new rank never appears on nine stored readings',
  :'revised'::jsonb #> '{position,sold,miles,at_or_below}'='null'::jsonb AND
  :'revised'::jsonb #> '{position,sold,miles,updated}'=
    jsonb_build_object('n',10,'p50',60000,'at_or_below',10,'as_of',:'recent'::timestamptz));
SELECT pg_temp.ok('same edition counts ties once each and preserves the asking distribution',
  :'revised'::jsonb #> '{position,asked,miles}'='{"n":12,"p50":120000,"at_or_below":8}'::jsonb);
SELECT pg_temp.ok('the separate mileage comparison changes no other public fields',
  :'revised'::jsonb #- '{position,sold,miles,updated}' #- '{position,sold,miles,at_or_below}' =
  :'baseline'::jsonb #- '{position,sold,miles,at_or_below}');
RESET ROLE;

SELECT pg_temp.ok('reader identity, rights and invoker mode preserved',
  oid=:reader_id AND proacl::text=:'reader_permissions' AND NOT prosecdef AND provolatile='s')
FROM pg_proc WHERE proname='classified_ask_finds';
SET ROLE anon;
SELECT pg_temp.ok('scoped and main boards agree',
  public.classified_ask_board_scoped('Brand',p_hours=>24)->'rows'->0=:'revised'::jsonb);
RESET ROLE;

-- The parent contract only models anon. Exercise a second caller using its public-read fixtures.
BEGIN;
GRANT SELECT ON public.classified_ask_board_population, public.classified_asks_live, public.platform_config,
  public.vehicle_card_claims, public.fixture_observations, public.mv_family_year_prices,
  public.listing_exit_models, public.classified_ask_sources TO authenticated;
ALTER POLICY ask_read ON public.classified_asks_live TO anon,authenticated;
ALTER POLICY visible_only ON public.fixture_observations TO anon,authenticated;
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok('signed-in viewer sees the same readings in the fixture',
  pg_temp.first_ask()=:'revised'::jsonb);
ROLLBACK;

-- An earlier asking sample and a current sale sample travel independently.
BEGIN;
UPDATE public.classified_asks_live
SET card=jsonb_set(jsonb_set(jsonb_set(card,'{position,sold,as_of}',to_jsonb(:'recent'::timestamptz)),
  '{position,sold,miles}','{"n":10,"p50":60000,"at_or_below":null}'),
  '{position,asked,as_of}',to_jsonb(:'prior'::timestamptz))
WHERE vehicle_id=:'car';
SET LOCAL ROLE anon;
SELECT pg_temp.ok('same-time sale and newer ask, including equal counts across editions',
  a #> '{position,sold,miles}'='{"n":10,"p50":60000,"at_or_below":10}'::jsonb AND
  a #> '{position,asked,miles,at_or_below}'='null'::jsonb AND
  a #> '{position,asked,miles,updated}'=
    jsonb_build_object('n',12,'p50',120000,'at_or_below',8,'as_of',:'recent'::timestamptz))
FROM (SELECT pg_temp.first_ask() AS a) r;
ROLLBACK;

-- One bad input per comparison. Reject a different window, an impossible
-- sample, ambiguous dates, and a cached rank supplied by the card itself.
SELECT format($check$
  BEGIN;
  UPDATE public.%I SET %s WHERE %s;
  SET LOCAL ROLE anon;
  SELECT pg_temp.ok(%L,
    a #> '{position,sold,miles,at_or_below}'='null'::jsonb AND a #> '{position,sold,miles,updated}' IS NULL
    AND a #>> '{position,asked,miles,at_or_below}'='8')
    FROM (SELECT pg_temp.first_ask() AS a) r;
  ROLLBACK;$check$,relation,change,row_filter,'hold sale only: '||change)
FROM (VALUES
 ('mv_family_year_prices','basis=''sold''',ARRAY[
    'n_miles=9,miles=miles[1:9],miles_p50=NULL','n_miles=11','miles_p50=60001','year_from=1970','year_to=1982',
    'as_of=NULL','as_of=now()+interval ''1 hour''','as_of=now()-interval ''2 days''',
    'as_of=(SELECT (card #>> ''{position,sold,as_of}'')::timestamptz FROM public.classified_asks_live WHERE vehicle_id=md5(''1'')::uuid)']),
 ('classified_asks_live','vehicle_id=md5(''1'')::uuid',ARRAY[
    'card=card #- ''{position,sold,as_of}''',
    'card=jsonb_set(card,''{position,sold,as_of}'',''"not a clock"'')',
    'card=jsonb_set(card,''{position,sold,as_of}'',''"2026-02-31T02:00:00Z"'')',
    'card=jsonb_set(card #- ''{position,sold,year_from}'',''{position,sold,miles}'',
                   ''{"n":9,"at_or_below":10,"updated":{"n":10}}'')'])
) cases(relation,row_filter,changes) CROSS JOIN unnest(changes) AS change \gexec

SELECT format($check$
  BEGIN;
  UPDATE public.fixture_observations SET structured_data=structured_data||%L::jsonb WHERE id=md5('1')::uuid;
  SET LOCAL ROLE anon;
  SELECT pg_temp.ok(%L, a->>'read_miles' IS NULL
    AND a #> '{position,sold,miles,updated}' IS NULL
    AND a #> '{position,sold,miles,at_or_below}'='null'::jsonb
    AND a #> '{position,asked,miles,at_or_below}'='null'::jsonb)
    FROM (SELECT pg_temp.first_ask() AS a) r;
  ROLLBACK;$check$,change,'no reading: '||change)
FROM unnest(ARRAY['{"odometer_broken":true}','{"odometer_rolled_over":true}',
                  '{"mileage":0}','{"mileage":2000000}']) AS change \gexec

BEGIN;
UPDATE public.fixture_observations SET visible=false WHERE id=:'car';
SET LOCAL ROLE anon;
SELECT pg_temp.ok('a masked observation cannot supply the mileage',
  a->>'read_miles'='41000' AND a #>> '{position,sold,miles,updated,at_or_below}'='3'
  AND a #>> '{position,asked,miles,at_or_below}'='2')
  FROM (SELECT pg_temp.first_ask() AS a) r;
ROLLBACK;
BEGIN;
UPDATE public.classified_asks_live SET card=card||'{"marketplace_ask_screened":true,"marketplace_parts_only":true}'
WHERE vehicle_id=:'car';
SET LOCAL ROLE anon;
SELECT pg_temp.ok('no positions on a screened parts-only card', pg_temp.first_ask()->'position'='null'::jsonb);
ROLLBACK;

\ir ../rollbacks/20261230130422_classified_mileage_samples_down.sql
\ir ../rollbacks/20261230130422_classified_mileage_samples_down.sql
SET ROLE anon;
SELECT pg_temp.ok('exact rollback and unchanged stored card',
  pg_temp.finds_md5()='fe77f12aa09c61ec21bca75c3aa1f4bc' AND pg_temp.first_ask()=:'baseline'::jsonb);
RESET ROLE;
