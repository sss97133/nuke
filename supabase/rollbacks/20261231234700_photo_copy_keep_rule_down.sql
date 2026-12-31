-- Down for 20261231234700_photo_copy_keep_rule.sql: puts the writer back as it was live before (md5(prosrc) b7af48a171af,
-- word for word) and drops vehicle_images_in_use. The log and the undo stay wide on purpose: rows this writer marked
-- must stay undoable (revert_duplicate_image_run) after the writer itself is taken back. To take marks back, revert their
-- runs first or after; this file changes no photo row.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.flag_cross_sweep_moment_duplicates(p_vehicle_id uuid, p_day date DEFAULT NULL::date, p_dry_run boolean DEFAULT false, p_max_groups integer DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_groups int := 0;
  v_skipped int := 0;
  v_marked int := 0;
  v_moments jsonb := '[]'::jsonb;
begin
  drop table if exists _csm;
  create temp table _csm on commit drop as
  with cand as (
    select id, source, taken_at, file_size, file_hash, ai_scan_metadata,
           date_trunc('second', taken_at) as sec,
           (extract(microseconds from taken_at)::bigint % 1000000) as frac_us,
           nullif(regexp_replace(coalesce(file_name,''), '\.[A-Za-z0-9]+$', ''), '') as stem,
           (ai_scan_metadata ? 'byok_deep_analysis') as seen
    from vehicle_images
    where vehicle_id = p_vehicle_id
      and is_external = false
      and taken_at is not null
      and coalesce(is_duplicate, false) = false
      and coalesce(is_superseded, false) = false
      and (vision_gate_status is null
           or vision_gate_status in ('pending','approved','review_needed'))
      and (p_day is null or (taken_at >= p_day and taken_at < p_day + 1))
  ),
  buckets as (
    select sec, count(*) as n,
           (count(*) = count(distinct source)) as one_per_source,
           (count(distinct frac_us) filter (where frac_us > 0) <= 1) as one_moment,
           (count(distinct stem) <= 1) as stems_agree
    from cand group by sec
    having count(*) >= 2
  ),
  ranked as (
    select c.*, b.one_per_source and b.one_moment and b.stems_agree as ok,
           row_number() over (
             partition by c.sec
             order by c.seen desc,
                      public.image_hero_score(c.ai_scan_metadata, c.file_size) desc,
                      (c.file_hash is not null) desc,
                      coalesce(c.file_size, 0) desc,
                      c.id desc
           ) as rn
    from cand c join buckets b using (sec)
  )
  select r.id, r.sec, r.source, r.rn, r.ok,
         first_value(r.id) over (partition by r.sec order by r.rn) as keeper_id
  from ranked r;

  select count(distinct sec) filter (where ok),
         count(distinct sec) filter (where not ok)
    into v_groups, v_skipped from _csm;

  if p_dry_run then
    select coalesce(jsonb_agg(m), '[]'::jsonb) into v_moments from (
      select jsonb_build_object(
        'moment', to_char(sec at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'keeper', keeper_id,
        'duplicates', jsonb_agg(jsonb_build_object('id', id, 'source', source)
                                order by rn) filter (where rn > 1)
      ) as m
      from _csm where ok group by sec, keeper_id order by sec limit 200
    ) s;
  else
    update vehicle_images vi
    set is_duplicate = true,
        duplicate_of = t.keeper_id,
        updated_at = now(),
        ai_scan_metadata = jsonb_set(
          coalesce(vi.ai_scan_metadata, '{}'::jsonb), '{duplicate_collapse}',
          jsonb_build_object(
            'method', 'cross_sweep_moment_v1',
            'canonical', t.keeper_id,
            'moment', to_char(t.sec at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'detected_at', now()))
    from _csm t
    where vi.id = t.id and t.ok and t.rn > 1
      and (p_max_groups is null or t.sec in
             (select distinct sec from _csm where ok order by sec limit p_max_groups));
    get diagnostics v_marked = row_count;
  end if;

  return jsonb_build_object(
    'vehicle_id', p_vehicle_id, 'day', p_day, 'dry_run', p_dry_run,
    'groups_collapsible', v_groups, 'groups_skipped_ambiguous', v_skipped,
    'rows_marked', v_marked)
    || case when p_dry_run then jsonb_build_object('moments', v_moments) else '{}'::jsonb end;
end $function$;

COMMENT ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) IS
  'Marks cross-sweep re-ingestions of the same capture moment (same second-bucket taken_at, all-distinct sources, one sub-second value, agreeing name stems) as is_duplicate → duplicate_of=<keeper>. Keeper = verdict-bearing, then image_hero_score, then content-rooted, then largest export. Sibling of flag_image_burst_duplicates (phash) and trg_flag_duplicate_image (file_hash) — this one needs neither hash. Never deletes. Dry-run returns the groups. p_max_groups bounds one call''s write set (hero trigger fires per row) — loop until rows_marked=0.';
REVOKE ALL ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.flag_cross_sweep_moment_duplicates(uuid, date, boolean, integer) TO service_role;
DROP FUNCTION IF EXISTS public.vehicle_images_in_use(uuid, uuid[]);

COMMIT;
