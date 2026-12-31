-- source_delivery_watch: every source is held to what it has delivered before, field by field.
--
-- WHY. In December 2026, 49,066 Facebook listings landed and none had a second photo; the last that did landed on 2026-10-28.
-- Each row was valid, so no constraint, job or test failed. Nothing compared a source with its own past.
--
-- WHAT. source_delivery_fold() reads the cars that arrived in one hour, 48 hours after it ended (photos and VINs land after the
-- car), and adds them to source_delivery_daily: day x source x field, cars read and cars that have it. source_delivery_watch()
-- fails, and turns red in v_job_health, when a source's last 3 counted days hold under half the share of its best week.
-- The best week does not age out: after a month of zeros a rolling average calls zero normal. A lasting change is accepted
-- with a row in source_delivery_rules, with its reason; the same table holds a floor for a field that was lost before counting began.
--
-- COST. One hour of arrivals (265 cars, 2026-12-29 14:00Z) read in 0.68 s, by idx_vehicles_created_at_id and one index probe per
-- car. An hour is read up to 2,000 cars, so a bulk load cannot stall the count: a share, not a census.
-- NOT CHANGED. Reads vehicles and vehicle_images; writes only its own tables.
-- REVERT. supabase/rollbacks/20261231151500_source_delivery_watch_down.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.source_delivery_daily (
  day date NOT NULL,
  source text NOT NULL,
  field text NOT NULL CHECK (field IN ('vin', 'price', 'mileage', 'photo', 'photo_set')),
  cars integer NOT NULL CHECK (cars >= 0),
  has_it integer NOT NULL CHECK (has_it BETWEEN 0 AND cars),
  PRIMARY KEY (source, field, day)
);
COMMENT ON TABLE public.source_delivery_daily IS
  'What each source delivered, by the day its cars arrived: cars read and how many had the field 48 hours or more later. Written by source_delivery_fold(). Up to 2,000 cars an hour are read, so use the share, not the count. Read through v_source_delivery.';
COMMENT ON COLUMN public.source_delivery_daily.day IS 'UTC day the cars were created in vehicles, not the day they were listed or counted.';
COMMENT ON COLUMN public.source_delivery_daily.source IS 'vehicles.discovery_source. "unrecorded" where the car names none.';
COMMENT ON COLUMN public.source_delivery_daily.field IS 'vin; price (asking or sale, above zero); mileage; photo (one or more); photo_set (two or more).';
COMMENT ON COLUMN public.source_delivery_daily.cars IS 'Cars read, less those deleted by then.';
COMMENT ON COLUMN public.source_delivery_daily.has_it IS 'Of those, the cars that had the field when read. Says it is stored, not that it is right.';

CREATE TABLE IF NOT EXISTS public.source_delivery_rules (
  source text NOT NULL,
  field text NOT NULL,
  min_share numeric CHECK (min_share > 0 AND min_share <= 1),
  best_from date,
  reason text NOT NULL CHECK (btrim(reason) <> ''),
  added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (source, field),
  CHECK (min_share IS NOT NULL OR best_from IS NOT NULL)
);
COMMENT ON TABLE public.source_delivery_rules IS
  'Exceptions to comparing a source with its own best week: a floor it has to reach, or a day before which its past no longer counts. One row per source and field, with the reason.';
COMMENT ON COLUMN public.source_delivery_rules.source IS 'As in source_delivery_daily.source.';
COMMENT ON COLUMN public.source_delivery_rules.field IS 'As in source_delivery_daily.field.';
COMMENT ON COLUMN public.source_delivery_rules.min_share IS 'Share of cars that must have the field, 0 to 1. Blank: no floor, only the best week.';
COMMENT ON COLUMN public.source_delivery_rules.best_from IS 'Accepts a lasting change: weeks before this day are not compared any more. Blank: all counted weeks are.';
COMMENT ON COLUMN public.source_delivery_rules.reason IS 'What was measured or decided, and when.';
COMMENT ON COLUMN public.source_delivery_rules.added_at IS 'When the rule was recorded.';

