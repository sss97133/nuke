-- guardrail-allow(testimony-write): flag_cross_sweep_moment_duplicates: the live writer, redefined with its one UPDATE of the existing is_duplicate/duplicate_of marker; each marked row is now logged to capture_exact_copy_log with its before-image and restored by revert_duplicate_image_run. Nothing is deleted.
-- guardrail-allow(testimony-write): revert_duplicate_image_run: the live revert writer of 20261203004700, redefined with the same two UPDATEs; only its writer filter widens to admit the rows above.
-- Of two copies of one photo, the one something stands on stays.
--
-- Why. A photo marked is_duplicate leaves every gallery, the part loop (receipt_work_frame_eligible,
-- receipt_part_answer_photo) and keyed_claims_by_part. flag_cross_sweep_moment_duplicates chose which copy stays by an
-- old scan, a cover score and the file size, so it could hide the copy a keyed reading or an answered question stands on
-- and keep the bare one. It also compared taken_at cut to the second, and wrote no log, so a mark could not be undone.
--
-- Where this lives (looked up in v_schema_atlas and pg_proc, 2026-12-31):
--   vehicle_images.is_duplicate / duplicate_of   the existing marker; no second one
--   capture_exact_copy_log                       the existing revert log of that marker; this writer joins it with
--                                                matched_on 'capture_moment'
--   vehicle_images_in_use                        new function, no table: what stands on a photo is read from the rows
--                                                that say so, each time. A stored flag would go stale with every reading
--                                                and every question. link_near_duplicate_vehicle_images can read it too.
--
-- The base is the live body (md5(prosrc) b7af48a171af): no migration held it. It is kept word for word in the down file.
-- The guard below stops if the live body is neither that one nor this one.
--
-- 1. What a photo holds (vehicle_images_in_use), one row per reason, with the row that gives it:
--      must_stay  part_reading       a standing observation with a part_key, whoever wrote it
--      must_stay  owner_statement    a standing observation whose source row is the owner's own (category 'owner')
--      must_stay  reviewed_reading   the reviewed reading trg_withdraw_reviewed_image_analysis withdraws on a mark
--      must_stay  answered_question  every photo an answered question names: offered, chosen for it, cited or answered from.
--                                    receipt_work_judgment_qualification drops the whole answer when one photo the question
--                                    was asked on is no longer eligible, and the question would be asked again
--      must_stay  open_question      the same for a pending or claimed one
--      must_stay  cover              the vehicle's cover
--      prefers    components_reading a standing observation that lists components_seen
--      prefers    other_reading      any other standing observation
--    components_seen only prefers. The first scan read both copies of most photos, so if it held a photo in place, both
--    copies of one shot would be held and neither could be marked. As a preference it does what it is for: a shot never
--    loses its only reading of that kind.
-- 2. The same shot. An import that keeps whole seconds stores the camera's second; the Photos import stores the same
--    shot with its fraction, up to 0.852 s earlier (measured against the camera time in the files, 2026-12-31). So a row
--    with a fraction belongs to the whole second it is stored in, or to the next one within
--    0.87 s, and only when neither side has a second candidate. File names that disagree are never one shot; a missing
--    name does not disagree, and the log says so (names=missing). Two rows of one import are one shot only at the same
--    stored time and the same file size. Anything else stays unmarked and is counted as groups_skipped_ambiguous.
-- 3. Which one stays. One photo that must stay: that one. None: a copy the gallery shows
--    (vehicle_image_gallery_eligible), then the one that lists components, then the one more readings stand on, then the
--    order as it was. Nothing in a set is marked, and the set comes back in "held" with the reasons, when two or more must
--    stay, or when the one that must stay is not shown and another copy is: a mark never takes a shot out of the gallery.
-- 4. The log row replaces the duplicate_collapse note the writer used to leave in ai_scan_metadata: that note survived an
--    undo and nothing read it.
--
-- Unchanged: the signature, the callers, which rows are candidates, p_max_groups. Service role only.
-- Contract: supabase/sql/test_photo_copy_keep_rule.sql.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $guard$
DECLARE
  v_body text;
