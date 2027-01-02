-- Disposable fixture of the actual live finish function shape on 2027-01-02.
-- Run only against the dedicated CI DB. No production writes.
DO $$ BEGIN
 IF current_database() <> 'dm_refinement_bat_finish_roles_ci' THEN
   RAISE EXCEPTION 'Use the dedicated disposable fixture database';
 END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.auction_events (
 id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text, outcome text,
 auction_end_date timestamptz, high_bid numeric, winning_bid numeric,
 duplicate_of uuid, price_basis_conflict boolean, raw_data jsonb
);
CREATE TABLE public.hammer_predictions (
 model_version integer, auction_event_id uuid, predicted_at timestamptz, lot_close_at timestamptz,
 lot_outcome text,predicted_low numeric,predicted_hammer numeric,predicted_high numeric,
 actual_hammer numeric
);
-- Existing profile reader is separately tested with its real native witness fixture.
-- This stub tests the backfill admission and exact keyed metadata update, not source parsing.
CREATE FUNCTION public.vehicle_profile_read(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('sections',jsonb_build_array(jsonb_build_object('header_form',jsonb_build_object(
   'evidence',jsonb_build_object('binding','bat_after_reserve_v1',
     'auction_event_id','c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d',
     'source_url','https://bringatrailer.com/listing/1977-porsche-911s-targa-83',
     'vehicle_id',$1,'observation_id','8d6abd66-dd15-4aed-b6d9-53b7b4c1d575',
     'page_observation_id','ae8e344c-fb8e-4472-b59f-fb19d7b86393'),
   'reserve_result',jsonb_build_object('observation_id','5f1f15d9-a41c-4878-b6a0-b783269bb020',
      'amount',45000,'currency','USD','reported','reserve_not_met','at','2026-12-03T18:39:55Z'),
   'items',jsonb_build_array(jsonb_build_object('value',jsonb_build_object('amount',55000,'result_kind','reported_sale','at','2026-12-03T19:49:18Z')))))))
$$;
CREATE OR REPLACE FUNCTION public.finish_track_record_compute()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH fault AS (
    SELECT f.from_at, f.to_at, f.reason
    FROM (VALUES (timestamptz '2026-11-07 21:24:00+00', timestamptz '2026-11-07 21:25:00+00',
                  'written by the Mac writer while its clock ran 3 h 35 min slow, so hours to close are overstated')) f(from_at, to_at, reason)
  ), p_b AS (
    SELECT p.model_version AS model, p.auction_event_id AS lot, p.predicted_at, p.lot_close_at AS close_at, p.lot_outcome,
           p.predicted_low AS lo, p.predicted_hammer AS est, p.predicted_high AS hi,
           CASE
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 3600 THEN 0
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 21600 THEN 1
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 86400 THEN 6
             WHEN extract(epoch FROM p.lot_close_at - p.predicted_at) < 259200 THEN 24
             ELSE 72
           END AS from_hours
    FROM public.hammer_predictions p
    WHERE p.model_version IN (32, 33)
      AND p.lot_outcome IN ('sold', 'reserve_not_met')
      AND p.predicted_at <= p.lot_close_at
      AND p.predicted_low IS NOT NULL AND p.predicted_hammer IS NOT NULL AND p.predicted_high IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM fault f WHERE p.predicted_at >= f.from_at AND p.predicted_at < f.to_at)
  ), p_one_by_outcome AS MATERIALIZED (
    SELECT DISTINCT ON (b.model, b.lot, b.from_hours, b.lot_outcome) b.*
    FROM p_b b
    ORDER BY b.model, b.lot, b.from_hours, b.lot_outcome, b.predicted_at DESC
  ), distinct_lots AS MATERIALIZED (
    SELECT DISTINCT lot FROM p_one_by_outcome
  ), ae_lots AS MATERIALIZED (
    SELECT ae.id, ae.winning_bid, ae.high_bid
    FROM distinct_lots dl
    JOIN public.auction_events ae ON ae.id = dl.lot
    WHERE ae.winning_bid > 0 OR ae.high_bid > 0
  ), one AS (
    SELECT DISTINCT ON (o.model, o.lot, o.from_hours)
      o.model, o.lot, o.predicted_at, o.close_at, o.lot_outcome, o.lo, o.est, o.hi,
      CASE WHEN o.lot_outcome = 'sold' AND ae.winning_bid > 0 THEN ae.winning_bid
           WHEN o.lot_outcome = 'reserve_not_met' AND ae.high_bid > 0 THEN ae.high_bid END AS final,
      o.from_hours,
      CASE o.from_hours WHEN 0 THEN 1 WHEN 1 THEN 6 WHEN 6 THEN 24 WHEN 24 THEN 72 ELSE NULL END AS to_hours
    FROM p_one_by_outcome o
    JOIN ae_lots ae ON ae.id = o.lot
    WHERE (o.lot_outcome = 'sold' AND ae.winning_bid > 0)
       OR (o.lot_outcome = 'reserve_not_met' AND ae.high_bid > 0)
    ORDER BY o.model, o.lot, o.from_hours, o.predicted_at DESC
  ), agg AS (
    SELECT o.model, o.from_hours, o.to_hours, count(*) AS lots,
           count(*) FILTER (WHERE o.final BETWEEN o.lo AND o.hi) AS inside,
           count(*) FILTER (WHERE o.final < o.lo) AS below,
           count(*) FILTER (WHERE o.final > o.hi) AS above,
           count(*) FILTER (WHERE o.lot_outcome = 'sold') AS sold,
           round((percentile_cont(0.5) WITHIN GROUP (ORDER BY abs(o.est - o.final) / o.final))::numeric * 100, 1) AS median_miss_pct,
           min(o.close_at) AS first_close, max(o.close_at) AS last_close
    FROM one o GROUP BY o.model, o.from_hours, o.to_hours
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'rule', 'Each lot counts once per window: its last estimate made that many hours before the close, against the final bid '
            || '(the hammer when it sold, the high bid when the reserve was not met). Inside = the final bid fell in the 80% range.',
    'columns', jsonb_build_array('model', 'from_hours', 'to_hours', 'lots', 'inside', 'below', 'above', 'sold',
                                 'median_miss_pct', 'first_close', 'last_close'),
    'rows', coalesce((SELECT jsonb_agg(jsonb_build_array(a.model, a.from_hours, a.to_hours, a.lots, a.inside, a.below, a.above,
                                                          a.sold, a.median_miss_pct, a.first_close, a.last_close)
                                       ORDER BY a.model, a.from_hours) FROM agg a), '[]'::jsonb),
    'held_out', (SELECT jsonb_agg(jsonb_build_object('from', f.from_at, 'to', f.to_at, 'reason', f.reason,
                         'rows', (SELECT count(*) FROM public.hammer_predictions p
                                  WHERE p.model_version IN (32, 33) AND p.predicted_at >= f.from_at AND p.predicted_at < f.to_at)))
                 FROM fault f)
  );
