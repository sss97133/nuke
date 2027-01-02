-- PurpleWave cars held get the mileage and transmission the house states for them.
--
-- Defect, measured 2027-01-01: none of the 1,366 PurpleWave cars held (vehicle_events source_platform 'purplewave') had a mileage,
--   though 1,237 of their PurpleWave snapshots state one on a labelled line ("Miles: 95,684 on odometer"); 1,320 state a
--   transmission ("TransmissionAutomatic") and had none. Cause: poll-listing-feeds/purplewave.ts handed ingest the description, the
--   VIN and the photos only. The same change (purplewaveDescription.ts, purplewaveStatedSpecs) hands ingest both values for every
--   new lot.
-- This pass: the cars already held, once, read from each car's newest PurpleWave snapshot (vehicle_observations,
--   extraction_method purplewave_public_snapshot_v1, content_text is the lot's own description), not from vehicles.description,
--   which can hold another listing's text for a matched car (18 of the 1,366 differ). Same rule as the code: exactly one labelled
--   reading, no caveat anywhere in the text (not actual, not verified, a discrepancy, exempt, unknown, broken), never over a value
--   a car already has. "Hours: <n> on meter" is equipment hours and is never a mileage.
-- How: a tick of 200 cars a minute (cron purplewave-stated-specs-fill), each run its own short transaction under the 9 s limit;
--   every car it examines gets a row in purplewave_stated_spec_fills, filled or not, so each is examined once. The tick
--   unschedules its own job when no car is left: about seven runs.
-- Rows written: vehicles.mileage, mileage_source, transmission, transmission_source (only where null); one row per car in
--   purplewave_stated_spec_fills; cron.job and job_registry for the tick. Undo: UPDATE public.vehicles v SET mileage = NULL,
--   mileage_source = NULL FROM public.purplewave_stated_spec_fills f WHERE f.vehicle_id = v.id AND f.mileage IS NOT NULL
--   AND v.mileage = f.mileage AND v.mileage_source = 'purplewave_stated_odometer'; and the same for transmission with
--   'purplewave_stated_transmission'.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.purplewave_stated_spec_fills (
  vehicle_id     uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  mileage        integer,
  transmission   text,
  observation_id uuid REFERENCES public.vehicle_observations(id) ON DELETE SET NULL,
  observed_at    timestamptz,
  filled_at      timestamptz NOT NULL DEFAULT now(),
  filled_by      text NOT NULL DEFAULT 'purplewave_stated_specs_fill_tick (migration 20270101235000)'
);
COMMENT ON TABLE public.purplewave_stated_spec_fills IS 'One row per PurpleWave car the one-off pass of migration 20270101235000 examined: what it wrote from the house''s own labelled line, if anything, and the snapshot it read. The record of that pass and its undo; nothing else reads it.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.vehicle_id IS 'The car examined.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.mileage IS 'The mileage written (from "Miles: <n> on odometer"), or null when none was written.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.transmission IS 'The transmission written (Automatic or Manual), or null when none was written.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.observation_id IS 'The PurpleWave snapshot (vehicle_observations) that was read; null when the car had none.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.observed_at IS 'When that snapshot was read from the house.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.filled_at IS 'When the pass examined the car.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.filled_by IS 'What examined it.';
REVOKE ALL ON public.purplewave_stated_spec_fills FROM PUBLIC, anon, authenticated;
ALTER TABLE public.purplewave_stated_spec_fills ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.purplewave_stated_specs_fill_tick(p_limit integer DEFAULT 200)
RETURNS integer LANGUAGE plpgsql SET search_path = public, pg_temp AS $fn$
-- house-ok: PurpleWave's own description format ("Miles: <n> on odometer"); no other house writes it.
DECLARE
  c_miles  CONSTANT text := '(?:^|\n)\s*Miles\s*:\s*([0-9][0-9,]{0,8})\s+on odometer[ \t]*(?=\n|$)';
  c_caveat CONSTANT text := '\m(not actual|mileage has not been verified|odometer discrepancy|discrepancy will be marked|true miles( are)? unknown|tmu|exempt|mileage unknown|miles unknown|odometer (is )?(broken|inoperable|not working|rolled)|exceeds mechanical limits|rolled over)\M';
  c_trans  CONSTANT text := '(?:^|\n)\s*Transmission\s*:?\s*(Automatic|Manual)\M';
  v_n integer;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS pw_fill (vehicle_id uuid, observation_id uuid, observed_at timestamptz, mileage integer, transmission text) ON COMMIT DROP;
  TRUNCATE pw_fill;
  INSERT INTO pw_fill
  SELECT v.id, o.id, o.observed_at,
         CASE WHEN v.mileage IS NULL AND v.deleted_at IS NULL AND m.n = 1 AND o.content_text !~* c_caveat
              THEN replace((regexp_match(o.content_text, c_miles, 'i'))[1], ',', '')::integer END,
         CASE WHEN v.transmission IS NULL AND v.deleted_at IS NULL AND t.kinds = 1
              THEN initcap((regexp_match(o.content_text, c_trans, 'i'))[1]) END
    FROM (SELECT DISTINCT e.vehicle_id FROM public.vehicle_events e
           WHERE e.source_platform = 'purplewave' AND e.vehicle_id IS NOT NULL
             AND NOT EXISTS (SELECT 1 FROM public.purplewave_stated_spec_fills d WHERE d.vehicle_id = e.vehicle_id)
           ORDER BY e.vehicle_id LIMIT least(greatest(coalesce(p_limit, 200), 1), 500)) e
    JOIN public.vehicles v ON v.id = e.vehicle_id
    LEFT JOIN LATERAL (SELECT ob.id, ob.observed_at, ob.content_text FROM public.vehicle_observations ob
                        WHERE ob.vehicle_id = v.id AND ob.extraction_method = 'purplewave_public_snapshot_v1'
                          AND ob.is_superseded = false AND ob.content_text IS NOT NULL
                        ORDER BY ob.observed_at DESC, ob.id LIMIT 1) o ON true
    LEFT JOIN LATERAL (SELECT count(*) AS n FROM regexp_matches(coalesce(o.content_text, ''), c_miles, 'gi')) m ON true
    LEFT JOIN LATERAL (SELECT count(DISTINCT lower(x[1])) AS kinds FROM regexp_matches(coalesce(o.content_text, ''), c_trans, 'gi') x) t ON true;
  UPDATE pw_fill SET mileage = NULL WHERE mileage IS NOT NULL AND (mileage < 0 OR mileage >= 2000000);

  UPDATE public.vehicles v
     SET mileage = coalesce(v.mileage, f.mileage),
         mileage_source = CASE WHEN v.mileage IS NULL AND f.mileage IS NOT NULL THEN 'purplewave_stated_odometer' ELSE v.mileage_source END,
         transmission = coalesce(v.transmission, f.transmission),
         transmission_source = CASE WHEN v.transmission IS NULL AND f.transmission IS NOT NULL THEN 'purplewave_stated_transmission' ELSE v.transmission_source END,
         updated_at = now()
    FROM pw_fill f
   WHERE f.vehicle_id = v.id
     AND ((v.mileage IS NULL AND f.mileage IS NOT NULL) OR (v.transmission IS NULL AND f.transmission IS NOT NULL));
  INSERT INTO public.purplewave_stated_spec_fills (vehicle_id, mileage, transmission, observation_id, observed_at)
  SELECT vehicle_id, mileage, transmission, observation_id, observed_at FROM pw_fill
  ON CONFLICT (vehicle_id) DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n = 0 AND EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'purplewave-stated-specs-fill') THEN
    PERFORM cron.unschedule('purplewave-stated-specs-fill');
  END IF;
  RETURN v_n;
