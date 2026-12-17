-- Work readings of recent photos are queued newest first instead of waiting for the backfill cursor.
-- Measured 2026-12-17 02:00 UTC, an hour after the stage was turned on: 0 queued. image_stage_gaps offered the photos, but the
-- live lane scans two days of uploads and the cursor, 200 photos a tick, stood 16,806 photos before them.
-- One read added to the live lane of reconcile_image_stages. The daily cap, the stage's room and every hold are unchanged.
-- Contract: supabase/sql/test_photo_work_newest_first.sql. Revert: supabase/rollbacks/20261217023100_photo_work_newest_first_down.sql.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
select pg_advisory_xact_lock(hashtextextended('reconcile_image_stages', 0));
do $patch$
declare d text := pg_get_functiondef('public.reconcile_image_stages(integer)'::regprocedure);
  a constant text := $a$          order by c.created_at desc, c.id desc limit v_scan) d) y;
$a$;
  b constant text := $b$          order by c.created_at desc, c.id desc limit v_scan) d) y;
      -- photo_work newest first (20261217023100): recent photos nobody has tried to read for work yet, up to the stage's room.
      -- The cursor alone reaches them once a pass (about 29 h) and queues one roomful. A photo already tried is left to it.
      select coalesce(array_agg(distinct y.id), '{}') into v_cand from (
        select unnest(v_cand) as id
        union
        select d.id from (
          select c.id from public.vehicle_images c
          cross join (select pc.config_value as w from public.platform_config pc where pc.config_key = 'image_stage_photo_work') wc
          where c.user_id is not null and (v_users is null or c.user_id = any (v_users))
            and c.taken_at >= (wc.w ->> 'captured_from')::timestamptz
            and c.created_at <= now() - make_interval(mins => coalesce((v_cfg ->> 'min_age_minutes')::int, 15))
            and public.image_stage_work_block(wc.w, c.user_id, c.vision_gate_status::text, c.is_document is true or c.doc_flag is true, c.is_sensitive,
                  c.is_duplicate, c.is_superseded, public.image_stage_custody_external(c.is_external, c.user_id, c.source, c.exif_data), c.image_url,
                  c.ai_processing_status, c.ai_scan_metadata #>> '{classification,is_automotive}', c.taken_at, c.created_at) is null
            and not coalesce(v_scope -> 'exclude_vehicle_ids' ? c.vehicle_id::text, false)
            and not exists (select 1 from public.image_analysis_records a where a.image_id = c.id and a.inferred_findings ? 'photo_work_pass')
            and not exists (select 1 from public.image_stage_receipts r where r.image_id = c.id and r.stage = 'photo_work')
            and not exists (select 1 from public.image_stage_work q where q.image_id = c.id and q.stage = 'photo_work' and q.status in ('queued', 'claimed'))
          order by c.taken_at desc, c.id desc limit coalesce(public.image_stage_stage_room('photo_work'), 0)) d) y;
$b$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'reconcile_image_stages: expected fragment not found once'; end if;
  execute replace(d, a, b);
end $patch$;
commit;