BEGIN
  IF to_regprocedure('public.image_hero_score(jsonb,bigint)') IS NULL
     OR to_regprocedure('public.vehicle_image_gallery_eligible(public.vehicle_images)') IS NULL
     OR to_regprocedure('public.revert_duplicate_image_run(uuid,uuid,integer)') IS NULL
     OR to_regclass('public.observation_witnesses') IS NULL OR to_regclass('public.observation_sources') IS NULL
     OR to_regclass('public.evidence_judgment_requests') IS NULL
     OR to_regclass('public.image_observations') IS NULL THEN
    RAISE EXCEPTION 'photo copy keep rule: a prerequisite is missing (image_hero_score, vehicle_image_gallery_eligible, revert_duplicate_image_run, observation_witnesses, observation_sources, evidence_judgment_requests, image_observations)';
  END IF;
  SELECT p.prosrc INTO v_body FROM pg_proc p
   WHERE p.oid = to_regprocedure('public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)');
  IF v_body IS NOT NULL AND left(md5(v_body), 12) <> 'b7af48a171af' AND position('vehicle_images_in_use' IN v_body) = 0 THEN
    RAISE EXCEPTION 'photo copy keep rule: the live flag_cross_sweep_moment_duplicates is not the body this change was made from (%)', left(md5(v_body), 12);
  END IF;
END $guard$;

