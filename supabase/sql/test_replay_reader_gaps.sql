-- Fresh PG17, run from root with scripts/ci/run-db-contracts.sh test_replay_reader_gaps.sql
-- Main's files in filename order, with the replay-gap files in their places, for the readers 20261224010000 checks by md5.
-- A file that changes only these readers runs whole. From a file that changes more, only the part for these readers runs.
-- Bodies are compared, not run: the tables they read are not here.
\set ON_ERROR_STOP on
\ir helpers/replay_reader_gaps_fixture_20261224.sql

CREATE FUNCTION pg_temp.ok(label text, cond boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', label; END IF;
  RAISE NOTICE 'ok: %', label;
END $$;
CREATE FUNCTION pg_temp.at(p_fn text, p_md5 text) RETURNS boolean LANGUAGE sql AS
  $$SELECT count(*) = 1 AND bool_and(md5(prosrc) LIKE p_md5 || '%')
      FROM pg_proc WHERE proname = p_fn AND pronamespace = 'public'::regnamespace$$;
-- Every public function: body, settings, volatility and grants, plus xmin, so a rewrite with the same text also shows.
CREATE FUNCTION pg_temp.state() RETURNS text LANGUAGE sql AS
  $$SELECT string_agg(concat_ws('|', oid::regprocedure, md5(prosrc), proconfig, provolatile, prosecdef, proacl, xmin), E'\n' ORDER BY oid)
      FROM pg_proc WHERE pronamespace = 'public'::regnamespace$$;
CREATE TEMP TABLE kept(label text PRIMARY KEY, state text);

-- 1. Forced plan of the profile, and its undo.
SELECT pg_temp.ok('main leaves the profile at 20261222213804', pg_temp.at('vehicle_profile_read', '114e1b0e'));
\ir ../migrations/20261222232200_profile_read_forced_plan.sql
SELECT pg_temp.ok('profile records the forced plan', pg_temp.at('vehicle_profile_read', '902c767f')
  AND 'plan_cache_mode=force_generic_plan' = ANY (proconfig)) FROM pg_proc WHERE proname = 'vehicle_profile_read';
\ir revert_20261222232200_profile_read_forced_plan.sql
SELECT pg_temp.ok('its undo restores main''s body and plan', pg_temp.at('vehicle_profile_read', '114e1b0e')
  AND NOT 'plan_cache_mode=force_generic_plan' = ANY (proconfig)) FROM pg_proc WHERE proname = 'vehicle_profile_read';
\ir ../migrations/20261222232200_profile_read_forced_plan.sql
\ir ../migrations/20261222232229_bat_relisted_close_header.sql
\ir ../migrations/20261223013755_cab_paired_result_context.sql

-- 2. The two observation readers: created only where they are missing, then taken over by 20261223020000.
\ir ../migrations/20261223015900_observation_readers_before_viewer_text.sql
\set wanted `sed -n '/^DO .guard/,/^END/p' supabase/migrations/20261223020000_observation_text_for_viewer.sql`
SELECT pg_temp.ok('both observation readers are the bodies 20261223020000 was written from', count(*) = 2)
  FROM pg_proc WHERE proname IN ('get_effective_observations', 'get_vehicle_observations')
   AND position('''' || md5(prosrc) || '''' IN :'wanted') > 0;
\ir revert_20261223015900_observation_readers_before_viewer_text.sql
SELECT pg_temp.ok('their undo drops them', count(*) = 0)
  FROM pg_proc WHERE proname IN ('get_effective_observations', 'get_vehicle_observations');
\ir ../migrations/20261223015900_observation_readers_before_viewer_text.sql
\set part `sed -n '/^CREATE OR REPLACE FUNCTION public.get_effective_observations/,/^CREATE OR REPLACE VIEW/p' supabase/migrations/20261223020000_observation_text_for_viewer.sql | sed '$d'`
:part
INSERT INTO kept SELECT 'readers', pg_temp.state();
\ir ../migrations/20261223015900_observation_readers_before_viewer_text.sql
SELECT pg_temp.ok('an existing observation reader is never touched', state = pg_temp.state()) FROM kept WHERE label = 'readers';

-- 3. Popup, search and retained match.
\ir ../migrations/20261223050539_classified_profile_price.sql
INSERT INTO kept SELECT 'main', string_agg(pg_get_functiondef(oid), E'\n' ORDER BY proname) FROM pg_proc
  WHERE proname IN ('popup_vehicle_intel', 'search_vehicles_in_band', 'retained_listing_property_result_matches');
\ir ../migrations/20261223060500_record_reader_plan_edits.sql
SELECT pg_temp.ok('popup, search and retained match are recorded', pg_temp.at('popup_vehicle_intel', 'f3fdded1')
  AND pg_temp.at('search_vehicles_in_band', '3f8e507f') AND pg_temp.at('retained_listing_property_result_matches', '71da6566'));
SELECT pg_temp.ok('popup and retained match force the generic plan', count(*) = 2) FROM pg_proc
  WHERE proname IN ('popup_vehicle_intel', 'retained_listing_property_result_matches')
    AND 'plan_cache_mode=force_generic_plan' = ANY (proconfig);
\ir revert_20261223060500_record_reader_plan_edits.sql
SELECT pg_temp.ok('their undo restores main''s definitions', state = (SELECT string_agg(pg_get_functiondef(oid), E'\n' ORDER BY proname)
    FROM pg_proc WHERE proname IN ('popup_vehicle_intel', 'search_vehicles_in_band', 'retained_listing_property_result_matches')))
  FROM kept WHERE label = 'main';
\ir ../migrations/20261223060500_record_reader_plan_edits.sql
\set part `sed -n '/^DO .r./,/^END .r./p' supabase/migrations/20261223070000_valuation_feed_public_reads_gated.sql | sed -e "s/, ('public.popup_model_intel(text,text)', 2),/) x(sig, reads) LOOP/" -e '/popup_make_intel/d'`
:part
\ir ../migrations/20261223102932_classified_retained_asks.sql
\ir ../migrations/20261223120238_classified_ask_currency.sql
\ir ../migrations/20261223123844_classified_first_capture.sql

-- 4. The profile through the BaT files, which production ran after 20261223230500 and 20261224010000.
SELECT pg_temp.ok('profile before the BaT files', pg_temp.at('vehicle_profile_read', '72525e3e'));
\ir ../migrations/20261223182700_profile_read_viewer_text_before_bat_header.sql
SELECT pg_temp.ok('profile reads text by id', pg_temp.at('vehicle_profile_read', '5aa147d4'));
\ir revert_20261223182700_profile_read_viewer_text_before_bat_header.sql
SELECT pg_temp.ok('its undo restores main''s body', pg_temp.at('vehicle_profile_read', '72525e3e'));
\ir ../migrations/20261223182700_profile_read_viewer_text_before_bat_header.sql
\ir ../migrations/20261223182745_bat_direct_terminal_header.sql
\ir ../migrations/20261223191212_bat_after_reserve_header.sql
\ir ../migrations/20261223194440_bat_relist_url_probe.sql
\ir ../migrations/20261223204918_bat_relisted_native_bid.sql
\ir ../migrations/20261223230400_profile_read_passes_listing_text_edit.sql
\ir revert_20261223230400_profile_read_passes_listing_text_edit.sql
SELECT pg_temp.ok('undo of the comment', pg_temp.at('vehicle_profile_read', 'c479da7a'));
\ir ../migrations/20261223230400_profile_read_passes_listing_text_edit.sql
-- 20261223230500, its function loop, for the two readers that are here.
\set part `sed -n '/^DO .functions/,/^END .functions/p' supabase/migrations/20261223230500_listing_text_readers_redact_contact.sql | sed "s/IF v_src IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;/CONTINUE WHEN v_oid IS NULL;/"`
:part
SELECT pg_temp.ok('20261223230500 edits the popup and passes over the profile',
  pg_temp.at('popup_vehicle_intel', '5d6ba671') AND pg_temp.at('vehicle_profile_read', '106c5078'));
\ir ../migrations/20261223230600_profile_read_after_listing_text_edit.sql
SELECT pg_temp.ok('the comment is gone', pg_temp.at('vehicle_profile_read', 'c479da7a'));
\ir ../migrations/20261223231132_bat_auction_url_probe.sql
\ir ../migrations/20261223233211_classified_revisit_receipt.sql
\ir ../migrations/20261223233240_bat_relist_report_clock.sql
SELECT pg_temp.ok('the BaT files end at production''s profile', pg_temp.at('vehicle_profile_read', 'adb5e191'));

-- 5. 20261224010000 finds every one of these readers at the body it was written from.
\ir ../migrations/20261223235930_readers_ready_for_text_by_id.sql
\ir revert_20261223235930_readers_ready_for_text_by_id.sql
SELECT pg_temp.ok('its undo restores both and leaves no copy', pg_temp.at('get_effective_observations', 'b6c6b666')
  AND pg_temp.at('vehicle_profile_read', 'adb5e191')
  AND to_regprocedure('public.vehicle_profile_read_before_20261224010000(uuid)') IS NULL);
\ir ../migrations/20261223235930_readers_ready_for_text_by_id.sql
SELECT pg_temp.ok('nobody but the owner can call the kept copy', NOT EXISTS (
  SELECT 1 FROM pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
   WHERE p.proname = 'vehicle_profile_read_before_20261224010000' AND a.grantee <> p.proowner));
INSERT INTO kept SELECT 'ready', pg_temp.state();
\ir ../migrations/20261223235930_readers_ready_for_text_by_id.sql
SELECT pg_temp.ok('running it twice keeps the copy', state = pg_temp.state()) FROM kept WHERE label = 'ready';
\set part `sed -n '/^DO .functions/,/^END .functions/p' supabase/migrations/20261224010000_observation_text_reads_by_id.sql | sed "s/IF v_oid IS NULL THEN RAISE EXCEPTION '% is missing', r.fn; END IF;/CONTINUE WHEN v_oid IS NULL;/"`
:part
\ir ../migrations/20261224010100_profile_read_after_text_by_id.sql
SELECT pg_temp.ok('20261224010000 leaves each reader where production had it', pg_temp.at('get_effective_observations', 'c8e39d3a')
  AND pg_temp.at('get_vehicle_observations', 'a4b4fc60') AND pg_temp.at('popup_vehicle_intel', 'a5267db1')
  AND pg_temp.at('retained_listing_property_result_matches', 'c30cff15') AND pg_temp.at('search_vehicles_in_band', '20d38b05')
  AND pg_temp.at('vehicle_profile_read', 'adb5e191')
  AND to_regprocedure('public.vehicle_profile_read_before_20261224010000(uuid)') IS NULL);

-- 6. On a database past 20261224010000, as production is, no file writes anything. Nor does any undo.
INSERT INTO kept SELECT 'end', pg_temp.state();
\ir ../migrations/20261222232200_profile_read_forced_plan.sql
\ir ../migrations/20261223015900_observation_readers_before_viewer_text.sql
\ir ../migrations/20261223060500_record_reader_plan_edits.sql
\ir ../migrations/20261223182700_profile_read_viewer_text_before_bat_header.sql
\ir ../migrations/20261223230400_profile_read_passes_listing_text_edit.sql
\ir ../migrations/20261223230600_profile_read_after_listing_text_edit.sql
\ir ../migrations/20261223235930_readers_ready_for_text_by_id.sql
\ir ../migrations/20261224010100_profile_read_after_text_by_id.sql
SELECT pg_temp.ok('a second run writes nothing', state = pg_temp.state()) FROM kept WHERE label = 'end';
\ir revert_20261224010100_profile_read_after_text_by_id.sql
\ir revert_20261223235930_readers_ready_for_text_by_id.sql
\ir revert_20261223230600_profile_read_after_listing_text_edit.sql
\ir revert_20261223230400_profile_read_passes_listing_text_edit.sql
\ir revert_20261223182700_profile_read_viewer_text_before_bat_header.sql
\ir revert_20261223060500_record_reader_plan_edits.sql
\ir revert_20261223015900_observation_readers_before_viewer_text.sql
\ir revert_20261222232200_profile_read_forced_plan.sql
SELECT pg_temp.ok('nor do the undo files', state = pg_temp.state()) FROM kept WHERE label = 'end';

-- 6b. 20261225011700 on production's body: the edit, a second run, the undo.
CREATE FUNCTION pg_temp.profile_meta() RETURNS text LANGUAGE sql AS
  $$SELECT concat_ws('|', proconfig, provolatile, prosecdef, proacl, proowner, prolang)
      FROM pg_proc WHERE oid = 'public.vehicle_profile_read(uuid)'::regprocedure$$;
INSERT INTO kept SELECT 'profile meta', pg_temp.profile_meta();
\ir ../migrations/20261225011700_profile_read_direct_close_plans_fast.sql
SELECT pg_temp.ok('the direct-close edit gives the expected body', pg_temp.at('vehicle_profile_read', '79805aee'));
SELECT pg_temp.ok('with the same settings, volatility, owner and grants', state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';
INSERT INTO kept SELECT 'direct close', pg_temp.state();
\ir ../migrations/20261225011700_profile_read_direct_close_plans_fast.sql
SELECT pg_temp.ok('a second run of it writes nothing', state = pg_temp.state()) FROM kept WHERE label = 'direct close';
-- 20261225074100 is written against that body: the edit, a second run, the undo.
\ir ../migrations/20261225074100_profile_read_opening_plans_fast.sql
SELECT pg_temp.ok('the opening edit gives the expected body', pg_temp.at('vehicle_profile_read', '80354a11'));
SELECT pg_temp.ok('with the same settings, volatility, owner and grants', state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';
INSERT INTO kept SELECT 'opening', pg_temp.state();
\ir ../migrations/20261225074100_profile_read_opening_plans_fast.sql
SELECT pg_temp.ok('a second run of it writes nothing', state = pg_temp.state()) FROM kept WHERE label = 'opening';
\ir helpers/auction_bid_unit_contract.sql
\ir revert_20261225074100_profile_read_opening_plans_fast.sql
SELECT pg_temp.ok('its undo restores the direct-close body', pg_temp.at('vehicle_profile_read', '79805aee')
  AND state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';
\ir revert_20261225011700_profile_read_direct_close_plans_fast.sql
SELECT pg_temp.ok('its undo restores the earlier body', pg_temp.at('vehicle_profile_read', 'adb5e191')
  AND state = pg_temp.profile_meta()) FROM kept WHERE label = 'profile meta';

-- 7. A body no file knows is refused, and left as it is.
CREATE OR REPLACE FUNCTION public.vehicle_profile_read(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS 'SELECT NULL::jsonb';
CREATE OR REPLACE FUNCTION public.get_effective_observations(p_vehicle_id uuid, p_min_effective_confidence numeric DEFAULT 0.10, p_kinds text[] DEFAULT NULL::text[])
  RETURNS TABLE(observation_id uuid, kind text, observed_at timestamp with time zone, stored_confidence numeric, effective_confidence numeric, freshness text, content_text text, structured_data jsonb, source_display_name text, source_category text)
  LANGUAGE sql STABLE AS 'SELECT NULL::uuid, NULL::text, NULL::timestamptz, NULL::numeric, NULL::numeric, NULL::text, NULL::text, NULL::jsonb, NULL::text, NULL::text';
CREATE OR REPLACE FUNCTION public.popup_vehicle_intel(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE AS 'SELECT NULL::jsonb';
INSERT INTO kept SELECT 'unknown', pg_temp.state();
\set ON_ERROR_STOP off
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261222232200_profile_read_forced_plan.sql
SELECT :'LAST_ERROR_MESSAGE' AS e1 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261223060500_record_reader_plan_edits.sql
SELECT :'LAST_ERROR_MESSAGE' AS e2 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261223182700_profile_read_viewer_text_before_bat_header.sql
SELECT :'LAST_ERROR_MESSAGE' AS e3 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261223230400_profile_read_passes_listing_text_edit.sql
SELECT :'LAST_ERROR_MESSAGE' AS e4 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261223230600_profile_read_after_listing_text_edit.sql
SELECT :'LAST_ERROR_MESSAGE' AS e5 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261223235930_readers_ready_for_text_by_id.sql
SELECT :'LAST_ERROR_MESSAGE' AS e6 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261225011700_profile_read_direct_close_plans_fast.sql
ROLLBACK;
SELECT :'LAST_ERROR_MESSAGE' LIKE '%is not the body this file edits%' AS e7 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261225074100_profile_read_opening_plans_fast.sql
ROLLBACK;
SELECT :'LAST_ERROR_MESSAGE' LIKE '%is not the body this file edits%' AS e8 \gset
\set LAST_ERROR_MESSAGE ''
\ir ../migrations/20261228161618_auction_bid_unit.sql
ROLLBACK;
SELECT :'LAST_ERROR_MESSAGE' LIKE '%is not the body this file edits%' AS e9 \gset
\set LAST_ERROR_MESSAGE ''
\set ON_ERROR_STOP on
SELECT pg_temp.ok('the direct-close edit refuses a body it does not know', :'e7');
SELECT pg_temp.ok('so does the opening edit', :'e8');
SELECT pg_temp.ok('so does the live bid unit edit', :'e9');
SELECT pg_temp.ok('six files refuse a body they do not know', count(*) = 6)
  FROM unnest(ARRAY[:'e1', :'e2', :'e3', :'e4', :'e5', :'e6']) e
 -- A file with a second block ends on the aborted transaction the refusal left.
 WHERE e LIKE '%is not a body this file knows%' OR e LIKE 'current transaction is aborted%';
SELECT pg_temp.ok('and leave it', state = pg_temp.state()) FROM kept WHERE label = 'unknown';
