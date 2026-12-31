-- PG17 contract for 20261231141000_retained_listing_finish_current_custody.sql.
-- Synthetic data only; never production. Proves: a result on the source's current
-- vehicle completes stale-seeded work and moves its vehicle_id; a retry on a native
-- Barrett-Jackson source the database rules ineligible is a refusal (skipped); a
-- retry on an eligible source, native or BaT, still exhausts to failed (the assay's
-- real fault); the migration re-admits only the two repaired kinds of failure.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.retained_listing_property_work') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires empty disposable dm_refinement_* PG17 database';
  END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicle_observations: disposable test stub; the live table is the testimony log
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, source_id uuid,
  extraction_method text, native_ok boolean NOT NULL DEFAULT true);
CREATE FUNCTION public.retained_native_listing_source(p public.vehicle_observations) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT p.native_ok $$;
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.enqueue_retained_listing_properties(uuid) RETURNS integer LANGUAGE sql AS $$ SELECT 0 $$;
-- guardrail-allow(center-key-fk): retained_listing_property_work: disposable test stub; the live table keys source_observation_id, observation_id and vehicle_id (20261008071324)
CREATE TABLE public.retained_listing_property_work(
  source_observation_id uuid NOT NULL, property_id uuid NOT NULL, vehicle_id uuid,
  status text NOT NULL CHECK (status = ANY (ARRAY['pending','claimed','done','skipped','failed'])),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0 AND attempts <= 3),
  next_attempt_at timestamptz NOT NULL DEFAULT now(), created_at timestamptz NOT NULL DEFAULT now(),
  locked_by text, locked_at timestamptz, observation_id uuid, completed_at timestamptz, last_error text,
  PRIMARY KEY(source_observation_id, property_id),
  CHECK ((status = 'claimed') = (locked_by IS NOT NULL AND locked_at IS NOT NULL)),
  CHECK (status = 'claimed' OR (locked_by IS NULL AND locked_at IS NULL)),
  CHECK ((status = 'done') = (observation_id IS NOT NULL AND completed_at IS NOT NULL)),
  CHECK (status = 'done' OR (observation_id IS NULL AND completed_at IS NULL)));
-- Vehicles: a1 old, a2 current. BJ = 755185e3…, BaT = 4cdc735c….
INSERT INTO public.vehicle_observations VALUES
 ('00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000a2','4cdc735c-f117-42f2-889f-ba33805639a5','html_match',false),
 ('00000000-0000-0000-0000-0000000000c1','00000000-0000-0000-0000-0000000000a1','755185e3-3d21-4373-b806-ddcbf0d5e39c','retained_native_fields_v1',false),
 ('00000000-0000-0000-0000-0000000000c2','00000000-0000-0000-0000-0000000000a1','755185e3-3d21-4373-b806-ddcbf0d5e39c','retained_native_fields_v1',true),
 ('00000000-0000-0000-0000-0000000000b2','00000000-0000-0000-0000-0000000000a1','4cdc735c-f117-42f2-889f-ba33805639a5','html_match',false),
 -- projection result for b1, on the source's current vehicle
 ('00000000-0000-0000-0000-0000000000e1','00000000-0000-0000-0000-0000000000a2','4cdc735c-f117-42f2-889f-ba33805639a5','retained_listing_property_projection_v1',false);
-- Exhausted before the repair: b1 stale vehicle, c1 ineligible native, c2 eligible native, b2 BaT on its own vehicle.
INSERT INTO public.retained_listing_property_work(source_observation_id,property_id,vehicle_id,status,attempts,last_error) VALUES
 ('00000000-0000-0000-0000-0000000000b1','8d274b73-a8a6-43bf-9036-5864d0152725','00000000-0000-0000-0000-0000000000a1','failed',3,'canonical_request_failed'),
 ('00000000-0000-0000-0000-0000000000c1','8d274b73-a8a6-43bf-9036-5864d0152725','00000000-0000-0000-0000-0000000000a1','failed',3,'canonical_request_failed'),
 ('00000000-0000-0000-0000-0000000000c2','8d274b73-a8a6-43bf-9036-5864d0152725','00000000-0000-0000-0000-0000000000a1','failed',3,'canonical_request_failed'),
 ('00000000-0000-0000-0000-0000000000b2','8d274b73-a8a6-43bf-9036-5864d0152725','00000000-0000-0000-0000-0000000000a1','failed',3,'canonical_request_failed');
