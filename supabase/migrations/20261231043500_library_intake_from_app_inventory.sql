-- library-intake-watch reads the capture app's own library_inventory, not the retired Mac census.
--
-- Cause of the failure since 2026-12-22: assay_library_intake (20261114120000) read source_census rows written by
-- the Mac launchd job ag.nuke.iphoto-census. The owner switched that job off on 2026-12-13 (Codex session
-- 01a2721b; DONE.md [ops/mac-jobs]): it raised macOS permission dialogs over and over ("it would never be like that
-- as a real product", "it has my library thru the app"). Do not switch it back on. The last census row is
-- 2026-12-13 03:46 PT, so the stale reason fired every day after.
--
-- The library now lands through the iOS app: library_inventory holds one row per PhotoKit asset of the user
-- (origin ios_photokit, scope full), drain_state is the app's outcome. Read 2026-12-31 04:40 UTC:
--   83,554 image rows, one user, newest report 2026-12-30 21:04 UTC;
--   captured (uploaded 5,842 + already_on_server 6,722 + deduped 221) = 12,785 (15.3%);
--   pending 70,679 (at_site 22,825, no_location 22,584, off_site 17,874, screenshot 7,396);
--   library_inventory_census: 0 rows (the app does not report its own count yet, so the denominator is the
--   inventory itself, which is full-scope).
-- "captured" uses the drain states capture_library_coverage_v1 counts as in Nuke (uploaded, already_on_server,
-- deduped). Pending rows whose bytes already sit in vehicle_images are not counted until
-- library_inventory_mark_already_on_server runs for them; the old census matched filename + capture second and
-- read 19,242 captured on 2026-12-13, so the two numerators differ by method.
--
-- Same three reasons, same thresholds except freshness:
--   1. stale: the app's newest inventory report (max last_seen_at) is older than 72 h. The app reports when it
--      runs, not on a nightly clock: gaps between its last six reports were 46, 28, 45, 37 and 7 h (read
--      2026-12-31), so the census's 30 h would fire on a healthy app. 72 h is the longest measured gap plus a day.
--   2. new photos not landing: more than 50 assets first seen in the last 7 days and under 80% of them captured.
--   3. backlog: captured / library below 95%.
-- The whole library stays the denominator: no gate verdict or terminal state is excluded.

SET statement_timeout = '60s';
SET lock_timeout = '10s';

CREATE OR REPLACE FUNCTION public.assay_library_intake(p_raise boolean DEFAULT true)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  c_fresh      constant interval := interval '72 hours';
  c_window     constant interval := interval '7 days';
  c_min_growth constant integer  := 50;
  c_new_share  constant numeric  := 0.80;
  c_target     constant numeric  := 0.95;
  c_captured   constant text[]   := ARRAY['uploaded','already_on_server','deduped'];
  r record;
  v_cov numeric; v_new_share numeric;
  v_reasons text[] := '{}'; v_users jsonb := '[]'::jsonb;
BEGIN
  IF coalesce(auth.role(), 'postgres') NOT IN ('service_role', 'postgres') THEN
    RAISE EXCEPTION 'assay_library_intake: service admission required' USING ERRCODE = '42501';
  END IF;

  FOR r IN
    SELECT li.user_id,
           count(*)                                                            AS photos,
           count(*) FILTER (WHERE li.drain_state = ANY (c_captured))           AS captured,
           count(*) FILTER (WHERE li.drain_state = 'pending')                  AS pending,
           max(li.last_seen_at)                                                AS last_report,
           count(*) FILTER (WHERE li.first_seen_at > now() - c_window)         AS grew,
           count(*) FILTER (WHERE li.first_seen_at > now() - c_window
                              AND li.drain_state = ANY (c_captured))           AS new_captured
      FROM library_inventory li
     WHERE li.media_type = 'image'
     GROUP BY li.user_id
  LOOP
    v_cov := round(r.captured::numeric / greatest(r.photos, 1), 4);
    v_new_share := round(r.new_captured::numeric / greatest(r.grew, 1), 4);

    IF r.last_report < now() - c_fresh THEN
      v_reasons := v_reasons || format('library inventory stale for user %s: newest app report %s; the capture app has not reported for %s h',
                                       r.user_id, to_char(r.last_report AT TIME ZONE 'America/Los_Angeles', 'YYYY-MM-DD HH24:MI "PT"'),
                                       round(extract(epoch FROM now() - r.last_report) / 3600));
    END IF;
    IF r.grew > c_min_growth AND v_new_share < c_new_share THEN
      v_reasons := v_reasons || format('new photos not landing for user %s: %s first seen in 7 days, %s captured (%s%%)',
                                       r.user_id, r.grew, r.new_captured, round(v_new_share * 100, 1));
    END IF;
    IF v_cov < c_target THEN
      v_reasons := v_reasons || format('library not landed for user %s: %s of %s photos captured (%s%%), %s pending',
                                       r.user_id, r.captured, r.photos, round(v_cov * 100, 1), r.pending);
    END IF;

    v_users := v_users || jsonb_build_object(
      'user_id', r.user_id, 'library_photos', r.photos, 'captured', r.captured, 'pending', r.pending,
      'coverage', v_cov, 'last_report', r.last_report,
      'window_grew', r.grew, 'window_captured', r.new_captured, 'window_share', v_new_share);
  END LOOP;

  IF jsonb_array_length(v_users) = 0 THEN
    v_reasons := v_reasons || 'no library_inventory rows: the capture app has never reported a library';
  END IF;

  IF p_raise AND cardinality(v_reasons) > 0 THEN
    RAISE EXCEPTION 'library intake: %', array_to_string(v_reasons, '; ');
  END IF;
  RETURN jsonb_build_object('assayed_at', now(), 'source', 'library_inventory', 'users', v_users,
                            'reasons', to_jsonb(v_reasons));
END
$fn$;

COMMENT ON FUNCTION public.assay_library_intake(boolean) IS
  'Whether each user''s whole Photos library is landing, read from library_inventory (the capture app''s per-asset inventory; captured = drain_state uploaded, already_on_server or deduped). Raises (p_raise) when the newest app report is older than 72 h, when more than 50 assets were first seen in 7 days and under 80% of them were captured, or when captured/library is below 95%. Cron library-intake-watch (daily 09:30 UTC). Service role only. Migrations 20261114120000, 20261231043500 (Mac census ag.nuke.iphoto-census retired by the owner 2026-12-13).';

REVOKE ALL ON FUNCTION public.assay_library_intake(boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.assay_library_intake(boolean) TO service_role;

DO $chk$
DECLARE v jsonb;
BEGIN
  IF has_function_privilege('anon', 'public.assay_library_intake(boolean)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.assay_library_intake(boolean)', 'EXECUTE') THEN
    RAISE EXCEPTION 'assay_library_intake must be service_role only';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'library-intake-watch') THEN
    RAISE EXCEPTION 'library-intake-watch not scheduled';
  END IF;
  -- The check still fails on the real fault: the backlog reads as a reason, and no reason names the retired census.
  v := public.assay_library_intake(false);
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(v->'reasons') x WHERE x LIKE 'library not landed%') THEN
    RAISE EXCEPTION 'assay_library_intake no longer reports the unlanded backlog: %', v;
  END IF;
  IF v::text LIKE '%iphoto-census%' THEN
    RAISE EXCEPTION 'assay_library_intake still reads the retired Mac census: %', v;
  END IF;
END $chk$;
