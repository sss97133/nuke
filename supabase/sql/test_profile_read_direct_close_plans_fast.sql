-- Empty PG17, run from root with scripts/ci/run-db-contracts.sh test_profile_read_direct_close_plans_fast.sql
-- 20261225011700 only changes how one condition is written. This runs the branch before and after that edit on the
-- synthetic lot of test_bat_direct_terminal_header.sql, in every state that contract names, and compares the profiles.
-- The migration itself, its undo and its refusals run on production's body in test_replay_reader_gaps.sql.
\set ON_ERROR_STOP on
\set part `sed -n '3,/^GRANT SELECT ON vehicles/p' supabase/sql/test_bat_direct_terminal_header.sql`
:part
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql

CREATE TABLE seen(run text, state text, outcome text, doc jsonb, PRIMARY KEY (run, state, outcome));
CREATE FUNCTION read_states(p_run text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text; v_outcome text;
BEGIN
  FOREACH v_outcome IN ARRAY ARRAY['reserve_not_met','sold'] LOOP
    FOREACH v_state IN ARRAY ARRAY['ok','dollars','no_vin','settled','pending','reserve_conflict','private','deleted','merged',
      'owned','listed','unit','outcome','future','changed_native','open','rejected','wrong_id','withdrawn_event','currency',
      'episode_later','episode_other','count','basis','subsequent','second_result','retired','replacement','tracked',
      'unapproved','edited','wrong_clock','bad_time','late_clock','unknown_currency','wrong_symbol','wrong_amount',
      'withdrawn','reserved','active_listing','different','private_message','conflict'] LOOP
      PERFORM set_config('test.direct', v_state, false), set_config('test.result', v_outcome, false);
      INSERT INTO seen VALUES (p_run, v_state, v_outcome, vehicle_profile_read(md5('car')::uuid));
    END LOOP;
  END LOOP;
END $$;
GRANT SELECT, INSERT ON seen TO anon;

SET ROLE anon;
SELECT read_states('before');
RESET ROLE;

-- The migration's own edit, without its md5 checks: the fixture's profile is a short stand-in for the real one.
\set edit `sed -n '/^DO .profile/,/^.profile.;/p' supabase/migrations/20261225011700_profile_read_direct_close_plans_fast.sql | sed -e '/^  IF .*md5/,/END IF;/d'`
SELECT md5(prosrc) AS was FROM pg_proc WHERE oid = 'vehicle_profile_read(uuid)'::regprocedure \gset
:edit
SELECT count(*) = 1 AS edited FROM pg_proc WHERE oid = 'vehicle_profile_read(uuid)'::regprocedure
  AND md5(prosrc) <> :'was' AND position('outcome_opaque_to_planner_v1' IN prosrc) > 0 \gset
\if :edited
\else
  DO $$ BEGIN RAISE EXCEPTION 'the edit did not reach the function'; END $$;
\endif

SET ROLE anon;
SELECT read_states('after');
RESET ROLE;
DO $$
DECLARE v_differ int; v_total int; v_direct int;
BEGIN
  SELECT count(*) FILTER (WHERE b.doc IS DISTINCT FROM a.doc), count(*),
         count(*) FILTER (WHERE a.doc#>>'{sections,0,header_form,evidence,binding}' = 'bat_direct_terminal_v1')
    INTO v_differ, v_total, v_direct
    FROM seen b JOIN seen a USING (state, outcome) WHERE b.run = 'before' AND a.run = 'after';
  ASSERT v_total = 86, v_total::text;
  ASSERT v_differ = 0, format('%s of %s profiles differ', v_differ, v_total);
  ASSERT v_direct BETWEEN 6 AND 80, format('%s states used the branch', v_direct);
  RAISE NOTICE '% profiles are the same before and after; % came from the branch', v_total, v_direct;
END $$;