\ir ../migrations/20261231141000_retained_listing_finish_current_custody.sql
DO $$
DECLARE w text := 'w'; r public.retained_listing_property_work%ROWTYPE;
BEGIN
  IF (SELECT array_agg(source_observation_id::text ORDER BY source_observation_id) FROM public.retained_listing_property_work WHERE status='pending')
     IS DISTINCT FROM ARRAY['00000000-0000-0000-0000-0000000000b1','00000000-0000-0000-0000-0000000000c1'] THEN
    RAISE EXCEPTION 'migration re-admitted the wrong rows: %', (SELECT jsonb_agg(to_jsonb(q)) FROM public.retained_listing_property_work q);
  END IF;
  IF (SELECT min(next_attempt_at) FROM public.retained_listing_property_work WHERE status='pending') > now() - interval '1 day' THEN
    RAISE EXCEPTION 're-admitted rows are not ahead of the backlog';
  END IF;
  -- Claim every row once more (c2 and b2 as fresh attempts 3 to prove they still fail).
  UPDATE public.retained_listing_property_work SET status='claimed',locked_by=w,locked_at=now(),
    attempts=CASE WHEN status='failed' THEN 3 ELSE attempts+1 END;
  IF NOT public.finish_retained_listing_property('00000000-0000-0000-0000-0000000000b1','8d274b73-a8a6-43bf-9036-5864d0152725',w,'done','00000000-0000-0000-0000-0000000000e1') THEN
    RAISE EXCEPTION 'result on the source''s current vehicle was refused';
  END IF;
  SELECT * INTO r FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-0000000000b1';
  IF r.status<>'done' OR r.vehicle_id<>'00000000-0000-0000-0000-0000000000a2' THEN RAISE EXCEPTION 'done row has wrong state: %', to_jsonb(r); END IF;
  PERFORM public.finish_retained_listing_property('00000000-0000-0000-0000-0000000000c1','8d274b73-a8a6-43bf-9036-5864d0152725',w,'retry');
  SELECT * INTO r FROM public.retained_listing_property_work WHERE source_observation_id='00000000-0000-0000-0000-0000000000c1';
  IF r.status<>'skipped' OR r.last_error<>'source_ineligible' OR r.attempts<>0 THEN RAISE EXCEPTION 'ineligible native retry not refused: %', to_jsonb(r); END IF;
  PERFORM public.finish_retained_listing_property('00000000-0000-0000-0000-0000000000c2','8d274b73-a8a6-43bf-9036-5864d0152725',w,'retry');
  PERFORM public.finish_retained_listing_property('00000000-0000-0000-0000-0000000000b2','8d274b73-a8a6-43bf-9036-5864d0152725',w,'retry');
  IF (SELECT count(*) FROM public.retained_listing_property_work WHERE status='failed' AND last_error='canonical_request_failed'
      AND source_observation_id IN('00000000-0000-0000-0000-0000000000c2','00000000-0000-0000-0000-0000000000b2'))<>2 THEN
    RAISE EXCEPTION 'an eligible source''s exhausted retry no longer reads failed';
  END IF;
  -- A result on the stale seed vehicle (not the source's current one) is still refused.
  UPDATE public.vehicle_observations SET vehicle_id='00000000-0000-0000-0000-0000000000a1' WHERE id='00000000-0000-0000-0000-0000000000e1';
  UPDATE public.retained_listing_property_work SET status='claimed',locked_by=w,locked_at=now(),observation_id=NULL,completed_at=NULL
    WHERE source_observation_id='00000000-0000-0000-0000-0000000000b1';
  IF public.finish_retained_listing_property('00000000-0000-0000-0000-0000000000b1','8d274b73-a8a6-43bf-9036-5864d0152725',w,'done','00000000-0000-0000-0000-0000000000e1') THEN
    RAISE EXCEPTION 'a result off the source''s current vehicle was accepted';
  END IF;
  RAISE NOTICE 'PASS retained listing finish follows current custody; real faults still fail';
END $$;