-- 1. What a photo holds ------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vehicle_images_in_use(p_vehicle_id uuid, p_image_ids uuid[])
 RETURNS TABLE(image_id uuid, holds text, row_table text, row_id uuid, must_stay boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  WITH ask AS MATERIALIZED (
    SELECT DISTINCT i AS id FROM unnest(p_image_ids) AS i WHERE i IS NOT NULL),
  readings AS (
    SELECT DISTINCT a.id, o.id AS observation_id,
           nullif(btrim(o.structured_data ->> 'part_key'), '') IS NOT NULL AS names_part,
           coalesce(s.category::text = 'owner', false) AS from_owner,
           CASE WHEN jsonb_typeof(o.structured_data -> 'components_seen') = 'array'
                THEN jsonb_array_length(o.structured_data -> 'components_seen') > 0 ELSE false END AS lists_components
      FROM ask a
      JOIN public.observation_witnesses w ON w.image_id = a.id
      JOIN public.vehicle_observations o ON o.id = w.observation_id
      LEFT JOIN public.observation_sources s ON s.id = o.source_id
     WHERE o.vehicle_id = p_vehicle_id AND o.is_superseded IS NOT TRUE),
  named AS (   -- every place a standing question names a photo, the ones it was offered to look at included
    SELECT DISTINCT q.id, q.status,
           lower(btrim(CASE jsonb_typeof(e.v) WHEN 'object' THEN e.v ->> 'image_id' WHEN 'string' THEN e.v #>> '{}' END)) AS ref
      FROM public.evidence_judgment_requests q
     CROSS JOIN LATERAL (VALUES
        (q.params -> 'candidate_image_ids'),
        (q.params -> 'chosen_because'),
        (q.params -> 'cited_image_ids'),
        (CASE WHEN q.status = 'answered' THEN jsonb_build_array(q.answer -> 'image_id') END),
        (CASE WHEN q.status = 'answered' THEN q.answer -> 'image_ids' END)) AS l(list)
     CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(l.list) = 'array' THEN l.list ELSE '[]'::jsonb END) AS e(v)
     WHERE q.vehicle_id = p_vehicle_id AND q.status IN ('pending', 'claimed', 'answered'))
  SELECT r.id, CASE WHEN r.names_part THEN 'part_reading' ELSE 'owner_statement' END, 'vehicle_observations', r.observation_id, true
    FROM readings r WHERE r.names_part OR r.from_owner
  UNION ALL
  SELECT a.id, 'reviewed_reading', 'image_observations', io.id, true
    FROM ask a JOIN public.image_observations io ON io.image_id = a.id
   WHERE io.is_active AND io.confidence_basis ? 'reviewed_image_analysis_v1'
  UNION ALL
  SELECT a.id, CASE n.status WHEN 'answered' THEN 'answered_question' ELSE 'open_question' END,
         'evidence_judgment_requests', n.id, true
    FROM named n JOIN ask a ON a.id::text = n.ref
  UNION ALL
  SELECT vi.id, 'cover', 'vehicle_images', vi.id, true
    FROM ask a JOIN public.vehicle_images vi ON vi.id = a.id WHERE vi.is_primary IS TRUE
  UNION ALL
  SELECT r.id, CASE WHEN r.lists_components THEN 'components_reading' ELSE 'other_reading' END,
         'vehicle_observations', r.observation_id, false
    FROM readings r WHERE NOT (r.names_part OR r.from_owner)
$function$;

COMMENT ON FUNCTION public.vehicle_images_in_use(uuid, uuid[]) IS
  'What stands on each of these photos of one vehicle, one row per reason with the row that gives it (row_table, row_id). '
  'must_stay true: marking the photo as a copy would take a standing part reading, a statement of the owner, a reviewed '
  'reading, an open or answered question or the cover with it. must_stay false: any other standing reading; those decide which of two copies stays when '
  'nothing must, one that lists components first. No reader is named: whoever wrote the row counts. A photo nothing stands '
  'on returns no row.';

REVOKE ALL ON FUNCTION public.vehicle_images_in_use(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.vehicle_images_in_use(uuid, uuid[]) TO service_role;

-- 2. The log accepts this writer ---------------------------------------------------------------------------------------
-- NOT VALID on purpose: the check only gains a branch, so every row the earlier one let in passes this one too, and a scan
-- of the whole log would hold it locked. New rows are checked from the first one on.
ALTER TABLE public.capture_exact_copy_log DROP CONSTRAINT IF EXISTS capture_exact_copy_log_retire_fields;
ALTER TABLE public.capture_exact_copy_log ADD CONSTRAINT capture_exact_copy_log_retire_fields CHECK (
  writer = 'capture_exact_copy_v1'
  OR (writer = 'retire_duplicate_vehicle_image'
      AND matched_on IS NOT NULL AND matched_on IN ('file_hash', 'image_url', 'asset_uuid') AND match_value IS NOT NULL
      AND reason IS NOT NULL AND btrim(reason) <> '' AND actor IS NOT NULL AND before_image IS NOT NULL)
  OR (writer = 'link_near_duplicate_vehicle_images'
      AND matched_on = 'phash' AND match_value IS NOT NULL
      AND reason IS NOT NULL AND btrim(reason) <> '' AND before_image IS NOT NULL)
  OR (writer = 'flag_cross_sweep_moment_duplicates'
      AND matched_on = 'capture_moment' AND match_value IS NOT NULL
      AND reason IS NOT NULL AND btrim(reason) <> '' AND before_image IS NOT NULL)) NOT VALID;
COMMENT ON TABLE public.capture_exact_copy_log IS
  'Revert log of photo rows marked is_duplicate of another row, one row per (run, photo). Writers: capture_exact_copy_v1 '
  '(unfiled byte-identical copies; revert capture_exact_copy_revert_v1), retire_duplicate_vehicle_image (a second copy '
  'proven by file_hash, image_url or asset id), link_near_duplicate_vehicle_images (a copy within the active '
  'image_near_duplicate_rules pHash distance, e.g. a listing re-upload of the owner''s photo; match_value holds the '
  'distance, clock gap and rule) and flag_cross_sweep_moment_duplicates (one shot that reached the vehicle through several '
  'imports; match_value holds the capture moment, reason why the other copy stayed); before_image = the row as it was; '
  'revert revert_duplicate_image_run. Holds no reading.';

-- 3. The undo covers it (the live body of 20261203004700, writer filter widened) ---------------------------------------
CREATE OR REPLACE FUNCTION public.revert_duplicate_image_run(p_run_id uuid, p_actor uuid, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  l record;
  v record;
  n_restored int := 0;
  n_changed int := 0;
  n_left int;
  vehicles uuid[] := '{}';
  vid uuid;
BEGIN
  IF p_run_id IS NULL OR p_actor IS NULL THEN
    RAISE EXCEPTION 'revert_duplicate_image_run: run and actor are required' USING ERRCODE = '22004';
  END IF;
  FOR l IN
    SELECT * FROM public.capture_exact_copy_log
    WHERE run_id = p_run_id AND writer IN ('retire_duplicate_vehicle_image', 'link_near_duplicate_vehicle_images', 'flag_cross_sweep_moment_duplicates') AND reverted_at IS NULL
    ORDER BY image_id
    LIMIT greatest(coalesce(p_limit, 200), 1)
    FOR UPDATE
  LOOP
    UPDATE public.vehicle_images vi
       SET is_duplicate = (l.prior->>'is_duplicate')::boolean,
           duplicate_of = (l.prior->>'duplicate_of')::uuid,
           updated_at = now()
     WHERE vi.id = l.image_id AND vi.is_duplicate IS TRUE AND vi.duplicate_of = l.original_id
    RETURNING vi.vehicle_id, vi.user_id, vi.taken_at INTO v;
    IF FOUND THEN
      n_restored := n_restored + 1;
      -- the cover flag comes back only when no other photo on that vehicle took it meanwhile
      IF (l.prior->>'is_primary')::boolean IS TRUE AND v.vehicle_id IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM public.vehicle_images o WHERE o.vehicle_id = v.vehicle_id AND o.is_primary AND o.id <> l.image_id) THEN
        UPDATE public.vehicle_images SET is_primary = true WHERE id = l.image_id;
      END IF;
      IF v.vehicle_id IS NOT NULL AND v.user_id IS NOT NULL AND v.taken_at IS NOT NULL AND NOT (v.vehicle_id = ANY (vehicles)) THEN
        vehicles := vehicles || v.vehicle_id;
      END IF;
      UPDATE public.capture_exact_copy_log SET reverted_at = now(), reverted_by = p_actor
       WHERE run_id = l.run_id AND image_id = l.image_id;
    ELSE
      n_changed := n_changed + 1;
      UPDATE public.capture_exact_copy_log SET reverted_at = now(), reverted_by = p_actor,
             revert_note = 'row no longer carried this run''s marker; left as it was'
       WHERE run_id = l.run_id AND image_id = l.image_id;
    END IF;
  END LOOP;
  FOREACH vid IN ARRAY vehicles LOOP
    PERFORM public.compute_vehicle_activity(vid);
  END LOOP;
  SELECT count(*) INTO n_left FROM public.capture_exact_copy_log
   WHERE run_id = p_run_id AND writer IN ('retire_duplicate_vehicle_image', 'link_near_duplicate_vehicle_images', 'flag_cross_sweep_moment_duplicates') AND reverted_at IS NULL;
  RETURN jsonb_build_object('run_id', p_run_id, 'restored', n_restored, 'left_as_changed', n_changed, 'remaining', n_left);
END $function$;

COMMENT ON FUNCTION public.revert_duplicate_image_run(uuid, uuid, integer) IS
  'Undoes one run of retire_duplicate_vehicle_image, link_near_duplicate_vehicle_images or '
  'flag_cross_sweep_moment_duplicates, p_limit rows per call; returns restored, left_as_changed and remaining.';

-- 4. The writer --------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.flag_cross_sweep_moment_duplicates(p_vehicle_id uuid, p_day date DEFAULT NULL::date, p_dry_run boolean DEFAULT false, p_max_groups integer DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_run uuid := gen_random_uuid();
  v_groups int := 0;
  v_skipped int := 0;
  v_held int := 0;
  v_marked int := 0;
  v_moments jsonb := '[]'::jsonb;
  v_held_sets jsonb := '[]'::jsonb;
begin
  if to_regclass('pg_temp._csm') is not null then drop table pg_temp._csm; end if;
  create temp table _csm on commit drop as
  with cand as (
    select id, source, taken_at, file_size, file_hash, ai_scan_metadata,
           date_trunc('second', taken_at) as sec,
           (extract(microseconds from taken_at)::bigint % 1000000) as frac_us,
           nullif(regexp_replace(coalesce(file_name,''), '\.[A-Za-z0-9]+$', ''), '') as stem,
           coalesce(ai_scan_metadata ? 'byok_deep_analysis', false) as seen
    from public.vehicle_images
    where vehicle_id = p_vehicle_id
      and is_external = false
      and taken_at is not null
      and coalesce(is_duplicate, false) = false
      and coalesce(is_superseded, false) = false
      and (vision_gate_status is null
           or vision_gate_status in ('pending','approved','review_needed'))
      -- a margin on both sides, so that a set across midnight is seen whole from either day
      and (p_day is null or (taken_at >= p_day - interval '2 seconds' and taken_at < p_day + 1 + interval '2 seconds'))
  ),
  moments as (   -- rows stored with a fraction, one moment per stored time
    select taken_at as t, min(stem) as stem, count(distinct stem) as stems from cand where frac_us > 0 group by taken_at
  ),
  seconds as (   -- rows stored at the camera's whole second
    select sec, min(stem) as stem, count(distinct stem) as stems from cand where frac_us = 0 group by sec
  ),
  reach as (     -- which whole second a moment can belong to, and how many candidates each side has
    select m.t, s.sec,
           count(*) over (partition by m.t) as seconds_of_moment,
           count(*) over (partition by s.sec) as moments_of_second
    from moments m
    join seconds s on s.sec in (date_trunc('second', m.t), date_trunc('second', m.t + interval '870 milliseconds'))
    where m.stems <= 1 and s.stems <= 1 and (m.stem is null or s.stem is null or m.stem = s.stem)
  ),
  grouped as (
    select c.*,
           case when c.frac_us > 0 then c.taken_at else coalesce(r.t, c.sec) end as moment,
           (c.frac_us = 0 and r.t is null and exists (select 1 from reach x where x.sec = c.sec)) as doubt
    from cand c
    left join reach r on c.frac_us = 0 and r.sec = c.sec and r.seconds_of_moment = 1 and r.moments_of_second = 1
  ),
  per_import as (
    select moment, source, count(*) as n, count(distinct taken_at) as times,
           count(file_size) as sized, count(distinct file_size) as sizes
    from grouped group by moment, source
  ),
  import_ok as (
    select moment, bool_and(n = 1 or (times = 1 and sizes = 1 and sized = n)) as ok from per_import group by moment
  ),
  sets as (
    select g.moment, (count(distinct g.stem) <= 1 and not bool_or(g.doubt) and bool_and(i.ok)) as ok
    from grouped g join import_ok i using (moment)
    group by g.moment
    having count(*) >= 2 and (p_day is null or bool_or(g.taken_at >= p_day and g.taken_at < p_day + 1))
  ),
  in_use as (
    select u.image_id, bool_or(u.must_stay) as must_stay, bool_or(u.holds = 'components_reading') as lists_components,
           count(*) as standing,
           (array_agg(u.holds || ' ' || u.row_table || ':' || u.row_id order by u.must_stay desc, u.holds, u.row_id))[1] as why
    from public.vehicle_images_in_use(p_vehicle_id,
           array(select g.id from grouped g join sets s using (moment) where s.ok)) u
    group by u.image_id
  ),
  ranked as (
    select g.id, g.moment, g.source, g.taken_at, g.stem, s.ok, coalesce(u.must_stay, false) as must_stay, u.why,
           public.vehicle_image_gallery_eligible(vi) as shown,
           row_number() over (
             partition by g.moment
             order by coalesce(u.must_stay, false) desc,
                      public.vehicle_image_gallery_eligible(vi) desc,
                      coalesce(u.lists_components, false) desc,
                      coalesce(u.standing, 0) desc,
                      g.seen desc,
                      public.image_hero_score(g.ai_scan_metadata, g.file_size) desc,
                      (g.file_hash is not null) desc,
                      coalesce(g.file_size, 0) desc,
                      g.id desc
           ) as rn
    from grouped g
    join sets s using (moment)
    join public.vehicle_images vi on vi.id = g.id
    left join in_use u on u.image_id = g.id
  )
  select r.id, r.moment, r.source, r.rn, r.ok, r.must_stay, r.shown, r.why,
         first_value(r.id) over best as keeper_id,
         first_value(r.why) over best as keeper_why,
         round(abs(extract(epoch from r.taken_at - first_value(r.taken_at) over best)) * 1000)::int as gap_ms,
         (r.stem is not null and first_value(r.stem) over best is not null) as named,
         (count(*) filter (where r.must_stay) over (partition by r.moment) >= 2
          or (bool_or(r.shown) over (partition by r.moment) and not first_value(r.shown) over best)) as hold
  from ranked r
  window best as (partition by r.moment order by r.rn);

  select count(distinct moment) filter (where ok and not hold),
         count(distinct moment) filter (where not ok),
         count(distinct moment) filter (where ok and hold)
    into v_groups, v_skipped, v_held from _csm;

  -- no copy can go without a loss: nothing is marked, the set is named with what stands on each photo
  select coalesce(jsonb_agg(m), '[]'::jsonb) into v_held_sets from (
    select jsonb_build_object(
      'moment', to_char(moment at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'photos', jsonb_agg(jsonb_build_object('id', id, 'source', source, 'must_stay', must_stay, 'shown', shown, 'why', why) order by rn)) as m
    from _csm where ok and hold group by moment order by moment limit 50
  ) s;

  if p_dry_run then
    select coalesce(jsonb_agg(m), '[]'::jsonb) into v_moments from (
      select jsonb_build_object(
        'moment', to_char(moment at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
        'keeper', keeper_id, 'why', keeper_why,
        'duplicates', jsonb_agg(jsonb_build_object('id', id, 'source', source)
                                order by rn) filter (where rn > 1)
      ) as m
      from _csm where ok and not hold group by moment, keeper_id, keeper_why order by moment limit 500
    ) s;
  else
    with todo as (
      select t.id, t.keeper_id, t.keeper_why, t.moment, t.gap_ms, t.named
      from _csm t
      where t.ok and not t.hold and t.rn > 1
        and (p_max_groups is null or t.moment in
               (select distinct moment from _csm where ok and not hold order by moment limit p_max_groups))
    ),
    was as (
      select vi.id, vi.user_id, vi.file_hash, to_jsonb(vi) as before_image,
             jsonb_build_object('is_duplicate', vi.is_duplicate, 'duplicate_of', vi.duplicate_of, 'is_primary', vi.is_primary) as prior,
             t.keeper_id, t.keeper_why, t.moment, t.gap_ms, t.named
      from public.vehicle_images vi
      join todo t on t.id = vi.id
      where coalesce(vi.is_duplicate, false) = false and coalesce(vi.is_superseded, false) = false
        and exists (select 1 from public.vehicle_images k where k.id = t.keeper_id
                      and coalesce(k.is_duplicate, false) = false and coalesce(k.is_superseded, false) = false)
      order by vi.id
      for update of vi
    ),
    marked as (
      update public.vehicle_images vi
      set is_duplicate = true, duplicate_of = w.keeper_id, updated_at = now()
      from was w
      where vi.id = w.id
      returning vi.id
    )
    insert into public.capture_exact_copy_log (run_id, image_id, original_id, user_id, file_hash, prior, signature, writer,
      vehicle_id, kept_vehicle_id, matched_on, match_value, reason, actor, before_image)
    select v_run, w.id, w.keeper_id, w.user_id, w.file_hash, w.prior,
           encode(sha256(convert_to(concat_ws('|', 'flag_cross_sweep_moment_duplicates', v_run, w.id, w.keeper_id), 'UTF8')), 'hex'),
           'flag_cross_sweep_moment_duplicates', p_vehicle_id, p_vehicle_id, 'capture_moment',
           format('moment=%s;gap_ms=%s;names=%s', to_char(w.moment at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
                  w.gap_ms, case when w.named then 'agree' else 'missing' end),
           format('same shot as %s; that one stays: %s', w.keeper_id, coalesce(w.keeper_why, 'nothing stands on either; best scored copy')),
           null, w.before_image
    from was w join marked m using (id);
    get diagnostics v_marked = row_count;
  end if;

  return jsonb_build_object(
    'vehicle_id', p_vehicle_id, 'day', p_day, 'dry_run', p_dry_run,
    'groups_collapsible', v_groups, 'groups_skipped_ambiguous', v_skipped, 'groups_held', v_held,
    'rows_marked', v_marked, 'run_id', case when v_marked > 0 then v_run end, 'held', v_held_sets)
    || case when p_dry_run then jsonb_build_object('moments', v_moments) else '{}'::jsonb end;
end $function$;

COMMENT ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) IS
  'Marks one shot that reached a vehicle through several imports as is_duplicate -> duplicate_of=<the copy that stays>. Same '
  'shot: the same stored fraction, or the camera''s whole second a fraction row reaches within 0.87 s, one candidate on each '
  'side, no file names that disagree, one row per import unless time and size are equal. The copy something stands on stays '
  '(vehicle_images_in_use), else one the gallery shows; two that must stay, or one the gallery does not show beside one it '
  'does: nothing is marked and the set is returned in held. Needs no hash. Each mark '
  'is one capture_exact_copy_log row; undo revert_duplicate_image_run(run_id), and put right what made the mark wrong, or the '
  'next photo of that day brings it back. Never deletes. A dry run returns the sets. '
  'p_max_groups bounds one call''s write set (the cover trigger fires per row): loop until rows_marked=0.';

REVOKE ALL ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) TO service_role;

COMMIT;
