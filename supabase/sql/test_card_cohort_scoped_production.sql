-- Empty disposable PG17 only. Install the input contract and both real
-- pre-repair renderers/fold. Board data is synthetic; no live writes.
\ir test_card_production_scope.sql
CREATE SCHEMA cron;
CREATE TABLE cron.job(jobname text,schedule text,command text);
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job VALUES($1,$2,$3); SELECT 1::bigint $$;
CREATE TABLE public.card_frames(key text PRIMARY KEY,name text,rule text,weight int,retired_at timestamptz);
INSERT INTO public.card_frames SELECT key,key,'Fixture',1,NULL FROM
  unnest(ARRAY['arcane','battle','creature','house','stages','tech']) key;
CREATE TABLE public.card_number_state(id boolean,caught_up_at timestamptz);
CREATE TABLE public.card_number_families(make_key text,model_key text,total int);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY);
CREATE TABLE public.fixture_face(
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id),frame_key text,frame_name text,frame_rule text,headline_value text,headline_label text,headline_basis text,
  horsepower integer,torque integer,stats jsonb,trim text,body text,photos integer,seen integer,vin_present boolean,vin_confidence integer,
  card_no integer,card_total integer,cylinders integer,condition text,engine_text text,title_status text,fuel text,interior text,
  claim_observation_id uuid REFERENCES public.vehicle_observations(id),claim_url text,claim_at timestamptz,claim_trust numeric,seller_type text);
CREATE TABLE public.vehicle_card_face_fold(LIKE public.fixture_face,card_n int,card_make_key text,card_model_key text);
CREATE FUNCTION public.vehicle_card_face_live(uuid[]) RETURNS SETOF public.fixture_face LANGUAGE sql STABLE AS $$
  SELECT f.* FROM public.fixture_face f JOIN public.vehicles v ON v.id=f.vehicle_id WHERE f.vehicle_id=ANY($1) AND v.is_public AND v.deleted_at IS NULL $$;
INSERT INTO public.fixture_face(vehicle_id,frame_key,frame_name,frame_rule) VALUES(pg_temp.k(1),'house','Fixture house','base card');
CREATE FUNCTION public.market_pulse_live() RETURNS jsonb LANGUAGE sql STABLE RETURN '{"auctions":[]}'::jsonb;
CREATE TABLE public.clean_vehicle_prices(is_sold boolean,best_price numeric);
INSERT INTO public.clean_vehicle_prices VALUES(true,10000);
CREATE TABLE public.classified_asks_live(vehicle_id uuid REFERENCES public.vehicles(id),current_price numeric,source_platform text,family_id uuid,
  seen_at timestamptz,live_until timestamptz,listed_at timestamptz);
INSERT INTO public.classified_asks_live VALUES(pg_temp.k(1),2000,'fixture',pg_temp.k(2),now(),now()+interval '1 day',now());
CREATE TABLE public.auction_events_canonical(vehicle_id uuid REFERENCES public.vehicles(id),source text,outcome text,watchers int,auction_end_date timestamptz);
CREATE TABLE public.vehicle_condition_scores(vehicle_id uuid REFERENCES public.vehicles(id),percentile_within_ymm numeric,computed_at timestamptz);
GRANT SELECT ON public.card_frames,public.card_number_state,public.card_number_families,public.fixture_face,
 public.vehicle_card_face_fold TO anon,authenticated,service_role;

\ir ../migrations/20261204143000_card_cohort_dress_cabinet_fold.sql
\ir ../migrations/20261204161000_card_cohort_watchers_change.sql
-- Existing feed owner starts with its normal production-free LX row. Simulate
-- the retained, incorrectly counted row as the newest result, preserving all
-- nonproduction score inputs so the changed-basis predicate is decisive.
SELECT public.card_cohort_fold_run(1);
CREATE TEMP TABLE before_count AS SELECT count(*)::int n FROM public.vehicle_card_cohort;
INSERT INTO public.vehicle_card_cohort
SELECT (jsonb_populate_record(NULL::public.vehicle_card_cohort,to_jsonb(c)||jsonb_build_object(
 'as_of',now(),'produced',4993,'rarity_tier','rare','production_url','https://example.test/stale-cobra',
 'frame_key','tech','parallel_tier','ultra'))).* FROM public.vehicle_card_cohort c WHERE c.vehicle_id=pg_temp.k(1) ORDER BY c.as_of DESC LIMIT 1;
SET ROLE anon;
SELECT pg_temp.ok('old renderers show obsolete stored count, frame and finish',
  (SELECT produced=4993 FROM public.card_cohort(ARRAY[pg_temp.k(1)]))
  AND (SELECT frame_key='tech' FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]))
  AND (SELECT parallel_key='gold' FROM public.vehicle_card_foil(ARRAY[pg_temp.k(1)])));
RESET ROLE;

\ir ../migrations/20261205024718_card_cohort_scoped_production.sql
SET ROLE anon;
SELECT pg_temp.ok('unsupported cached count is never shown or replaced by older matching history',
  NOT EXISTS(SELECT FROM public.card_cohort(ARRAY[pg_temp.k(1)])) AND
  NOT EXISTS(SELECT FROM public.card_cohorts_with_current_production(ARRAY[pg_temp.k(1)])));
SELECT pg_temp.ok('face and foil stop reading the unsupported cached dress before refresh',
  (SELECT frame_key='house' FROM public.vehicle_card_face(ARRAY[pg_temp.k(1)]))
  AND (SELECT parallel_key<>'gold' AND produced IS NULL AND tier='unrated' FROM public.vehicle_card_foil(ARRAY[pg_temp.k(1)])));
RESET ROLE;
SELECT pg_temp.ok('one ordinary fold appends the correction even when points and true dress did not change',
  (public.card_cohort_fold_run(1)->>'written')::int=1);
SELECT pg_temp.ok('stored history retained and the next ordinary pass is idempotent',
  EXISTS(SELECT FROM public.vehicle_card_cohort WHERE produced=4993) AND (public.card_cohort_fold_run(1)->>'written')::int=0);
SET ROLE anon;
SELECT pg_temp.ok('newest cohort visible, now supported, through unchanged public RPC',
  (SELECT produced IS NULL AND rarity_tier='unrated' FROM public.card_cohort(ARRAY[pg_temp.k(1)])));
RESET ROLE;
