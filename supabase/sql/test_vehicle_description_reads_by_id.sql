-- PG17, empty disposable dm_refinement_* database only. Proves 20261224030000_vehicle_description_reads_by_id.sql: anon, a signed-in
-- stranger, the owner and the service role get the same answers from the seven readers before the patch, after it, and with SELECT on
-- vehicles.description withdrawn from callers (which breaks each reader without the patch); rights and stored rows stay; a replay
-- changes nothing; an unknown body is refused; the undo restores each body and refuses to run while the column is withdrawn.
-- Fixture, stand-ins and personas: helpers/vehicle_description_readers_fixture_20261224.sql.
-- Run: createdb dm_refinement_vehdesc; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehdesc -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir helpers/contact_redactor_live_20261223.sql
\ir helpers/vehicle_description_readers_fixture_20261224.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;

INSERT INTO public.t_log SELECT 'before', public.t_all(), public.t_state();
DO $$ DECLARE r jsonb := (SELECT reads FROM public.t_log WHERE stage = 'before'); BEGIN
  ASSERT r #>> '{anon,class,0,swap}' = 'true' AND r #>> '{anon,face,0,horsepower}' = '430' AND r #>> '{anon,band,0,runs}' = 'true'
     AND r #>> '{anon,canonical,0,data_grade}' = 'A' AND r #>> '{anon,scoreboard,with_description}' = '1', 'the readers do read the text: ' || (r -> 'anon')::text;
  ASSERT r #>> '{owner,face,1,horsepower}' = '300', 'the owner sees the private car';
END $$;

-- Without the patch the withdrawal breaks every one of the seven.
BEGIN;
REVOKE SELECT (description) ON public.vehicles FROM anon, authenticated;
DO $$ DECLARE q text; b text := '''00000000-0000-0000-0000-0000000000a1'''; BEGIN
  PERFORM public.t_as('anon');
  FOREACH q IN ARRAY ARRAY['public.nuke_build_class(' || b || ')', 'public.get_class_stratified_price(' || b || ')', 'public.vehicle_card_face_live(ARRAY[' || b || '::uuid])',
      'public.vehicle_card_face_fold_compute(ARRAY[' || b || '::uuid])', 'public.search_vehicles_in_band(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,true)',
      'public.v_vehicle_canonical', 'public.v_daily_capture_scoreboard'] LOOP
    BEGIN EXECUTE 'SELECT * FROM ' || q; RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'did not need the column: ' || q;
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
END $$;
ROLLBACK;

SELECT public.t_refuses('% is not the body this was written from', :'migration');
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
INSERT INTO public.t_log SELECT 'after', public.t_all(), public.t_state();
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
REVOKE SELECT (description) ON public.vehicles FROM anon, authenticated;
INSERT INTO public.t_log SELECT 'withdrawn', public.t_all(), public.t_state();
SELECT public.t_refuses('undo the description withdrawal first', :'undo_here');
GRANT SELECT (description) ON public.vehicles TO anon, authenticated;
:undo_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
INSERT INTO public.t_log SELECT 'undone', public.t_all(), public.t_state();
:undo_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;

DO $$ DECLARE s record; b record; BEGIN
  SELECT * INTO b FROM public.t_log WHERE stage = 'before';
  FOR s IN SELECT * FROM public.t_log WHERE stage <> 'before' LOOP
    ASSERT s.reads = b.reads, s.stage || ': every reader answers every persona as before';
    ASSERT s.state -> 'stored' = b.state -> 'stored', s.stage || ': stored rows untouched';
    ASSERT ((s.reads -> 'anon')::text || (s.reads -> 'stranger')::text) !~ '555-01|a@b' AND (s.reads -> 'owner')::text ~ '555-0142',
      s.stage || ': no reader hands anon or a stranger a contact detail';
    ASSERT (SELECT jsonb_agg(v - 0 ORDER BY k) FROM jsonb_each(s.state -> 'functions') e(k, v)) = (SELECT jsonb_agg(v - 0 ORDER BY k) FROM jsonb_each(b.state -> 'functions') e(k, v))
       AND (SELECT jsonb_agg(v - 0 ORDER BY k) FROM jsonb_each(s.state -> 'views') e(k, v)) = (SELECT jsonb_agg(v - 0 ORDER BY k) FROM jsonb_each(b.state -> 'views') e(k, v)),
      s.stage || ': caller rights, options and grants stay';
  END LOOP;
  ASSERT (SELECT state FROM public.t_log WHERE stage = 'withdrawn') = (SELECT state FROM public.t_log WHERE stage = 'after'), 'a replay changes nothing';
  ASSERT (SELECT state FROM public.t_log WHERE stage = 'undone') = b.state AND public.t_state() = b.state, 'the undo restores each body, and replays';
  ASSERT NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) x WHERE p.oid = 'viewer_text.vehicle_description(uuid)'::regprocedure AND x.grantee = 0), 'no grant to PUBLIC';
END $$;
\echo ok: vehicle description reads by id
