-- PurpleWave cars held get the mileage and transmission the house states for them.
--
-- Defect, measured 2027-01-01: none of the 1,366 PurpleWave cars held (vehicle_events source_platform 'purplewave') had a mileage,
--   though 1,237 descriptions state one on a labelled line ("Miles: 95,684 on odometer"); 1,320 state a transmission
--   ("TransmissionAutomatic") and had none. Cause: poll-listing-feeds/purplewave.ts handed ingest the description, the VIN and the
--   photos only. The same change (purplewaveDescription.ts, purplewaveStatedSpecs) hands ingest both values for every new lot.
-- This pass: the cars already held, once, read from each car's newest PurpleWave snapshot (vehicle_observations,
--   extraction_method purplewave_public_snapshot_v1, content_text is the lot's own description), not from vehicles.description,
--   which can hold another listing's text for a matched car (18 of the 1,366 differ). Same rule as the code: exactly one labelled reading, no caveat anywhere in the text
--   (not actual, not verified, a discrepancy, exempt, unknown, broken: 38 of the 1,237), never over a value a car already has.
--   "Hours: <n> on meter" is equipment hours and is never a mileage.
-- Rows written: vehicles.mileage, mileage_source, transmission, transmission_source (only where null); one row per car in
--   purplewave_stated_spec_fills. Undo: UPDATE public.vehicles v SET mileage = NULL, mileage_source = NULL FROM
--   public.purplewave_stated_spec_fills f WHERE f.vehicle_id = v.id AND f.mileage IS NOT NULL AND v.mileage = f.mileage
--   AND v.mileage_source = 'purplewave_stated_odometer'; and the same for transmission with 'purplewave_stated_transmission'.
BEGIN;
SET LOCAL statement_timeout = '120s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.purplewave_stated_spec_fills (
  vehicle_id   uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  mileage      integer,
  transmission text,
  observation_id uuid NOT NULL,
  observed_at  timestamptz NOT NULL,
  filled_at    timestamptz NOT NULL DEFAULT now(),
  filled_by    text NOT NULL DEFAULT 'migration 20270101235000_purplewave_cars_take_their_stated_miles'
);
COMMENT ON TABLE public.purplewave_stated_spec_fills IS 'One row per PurpleWave car whose mileage or transmission the one-off pass of migration 20270101235000 filled from the house''s own labelled line. The record of that pass and its undo; nothing reads it.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.vehicle_id IS 'The car filled.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.mileage IS 'The mileage written (from "Miles: <n> on odometer"), or null when only the transmission was filled.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.transmission IS 'The transmission written (Automatic or Manual), or null when only the mileage was filled.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.observation_id IS 'The PurpleWave snapshot (vehicle_observations) whose description stated the values.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.observed_at IS 'When that snapshot was read from the house.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.filled_at IS 'When the pass wrote it.';
COMMENT ON COLUMN public.purplewave_stated_spec_fills.filled_by IS 'The migration that wrote it.';
REVOKE ALL ON public.purplewave_stated_spec_fills FROM PUBLIC, anon, authenticated;
ALTER TABLE public.purplewave_stated_spec_fills ENABLE ROW LEVEL SECURITY;

DO $fill$
DECLARE
  c_miles   CONSTANT text := '(?:^|\n)\s*Miles\s*:\s*([0-9][0-9,]{0,8})\s+on odometer[ \t]*(?=\n|$)';
  c_caveat  CONSTANT text := '\m(not actual|mileage has not been verified|odometer discrepancy|discrepancy will be marked|true miles( are)? unknown|tmu|exempt|mileage unknown|miles unknown|odometer (is )?(broken|inoperable|not working|rolled)|exceeds mechanical limits|rolled over)\M';
  c_trans   CONSTANT text := '(?:^|\n)\s*Transmission\s*:?\s*(Automatic|Manual)\M';
  v_batch   uuid[];
  v_done    integer := 0;
BEGIN
  CREATE TEMP TABLE pw_fill ON COMMIT DROP AS
  SELECT v.id AS vehicle_id, o.id AS observation_id, o.observed_at,
         CASE WHEN v.mileage IS NULL AND m.n = 1 AND o.content_text !~* c_caveat
              THEN replace((regexp_match(o.content_text, c_miles, 'i'))[1], ',', '')::integer END AS mileage,
         CASE WHEN v.transmission IS NULL AND t.kinds = 1
              THEN initcap((regexp_match(o.content_text, c_trans, 'i'))[1]) END AS transmission
    FROM (SELECT DISTINCT vehicle_id FROM public.vehicle_events WHERE source_platform = 'purplewave' AND vehicle_id IS NOT NULL) e
    JOIN public.vehicles v ON v.id = e.vehicle_id AND v.deleted_at IS NULL
    CROSS JOIN LATERAL (SELECT ob.id, ob.observed_at, ob.content_text FROM public.vehicle_observations ob
                         WHERE ob.vehicle_id = v.id AND ob.extraction_method = 'purplewave_public_snapshot_v1'
                           AND ob.is_superseded = false AND ob.content_text IS NOT NULL
                         ORDER BY ob.observed_at DESC, ob.id LIMIT 1) o
    CROSS JOIN LATERAL (SELECT count(*) AS n FROM regexp_matches(o.content_text, c_miles, 'gi')) m
    CROSS JOIN LATERAL (SELECT count(DISTINCT lower(x[1])) AS kinds FROM regexp_matches(o.content_text, c_trans, 'gi') x) t
   WHERE (v.mileage IS NULL OR v.transmission IS NULL);
  DELETE FROM pw_fill WHERE mileage IS NULL AND transmission IS NULL;
  DELETE FROM pw_fill WHERE mileage IS NOT NULL AND (mileage < 0 OR mileage >= 2000000);

  LOOP
    SELECT array_agg(vehicle_id) INTO v_batch FROM (
      SELECT f.vehicle_id FROM pw_fill f
       WHERE NOT EXISTS (SELECT 1 FROM public.purplewave_stated_spec_fills d WHERE d.vehicle_id = f.vehicle_id)
       ORDER BY f.vehicle_id LIMIT 200) b;
    EXIT WHEN v_batch IS NULL;
    UPDATE public.vehicles v
       SET mileage = coalesce(v.mileage, f.mileage),
           mileage_source = CASE WHEN v.mileage IS NULL AND f.mileage IS NOT NULL THEN 'purplewave_stated_odometer' ELSE v.mileage_source END,
           transmission = coalesce(v.transmission, f.transmission),
           transmission_source = CASE WHEN v.transmission IS NULL AND f.transmission IS NOT NULL THEN 'purplewave_stated_transmission' ELSE v.transmission_source END,
           updated_at = now()
      FROM pw_fill f
     WHERE f.vehicle_id = v.id AND v.id = ANY (v_batch)
       AND ((v.mileage IS NULL AND f.mileage IS NOT NULL) OR (v.transmission IS NULL AND f.transmission IS NOT NULL));
    INSERT INTO public.purplewave_stated_spec_fills (vehicle_id, mileage, transmission, observation_id, observed_at)
    SELECT f.vehicle_id, f.mileage, f.transmission, f.observation_id, f.observed_at FROM pw_fill f WHERE f.vehicle_id = ANY (v_batch)
    ON CONFLICT (vehicle_id) DO NOTHING;
    v_done := v_done + cardinality(v_batch);
  END LOOP;
  RAISE NOTICE 'purplewave stated specs: % cars filled', v_done;
END $fill$;

COMMIT;