$function$;
INSERT INTO public.vehicles(id) VALUES
 ('0d054715-e07a-46ff-89c9-9a4f8620f3b2'),
 (md5('normal car')::uuid),
 (md5('another car')::uuid);
INSERT INTO auction_events VALUES
 ('c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d','0d054715-e07a-46ff-89c9-9a4f8620f3b2','bat',
  'https://bringatrailer.com/listing/1977-porsche-911s-targa-83','sold','2026-12-03 18:39:55Z',55000,55000,NULL,false,
  '{"extractor":"extract-bat-core","listing_url":"https://bringatrailer.com/listing/1977-porsche-911s-targa-83"}'),
 (md5('ordinary')::uuid,md5('normal car')::uuid,'bat','https://bringatrailer.com/listing/normal','sold','2026-12-03 18:39:55Z',55000,55000,NULL,false,
  '{"extractor":"extract-bat-core","listing_url":"https://bringatrailer.com/listing/normal"}'),
 (md5('wrong clock')::uuid,md5('another car')::uuid,'bat','https://bringatrailer.com/listing/bad','sold','2026-12-03 18:39:55Z',55000,55000,NULL,false,
  '{"extractor":"extract-bat-core","listing_url":"https://bringatrailer.com/listing/bad","reserve_result":{"reported":"reserve_not_met","amount":45000,"at":"2026-12-03T18:39:55Z","sale_recorded_at":"not a clock"}}');
INSERT INTO hammer_predictions
SELECT 32,id,'2026-12-03 16:00Z','2026-12-03 18:36Z','sold',50000,55000,60000,55000 FROM auction_events;
INSERT INTO hammer_predictions VALUES
 (31,'c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d','2026-12-02 16:00Z','2026-12-03 18:36Z','sold',50000,55000,60000,55000);
SELECT set_config('test.previous_finish',pg_get_functiondef('public.finish_track_record_compute()'::regprocedure),false);
DO $$ DECLARE r jsonb; BEGIN
 r:=finish_track_record_compute()#>'{rows,0}';
 ASSERT r->>3='3' AND r->>4='3' AND r->>7='3',r::text;
END $$;
\ir ../migrations/20270102140501_bat_reserve_finish_fold.sql
\ir ../migrations/20270102140501_bat_reserve_finish_fold.sql
DO $$ DECLARE r jsonb; BEGIN
 r:=finish_track_record_compute()#>'{rows,0}';
 ASSERT r->>0='32' AND r->>3='3' AND r->>4='2' AND r->>5='1' AND r->>7='2',r::text;
 ASSERT (SELECT raw_data#>>'{reserve_result,amount}' FROM auction_events WHERE id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d')='45000';
 ASSERT (SELECT winning_bid FROM auction_events WHERE id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d')=55000;
 ASSERT (SELECT actual_hammer FROM hammer_predictions WHERE model_version=31)=55000;
END $$;
\ir ../rollbacks/20270102140501_bat_reserve_finish_fold_down.sql
\ir ../rollbacks/20270102140501_bat_reserve_finish_fold_down.sql
DO $$ BEGIN
 ASSERT pg_get_functiondef('public.finish_track_record_compute()'::regprocedure)=current_setting('test.previous_finish');
 ASSERT NOT (SELECT raw_data?'reserve_result' FROM auction_events WHERE id='c6d79cd2-b2d3-41e7-a840-d8e2b4c67b0d');
 ASSERT (SELECT raw_data?'reserve_result' FROM auction_events WHERE id=md5('wrong clock')::uuid);
END $$;
