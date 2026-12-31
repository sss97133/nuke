-- guardrail-allow(testimony-write): flag_cross_sweep_moment_duplicates: the live writer, redefined with the same one write of the is_duplicate/duplicate_of marker and its log row; only which rows count as one shot changes.
-- The copy rule pairs a photo whose time is the camera's own, fraction included.
--
-- flag_cross_sweep_moment_duplicates pairs two kinds of time: the camera's whole second, and the Photos library's time, which
-- lies up to 0.87 s before it. capture_clock_backfill_apply now stores a third: the camera's second with the fraction the file
-- states (exif_data SubSecTimeOriginal). The rule read that fraction as a library time of its own and paired it with nothing.
--   1. A row whose stored fraction is the one its file states counts as the camera's second. The fraction then narrows the
--      search: the library time lies 0 to 0.87 s before it, and two camera fractions in one second are two shots.
--   2. A file name that is a random id was given by an upload. It counts as a missing name, and the log says names=missing.
--   3. One import that holds a shot twice is one file when the size is equal and either the stored time or the name is.
-- Which copy stays, the log and the undo are as they were. No table, no new function.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $guard$
DECLARE
  v_md5 text := (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.flag_cross_sweep_moment_duplicates(uuid,date,boolean,integer)'));
BEGIN
  IF v_md5 IS NULL OR v_md5 NOT IN ('e01c24450a9fb6af13f9b1af093a4b3e', '649ec100bf12b2da7bcbd67c6466244e') THEN
    RAISE EXCEPTION 'copy rule: the live body is %, neither the one this change was made from nor this one', coalesce(v_md5, 'missing');
  END IF;
END $guard$;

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
  with src as (
    select id, source, taken_at, file_size, file_hash, ai_scan_metadata,
           date_trunc('second', taken_at) as sec,
           (extract(microseconds from taken_at)::bigint % 1000000) as us,
           -- the fraction the camera itself wrote into the file
           case when exif_data ->> 'SubSecTimeOriginal' ~ '^[0-9]{1,6}$' then rpad(exif_data ->> 'SubSecTimeOriginal', 6, '0')::bigint end as camera,
           -- a random id is the name an upload was given, not the camera's: it counts as no name
           nullif(regexp_replace(regexp_replace(coalesce(file_name,''), '\.[A-Za-z0-9]+$', ''),
                                 '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$', ''), '') as stem,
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
  cand as (      -- a time with the camera's own fraction is the camera's second, as one without a fraction is
    select s.*, case when s.us = s.camera then 0 else s.us end as frac_us,
           case when s.us = s.camera and s.us > 0 then s.us end as camera_us
    from src s
  ),
  moments as (   -- rows stored with the library's fraction, one moment per stored time
    select taken_at as t, min(stem) as stem, count(distinct stem) as stems from cand where frac_us > 0 group by taken_at
  ),
  seconds as (   -- rows stored at the camera's second
    select sec, min(stem) as stem, count(distinct stem) as stems, min(camera_us) as camera_us
    from cand where frac_us = 0 group by sec
  ),
  reach as (     -- which whole second a moment can belong to, and how many candidates each side has
    select m.t, s.sec,
           count(*) over (partition by m.t) as seconds_of_moment,
           count(*) over (partition by s.sec) as moments_of_second
    from moments m
    join seconds s on s.sec in (date_trunc('second', m.t), date_trunc('second', m.t + interval '870 milliseconds'))
    where m.stems <= 1 and s.stems <= 1 and (m.stem is null or s.stem is null or m.stem = s.stem)
      and (s.camera_us is null
           or s.sec + s.camera_us * interval '1 microsecond' between m.t and m.t + interval '870 milliseconds')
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
           count(file_size) as sized, count(distinct file_size) as sizes, count(stem) as named, count(distinct stem) as names
    from grouped group by moment, source
  ),
  import_ok as (
    select moment, bool_and(n = 1 or (sizes = 1 and sized = n and (times = 1 or (names = 1 and named = n)))) as ok from per_import group by moment
  ),
  sets as (
    select g.moment, (count(distinct g.stem) <= 1 and count(distinct g.camera_us) <= 1 and not bool_or(g.doubt) and bool_and(i.ok)) as ok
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
  'shot: the same stored fraction, or the camera''s second (stored whole, or with the fraction the file states) a library '
  'fraction reaches within 0.87 s, one candidate on each '
  'side, no file names that disagree (a random id counts as no name), one row per import unless the size and either the time or '
  'the name are equal. The copy something stands on stays '
  '(vehicle_images_in_use), else one the gallery shows; two that must stay, or one the gallery does not show beside one it '
  'does: nothing is marked and the set is returned in held. Needs no hash. Each mark '
  'is one capture_exact_copy_log row; undo revert_duplicate_image_run(run_id), and put right what made the mark wrong, or the '
  'next photo of that day brings it back. Never deletes. A dry run returns the sets. '
  'p_max_groups bounds one call''s write set (the cover trigger fires per row): loop until rows_marked=0.';

REVOKE ALL ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) TO service_role;

COMMIT;