END;
$fn$;
COMMENT ON FUNCTION public.purplewave_stated_specs_fill_tick(integer) IS 'One-off pass of migration 20270101235000: examines up to p_limit PurpleWave cars not yet examined, writes the mileage and transmission their newest PurpleWave snapshot states where the car has none, records each in purplewave_stated_spec_fills, and unschedules cron purplewave-stated-specs-fill once none is left. Returns the cars examined.';
REVOKE ALL ON FUNCTION public.purplewave_stated_specs_fill_tick(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purplewave_stated_specs_fill_tick(integer) TO service_role;

SELECT cron.schedule('purplewave-stated-specs-fill', '* * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '9s'; SELECT public.purplewave_stated_specs_fill_tick(200);$c$);
DO $reg$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'purplewave-stated-specs-fill') THEN
    PERFORM public.job_registry_register('purplewave-stated-specs-fill', 'skylar',
      'One-off: gives the PurpleWave cars held the mileage and transmission their own snapshot states, 200 cars a minute, then unschedules itself (about seven runs).',
      9000, 60, 0.34, interval '1 hour', 0.002,
      'A read-only count on 2027-01-01 of the same selection over all 1,366 cars ran within the 9 s limit; a run takes 200. About seven runs in all.',
      'migration 20270101235000_purplewave_cars_take_their_stated_miles', true, 3,
      'supabase/migrations/20270101235000_purplewave_cars_take_their_stated_miles.sql');
  END IF;
END $reg$;

COMMIT;
