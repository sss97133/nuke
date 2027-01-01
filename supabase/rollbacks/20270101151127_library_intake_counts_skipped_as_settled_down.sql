-- Puts assay_library_intake() back as 20261231043500 wrote it.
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
$function$;
