-- assay_library_intake(): a photo the app skipped on purpose is settled, not missing; and the backlog says what will be sent.
--
-- library-intake-watch reported 'new photos not landing: 54 first seen in 7 days, 24 captured (44.4%)' on 2027-01-01. The other 30 were
-- not lost: the app marked 27 not_own_camera and 3 off_site (screenshots). They now leave the count of new photos. A new photo that
-- is pending or gave_up still counts against it.
-- The library figure keeps the whole library as its denominator and still fails below 95%. It now splits the waiting photos into those
-- library_inventory_next_batch hands out (at_site, 22,651 that day) and those the gate holds (47,854: no location, off site, screenshot).
-- Undo: supabase/rollbacks/20270101151127_library_intake_counts_skipped_as_settled_down.sql. Contract: supabase/sql/test_library_intake_assay.sql.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.assay_library_intake(p_raise boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_fresh      constant interval := interval '72 hours';
  c_window     constant interval := interval '7 days';
  c_min_growth constant integer  := 50;
  c_new_share  constant numeric  := 0.80;
  c_target     constant numeric  := 0.95;
  c_captured   constant text[]   := ARRAY['uploaded','already_on_server','deduped'];
  -- The app looked at these and did not take them: a rule of the gate, not a photo that was lost.
  c_skipped    constant text[]   := ARRAY['off_site','not_own_camera'];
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
                              AND li.drain_state = ANY (c_captured))           AS new_captured,
           count(*) FILTER (WHERE li.first_seen_at > now() - c_window
                              AND li.drain_state = ANY (c_skipped))            AS new_skipped,
           -- What library_inventory_next_batch hands out; every other waiting photo is held by the gate.
           count(*) FILTER (WHERE li.drain_state = 'pending' AND li.gate_verdict = 'at_site') AS to_send
      FROM library_inventory li
     WHERE li.media_type = 'image'
     GROUP BY li.user_id
  LOOP
    v_cov := round(r.captured::numeric / greatest(r.photos, 1), 4);
    v_new_share := round(r.new_captured::numeric / greatest(r.grew - r.new_skipped, 1), 4);

    IF r.last_report < now() - c_fresh THEN
      v_reasons := v_reasons || format('library inventory stale for user %s: newest app report %s; the capture app has not reported for %s h',
                                       r.user_id, to_char(r.last_report AT TIME ZONE 'America/Los_Angeles', 'YYYY-MM-DD HH24:MI "PT"'),
                                       round(extract(epoch FROM now() - r.last_report) / 3600));
    END IF;
    IF r.grew - r.new_skipped > c_min_growth AND v_new_share < c_new_share THEN
      v_reasons := v_reasons || format('new photos not landing for user %s: %s first seen in 7 days, %s skipped by the app, %s captured (%s%% of the rest)',
                                       r.user_id, r.grew, r.new_skipped, r.new_captured, round(v_new_share * 100, 1));
    END IF;
    IF v_cov < c_target THEN
      v_reasons := v_reasons || format('library not landed for user %s: %s of %s photos captured (%s%%), %s waiting to be sent, %s held by the gate',
                                       r.user_id, r.captured, r.photos, round(v_cov * 100, 1), r.to_send, r.pending - r.to_send);
    END IF;

    v_users := v_users || jsonb_build_object(
      'user_id', r.user_id, 'library_photos', r.photos, 'captured', r.captured, 'pending', r.pending, 'to_send', r.to_send, 'held_by_gate', r.pending - r.to_send,
      'coverage', v_cov, 'last_report', r.last_report,
      'window_grew', r.grew, 'window_captured', r.new_captured, 'window_skipped', r.new_skipped, 'window_share', v_new_share);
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
$function$;