CREATE TABLE IF NOT EXISTS public.source_delivery_cursor (
  only_row boolean PRIMARY KEY DEFAULT true CHECK (only_row),
  next_hour timestamptz NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.source_delivery_cursor IS 'One row: the next hour of arrivals source_delivery_fold() will read. Moved in the same transaction as the counts, so no hour is added twice.';
COMMENT ON COLUMN public.source_delivery_cursor.only_row IS 'Always true; holds the table to one row.';
COMMENT ON COLUMN public.source_delivery_cursor.next_hour IS 'Start of the first hour not counted yet.';
COMMENT ON COLUMN public.source_delivery_cursor.started_at IS 'When counting began. The watch allows four days from here to work through the past.';

ALTER TABLE public.source_delivery_daily ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.source_delivery_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.source_delivery_cursor ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.source_delivery_daily, public.source_delivery_rules, public.source_delivery_cursor FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.source_delivery_daily, public.source_delivery_rules, public.source_delivery_cursor TO service_role;

-- From 2026-10-12, so that the last weeks with Facebook photo sets are in the record.
INSERT INTO public.source_delivery_cursor (next_hour) VALUES ('2026-10-12 00:00Z') ON CONFLICT DO NOTHING;
INSERT INTO public.source_delivery_rules (source, field, min_share, reason) VALUES
  ('facebook_marketplace', 'photo_set', 0.05,
   'Facebook sellers post sets. 34 of 400 cars that arrived 2026-10-25 12:00-18:00Z hold two photos or more; 0 of the 300 newest did on 2026-12-31, as the importer sends the lead photo only.')
ON CONFLICT DO NOTHING;
DO $$ BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('source_delivery_rules', 'enforced', 'policy', 'reason');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.source_delivery_fold(p_budget interval DEFAULT '8 seconds')
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_hour timestamptz; v_done integer := 0;
BEGIN
  SELECT c.next_hour INTO v_hour FROM public.source_delivery_cursor c FOR UPDATE SKIP LOCKED;
  WHILE v_hour IS NOT NULL AND v_hour + interval '49 hours' <= now() AND clock_timestamp() < statement_timestamp() + p_budget LOOP
    WITH car AS MATERIALIZED (
      SELECT v.id, coalesce(nullif(btrim(v.discovery_source), ''), 'unrecorded') AS source, v.deleted_at,
             nullif(btrim(v.vin), '') IS NOT NULL AS vin, coalesce(v.asking_price > 0, false) OR coalesce(v.sale_price > 0, false) AS price,
             v.mileage IS NOT NULL AS mileage
        FROM public.vehicles v
       WHERE v.created_at >= v_hour AND v.created_at < v_hour + interval '1 hour'
       ORDER BY v.created_at, v.id LIMIT 2000),
    seen AS (
      SELECT c.*, p.n FROM car c
       CROSS JOIN LATERAL (SELECT count(*) AS n FROM (SELECT 1 FROM public.vehicle_images i WHERE i.vehicle_id = c.id LIMIT 2) x) p
       WHERE c.deleted_at IS NULL)
    INSERT INTO public.source_delivery_daily AS d (day, source, field, cars, has_it)
    SELECT (v_hour AT TIME ZONE 'UTC')::date, s.source, f.field, count(*), count(*) FILTER (WHERE f.ok)
      FROM seen s
     CROSS JOIN LATERAL (VALUES ('vin', s.vin), ('price', s.price), ('mileage', s.mileage), ('photo', s.n >= 1), ('photo_set', s.n >= 2)) f(field, ok)
     GROUP BY s.source, f.field
    ON CONFLICT (source, field, day) DO UPDATE SET cars = d.cars + EXCLUDED.cars, has_it = d.has_it + EXCLUDED.has_it;
    v_hour := v_hour + interval '1 hour';
    v_done := v_done + 1;
  END LOOP;
  IF v_done > 0 THEN UPDATE public.source_delivery_cursor SET next_hour = v_hour; END IF;
  RETURN v_done;
END;
$function$;
COMMENT ON FUNCTION public.source_delivery_fold(interval) IS
  'Counts, hour by hour, which fields the cars of each source have 48 hours after they arrived. Stops at the time budget and goes on from there next run. Returns the hours read.';

CREATE OR REPLACE VIEW public.v_source_delivery WITH (security_invoker = true) AS
WITH edge AS (SELECT (c.next_hour AT TIME ZONE 'UTC')::date AS day FROM public.source_delivery_cursor c),
kept AS (
  SELECT d.source, d.field, d.day, d.cars, d.has_it, d.day >= e.day - 3 AS is_recent, r.best_from
    FROM public.source_delivery_daily d CROSS JOIN edge e
    LEFT JOIN public.source_delivery_rules r USING (source, field)
   WHERE d.day < e.day),
recent AS (SELECT source, field, sum(cars) AS cars, sum(has_it) AS has_it FROM kept WHERE is_recent GROUP BY 1, 2),
best AS (
  SELECT DISTINCT ON (w.source, w.field) w.source, w.field, w.week, w.has_it / w.cars::numeric AS share
    FROM (SELECT source, field, date_trunc('week', day)::date AS week, sum(cars) AS cars, sum(has_it) AS has_it
            FROM kept WHERE NOT is_recent AND day >= coalesce(best_from, '-infinity') GROUP BY 1, 2, 3 HAVING sum(cars) >= 200) w
   ORDER BY w.source, w.field, w.has_it / w.cars::numeric DESC, w.week DESC)
SELECT n.source, n.field, n.cars AS recent_cars, round(n.has_it / nullif(n.cars, 0)::numeric, 4) AS recent_share,
       round(b.share, 4) AS best_share, b.week AS best_week, r.min_share,
       CASE WHEN n.cars < 50 THEN 'too few'
            WHEN n.has_it / n.cars::numeric < r.min_share THEN 'below floor'
            WHEN b.share >= 0.10 AND n.has_it / n.cars::numeric < b.share / 2 THEN 'dropped'
            WHEN b.share IS NULL THEN 'no history'
            ELSE 'holds' END AS verdict
  FROM recent n
  LEFT JOIN best b USING (source, field)
  LEFT JOIN public.source_delivery_rules r USING (source, field);
COMMENT ON VIEW public.v_source_delivery IS
  'Each source and field: the share of cars that had it in the last 3 counted days, against the best week on record (200 cars or more). dropped: under half of it. below floor: under source_delivery_rules.min_share. too few: under 50 cars, not judged.';
REVOKE ALL ON public.v_source_delivery FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_source_delivery TO service_role;

CREATE OR REPLACE FUNCTION public.source_delivery_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE c public.source_delivery_cursor; v_lost text; v_n integer;
BEGIN
  SELECT * INTO c FROM public.source_delivery_cursor;
  IF c.next_hour IS NULL OR c.next_hour < now() - interval '4 days' THEN
    IF c.started_at > now() - interval '4 days' THEN RETURN jsonb_build_object('counting_from', c.next_hour); END IF;
    RAISE EXCEPTION 'source delivery is not being counted: stopped at %', coalesce(c.next_hour::text, 'no cursor');
  END IF;
  SELECT count(*) FILTER (WHERE d.verdict IN ('dropped', 'below floor')),
         string_agg(format('%s %s %s%% of %s cars (%s)', d.source, d.field, round(100 * d.recent_share, 1), d.recent_cars,
                           CASE WHEN d.verdict = 'dropped' THEN format('best week %s: %s%%', d.best_week, round(100 * d.best_share, 1))
                                ELSE format('floor %s%%', round(100 * d.min_share, 1)) END), '; ' ORDER BY d.recent_cars DESC, d.source, d.field)
           FILTER (WHERE d.verdict IN ('dropped', 'below floor'))
    INTO v_n, v_lost FROM public.v_source_delivery d;
  IF v_n > 0 THEN RAISE EXCEPTION 'sources deliver less than before: %', v_lost; END IF;
  RETURN jsonb_build_object('counted_to', c.next_hour, 'lost', 0);
END;
$function$;
COMMENT ON FUNCTION public.source_delivery_watch() IS
  'Fails, naming each source and field, when v_source_delivery says dropped or below floor, or when counting has stopped. The failure is the signal.';
REVOKE ALL ON FUNCTION public.source_delivery_fold(interval), public.source_delivery_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.source_delivery_fold(interval), public.source_delivery_watch() TO service_role;

DO $job$
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  PERFORM cron.schedule('source-delivery-fold', '6-59/10 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '3s'; SELECT public.source_delivery_fold();$cmd$);
  PERFORM cron.schedule('source-delivery-watch', '21 */6 * * *',
    $cmd$SET statement_timeout = '20s'; SET lock_timeout = '3s'; SELECT public.source_delivery_watch();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'source-delivery-fold') THEN
    PERFORM public.job_registry_register('source-delivery-fold', 'skylar',
      'Counts which fields (VIN, price, mileage, photos) the cars of every source have two days after they arrive.',
      50000, 7, 0.2, interval '1 day', 0.02,
      'One hour of arrivals took 0.68 s on 2026-12-31 (265 cars). A run stops starting hours after 8 s; once the past is counted most runs read nothing.',
      'migration 20261231151500_source_delivery_watch', false, 3, 'supabase/migrations/20261231151500_source_delivery_watch.sql');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'source-delivery-watch') THEN
    PERFORM public.job_registry_register('source-delivery-watch', 'skylar',
      'Fails when a source delivers under half of a field it used to, such as Facebook photo sets, or goes under its floor.',
      20000, 1, 0.5, interval '1 day', 0.001,
      'Reads source_delivery_daily only: about 5 rows per source per day, every 6 hours. A failure is the signal.',
      'migration 20261231151500_source_delivery_watch', true, 3, 'supabase/migrations/20261231151500_source_delivery_watch.sql');
  END IF;
END
$job$;
COMMIT;
